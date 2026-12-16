import DLSAnalysis
import Foundation

public enum MieConversionAnalyzerError: Error, Equatable, Sendable {
    /// The record has no intensity distribution to convert.
    case noIntensityDistribution
    /// A refractive index the conversion needs is not in the settings.
    case missingMaterialRefractiveIndex
    case missingMaterialAbsorption
    case missingDispersantRefractiveIndex
}

extension MieConversionAnalyzerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noIntensityDistribution:
            "The record has no intensity distribution to convert."
        case .missingMaterialRefractiveIndex:
            "Volume and number need the material refractive index."
        case .missingMaterialAbsorption:
            "Volume and number need the material absorption (0 for a clear material)."
        case .missingDispersantRefractiveIndex:
            "Volume and number need the dispersant refractive index."
        }
    }
}

/// Recomputes the volume and number distributions from the record's intensity
/// distribution with Mie theory, and returns them as a new record.
///
/// The material refractive index and absorption and the dispersant refractive index
/// come from the settings; none has a default, because a guessed value silently
/// changes every volume and number value. The wavelength and detector angle come
/// from the settings too, so a 90° record is converted at 90°, not at 173°.
/// An average record stays an average: its provenance is kept.
public struct MieConversionAnalyzer: MeasurementAnalyzer {
    /// Relative to the scattering plane. A vertically polarized laser with the
    /// detector in the horizontal plane, the usual DLS layout, is `.perpendicular`.
    public var polarization: MiePolarization

    public init(polarization: MiePolarization = .perpendicular) {
        self.polarization = polarization
    }

    /// Names a polarization other than the default, so a stored result records which
    /// calculation made its volume and number distributions.
    public var name: String {
        switch polarization {
        case .perpendicular: "Mie conversion"
        case .parallel: "Mie conversion, parallel"
        case .unpolarized: "Mie conversion, unpolarized"
        }
    }

    public var algorithmVersion: String { "mie-1" }

    public func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        struct Inputs: Encodable {
            var polarization: String
            var materialRI: Double?
            var materialAbsorption: Double?
            var dispersantRI: Double?
            var wavelength: Double?
            var angle: Double?
        }
        let pol: String = switch polarization {
        case .perpendicular: "perpendicular"
        case .parallel: "parallel"
        case .unpolarized: "unpolarized"
        }
        let payload = Inputs(
            polarization: pol,
            materialRI: entered.materialRefractiveIndex,
            materialAbsorption: entered.materialAbsorption,
            dispersantRI: entered.dispersantRefractiveIndex,
            wavelength: entered.wavelengthNanometers,
            angle: entered.scatteringAngleDegrees
        )
        return "v2:\(AnalysisRecipe.hash(payload))"
    }

    public func optics(for settings: AnalysisSettings) throws -> MieOptics {
        guard let material = settings.materialRefractiveIndex else {
            throw MieConversionAnalyzerError.missingMaterialRefractiveIndex
        }
        guard let absorption = settings.materialAbsorption else {
            throw MieConversionAnalyzerError.missingMaterialAbsorption
        }
        guard let dispersant = settings.dispersantRefractiveIndex else {
            throw MieConversionAnalyzerError.missingDispersantRefractiveIndex
        }
        return MieOptics(
            particleRefractiveIndex: MieComplex(real: material, imaginary: absorption),
            dispersantRefractiveIndex: dispersant,
            wavelengthNanometers: settings.wavelengthNanometers,
            scatteringAngleDegrees: settings.scatteringAngleDegrees,
            polarization: polarization
        )
    }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        guard let distribution = measurement.distribution,
              let intensity = distribution.intensityPercent,
              intensity.count == distribution.diametersNanometers.count,
              intensity.contains(where: { $0 > 0 })
        else {
            throw MieConversionAnalyzerError.noIntensityDistribution
        }
        let optics = try optics(for: settings)
        let options = DistributionConversionOptions(unobservableBinPolicy: .omit)
        func convert(_ basis: DistributionBasis) throws -> DistributionConversionResult {
            try DistributionConverter.convert(
                diametersNanometers: distribution.diametersNanometers,
                weights: intensity,
                from: .intensity,
                to: basis,
                optics: optics,
                options: options
            )
        }
        let volumeResult = try convert(.volume)
        let numberResult = try convert(.number)
        var result = measurement
        result.id = UUID()
        result.displayName = "\(measurement.displayName) (\(name))"
        let converted = SizeDistribution(
            diametersNanometers: distribution.diametersNanometers,
            intensityPercent: intensity,
            volumePercent: volumeResult.percents,
            numberPercent: numberResult.percents
        )
        result.distribution = converted
        // The volume and number peaks follow the new curves rather than the
        // instrument's own conversion, even when the source had no `size` struct.
        var size = result.size ?? SizeResults()
        size.volumePeaks = SizeResults.peaks(of: converted, .volume)
        size.numberPeaks = SizeResults.peaks(of: converted, .number)
        result.size = size
        let index = optics.particleRefractiveIndex
        var comment = String(
            format: "Mie volume and number: material RI %.3f, absorption %.3f, dispersant RI %.3f, %.1f nm, %.1f°.",
            index.real, index.imaginary, optics.dispersantRefractiveIndex,
            optics.wavelengthNanometers, optics.scatteringAngleDegrees
        )
        let discardedFraction = max(volumeResult.discardedInputFraction, numberResult.discardedInputFraction)
        if discardedFraction > 0 {
            let suppressedCount = max(volumeResult.suppressedIndices.count, numberResult.suppressedIndices.count)
            comment += String(
                format: " Omitted %d unobservable bin%@ carrying %.2f%% of input intensity.",
                suppressedCount, suppressedCount == 1 ? "" : "s", discardedFraction * 100
            )
        }
        result.comment = comment
        return result
    }
}
