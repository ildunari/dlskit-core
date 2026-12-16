import Foundation

public enum SubrunRefitError: Error, Equatable, Sendable {
    /// The record keeps no subrun curves (a text export, an average, or a project
    /// saved before the curves were kept).
    case noSubrunCurves
    /// Every subrun was left out.
    case noSubrunsKept
    /// A subrun curve has a different number of channels from the record's correlogram.
    case channelMismatch
}

extension SubrunRefitError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noSubrunCurves: "This record has no subrun curves to re-fit from. Re-import the .dts file to keep them."
        case .noSubrunsKept: "Keep at least one subrun."
        case .channelMismatch: "The subrun curves don't match the record's correlogram channels."
        }
    }
}

/// The Count Rate sheet's fit (iOS Figma 08): the record's correlogram rebuilt as
/// the mean of the subruns in `kept`, then fitted with cumulants. The instrument
/// builds its stored correlogram the same way from the subruns it accepts
/// (`SubrunSelection`), so keeping exactly those reproduces the stored fit.
public struct SubrunRefitAnalyzer: MeasurementAnalyzer {
    /// Subrun numbers (`Subrun.index`, from 1) to average.
    public var kept: Set<Int>
    public var cumulants: CumulantsAnalyzer

    public init(kept: Set<Int>, cumulants: CumulantsAnalyzer = CumulantsAnalyzer()) {
        self.kept = kept
        self.cumulants = cumulants
    }

    public var name: String {
        let list = kept.sorted().map(String.init).joined(separator: ", ")
        return "Cumulants, subruns \(list)"
    }

    public var algorithmVersion: String { "subrun-1" }

    public func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        struct Inputs: Encodable {
            var kept: [Int]
            var cumulantsOrder: String
            var cumulantsMethod: String
            var dispersantName: String?
            var temperatureCelsius: Double?
            var viscosity: Double?
            var dispersantRI: Double?
            var wavelength: Double?
            var angle: Double?
        }
        let payload = Inputs(
            kept: kept.sorted(),
            cumulantsOrder: cumulants.options.order == .third ? "3" : "2",
            cumulantsMethod: cumulants.options.method == .logarithmic ? "log" : "nonlinear",
            dispersantName: entered.dispersantName,
            temperatureCelsius: entered.temperatureCelsius,
            viscosity: entered.viscosityMillipascalSeconds,
            dispersantRI: entered.dispersantRefractiveIndex,
            wavelength: entered.wavelengthNanometers,
            angle: entered.scatteringAngleDegrees
        )
        return "v2:\(AnalysisRecipe.hash(payload))"
    }

    /// The record with its correlogram replaced by the mean of the kept subruns,
    /// and each subrun marked used or not to match.
    public func source(_ measurement: DLSMeasurement) throws -> DLSMeasurement {
        guard var correlogram = measurement.correlogram else { throw CumulantsAnalyzerError.noCorrelogram }
        guard let subruns = measurement.subruns, !subruns.isEmpty,
              subruns.allSatisfy({ $0.correlation != nil }) else { throw SubrunRefitError.noSubrunCurves }
        let chosen = subruns.filter { kept.contains($0.index) }.compactMap(\.correlation)
        guard !chosen.isEmpty else { throw SubrunRefitError.noSubrunsKept }
        let count = correlogram.values.count
        guard chosen.allSatisfy({ $0.count == count }) else { throw SubrunRefitError.channelMismatch }
        // Per-subrun baselines are not stored; retain the instrument's baseline δ
        // and disclose the retained value in `reanalyze`'s comment (CORE-06).
        correlogram.values = (0..<count).map { channel in
            chosen.reduce(0) { $0 + $1[channel] } / Double(chosen.count)
        }
        var copy = measurement
        copy.correlogram = correlogram
        copy.subruns = subruns.map { subrun in
            var marked = subrun
            marked.selected = kept.contains(subrun.index)
            return marked
        }
        return copy
    }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        let source = try source(measurement)
        var record = try cumulants.reanalyze(source, settings: settings)
        record.displayName = "\(measurement.displayName) (\(name))"
        let kept = source.subruns?.filter { $0.selected == true } ?? []
        // Say which subruns built the correlogram, so the record can be reproduced.
        let total = source.subruns?.count ?? 0
        let list = kept.map { String($0.index) }.joined(separator: ", ")
        let origin = "Correlogram rebuilt as the mean of subruns \(list) of \(total)."
        let baselineNote = source.correlogram?.baseline.flatMap { delta -> String? in
            guard delta.isFinite else { return nil }
            return String(format: "Retained instrument baseline δ = %.4g.", delta)
        }
        record.comment = [origin, baselineNote, record.comment].compactMap { $0 }.joined(separator: " ")
        if !kept.isEmpty {
            // The mean count rate of the subruns the fit used, as the instrument stores it.
            let mean = kept.map(\.meanCountRateKilocountsPerSecond).reduce(0, +) / Double(kept.count)
            let old = record.size?.meanCountRateKilocountsPerSecond
            record.size?.meanCountRateKilocountsPerSecond = mean
            // The derived rate is the mean rate times the attenuation factor, so it
            // scales with it.
            if let old, old > 0, let derived = record.size?.derivedCountRateKilocountsPerSecond {
                record.size?.derivedCountRateKilocountsPerSecond = derived * mean / old
            }
        }
        return record
    }
}
