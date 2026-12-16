import ArgumentParser
import DLSWorkspace
import Foundation

enum ExportKindArgument: String, ExpressibleByArgument, CaseIterable {
    case results, resultsTSV = "results-tsv", distributions, correlograms, report

    var kind: ExportKind {
        switch self {
        case .results: .resultsCSV
        case .resultsTSV: .resultsTSV
        case .distributions: .distributionsCSV
        case .correlograms: .correlogramsCSV
        case .report: .textReport
        }
    }

    init(_ kind: ExportKind) {
        switch kind {
        case .resultsCSV: self = .results
        case .resultsTSV: self = .resultsTSV
        case .distributionsCSV: self = .distributions
        case .correlogramsCSV: self = .correlograms
        case .textReport: self = .report
        }
    }
}

/// `dlskit export`: the app's File > Export outputs.
struct ExportCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "export",
        abstract: "Write the app's exports: results CSV, size distributions CSV, correlograms CSV or the text report.",
        discussion: """
        The files are byte for byte what the app's Export writes (WorkspaceExport.swift):

          results-tsv     the same, tab separated
          results         one row per record: sample, type, origin, file, record, time, \
        temperature, Z-average, PdI, intercept, count rate, first peak, zeta, quality
          distributions   long format, one row per record and diameter, every weighting
          correlograms    long format, one row per record and lag (µs)
          report          readable text with quality findings and replicate statistics

        CSV uses a period decimal mark and RFC 4180 quoting. --directory writes every \
        export the records have data for, under the app's default file names.

        --template writes with an export template instead (docs/export-templates.md): \
        a saved template's name or id from the app's Templates.json (--templates or \
        DLSKIT_TEMPLATES name another library; the built-in Size summary, Zeta summary \
        and Percentiles always work), or a template .json file. With --output, a \
        template set to Append adds rows under the file's header instead of replacing it.

          dlskit export water.dts --kind report
          dlskit cumulants water.dts --with-originals | dlskit export - --kind results -o refit.csv
          dlskit export DTAB_0.01M_NaCl.dts --directory exports/
          dlskit export water.dts --template "Size summary" -o sizes.tsv
        """
    )

    @OptionGroup var input: InputOptions
    @Option(help: "What to write.")
    var kind: ExportKindArgument = .results
    @Option(name: .shortAndLong, help: "Write to this file instead of standard output.")
    var output: String?
    @Option(help: ArgumentHelp("Write every available export into this folder, with the app's file names, and print their paths.", valueName: "folder"))
    var directory: String?

    @Option(help: ArgumentHelp("Write with this export template: a saved template's name or id, or a template .json file. Replaces --kind.", valueName: "name"))
    var template: String?
    @Option(help: ArgumentHelp("The template library (default: $DLSKIT_TEMPLATES, else the app's Templates.json).", valueName: "path"))
    var templates: String?

    func validate() throws {
        if directory != nil, output != nil { throw ValidationError("Give --output or --directory, not both.") }
        if template != nil, directory != nil { throw ValidationError("Give --template or --directory, not both.") }
    }

    func execute(in context: CLIContext) throws {
        let records = try input.load(in: context).selected
        if let template {
            let chosen = try TemplateLibraryLocation.template(template, library: TemplateLibraryLocation.url(option: templates, in: context), in: context)
            if let problem = chosen.problems.first { throw CLIError("The template \(chosen.name) can't be used: \(problem)") }
            guard !records.isEmpty else { throw CLIError("No records to export.") }
            if let output, output != "-" {
                let url = context.url(for: output)
                let existing = try chosen.existingContents(at: url)
                try FileWriting.write(chosen.data(over: existing, records), to: url)
            } else {
                context.write(Data(chosen.table(records).utf8))
            }
            return
        }
        if let directory {
            let folder = context.url(for: directory)
            let kinds = ExportKind.allCases.filter { $0.isAvailable(for: records) }
            for kind in kinds {
                let url = folder.appendingPathComponent(kind.defaultFileName(for: records))
                try FileWriting.write(WorkspaceExport.data(kind, records), to: url)
                context.write(url.path + "\n")
            }
            return
        }
        guard kind.kind.isAvailable(for: records) else {
            throw CLIError("The selected records have no \(kind == .distributions ? "size distributions" : "correlograms") to export.")
        }
        let data = WorkspaceExport.data(kind.kind, records)
        if let output, output != "-" {
            try FileWriting.write(data, to: context.url(for: output))
        } else {
            context.write(data)
        }
    }
}
