import ArgumentParser
import DLSWorkspace
import Foundation

/// `dlskit replicates`: the app's replicate groups and their statistics.
struct ReplicatesCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "replicates",
        abstract: "Group replicate records by sample name and give mean, SD, RSD, minimum and maximum of each result.",
        discussion: """
        Groups are the app's (Workspace.replicateGroups): records whose sample names \
        are the same or differ only in a trailing replicate number ("DTAB 2.5 mgmL 1", \
        "… 2", "… 3"). Averages are left out, and re-analyses never join the measured \
        records' group: re-analyses made one way form their own group ("S · Cumulants", \
        "S · Edited in the Zetasizer software"), so no measurement is counted twice. \
        Groups of one are not listed. SD is the sample SD (n − 1), as in the \
        Zetasizer statistics bar.

          dlskit replicates DTAB_0.01M_NaCl.dts -f table
          dlskit cumulants water.dts --with-originals | dlskit replicates - --measured-only
        """
    )

    @OptionGroup var input: InputOptions
    @OptionGroup var output: OutputOptions

    struct Statistic: Encodable {
        var value: String
        var title: String
        var unit: String
        var count: Int
        var mean: Double
        var standardDeviation: Double?
        var relativeStandardDeviationPercent: Double?
        var minimum: Double
        var maximum: Double
    }

    struct Member: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
    }

    struct Group: Encodable {
        var id: String
        var name: String
        var members: [Member]
        var statistics: [Statistic]
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        let workspace = Workspace(measurements: loaded.selected)
        let groups = workspace.replicateGroups.map { group -> Group in
            let members = workspace.measurements(group.memberIDs)
            let summary = ReplicateSummary(members)
            return Group(
                id: group.id,
                name: group.name,
                members: members.map { Member(index: loaded.index(of: $0.id) ?? 0, file: $0.source.fileName, record: $0.source.record, name: $0.displayName) },
                statistics: summary.rows.map { row in
                    let s = row.statistics
                    return Statistic(
                        value: row.value.rawValue, title: row.value.title, unit: row.value.unit, count: s.count,
                        mean: s.mean, standardDeviation: s.standardDeviation,
                        relativeStandardDeviationPercent: s.relativeStandardDeviationPercent,
                        minimum: s.minimum, maximum: s.maximum
                    )
                }
            )
        }
        if groups.isEmpty { context.warn("no replicate groups: no two selected records share a sample name stem.") }
        let f = output.format
        func cell(_ value: Double?, _ kind: SummaryValue) -> String {
            guard let value else { return "" }
            return f == .table ? WorkspaceExport.formatted(value, kind) : String(value)
        }
        let rows = workspace.replicateGroups.flatMap { group -> [[String]] in
            let members = workspace.measurements(group.memberIDs)
            let labels = members.map { RecordText.label($0, among: loaded.all) }.joined(separator: " ")
            return ReplicateSummary(members).rows.map { row in
                let s = row.statistics
                return [
                    group.name, labels, row.value.title + (row.value.unit.isEmpty ? "" : " (\(row.value.unit))"), String(s.count),
                    cell(s.mean, row.value), cell(s.standardDeviation, row.value),
                    Cell.value(s.relativeStandardDeviationPercent, digits: 1, format: f),
                    cell(s.minimum, row.value), cell(s.maximum, row.value),
                ]
            }
        }
        try output.emit(
            groups,
            tables: [TextTable(header: ["Group", "Records", "Value", "n", "Mean", "SD", "RSD (%)", "Min", "Max"], numericColumns: [3, 4, 5, 6, 7, 8], rows: rows)],
            in: context
        )
    }
}
