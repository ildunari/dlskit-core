import ArgumentParser
import DLSWorkspace
import Foundation

/// `dlskit subruns`: each record's subruns in acquisition order, with the
/// descriptive chronology (`SubrunChronology`) the app's Quality tab shows.
struct SubrunsCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "subruns",
        abstract: "List each record's subruns in acquisition order and describe their count rates.",
        discussion: """
        A .dts size record keeps every subrun the instrument acquired; the stored \
        correlogram is built from some of them. "used" says whether a subrun is one \
        of those, found by reconstructing the stored curve from the subrun curves at \
        import ("unknown" when that does not succeed).

        The statistics are descriptive: median, robust z = (rate − median) / \
        (1.4826 × MAD), highest/lowest ratio, a least-squares trend of log count \
        rate against time in %/min, and the mean count rate of the used subruns \
        against all of them. They do not identify a cause. Text exports and \
        averages carry no subruns. See docs/subruns.md.

          dlskit subruns water.dts --index 1 -f table
          dlskit subruns DTAB_0.01M_NaCl.dts --measured-only --pretty
        """
    )

    @OptionGroup var input: InputOptions
    @OptionGroup var output: OutputOptions

    struct Entry: Encodable {
        var index: Int
        var timestampLocal: String?
        var elapsedSeconds: Double?
        var durationSeconds: Double?
        var countRateKcps: Double
        /// true, false, or null when unknown.
        var used: Bool?
        var robustZ: Double?
    }

    struct Trend: Encodable {
        var percentPerMinute: Double
        var rSquared: Double?
        var spanSeconds: Double
    }

    struct Report: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
        /// Null when the record carries no subruns.
        var subruns: [Entry]?
        var medianKcps: Double?
        var madKcps: Double?
        var maxToMinRatio: Double?
        var trend: Trend?
        var allMeanKcps: Double?
        var usedMeanKcps: Double?
        var usedCount: Int?
        var usedShiftPercent: Double?
        var findings: [String]
    }

    static func used(_ value: Bool?) -> String {
        switch value {
        case true?: "yes"
        case false?: "no"
        case nil: "unknown"
        }
    }

    static func report(_ m: DLSMeasurement, index: Int) -> Report {
        guard let subruns = m.subruns else {
            let why = m.origin.isAverage
                ? "An average record carries no subruns: the ones in the file are its first source's."
                : "This record carries no subruns (only .dts size records store them)."
            return Report(index: index, file: m.source.fileName, record: m.source.record, name: m.displayName, findings: [why])
        }
        let chronology = SubrunChronology(subruns: subruns)
        let byIndex = Dictionary(subruns.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        return Report(
            index: index,
            file: m.source.fileName,
            record: m.source.record,
            name: m.displayName,
            subruns: chronology.entries.map { entry in
                let run = byIndex[entry.index]
                return Entry(
                    index: entry.index,
                    timestampLocal: run?.timestampLocal,
                    elapsedSeconds: entry.elapsedSeconds,
                    durationSeconds: run?.durationSeconds,
                    countRateKcps: entry.meanCountRateKilocountsPerSecond,
                    used: entry.selected,
                    robustZ: entry.robustZ
                )
            },
            medianKcps: chronology.medianKilocountsPerSecond,
            madKcps: chronology.madKilocountsPerSecond,
            maxToMinRatio: chronology.maxToMinRatio,
            trend: chronology.trend.map { Trend(percentPerMinute: $0.percentPerMinute, rSquared: $0.rSquared, spanSeconds: $0.spanSeconds) },
            allMeanKcps: chronology.allMeanKilocountsPerSecond,
            usedMeanKcps: chronology.selectedMeanKilocountsPerSecond,
            usedCount: chronology.selectedCount,
            usedShiftPercent: chronology.selectionShiftPercent,
            findings: chronology.findings
        )
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        let reports = loaded.selected.map { Self.report($0, index: loaded.index(of: $0.id) ?? 0) }
        let format = output.format
        var subrunRows: [[String]] = []
        var findingRows: [[String]] = []
        for (m, report) in zip(loaded.selected, reports) {
            let label = RecordText.label(m, among: loaded.all)
            for entry in report.subruns ?? [] {
                subrunRows.append([
                    String(report.index), label, report.name, String(entry.index),
                    Cell.value(entry.elapsedSeconds, digits: 1, format: format),
                    Cell.value(entry.countRateKcps, digits: 2, format: format),
                    Cell.value(entry.robustZ, digits: 2, format: format),
                    Self.used(entry.used),
                ])
            }
            for finding in report.findings {
                findingRows.append([String(report.index), label, report.name, finding])
            }
        }
        let subrunTable = TextTable(header: ["#", "Record", "Sample", "Subrun", "Elapsed (s)", "Count rate (kcps)", "Robust z", "Used"],
                                    numericColumns: [0, 3, 4, 5, 6], rows: subrunRows)
        let findingTable = TextTable(title: "Findings (descriptive)", header: ["#", "Record", "Sample", "Finding"],
                                     numericColumns: [0], rows: findingRows)
        // CSV and TSV carry one schema (one row per subrun); the findings go to stderr
        // so a spreadsheet or script never reads them as malformed subrun rows.
        let delimited = format == .csv || format == .tsv
        if delimited {
            for row in findingRows { context.warn("\(row[1]): \(row[3])") }
        }
        try output.emit(reports, tables: delimited ? [subrunTable] : [subrunTable, findingTable], in: context)
    }
}
