import DLSAnalysis
import Foundation

/// The mode robustness sweep (`ModeRobustnessSweep`) on a record: it reruns the
/// CONTIN-style fit a `ContinAnalyzer` would make over a small grid of
/// regularization, lag-trim and baseline choices, and says for each peak of the
/// default fit whether it persists, depends on the settings, or sits at the size
/// grid's edge. It is a check, not a re-analysis: nothing is added to the
/// workspace. docs/mode-robustness.md has the grid, thresholds and limits.
///
/// Inputs follow `ContinAnalyzer` exactly: the same correlogram gate, the same
/// Stokes–Einstein inputs from `AnalysisSettings` (viscosity and dispersant
/// refractive index are never assumed here), the record's stored baseline δ, and
/// the settings' size range.
public struct ModeRobustnessAnalyzer: Sendable {
    /// The reference fit: General Purpose or Multiple Narrow Modes.
    public var mode: ContinAnalyzer.Mode
    /// Grid, thresholds and solver settings for the reference fit, as for `ContinAnalyzer`.
    public var options: SizeInversionOptions
    public var grid: ModeRobustnessGrid

    public init(mode: ContinAnalyzer.Mode = .generalPurpose, options: SizeInversionOptions = .init(), grid: ModeRobustnessGrid = .standard) {
        self.mode = mode
        self.options = options
        self.grid = grid
    }

    /// Runs the sweep. Throws what `ContinAnalyzer.fit` would throw for a record it
    /// cannot fit, the reference fit's error, or `CancellationError` when the
    /// calling task is cancelled. Runs synchronously: call it off the main actor.
    public func run(
        _ measurement: DLSMeasurement,
        settings: AnalysisSettings,
        progress: (_ completed: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> ModeRobustnessResult {
        guard let correlogram = measurement.correlogram, !correlogram.values.isEmpty else {
            throw ContinAnalysisError.noCorrelogram
        }
        guard correlogram.isValidated else { throw ContinAnalysisError.unverifiedCorrelogram }
        guard !measurement.origin.isAverage else { throw ContinAnalysisError.average }
        let options = try ContinAnalyzer.options(options, mode: mode, correlogram: correlogram, settings: settings)
        let parameters = try ContinAnalyzer.parameters(for: measurement, settings: settings)
        let report = try ModeRobustnessSweep.run(
            lagTimesSeconds: correlogram.lagMicroseconds.map { $0 * 1e-6 },
            correlation: correlogram.values,
            parameters: parameters,
            options: options,
            grid: grid,
            progress: progress
        )
        return ModeRobustnessResult(mode: mode, parameters: parameters, report: report)
    }
}

/// A sweep of one record, with the inputs it used.
public struct ModeRobustnessResult: Sendable, Equatable {
    public let mode: ContinAnalyzer.Mode
    public let parameters: SizeInversionParameters
    public let report: ModeRobustnessReport

    /// Reference peaks, smallest first.
    public var peaks: [ModeRobustnessPeakSummary] {
        report.peaks.sorted { $0.reference.modeDiameterNanometers < $1.reference.modeDiameterNanometers }
    }

    /// One line for a peak: where it is, how often it appears, its range, its class.
    public static func summary(_ peak: ModeRobustnessPeakSummary) -> String {
        "\(diameterText(peak.reference.modeDiameterNanometers)) nm: \(peak.matchedRuns) of \(peak.successfulRuns) runs, "
            + "mode \(rangeText(peak.minimumModeDiameterNanometers, peak.maximumModeDiameterNanometers)) nm, "
            + "\(rangeText(peak.minimumIntensityPercent, peak.maximumIntensityPercent, digits: 1)) % intensity. "
            + peak.classification.displayName + "."
            + (peak.tailNote.map { " \($0)." } ?? "")
    }

    /// Sentences on what the sweep covered, its failures and extra peaks.
    public var notes: [String] {
        var notes = ["\(report.runs.count) fits of the \(mode.displayName) analysis (α × \(alphaList), lag trims and baseline choices); \(report.successfulRuns) succeeded."]
        if !report.failedRuns.isEmpty {
            let reasons = Array(Set(report.failedRuns.compactMap(\.failure))).sorted()
            notes.append("\(report.failedRuns.count) run\(report.failedRuns.count == 1 ? "" : "s") failed: \(reasons.joined(separator: " "))")
        }
        if report.runsWithExtraPeaks > 0 {
            notes.append("\(report.runsWithExtraPeaks) run\(report.runsWithExtraPeaks == 1 ? "" : "s") found a peak the default fit does not have.")
        }
        notes.append(ModeRobustnessThresholds.caveat)
        return notes
    }

    private var alphaList: String {
        Array(Set(report.runs.map(\.recipe.alphaMultiplier))).sorted().map { String(format: "%g", $0) }.joined(separator: ", ")
    }

    /// A diameter in nm at display precision: one decimal below 100 nm.
    public static func diameterText(_ value: Double) -> String {
        String(format: value >= 100 ? "%.0f" : "%.1f", value)
    }

    /// "low–high", or one value when both round the same. Diameters by default.
    public static func rangeText(_ low: Double, _ high: Double, digits: Int? = nil) -> String {
        func text(_ value: Double) -> String {
            guard let digits else { return diameterText(value) }
            return String(format: "%.\(digits)f", value)
        }
        let a = text(low), b = text(high)
        return a == b ? a : "\(a)–\(b)"
    }
}
