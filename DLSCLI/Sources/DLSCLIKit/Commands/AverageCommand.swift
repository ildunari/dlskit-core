import ArgumentParser
import DLSWorkspace
import Foundation

/// `dlskit average`: the app's "Create Average Result".
struct AverageCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "average",
        abstract: "Make an average record of the selected records, or one per replicate group (Create Average Result).",
        discussion: """
        The app's averaging (Workspace.addAverage): the arithmetic mean of each stored \
        number and, when every member shares one size grid, of each distribution. It is \
        not a refit of the correlograms. The manual's rules apply: two or more records \
        of one type, no average among them, and no mix of measured records and \
        re-analyses. The average keeps only the sample settings all its members share.

        Without --per-group every selected record goes into one average; with it, each \
        replicate group (as `dlskit replicates` lists them) gets its own.

          dlskit average water.dts --record REC1 --record REC2 --record REC3
          dlskit average DTAB_0.01M_NaCl.dts --measured-only --per-group -f table
        """
    )

    @OptionGroup var input: InputOptions
    @Flag(name: .customLong("per-group"), help: "One average per replicate group instead of one over every selected record.")
    var perGroup = false
    @Option(help: "Sample name of the average (default: the members' shared stem).")
    var name: String?
    @Option(help: "A comment stored on the average, as the manual asks for.")
    var comment: String?
    @OptionGroup var analysis: AnalysisOutputOptions
    @OptionGroup var output: OutputOptions

    func validate() throws {
        if perGroup, name != nil { throw ValidationError("--name names one average; it cannot be used with --per-group.") }
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        var workspace = Workspace(measurements: loaded.all)
        var averages: [DLSMeasurement] = []
        if perGroup {
            let groups = Workspace(measurements: loaded.selected).replicateGroups
            guard !groups.isEmpty else { throw CLIError("No replicate groups among the selected records.") }
            var failures: [String] = []
            for group in groups {
                do {
                    averages.append(try workspace.addAverage(of: group.memberIDs, comment: comment))
                } catch {
                    failures.append("\(group.name): \(ErrorMessages.describe(error))")
                }
            }
            if averages.isEmpty || (analysis.strict && !failures.isEmpty) { throw CLIError(failures.joined(separator: "\n")) }
            for failure in failures { context.warn("skipped \(failure)") }
        } else {
            averages.append(try workspace.addAverage(of: loaded.selected.map(\.id), sampleName: name, comment: comment))
        }
        let records = analysis.withOriginals ? loaded.all + averages : averages
        let f = output.format
        let rows = averages.map { a -> [String] in
            [
                a.sampleName, String(averageCount(a)), a.kind.displayName,
                Cell.value(a.temperatureCelsius, digits: 1, format: f),
                Cell.value(a.size?.zAverageNanometers, digits: 2, format: f),
                Cell.value(a.size?.polydispersityIndex, digits: 3, format: f),
                Cell.value(a.size?.intercept, digits: 3, format: f),
                Cell.value(a.size?.meanCountRateKilocountsPerSecond, digits: 1, format: f),
                Cell.value(a.zeta?.zetaPotentialMillivolts, digits: 2, format: f),
                a.distribution == nil ? "no" : "yes",
            ]
        }
        try output.emit(
            RecordsDocument(records: records),
            tables: [TextTable(
                header: ["Sample", "n", "Type", "T (°C)", "Z-Ave (d.nm)", "PdI", "Intercept", "Count rate (kcps)", "ZP (mV)", "Distribution"],
                numericColumns: [1, 3, 4, 5, 6, 7, 8],
                rows: rows
            )],
            in: context
        )
    }

    private func averageCount(_ m: DLSMeasurement) -> Int {
        if case .average(let members) = m.origin { return members.count }
        return 0
    }
}
