import ArgumentParser
import DLSWorkspace
import Foundation

enum SeverityArgument: String, ExpressibleByArgument, CaseIterable {
    case note, warning, problem

    var severity: QualitySeverity {
        switch self {
        case .note: .note
        case .warning: .warning
        case .problem: .problem
        }
    }
}

/// `dlskit quality`: the app's quality report for each record.
struct QualityCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "quality",
        abstract: "Check each record's stored results against the Zetasizer manual's quality rules.",
        discussion: """
        The checks are the app's (QualityReport.swift): intercept outside 0.85–1.0, \
        PdI above 0.5 (warning) or 0.7 (problem), count rate under 10 kcps (problem), \
        Z-average outside --display-range, and conductivity above 10 mS/cm on a zeta \
        record. Import notes are listed as notes. Fit-error and in-range checks need \
        the correlogram fit and are not part of this report yet.

        --fail-on makes the command exit with status 1 when any finding is at least \
        that severe, after printing the report, so a script can stop on bad data:

          dlskit quality water.dts -f table
          dlskit quality runs/ --min-severity warning --fail-on problem
        """
    )

    @OptionGroup var input: InputOptions
    @Option(name: .customLong("display-range"), help: ArgumentHelp("Size display range LOW:HIGH in nm; a Z-average outside it is flagged.", valueName: "low:high"))
    var displayRange: String?
    @Option(name: .customLong("min-severity"), help: "Leave out findings below this severity.")
    var minimumSeverity: SeverityArgument = .note
    @Option(name: .customLong("fail-on"), help: "Exit with status 1 when a finding is at least this severe: note, warning or problem.")
    var failOn: SeverityArgument?
    @OptionGroup var output: OutputOptions

    struct Finding: Encodable {
        var id: String
        var severity: String
        var title: String
        var detail: String
    }

    struct Report: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
        var type: String
        var checked: Bool
        var worst: String?
        var findings: [Finding]
    }

    static func range(_ text: String) -> ClosedRange<Double>? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), a.isFinite, b.isFinite, a > 0, b > 0, a != b else { return nil }
        return min(a, b)...max(a, b)
    }

    func validate() throws {
        if let displayRange, Self.range(displayRange) == nil {
            throw ValidationError("--display-range \(displayRange): write two positive sizes in nm as LOW:HIGH, such as 0.4:10000.")
        }
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        let range = displayRange.flatMap(Self.range)
        // --fail-on looks at every finding; --min-severity only filters what is printed.
        let allFindings = loaded.selected.map { $0.qualityFindings(displayRangeNanometers: range) }
        let reports = zip(loaded.selected, allFindings).map { m, all -> Report in
            let findings = all.filter { $0.severity >= minimumSeverity.severity }
            return Report(
                index: loaded.index(of: m.id) ?? 0,
                file: m.source.fileName,
                record: m.source.record,
                name: m.displayName,
                type: m.kind.displayName,
                checked: m.hasQualityChecks,
                worst: findings.map(\.severity).max().map(RecordText.severity),
                findings: findings.map { Finding(id: $0.id, severity: RecordText.severity($0.severity), title: $0.title, detail: $0.detail) }
            )
        }
        let rows = loaded.selected.indices.flatMap { i -> [[String]] in
            let measurement = loaded.selected[i]
            let report = reports[i], label = RecordText.label(measurement, among: loaded.all)
            // A record with nothing to report shows as "ok" when quality checks apply,
            // or "unchecked" for Unread, Sequence, Flow and other records, unless filtered.
            guard !report.findings.isEmpty else {
                let status = measurement.hasQualityChecks ? "ok" : "unchecked"
                return minimumSeverity == .note ? [[String(report.index), label, report.name, status, "", ""]] : []
            }
            return report.findings.map { [String(report.index), label, report.name, $0.severity, $0.title, $0.detail] }
        }
        try output.emit(
            reports,
            tables: [TextTable(header: ["#", "Record", "Sample", "Severity", "Finding", "Detail"], numericColumns: [0], rows: rows)],
            in: context
        )
        if let failOn {
            let failing = allFindings.filter { $0.contains { $0.severity >= failOn.severity } }
            if !failing.isEmpty {
                context.warn("\(failing.count) record\(failing.count == 1 ? "" : "s") with a finding at or above \(failOn.rawValue).")
                throw ExitCode.failure
            }
        }
    }
}
