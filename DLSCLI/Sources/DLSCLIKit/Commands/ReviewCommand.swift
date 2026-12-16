import ArgumentParser
import DLSWorkspace
import Foundation

enum VerdictArgument: String, ExpressibleByArgument, CaseIterable {
    case incomplete, warning, problem

    var verdict: ReviewVerdict {
        switch self {
        case .incomplete: .incomplete
        case .warning: .warning
        case .problem: .problem
        }
    }
}

/// `dlskit review`: the app's batch quality review (BatchReview.swift).
struct ReviewCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "review",
        abstract: "Review every set of repeats at once: record checks, matching conditions, agreement and exclusions.",
        discussion: """
        Records are grouped into sets of repeats by sample name and type, as in the \
        app's Quality Report. Each measurement counts once: averages and re-analyses \
        are listed with their set but never counted, and a file imported twice is \
        counted once. Each measured record gets the stored-number checks and, for size \
        records, the correlogram fit checks; a check that could not run is listed \
        as not assessed, and such a record is "not fully checked", never a pass.

        Each set is checked for different temperatures, dispersants, viscosities, \
        refractive indices, wavelengths or angles; for repeats that disagree \
        (Z-average RSD, PdI SD, zeta SD in mV); and, with four or more repeats, for \
        a record far from the rest (modified z-score above 3.5). A set whose \
        records don't all give the temperature, viscosity and dispersant refractive \
        index (dielectric constant for zeta) is not fully checked; for pure water \
        the viscosity and dielectric constant follow from the temperature, but \
        the refractive index must be given. The thresholds \
        are DLSKit's policy, named in the output, not ISO or Malvern limits.

        --exclude leaves a record out of its set's statistics with a reason. The \
        record is still listed. -f csv and -f tsv write the full ledger, one row per \
        record, with every reason and denominator:

          dlskit review DTAB_0.01M_NaCl.dts -f table
          dlskit review runs/ --exclude 'REC3=Bubble in the cuvette' -f csv -o review.csv
          dlskit review runs/ --fail-on problem
        """
    )

    @OptionGroup var input: InputOptions
    @Option(name: .customLong("exclude"), help: ArgumentHelp("Leave a record out of the statistics: RECORD=REASON, where RECORD is as for --record.", valueName: "record=reason"))
    var exclusions: [String] = []
    @Flag(name: .customLong("no-correlogram-checks"), help: "Skip the correlogram fit and baseline checks.")
    var skipsCorrelogramChecks = false
    @Option(name: .customLong("fail-on"), help: "Exit with status 1 when a set is at least this bad: incomplete, warning or problem.")
    var failOn: VerdictArgument?
    @OptionGroup var output: OutputOptions

    struct Finding: Encodable {
        var id: String
        var severity: String
        var title: String
        var detail: String

        init(_ finding: QualityFinding) {
            id = finding.id
            severity = RecordText.severity(finding.severity)
            title = finding.title
            detail = finding.detail
        }
    }

    struct Member: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
        var verdict: String
        var counted: Bool
        var notCountedBecause: String?
        var findings: [Finding]
        var notAssessed: [String]
        var note: String?
    }

    struct Related: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
        var reason: String
    }

    struct Statistic: Encodable {
        var value: String
        var count: Int
        var mean: Double
        var standardDeviation: Double?
        var relativeStandardDeviationPercent: Double?
        var median: Double?
    }

    struct Group: Encodable {
        var id: String
        var name: String
        var type: String
        var verdict: String
        var counted: Int
        var measured: Int
        var counts: Statistic?
        var findings: [Finding]
        var notAssessed: [String]
        var notes: [String]
        var members: [Member]
        var related: [Related]
    }

    struct Report: Encodable {
        var policy: BatchReviewPolicy
        var limitations: [String]
        var groups: [Group]
    }

    static func exclusion(_ text: String) -> (label: String, reason: String)? {
        guard let equals = text.firstIndex(of: "=") else { return nil }
        let label = text[..<equals].trimmingCharacters(in: .whitespaces)
        let reason = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        return label.isEmpty || reason.isEmpty ? nil : (label, reason)
    }

    func validate() throws {
        for text in exclusions where Self.exclusion(text) == nil {
            throw ValidationError("--exclude \(text): write the record and a reason as RECORD=REASON, such as 'REC3=Bubble in the cuvette'.")
        }
    }

    func execute(in context: CLIContext) throws {
        let (loaded, workspace, review) = try Self.review(
            input: input, exclusions: exclusions, skipsCorrelogramChecks: skipsCorrelogramChecks, in: context
        )

        func name(_ id: DLSMeasurement.ID) -> String { workspace[id: id]?.displayName ?? "" }
        let groups = review.groups.map { group -> Group in
            let main = group.mainValue
            let stats = main.flatMap { group.countedSummary[$0] }
            return Group(
                id: group.id, name: group.name, type: group.kind.displayName, verdict: group.verdict.title,
                counted: group.countedIDs.count, measured: group.measuredCount,
                counts: main.flatMap { main in stats.map {
                    Statistic(value: main.rawValue, count: $0.count, mean: $0.mean, standardDeviation: $0.standardDeviation,
                              relativeStandardDeviationPercent: $0.relativeStandardDeviationPercent, median: group.countedRobust?.median)
                } },
                findings: group.findings.map(Finding.init), notAssessed: group.notAssessed, notes: group.notes,
                members: group.members.map { member in
                    let m = workspace[id: member.id]
                    let because: String? = switch member.inclusion {
                    case .counted: nil
                    case .excluded(let reason): "Excluded: \(reason)"
                    case .duplicate(let first): "Duplicate of \(name(first))"
                    }
                    return Member(
                        index: loaded.index(of: member.id) ?? 0, file: m?.source.fileName ?? "", record: m?.source.record ?? "",
                        name: m?.displayName ?? "", verdict: member.verdict.title, counted: member.inclusion.isCounted,
                        notCountedBecause: because, findings: member.findings.map(Finding.init),
                        notAssessed: member.notAssessed, note: member.note
                    )
                },
                related: group.related.map { item in
                    let m = workspace[id: item.id]
                    return Related(index: loaded.index(of: item.id) ?? 0, file: m?.source.fileName ?? "", record: m?.source.record ?? "",
                                   name: m?.displayName ?? "", reason: item.reason)
                }
            )
        }

        switch output.format {
        case .csv: try output.emit(review.csv(workspace, separator: .comma), in: context)
        case .tsv: try output.emit(review.csv(workspace, separator: .tab), in: context)
        case .json, .table:
            let rows = review.groups.flatMap { group -> [[String]] in
                let main = group.mainValue
                let stats = main.flatMap { group.countedSummary[$0] }
                let mean = stats.map { s in
                    let text = main.map { WorkspaceExport.formatted(s.mean, $0) } ?? ""
                    return s.standardDeviation.flatMap { sd in main.map { "\(text) ± \(WorkspaceExport.formatted(sd, $0))" } } ?? text
                } ?? ""
                var lines = [[group.name, group.kind.displayName, group.verdict.title, "\(group.countedIDs.count)/\(group.measuredCount)", mean,
                              (group.findings.filter { $0.severity > .note }.map(\.title) + group.notAssessed).joined(separator: "; ")]]
                for member in group.members where !member.inclusion.isCounted || member.verdict > .pass {
                    let inclusion: String? = switch member.inclusion {
                    case .counted: nil
                    case .excluded(let reason): "not counted: \(reason)"
                    case .duplicate: "not counted: duplicate"
                    }
                    let shown = ([inclusion].compactMap { $0 } + member.findings.filter { $0.severity > .note }.map(\.title)
                        + member.notAssessed).joined(separator: "; ")
                    lines.append(["  " + RecordText.label(workspace[id: member.id]!, among: loaded.all), "", member.verdict.title, "", "", shown])
                }
                // Averages and re-analyses listed with the set, so the table shows
                // every record left out of the count.
                for item in group.related {
                    let label = workspace[id: item.id].map { RecordText.label($0, among: loaded.all) } ?? ""
                    lines.append(["  " + label, "", "Not counted", "", "", item.reason])
                }
                return lines
            }
            try output.emit(
                Report(policy: review.policy, limitations: review.limitations, groups: groups),
                tables: [TextTable(title: "Batch review (\(review.policy.label))", header: ["Set", "Type", "Result", "Counted", "Mean ± SD", "Findings"], numericColumns: [], rows: rows)],
                in: context
            )
        }

        if let failOn {
            let failing = review.groups.filter { $0.verdict >= failOn.verdict }
            if !failing.isEmpty {
                context.warn("\(failing.count) set\(failing.count == 1 ? "" : "s") at or above \(failOn.rawValue).")
                throw ExitCode.failure
            }
        }
    }
}

extension ReviewCommand {
    /// Loads the records, applies `--exclude` and runs the review. Shared with
    /// `dlskit report`, so both judge the same records the same way.
    static func review(
        input: InputOptions, exclusions: [String], skipsCorrelogramChecks: Bool, in context: CLIContext
    ) throws -> (loaded: LoadedRecords, workspace: Workspace, review: BatchReview) {
        let loaded = try input.load(in: context)
        // Every loaded record stays in the workspace, so a selected re-analysis
        // whose original wasn't selected is described as outside this review.
        var workspace = Workspace(measurements: loaded.all)
        var excluded: [(label: String, ids: [DLSMeasurement.ID])] = []
        for text in exclusions {
            guard let (label, reason) = exclusion(text) else { continue }
            let matches = loaded.selected.filter { InputOptions.matches($0, label: label) }
            guard !matches.isEmpty else { throw CLIError("No selected record matches --exclude \(label).") }
            workspace.setReviewExclusion(ReviewExclusion(reason: reason), for: matches.map(\.id))
            excluded.append((label, matches.map(\.id)))
        }
        var policy = BatchReviewPolicy.default
        policy.runsCorrelogramChecks = !skipsCorrelogramChecks
        let review = BatchReview(workspace, ids: Set(loaded.selected.map(\.id)), policy: policy)

        // An exclusion only applies to a record that would otherwise count. Averages,
        // re-analyses of a selected original and duplicate copies are never counted,
        // so excluding them would store a reason no output shows.
        let excludable = Set(review.groups.flatMap(\.members).filter {
            if case .excluded = $0.inclusion { true } else { false }
        }.map(\.id))
        for (label, ids) in excluded {
            let skipped = ids.filter { !excludable.contains($0) }
            if skipped.count == ids.count {
                throw CLIError("--exclude \(label): \(ids.count == 1 ? "this record is" : "these records are") not counted anyway (an average, a re-analysis of a selected record, or a duplicate), so there is nothing to exclude.")
            }
            for id in skipped {
                context.warn("--exclude \(label): \(workspace[id: id].map { RecordText.label($0, among: loaded.all) } ?? "a record") is not counted anyway, so the reason is not applied to it.")
            }
        }
        return (loaded, workspace, review)
    }
}
