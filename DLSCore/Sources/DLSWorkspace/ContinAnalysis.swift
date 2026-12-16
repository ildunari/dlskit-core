import DLSAnalysis
import Foundation

public enum ContinAnalysisError: Error, Equatable, Sendable, CustomStringConvertible {
    case noCorrelogram
    /// The importer has not confirmed the lag unit and the g2 − 1 convention.
    case unverifiedCorrelogram
    /// An average's curve belongs to one source record, so a fit would not describe the average.
    case average
    /// A Stokes–Einstein input that neither the settings nor the record supplies.
    case missingInput(String)
    /// The size range is empty or reversed.
    case invalidSizeRange

    public var description: String {
        switch self {
        case .noCorrelogram: "The record has no correlogram to fit."
        case .unverifiedCorrelogram: "The correlogram's lag unit and g2 − 1 convention are not verified yet, so it is not fitted."
        case .average: "An average shows one source record's curve, so it is not fitted."
        case .missingInput(let name): "A size fit needs the \(name)."
        case .invalidSizeRange: "The smallest size must be a positive number below the largest."
        }
    }
}

/// The CONTIN-style size fit (`SizeInversion`) as a re-analysis: it fits the
/// record's correlogram and returns a new record carrying the intensity
/// distribution and its peaks. Volume and number stay empty for the Mie conversion
/// to fill. Z-average, PdI and intercept remain the instrument's stored values.
///
/// General Purpose and Multiple Narrow Modes are Malvern's names; the mapping to
/// automatic and reduced regularization is our inference (docs/size-inversion.md).
public struct ContinAnalyzer: MeasurementAnalyzer {
    public enum Mode: String, Sendable, CaseIterable {
        case generalPurpose
        case multipleNarrowModes
        /// Malvern's Protein Analysis model as its technical note TN101101 describes
        /// it: 20 trial solutions on 300 size classes, the one at the corner of the
        /// L-curve kept. Our regularizer and weighting are not Malvern's
        /// (docs/protein.md).
        case proteinAnalysis

        public var displayName: String {
            switch self {
            case .generalPurpose: "General Purpose"
            case .multipleNarrowModes: "Multiple Narrow Modes"
            case .proteinAnalysis: "Protein Analysis"
            }
        }

        /// The mode a re-analysis was made with, from its method name: a CONTIN fit
        /// or a Re-fit (`SizeRefitAnalyzer`, which also runs CONTIN). nil for any
        /// other record.
        public init?(reanalysisMethod method: String?) {
            guard let method,
                  let mode = Self.allCases.first(where: {
                      ContinAnalyzer(mode: $0).name == method || SizeRefitAnalyzer(mode: $0).name == method
                  }) else { return nil }
            self = mode
        }

        /// How the mode chooses its smoothing, for the inspector.
        public var smoothingSummary: String {
            switch self {
            case .generalPurpose: "GCV, \(SizeInversionOptions().alphaCandidateCount) trials"
            case .multipleNarrowModes: "GCV alpha × \(SizeInversionOptions().narrowAlphaFactor)"
            case .proteinAnalysis: "L-curve corner, \(ContinAnalyzer.proteinTrialCount) trials"
            }
        }
    }

    /// Trial solutions and size classes of the Protein Analysis mode, the counts
    /// Malvern's technical note TN101101 gives for its model.
    public static let proteinTrialCount = 20
    public static let proteinSizeClasses = 300

    public var mode: Mode
    /// Grid, thresholds and solver settings. `inputKind` and `method` are set from
    /// the record and `mode` on each fit, and a size range in the settings replaces
    /// the grid's bounds.
    public var options: SizeInversionOptions

    public init(mode: Mode = .generalPurpose, options: SizeInversionOptions = .init()) {
        self.mode = mode
        self.options = options
    }

    public var name: String { "CONTIN, \(mode.displayName)" }

    public var algorithmVersion: String { "contin-1" }

    public func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        struct Inputs: Encodable {
            var mode: String
            var dispersantName: String?
            var temperatureCelsius: Double?
            var viscosity: Double?
            var dispersantRI: Double?
            var wavelength: Double?
            var angle: Double?
            var minimumDiameter: Double?
            var maximumDiameter: Double?
        }
        let payload = Inputs(
            mode: mode.rawValue,
            dispersantName: entered.dispersantName,
            temperatureCelsius: entered.temperatureCelsius,
            viscosity: entered.viscosityMillipascalSeconds,
            dispersantRI: entered.dispersantRefractiveIndex,
            wavelength: entered.wavelengthNanometers,
            angle: entered.scatteringAngleDegrees,
            minimumDiameter: entered.minimumDiameterNanometers,
            maximumDiameter: entered.maximumDiameterNanometers
        )
        return "v2:\(AnalysisRecipe.hash(payload))"
    }

    /// The Stokes–Einstein inputs for a record. Temperature falls back to the
    /// record's; viscosity and dispersant refractive index must come from settings,
    /// because records do not carry them and a guessed solvent moves every size.
    public static func parameters(for measurement: DLSMeasurement, settings: AnalysisSettings) throws -> SizeInversionParameters {
        guard let temperature = settings.temperatureCelsius ?? measurement.temperatureCelsius else {
            throw ContinAnalysisError.missingInput("temperature")
        }
        guard let viscosity = settings.viscosityMillipascalSeconds else {
            throw ContinAnalysisError.missingInput("dispersant viscosity")
        }
        guard let refractiveIndex = settings.dispersantRefractiveIndex else {
            throw ContinAnalysisError.missingInput("dispersant refractive index")
        }
        return SizeInversionParameters(
            temperatureCelsius: temperature,
            viscosityPascalSeconds: viscosity * 1e-3,
            solventRefractiveIndex: refractiveIndex,
            wavelengthNanometers: settings.wavelengthNanometers,
            scatteringAngleDegrees: settings.scatteringAngleDegrees
        )
    }

    /// Runs the inversion on the record's correlogram (µs lags, g2 − 1).
    public func fit(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> SizeInversionResult {
        guard let correlogram = measurement.correlogram, !correlogram.values.isEmpty else {
            throw ContinAnalysisError.noCorrelogram
        }
        guard correlogram.isValidated else { throw ContinAnalysisError.unverifiedCorrelogram }
        guard !measurement.origin.isAverage else { throw ContinAnalysisError.average }
        let options = try Self.options(options, mode: mode, correlogram: correlogram, settings: settings)
        return try SizeInversion.fit(
            lagTimesSeconds: correlogram.lagMicroseconds.map { $0 * 1e-6 },
            correlation: correlogram.values,
            parameters: Self.parameters(for: measurement, settings: settings),
            options: options
        )
    }

    /// `base` with the mode's method, the record's baseline and the settings' size range.
    static func options(_ base: SizeInversionOptions, mode: Mode, correlogram: Correlogram, settings: AnalysisSettings) throws -> SizeInversionOptions {
        var options = base
        options.minimumDiameterNanometers = settings.minimumDiameterNanometers ?? options.minimumDiameterNanometers
        options.maximumDiameterNanometers = settings.maximumDiameterNanometers ?? options.maximumDiameterNanometers
        guard options.minimumDiameterNanometers > 0,
              options.minimumDiameterNanometers < options.maximumDiameterNanometers else {
            throw ContinAnalysisError.invalidSizeRange
        }
        options.inputKind = .g2MinusOne
        switch mode {
        case .generalPurpose:
            options.method = .contin
        case .multipleNarrowModes:
            options.method = .multipleNarrowModes
        case .proteinAnalysis:
            options.method = .lCurve
            options.alphaCandidateCount = proteinTrialCount
            options.binCount = proteinSizeClasses
        }
        // A .dts curve keeps the residual baseline δ the instrument measured; the
        // default baseline of zero in g2 − 1 moves to δ.
        if options.baseline == .theoretical, let delta = correlogram.baseline {
            options.baseline = .fixed(delta)
        }
        return options
    }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        let result = try fit(measurement, settings: settings)
        var record = measurement
        record.id = UUID()
        record.displayName = "\(measurement.displayName) (\(name))"
        // The temperature the fit actually used, so exports agree with the sizes.
        let parameters = try Self.parameters(for: measurement, settings: settings)
        record.temperatureCelsius = parameters.temperatureCelsius
        record.distribution = SizeDistribution(
            diametersNanometers: result.diametersNanometers,
            intensityPercent: result.intensityPercents
        )
        var size = record.size ?? SizeResults()
        // The Zetasizer reports up to three peaks, largest area first.
        size.intensityPeaks = result.peaks
            .sorted { $0.intensityPercent > $1.intensityPercent }
            .prefix(3)
            .map {
                SizeResults.Peak(
                    meanNanometers: $0.meanDiameterNanometers,
                    areaPercent: $0.intensityPercent,
                    widthNanometers: $0.standardDeviationNanometers
                )
            }
        // The fit gives an intensity curve only, so the instrument's volume and number
        // peaks no longer describe this record.
        size.volumePeaks = []
        size.numberPeaks = []
        record.size = size
        record.comment = Self.comment(for: result, parameters: parameters, name: name)
        return record
    }

    static func comment(for result: SizeInversionResult, parameters: SizeInversionParameters, name: String) -> String {
        var lines = [
            "\(name) size fit of the stored correlogram. Intensity distribution and peaks are from this fit; Z-average, PdI and intercept are the stored instrument values.",
            // Every input that scales the diameter axis, so the record can be reproduced.
            String(format: "Inputs: %.2f °C, viscosity %.4g mPa·s, dispersant RI %.4g, %.4g nm, %.4g°; baseline %.3g (g2 − 1); sizes %.4g to %.4g nm.",
                   parameters.temperatureCelsius, parameters.viscosityPascalSeconds * 1e3,
                   parameters.solventRefractiveIndex, parameters.wavelengthNanometers,
                   parameters.scatteringAngleDegrees, result.baseline,
                   result.diametersNanometers.first ?? 0, result.diametersNanometers.last ?? 0),
            String(format: "Regularization α = %.3g; g2 − 1 fit RMSE %.2e over all %d channels.",
                   result.chosenAlpha, result.quality.residualRMSE,
                   result.quality.usedSampleCount + result.quality.excludedSampleCount),
        ]
        let notes = result.warnings.compactMap(Self.note)
        if !notes.isEmpty { lines.append(contentsOf: notes) }
        return lines.joined(separator: "\n")
    }

    /// Warnings worth showing a person. Estimates the fit always makes (noise,
    /// intercept, the tail cut) are left out.
    private static func note(_ warning: SizeInversionWarning) -> String? {
        switch warning {
        case .distributionTouchesGridBoundary:
            "Some intensity sits at the edge of the size range; treat peaks there with caution."
        case .alphaAtSearchBoundary:
            "The regularization choice hit the end of its search range."
        case .amplitudeDiffersFromOne:
            "The fitted field amplitude differs from 1 by more than 5%, so the fitted intercept differs from the estimated one by about 10% or more."
        case .limitedLagWindow:
            "The lag range covers only part of the decay."
        case .unconvergedCandidatesExcluded:
            "Some regularization candidates did not converge and were skipped."
        case .baselineEstimatedFromTail, .interceptEstimated, .noiseEstimatedFromTail,
             .weakTailExcluded, .refinedOnIntensityCorrelation:
            nil
        }
    }
}
