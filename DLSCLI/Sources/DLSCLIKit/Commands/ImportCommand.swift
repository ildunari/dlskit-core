import ArgumentParser
import DLSWorkspace
import Foundation

/// `dlskit import`: files to records JSON.
struct ImportCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "import",
        abstract: "Read .dts and .zmes files and Malvern text exports and print their records as JSON.",
        discussion: """
        The reader is chosen from each file's content, with the app's importers: a \
        Zetasizer .dts file (an OLE compound file), a ZS XPLORER .zmes file (a SQLite \
        database) or a Malvern tab- or comma-separated text export. A folder is read \
        recursively (.dts, .zmes, .txt, .csv, .tsv and records \
        .json files, hidden files skipped). Every record is listed, including ones the \
        decoder cannot read yet (type "Unread", with the reason in importWarnings) and \
        records edited in the Zetasizer software (marked as re-analyses of their originals).

        The output is a records document every other command reads back:

          dlskit import water.dts DTAB_0.01M_NaCl.dts > records.json
          dlskit import exports/ --match SD283 -f table

        -f table, csv and tsv print the records table instead (as `dlskit info`).
        """
    )

    @OptionGroup var input: InputOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        try output.emit(
            RecordsDocument(records: loaded.selected),
            tables: [RecordsTable.make(loaded.selected, loaded: loaded, format: output.format)],
            in: context
        )
    }
}

/// `dlskit info` (also `dlskit records`): the records table.
struct InfoCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "info",
        abstract: "List records with their stored results: type, sample, time, temperature, Z-average, PdI, intercept, count rate, zeta potential and quality.",
        discussion: """
        One row per record, numbered from 1 in input order (`--index` uses these \
        numbers). The values are what the file stored, or what a re-analysis computed \
        when the input is another command's records JSON. Quality lists the warning and \
        problem flags of `dlskit quality`.

          dlskit info water.dts -f table
          dlskit records exports/*.txt --match "0h" -f csv -o records.csv
        """,
        aliases: ["records"]
    )

    @OptionGroup var input: InputOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        let summaries = loaded.selected.map { RecordSummary($0, index: loaded.index(of: $0.id) ?? 0) }
        try output.emit(summaries, tables: [RecordsTable.make(loaded.selected, loaded: loaded, format: output.format)], in: context)
    }
}
