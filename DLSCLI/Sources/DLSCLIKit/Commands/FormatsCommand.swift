import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

// Adapted from SpectrumKit Packages/SpectrumCLI/Sources/SpectrumCLIKit/Commands/FormatsCommand.swift.

/// `dlskit formats`: what this build reads, runs and writes, for scripts that
/// need to check before calling.
struct FormatsCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "formats",
        abstract: "List the file readers, analyses and exports this build supports."
    )

    @OptionGroup var output: OutputOptions

    struct Reader: Encodable {
        var name: String
        var title: String
        var extensions: [String]
        var notes: String
    }

    struct Analysis: Encodable {
        var command: String
        var analyzer: String
        var options: [String]
    }

    struct Export: Encodable {
        var name: String
        var title: String
        var fileExtension: String
    }

    struct Capabilities: Encodable {
        var version: String
        var readers: [Reader]
        var analyses: [Analysis]
        var exports: [Export]
        var outputFormats: [String]
        var recordsDocument: String
        var recordsDocumentVersion: Int
    }

    static func capabilities() -> Capabilities {
        Capabilities(
            version: DLSKitCommand.version,
            readers: [
                Reader(name: "dts", title: "Zetasizer .dts measurement file", extensions: ["dts"],
                       notes: "Size and zeta records are decoded; other record kinds are listed as unread with the reason."),
                Reader(name: "zmes", title: "ZS XPLORER .zmes measurement file", extensions: ["zmes"],
                       notes: "Size and zeta results, distributions, correlograms and phase plots as the instrument stored them."),
                Reader(name: "text-export", title: "Malvern text export (tab- or comma-separated)", extensions: ["txt", "csv", "tsv"],
                       notes: "Size and zeta tables; summary and detail tables of one file are merged."),
                Reader(name: "flow-mode", title: "Flow-mode chromatogram table (SEC-DLS)", extensions: ["csv", "tsv", "txt"],
                       notes: "Elution time, count rate, slice Z-average/PdI and optional UV or RI trace."),
                Reader(name: "records-json", title: "dlskit records JSON", extensions: ["json"],
                       notes: "What dlskit import and the analysis commands print."),
            ],
            analyses: [
                Analysis(command: "cumulants", analyzer: CumulantsAnalyzer().name, options: ["order: second, third", "fit: nonlinear, log-linear"]),
                Analysis(command: "contin", analyzer: "CONTIN", options: ContinPresetArgument.allCases.map { "preset: \($0.rawValue) (\($0.mode.displayName))" }),
                Analysis(command: "mie", analyzer: MieConversionAnalyzer().name, options: PolarizationArgument.allCases.map { "polarization: \($0.rawValue)" }),
                Analysis(command: "zeta", analyzer: ZetaAnalyzer().name, options: ZetaModelArgument.allCases.map { "model: \($0.rawValue) (\($0.model.displayName))" }),
            ],
            exports: ExportKind.allCases.map { Export(name: ExportKindArgument($0).rawValue, title: $0.title, fileExtension: $0.fileExtension) },
            outputFormats: OutputFormat.allCases.map(\.rawValue),
            recordsDocument: RecordsDocument.kindName,
            recordsDocumentVersion: RecordsDocument.currentVersion
        )
    }

    func execute(in context: CLIContext) throws {
        let capabilities = Self.capabilities()
        try output.emit(capabilities, tables: [
            TextTable(title: "Readers", header: ["Name", "Format", "Extensions"],
                      rows: capabilities.readers.map { [$0.name, $0.title, $0.extensions.joined(separator: " ")] }),
            TextTable(title: "Analyses", header: ["Command", "Analyzer", "Options"],
                      rows: capabilities.analyses.map { [$0.command, $0.analyzer, $0.options.joined(separator: "; ")] }),
            TextTable(title: "Exports", header: ["Name", "Title", "Extension"],
                      rows: capabilities.exports.map { [$0.name, $0.title, $0.fileExtension] }),
        ], in: context)
    }
}
