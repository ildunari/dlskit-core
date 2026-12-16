import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

/// `dlskit modes`: does each CONTIN peak survive reasonable analysis choices?
struct ModesCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "modes",
        abstract: "Check whether each CONTIN-style size peak persists across a sweep of analysis choices.",
        discussion: """
        Runs the app's ModeRobustnessAnalyzer: the CONTIN fit `dlskit contin` makes \
        (the reference), then 29 more fits with the regularization at 0.1, 0.3, 1, 3 \
        and 10 times the reference's, with all lags, the first 3 lags dropped, or the \
        last 10% dropped, and with the reference baseline or one estimated from the \
        last 10% of lags. Each run's peaks are matched to the reference peaks by mode \
        diameter (within a factor of 2, and closer than any other reference peak). A \
        peak is "boundary or unresolved" when its mode lies in the outer 5% of the \
        size grid in at least half of its matched runs, or its tail reaches the edge \
        of the size range in at least half and its mode moves by more than a factor \
        of 2. Otherwise one found in at least 90% of the successful runs with its mode \
        moving by at most a factor of 2 "persists", and the rest "depend on \
        settings". "Tail at edge" counts the runs in which a peak's tail reaches the \
        edge. This is sensitivity to analysis choices, not \
        a probability that a population exists (docs/mode-robustness.md).

        Inputs follow `dlskit contin` exactly: the file's temperature, viscosity and \
        dispersant refractive index, water's reference viscosity only when the stored \
        dispersant is pure water, otherwise --viscosity and --dispersant-ri (or \
        --use-water). Nothing is added to the records; the output is a report.

          dlskit modes water.dts --record REC1 -f table
          dlskit modes export.txt --preset narrow-modes --viscosity 0.8872 --dispersant-ri 1.33
        """
    )

    @OptionGroup var input: InputOptions
    @Option(help: "The reference fit: cross-validated (general-purpose), 0.05 times that (narrow-modes), or L-curve over 300 bins (protein).")
    var preset: ContinPresetArgument = .generalPurpose
    @Option(name: .customLong("min-size"), help: ArgumentHelp("Smallest diameter of the size grid in nm (default 0.3).", valueName: "nm"))
    var minimumSize: Double?
    @Option(name: .customLong("max-size"), help: ArgumentHelp("Largest diameter of the size grid in nm (default 10000).", valueName: "nm"))
    var maximumSize: Double?
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @Flag(help: "Fail when any selected record cannot be swept, instead of skipping it with a warning.")
    var strict = false
    @OptionGroup var output: OutputOptions

    func validate() throws {
        try SampleOptionValidation.check(minimumSize, .minimumDiameter, "--min-size")
        try SampleOptionValidation.check(maximumSize, .maximumDiameter, "--max-size")
        if let problem = SampleSettingsResolver.sizeRangeProblem(sizeRange) { throw ValidationError(problem) }
    }

    private var sizeRange: SampleProperties {
        SampleProperties(minimumDiameterNanometers: minimumSize, maximumDiameterNanometers: maximumSize)
    }

    // MARK: JSON

    struct PeakReport: Encodable {
        var referenceModeNm: Double
        var referenceMeanNm: Double
        var referenceIntensityPercent: Double
        var matchedRuns: Int
        var successfulRuns: Int
        var persistenceFraction: Double
        var modeMinNm: Double
        var modeMaxNm: Double
        var intensityMinPercent: Double
        var intensityMaxPercent: Double
        /// Matched runs whose mode lies in the outer 5% of the size grid's bins.
        var modeEdgeRuns: Int
        /// Matched runs whose peak tail reaches those bins (a note, not a rule).
        var tailEdgeRuns: Int
        var tailNote: String?
        /// persists, dependsOnSettings or boundaryOrUnresolved.
        var classification: String
        var summary: String
    }

    struct RunPeak: Encodable {
        var modeNm: Double
        var meanNm: Double
        var intensityPercent: Double
        var modeAtEdge: Bool
        var tailReachesEdge: Bool
        /// 1-based position in `peaks`, or nil for a peak the reference fit does not have.
        var matchesPeak: Int?
    }

    struct Run: Encodable {
        var recipe: String
        var alphaMultiplier: Double
        var dropFirstLags: Int
        var dropLastLagFraction: Double
        var baseline: String
        var ok: Bool
        var alpha: Double?
        var baselineValue: Double?
        var boundaryIntensityPercent: Double?
        var error: String?
        var peaks: [RunPeak]
    }

    struct Report: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
        var preset: String
        var temperatureC: Double
        var viscosityMPaS: Double
        var dispersantRI: Double
        var wavelengthNm: Double
        var angleDegrees: Double
        var referenceAlpha: Double
        var runCount: Int
        var successfulRuns: Int
        var failedRuns: Int
        var runsWithExtraPeaks: Int
        var peaks: [PeakReport]
        var runs: [Run]
        var notes: [String]
    }

    static func report(_ result: ModeRobustnessResult, for m: DLSMeasurement, index: Int) -> Report {
        let peaks = result.peaks
        // Run peaks name reference peaks by their index in report.peaks (fit order);
        // the JSON lists peaks smallest first, so map between the two.
        let order = result.report.peaks.map { peak in peaks.firstIndex(of: peak).map { $0 + 1 } }
        let p = result.parameters
        return Report(
            index: index,
            file: m.source.fileName,
            record: m.source.record,
            name: m.displayName,
            preset: ContinPresetArgument(result.mode).rawValue,
            temperatureC: p.temperatureCelsius,
            viscosityMPaS: p.viscosityPascalSeconds * 1e3,
            dispersantRI: p.solventRefractiveIndex,
            wavelengthNm: p.wavelengthNanometers,
            angleDegrees: p.scatteringAngleDegrees,
            referenceAlpha: result.report.reference.chosenAlpha,
            runCount: result.report.runs.count,
            successfulRuns: result.report.successfulRuns,
            failedRuns: result.report.failedRuns.count,
            runsWithExtraPeaks: result.report.runsWithExtraPeaks,
            peaks: peaks.map { s in
                PeakReport(
                    referenceModeNm: s.reference.modeDiameterNanometers,
                    referenceMeanNm: s.reference.meanDiameterNanometers,
                    referenceIntensityPercent: s.reference.intensityPercent,
                    matchedRuns: s.matchedRuns,
                    successfulRuns: s.successfulRuns,
                    persistenceFraction: s.persistenceFraction,
                    modeMinNm: s.minimumModeDiameterNanometers,
                    modeMaxNm: s.maximumModeDiameterNanometers,
                    intensityMinPercent: s.minimumIntensityPercent,
                    intensityMaxPercent: s.maximumIntensityPercent,
                    modeEdgeRuns: s.modeEdgeRuns,
                    tailEdgeRuns: s.tailEdgeRuns,
                    tailNote: s.tailNote,
                    classification: s.classification.rawValue,
                    summary: ModeRobustnessResult.summary(s)
                )
            },
            runs: result.report.runs.map { run in
                var row = Run(
                    recipe: run.recipe.label,
                    alphaMultiplier: run.recipe.alphaMultiplier,
                    dropFirstLags: run.recipe.lagTrim.dropFirst,
                    dropLastLagFraction: run.recipe.lagTrim.dropLastFraction,
                    baseline: run.recipe.baseline.label,
                    ok: run.failure == nil,
                    error: run.failure,
                    peaks: run.peaks.map {
                        RunPeak(
                            modeNm: $0.modeDiameterNanometers, meanNm: $0.meanDiameterNanometers,
                            intensityPercent: $0.intensityPercent,
                            modeAtEdge: $0.modeAtEdge, tailReachesEdge: $0.tailReachesEdge,
                            matchesPeak: $0.matchedReferencePeak.flatMap { order[$0] }
                        )
                    }
                )
                if case .fitted(_, let alpha, let baseline, let boundary) = run.outcome {
                    row.alpha = alpha
                    row.baselineValue = baseline
                    row.boundaryIntensityPercent = boundary
                }
                return row
            },
            notes: result.notes
        )
    }

    // MARK: Run

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        var override = sizeRange
        dispersant.apply(to: &override)
        var workspace = Workspace(measurements: loaded.all)
        let ids = loaded.selected.map(\.id)
        let analyzer = ModeRobustnessAnalyzer(mode: preset.mode)
        var reports: [Report] = []
        var labels: [String] = []
        var failures: [(label: String, message: String)] = []
        for id in ids {
            guard let m = workspace[id: id] else { continue }
            do {
                try SampleOverrides.apply(override, useWater: dispersant.useWater, waterNeeds: .size, to: id, in: &workspace)
                // The same settings `addReanalysis` hands ContinAnalyzer.
                let result = try analyzer.run(m, settings: workspace.analysisSettings(for: m))
                reports.append(Self.report(result, for: m, index: loaded.index(of: id) ?? 0))
                labels.append(RecordText.label(m, among: loaded.all))
            } catch {
                failures.append((RecordText.label(m, among: loaded.all), ErrorMessages.describe(error)))
            }
        }
        if !failures.isEmpty {
            if reports.isEmpty || strict {
                if failures.count == 1 { throw CLIError("\(failures[0].label): \(failures[0].message)") }
                throw CLIError("The mode sweep failed on " + failures.map { "\($0.label): \($0.message)" }.joined(separator: "\n"))
            }
            for failure in failures { context.warn("modes skipped \(failure.label): \(failure.message)") }
        }

        let f = output.format
        let peakRows = zip(reports, labels).flatMap { r, label -> [[String]] in
            guard !r.peaks.isEmpty else { return [[String(r.index), label, r.name, "", "", "", "", "", "", "", "no peaks"]] }
            return r.peaks.enumerated().map { n, p in
                [
                    String(r.index), label, r.name, String(n + 1),
                    Cell.value(p.referenceModeNm, digits: 1, format: f),
                    Cell.value(p.referenceIntensityPercent, digits: 1, format: f),
                    "\(p.matchedRuns)/\(p.successfulRuns)",
                    f == .table ? Self.range(p.modeMinNm, p.modeMaxNm, digits: 1) : "\(p.modeMinNm)–\(p.modeMaxNm)",
                    f == .table ? Self.range(p.intensityMinPercent, p.intensityMaxPercent, digits: 1) : "\(p.intensityMinPercent)–\(p.intensityMaxPercent)",
                    p.tailEdgeRuns > 0 ? "\(p.tailEdgeRuns)/\(p.matchedRuns)" : "",
                    ModeRobustnessClassification(rawValue: p.classification)?.displayName ?? p.classification,
                ]
            }
        }
        let failedRows = zip(reports, labels).flatMap { r, label in
            r.runs.filter { !$0.ok }.map { [String(r.index), label, $0.recipe, $0.error ?? ""] }
        }
        var tables = [TextTable(
            title: "Sensitivity to analysis choices, not a probability that a population exists.",
            header: ["#", "Record", "Sample", "Peak", "Mode (d.nm)", "Area (%)", "Runs", "Mode range (d.nm)", "Area range (%)", "Tail at edge", "Result"],
            numericColumns: [0, 3, 4, 5],
            rows: peakRows
        )]
        if !failedRows.isEmpty {
            tables.append(TextTable(title: "Failed runs", header: ["#", "Record", "Run", "Error"], numericColumns: [0], rows: failedRows))
        }
        try output.emit(reports, tables: tables, in: context)
    }

    static func range(_ low: Double, _ high: Double, digits: Int) -> String {
        let a = String(format: "%.\(digits)f", low), b = String(format: "%.\(digits)f", high)
        return a == b ? a : "\(a)–\(b)"
    }
}
