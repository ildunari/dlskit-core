import ArgumentParser
import DLSWorkspace
import Foundation

enum ReportFormat: String, ExpressibleByArgument, CaseIterable, Sendable {
    case html, pdf, json
}

enum ReportPaper: String, ExpressibleByArgument, CaseIterable, Sendable {
    case letter, a4

    var paper: ReportOptions.Paper { self == .letter ? .usLetter : .a4 }
}

/// `dlskit report`: the batch report (BatchReport.swift), the same page the app's
/// Quality Report exports.
struct ReportCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "report",
        abstract: "Write a batch report: each set's result with its n, conditions, findings and what was not assessed.",
        discussion: """
        The report is built from the same review as `dlskit review` (grouping, \
        counting, checks, --exclude), and adds where each condition came from \
        (the file, an entered value, or water's reference value), where each \
        record's results came from (the instrument, a re-analysis or a recipe), \
        and, for every finding, the check that would tell its possible causes \
        apart. -f html writes one self-contained page that opens offline and \
        prints one set per page; -f pdf writes the same report as a PDF, one set \
        per page (--paper letter or a4); -f json writes the same values for \
        scripts. The HTML and PDF plot each record's result against the reviewed \
        mean and overlay the records' correlograms or distributions.

        --redact replaces sample and file names with labels (Sample A, File 1) \
        in the copy written, for sharing outside the lab, including inside \
        exclusion reasons and notes. Numbers, record numbers and times are kept.

          dlskit report runs/ -o report.html
          dlskit report runs/ -f pdf --paper a4 -o report.pdf
          dlskit report runs/ --exclude 'REC3=Bubble in the cuvette' --title 'Liposomes, week 42' -o report.html
          dlskit report runs/ --redact -f json -o report.json
        """
    )

    @OptionGroup var input: InputOptions
    @Option(name: .customLong("exclude"), help: ArgumentHelp("Leave a record out of the statistics: RECORD=REASON, where RECORD is as for --record.", valueName: "record=reason"))
    var exclusions: [String] = []
    @Flag(name: .customLong("no-correlogram-checks"), help: "Skip the correlogram fit and baseline checks.")
    var skipsCorrelogramChecks = false
    @Option(help: "The report's title.")
    var title = "Batch report"
    @Flag(help: "Replace sample and file names with neutral labels.")
    var redact = false
    @Option(name: .shortAndLong, help: "Output format.")
    var format: ReportFormat = .html
    @Option(help: "Paper size for -f pdf: letter or a4. Default: letter in the US and Canada, a4 elsewhere.")
    var paper: ReportPaper?
    @Option(name: .shortAndLong, help: "Write to this file instead of standard output.")
    var output: String?

    func validate() throws {
        for text in exclusions where ReviewCommand.exclusion(text) == nil {
            throw ValidationError("--exclude \(text): write the record and a reason as RECORD=REASON, such as 'REC3=Bubble in the cuvette'.")
        }
    }

    func execute(in context: CLIContext) throws {
        let (_, workspace, review) = try ReviewCommand.review(
            input: input, exclusions: exclusions, skipsCorrelogramChecks: skipsCorrelogramChecks, in: context
        )
        let report = BatchReport(review, workspace: workspace, options: .init(
            title: title, software: "dlskit \(DLSKitCommand.version)", redactsNames: redact
        ))
        let data: Data = switch format {
        case .html: Data(report.html().utf8)
        case .pdf: report.pdf(paper: paper?.paper ?? .defaultForLocale)
        case .json: try report.json()
        }
        if let output, output != "-" {
            try FileWriting.write(data, to: context.url(for: output))
        } else {
            context.write(data)
        }
    }
}
