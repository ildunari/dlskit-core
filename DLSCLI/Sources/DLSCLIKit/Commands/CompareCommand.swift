import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

enum ComparisonQuantityArgument: String, ExpressibleByArgument, CaseIterable {
    case zAverage = "z-average"
    case peak
    case pdi
    case countRate = "count-rate"
    case zeta

    var quantity: ComparisonQuantity {
        switch self {
        case .zAverage: .zAverage
        case .peak: .peakDiameter
        case .pdi: .polydispersity
        case .countRate: .countRate
        case .zeta: .zetaPotential
        }
    }
}

/// `dlskit compare`: a controlled experiment comparison of two arms of
/// preparations (Workspace.comparison, docs/comparison.md).
struct CompareCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "compare",
        abstract: "Compare two arms of independent preparations (fresh vs freeze-thawed, lot A vs lot B) with a t interval over preparations.",
        discussion: """
        --a and --b (each repeatable) pick each arm's records from the selected \
        records: a value matches records whose sample or display name starts with it \
        (case-insensitive), or a record as --record does (REC3, FILE:LABEL, id, name). \
        Each replicate group (sample names that differ only in a trailing run number) \
        is one independent preparation and its runs are technical repeats; this is an \
        assumption until preparations can be labelled explicitly. Averages and \
        re-analyses are left out and counted.

        Z-average, peak diameter and count rate compare as the ratio B/A of geometric \
        means of preparation means; PdI and zeta as the difference B − A. The interval \
        is a Welch t interval on the (log) preparation means, or a paired t interval \
        with --paired; it assumes those means are roughly normal. With ten or more \
        preparations in every arm a seeded percentile bootstrap is added as a check. \
        With fewer than three preparations in an arm, only descriptive results are \
        given. --paired pairs preparation i of A with preparation i of B, in the order \
        the --a and --b values list them. There are no p-values; --margin, fixed \
        before looking, reports whether the interval lies within the margin.

          dlskit compare runs/ --a "Fresh" --b "Thawed" -f table
          dlskit compare lots.dts --a "Lot A" --b "Lot B" --quantity zeta --margin 3
          dlskit compare day1.dts day2.dts --a "S1 fresh" --a "S2 fresh" --b "S1 thawed" --b "S2 thawed" --paired
        """
    )

    @OptionGroup var input: InputOptions

    @Option(name: .customLong("a"), help: ArgumentHelp("Records of arm A: a sample-name prefix or a record label (repeatable).", valueName: "selector"))
    var armA: [String] = []

    @Option(name: .customLong("b"), help: ArgumentHelp("Records of arm B: a sample-name prefix or a record label (repeatable).", valueName: "selector"))
    var armB: [String] = []

    @Option(name: .customLong("a-name"), help: "Name of arm A in the output (default: the --a values).")
    var nameA: String?

    @Option(name: .customLong("b-name"), help: "Name of arm B in the output (default: the --b values).")
    var nameB: String?

    @Option(help: "The value to compare.")
    var quantity: ComparisonQuantityArgument = .zAverage

    @Flag(help: "Pair preparation i of A with preparation i of B, in the order --a and --b list them.")
    var paired = false

    @Option(help: ArgumentHelp("Equivalence margin, set before looking: percent for a ratio (5 = 0.95–1.05), the quantity's unit for PdI and zeta.", valueName: "m"))
    var margin: Double?

    @Option(help: "Resamples of the bootstrap check (ten or more preparations per arm).")
    var resamples = 2000

    @Option(help: "Seed of the bootstrap check; the same seed gives the same check.")
    var seed: UInt64 = ExperimentComparisonOptions.defaultSeed

    @Option(help: "Confidence level of the interval.")
    var confidence = 0.95

    @OptionGroup var output: OutputOptions

    func validate() throws {
        if armA.isEmpty || armB.isEmpty { throw ValidationError("Give both arms: --a SELECTOR and --b SELECTOR.") }
        if resamples < 100 { throw ValidationError("--resamples must be at least 100.") }
        if !(confidence > 0.5 && confidence < 1) { throw ValidationError("--confidence must be between 0.5 and 1, such as 0.95.") }
        if let margin, !margin.isFinite || !(margin > 0) || (quantity.quantity.scale == .ratio && margin >= 100) {
            throw ValidationError("--margin must be a finite number above 0 (and below 100 % for a ratio).")
        }
    }

    // MARK: JSON

    struct UnitOutput: Encodable {
        var name: String
        var records: [String]
        var acquisitions: Int
        var mean: Double
        var repeatStandardDeviation: Double?
    }

    struct Excluded: Encodable {
        var averages: Int
        var reanalyses: Int
        var missingValue: Int
    }

    struct ArmOutput: Encodable {
        var name: String
        var preparations: Int
        var acquisitions: Int
        var mean: Double
        var standardDeviation: Double?
        var excluded: Excluded
        var units: [UnitOutput]
    }

    struct Interval: Encodable {
        var lower: Double
        var upper: Double
        var level: Double
    }

    struct Effect: Encodable {
        /// ratio (B/A) or difference (B − A).
        var kind: String
        var estimate: Double
        var percentChange: Double?
        var unit: String?
        var interval: Interval?
        /// welch-t or paired-t; nil without an interval.
        var intervalMethod: String?
        var degreesOfFreedom: Double?
        var note: String?
    }

    struct Equivalence: Encodable {
        var margin: Double
        var marginUnit: String
        var verdict: String
    }

    struct Bootstrap: Encodable {
        var lower: Double
        var upper: Double
        var level: Double
        var resamples: Int
        var seed: UInt64
        var unit: String
    }

    struct Output: Encodable {
        var quantity: String
        var title: String
        var unit: String
        var paired: Bool
        var unitAssumption: String
        var a: ArmOutput
        var b: ArmOutput
        var effect: Effect
        var equivalence: Equivalence?
        /// The percentile bootstrap check; only with ten or more preparations per arm.
        var bootstrapCheck: Bootstrap?
        var warnings: [String]
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        let recordsA = try Self.records(armA, option: "--a", in: loaded.selected)
        let recordsB = try Self.records(armB, option: "--b", in: loaded.selected)
        let q = quantity.quantity
        let workspace = Workspace(measurements: loaded.all)
        let comparison = try workspace.comparison(
            ComparisonArmInput(name: nameA ?? armA.joined(separator: ", "), recordIDs: recordsA.map(\.id)),
            ComparisonArmInput(name: nameB ?? armB.joined(separator: ", "), recordIDs: recordsB.map(\.id)),
            quantity: q,
            paired: paired,
            resamples: resamples,
            seed: seed,
            confidenceLevel: confidence,
            equivalenceMargin: margin
        )
        for warning in comparison.warnings { context.warn(warning) }
        let result = comparison.result

        func arm(_ arm: WorkspaceComparison.Arm, _ summary: ExperimentComparisonResult.ArmSummary) -> ArmOutput {
            ArmOutput(
                name: arm.name,
                preparations: summary.unitCount,
                acquisitions: summary.acquisitionCount,
                mean: summary.mean,
                standardDeviation: summary.standardDeviation,
                excluded: Excluded(averages: arm.excludedAverages, reanalyses: arm.excludedReanalyses, missingValue: arm.excludedMissingValue),
                units: zip(arm.units, summary.units).map { unit, stats in
                    UnitOutput(
                        name: unit.name,
                        records: workspace.measurements(unit.memberIDs).map { RecordText.label($0, among: loaded.all) },
                        acquisitions: stats.repeatCount,
                        mean: stats.mean,
                        repeatStandardDeviation: stats.repeatStandardDeviation
                    )
                }
            )
        }
        let marginUnit = q.scale == .ratio ? "%" : (q.unit.isEmpty ? "PdI" : q.unit)
        let out = Output(
            quantity: quantity.rawValue,
            title: q.title,
            unit: q.unit,
            paired: result.paired,
            unitAssumption: WorkspaceComparison.unitAssumption,
            a: arm(comparison.armA, result.armA),
            b: arm(comparison.armB, result.armB),
            effect: Effect(
                kind: result.scale.rawValue,
                estimate: result.estimate,
                percentChange: result.percentChange,
                unit: q.scale == .difference && !q.unit.isEmpty ? q.unit : nil,
                interval: result.interval.map { Interval(lower: $0.lower, upper: $0.upper, level: $0.level) },
                intervalMethod: result.interval == nil ? nil : (result.paired ? "paired-t" : "welch-t"),
                degreesOfFreedom: result.degreesOfFreedom,
                note: result.precisionNote
            ),
            equivalence: zip2(result.equivalenceMargin, result.equivalence).map {
                Equivalence(margin: $0, marginUnit: marginUnit, verdict: $1.rawValue)
            },
            bootstrapCheck: result.bootstrapCheck.map {
                Bootstrap(lower: $0.lower, upper: $0.upper, level: $0.level, resamples: result.resamples ?? resamples, seed: result.seed ?? seed, unit: "preparation")
            },
            warnings: comparison.warnings
        )
        try output.emit(out, tables: tables(out, quantity: q), in: context)
    }

    private func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
        guard let a, let b else { return nil }
        return (a, b)
    }

    // MARK: Tables

    private func tables(_ out: Output, quantity q: ComparisonQuantity) -> [TextTable] {
        let f = output.format
        func value(_ v: Double?) -> String {
            guard let v, v.isFinite else { return "" }
            return f == .table ? q.formatted(v) : String(v)
        }
        let unit = q.unit.isEmpty ? "" : " (\(q.unit))"
        let arms = TextTable(
            title: f == .table ? "\(q.title) by arm" : nil,
            header: ["Arm", "Preparations", "Acquisitions", "Mean\(unit)", "SD of preparations", "Excluded"],
            numericColumns: [1, 2, 3, 4],
            rows: [out.a, out.b].map { arm in
                let e = arm.excluded
                var excluded: [String] = []
                if e.averages > 0 { excluded.append("\(e.averages) average\(e.averages == 1 ? "" : "s")") }
                if e.reanalyses > 0 { excluded.append("\(e.reanalyses) re-analys\(e.reanalyses == 1 ? "is" : "es")") }
                if e.missingValue > 0 { excluded.append("\(e.missingValue) without a value") }
                return [arm.name, String(arm.preparations), String(arm.acquisitions), value(arm.mean), value(arm.standardDeviation), excluded.joined(separator: "; ")]
            }
        )
        let units = TextTable(
            title: f == .table ? "Preparations" : nil,
            header: ["Arm", "Preparation", "Records", "n", "Mean\(unit)", "SD of repeats"],
            numericColumns: [3, 4, 5],
            rows: [out.a, out.b].flatMap { arm in
                arm.units.map { [arm.name, $0.name, $0.records.joined(separator: " "), String($0.acquisitions), value($0.mean), value($0.repeatStandardDeviation)] }
            }
        )
        let e = out.effect
        func effectValue(_ v: Double?) -> String {
            guard let v else { return "" }
            if e.kind == "ratio" { return f == .table ? Format.number(v, digits: 3) : String(v) }
            return value(v)
        }
        let label = e.kind == "ratio" ? "Ratio B/A" : "Difference B − A\(unit)"
        var effectRow = [label, effectValue(e.estimate)]
        if let i = e.interval {
            let method = e.intervalMethod == "paired-t" ? "paired t" : "Welch t"
            let df = e.degreesOfFreedom.map { ", df \(Format.number($0, digits: 1))" } ?? ""
            effectRow += [effectValue(i.lower), effectValue(i.upper), "\(Format.number(i.level * 100, digits: 0))% \(method) over preparations\(df)"]
        } else {
            effectRow += ["", "", e.note ?? ""]
        }
        var effectRows = [effectRow]
        if let check = out.bootstrapCheck {
            effectRows.append(["Bootstrap check", "", effectValue(check.lower), effectValue(check.upper), "\(Format.number(check.level * 100, digits: 0))% percentile, \(check.resamples) resamples, seed \(check.seed)"])
        }
        if let eq = out.equivalence {
            effectRows.append(["Within ±\(Format.number(eq.margin, digits: 2)) \(eq.marginUnit)", eq.verdict, "", "", "from the interval and the margin"])
        }
        var tables = [arms, units, TextTable(
            title: f == .table ? "Effect\(out.paired ? " (paired)" : "")" : nil,
            header: ["Effect", "Estimate", "Lower", "Upper", "Interval"],
            numericColumns: [1, 2, 3],
            rows: effectRows
        )]
        let notes = [out.unitAssumption] + out.warnings
        if f == .table {
            tables.append(TextTable(title: "Notes", header: ["Note"], rows: notes.map { [$0] }))
        }
        return tables
    }

    // MARK: Selecting arms

    /// The selected records each value picks: names starting with it, or a record
    /// it names as --record would. Ordered by the first value that picks them, then
    /// input order, so the --a/--b order sets the pairing.
    static func records(_ selectors: [String], option: String, in records: [DLSMeasurement]) throws -> [DLSMeasurement] {
        var chosen: [DLSMeasurement] = []
        var seen = Set<DLSMeasurement.ID>()
        for selector in selectors {
            let matches = records.filter { m in
                [m.sampleName, m.displayName].contains { $0.range(of: selector, options: [.caseInsensitive, .anchored]) != nil }
                    || InputOptions.matches(m, label: selector)
            }
            guard !matches.isEmpty else { throw CLIError("No selected record matches \(option) \(selector).") }
            for m in matches where seen.insert(m.id).inserted { chosen.append(m) }
        }
        return chosen
    }
}
