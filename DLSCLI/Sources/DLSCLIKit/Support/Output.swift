import ArgumentParser
import Foundation

// Adapted from SpectrumKit Packages/SpectrumCLI/Sources/SpectrumCLIKit/Support/TextOutput.swift
// and Support/Arguments.swift (OutputOptions, FileWriting).

/// What a command prints: JSON for scripts (the default), an aligned text table
/// for people, or CSV/TSV for spreadsheets.
enum OutputFormat: String, ExpressibleByArgument, CaseIterable, Sendable {
    case json, table, csv, tsv
}

/// `--format`, `--output` and `--pretty`, shared by every command that prints results.
struct OutputOptions: ParsableArguments {
    @Option(name: .shortAndLong, help: "Output format.")
    var format: OutputFormat = .json

    @Option(name: .shortAndLong, help: "Write to this file instead of standard output.")
    var output: String?

    @Flag(help: "Indent JSON output.")
    var pretty = false

    /// Writes `data` to `--output`, or to stdout.
    func emit(_ data: Data, in context: CLIContext) throws {
        if let output, output != "-" {
            try FileWriting.write(data, to: context.url(for: output))
        } else {
            context.write(data)
        }
    }

    func emit(_ text: String, in context: CLIContext) throws {
        try emit(Data(text.utf8), in: context)
    }

    /// Writes a result in the chosen format.
    func emit<Value: Encodable>(_ value: Value, tables: @autoclosure () -> [TextTable], in context: CLIContext) throws {
        switch format {
        case .json: try emit(JSONOutput.encode(value, pretty: pretty), in: context)
        case .table: try emit(tables().map { $0.aligned() }.joined(separator: "\n"), in: context)
        case .csv: try emit(tables().map { $0.delimited(",") }.joined(separator: "\n"), in: context)
        case .tsv: try emit(tables().map { $0.delimited("\t") }.joined(separator: "\n"), in: context)
        }
    }
}

enum FileWriting {
    /// Writes atomically, creating missing parent folders.
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

/// A titled grid shared by the aligned text table and CSV/TSV output.
struct TextTable {
    var title: String?
    var header: [String]
    var rows: [[String]]
    /// Columns that hold numbers: right-aligned in the text table.
    var numericColumns: Set<Int>

    init(title: String? = nil, header: [String], numericColumns: Set<Int> = [], rows: [[String]]) {
        self.title = title
        self.header = header
        self.numericColumns = numericColumns
        self.rows = rows
    }

    /// Columns padded to their widest cell; numeric columns align right.
    func aligned() -> String {
        let all = [header] + rows
        let columnCount = all.map(\.count).max() ?? 0
        var widths = Array(repeating: 0, count: columnCount)
        for row in all {
            for (index, cell) in row.enumerated() { widths[index] = max(widths[index], cell.count) }
        }
        func line(_ row: [String]) -> String {
            (0..<columnCount).map { column in
                let cell = column < row.count ? row[column] : ""
                let padding = String(repeating: " ", count: widths[column] - cell.count)
                return numericColumns.contains(column) ? padding + cell : cell + padding
            }
            .joined(separator: "  ")
            .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        var out = ""
        if let title { out += title + "\n" }
        out += line(header) + "\n"
        out += widths.map { String(repeating: "-", count: $0) }.joined(separator: "  ") + "\n"
        for row in rows { out += line(row) + "\n" }
        if rows.isEmpty { out += "(none)\n" }
        return out
    }

    /// RFC 4180 style: a cell holding the separator, a quote or a line break is
    /// quoted, and a text cell a spreadsheet would run as a formula gets a leading '.
    func delimited(_ separator: Character) -> String {
        func cell(_ value: String, column: Int) -> String {
            var value = value
            // Guard against spreadsheet formula injection; check unicodeScalars so leading
            // "\r\n" (a single grapheme cluster in Swift) is caught alongside "\r" and "\t".
            if !numericColumns.contains(column),
               let first = value.unicodeScalars.first,
               "=+-@\t\r".unicodeScalars.contains(first) {
                value = "'" + value
            }
            let hasLineBreak = value.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
            guard value.contains(separator) || value.contains("\"") || hasLineBreak else {
                return value
            }
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func line(_ row: [String]) -> String {
            row.enumerated().map { cell($1, column: $0) }.joined(separator: String(separator))
        }
        return ([line(header)] + rows.map(line)).joined(separator: "\n") + "\n"
    }
}

enum JSONOutput {
    static func encoder(pretty: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    /// The value as JSON, followed by a newline so shells print it cleanly.
    static func encode<Value: Encodable>(_ value: Value, pretty: Bool) throws -> Data {
        var data = try encoder(pretty: pretty).encode(value)
        data.append(0x0A)
        return data
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }
}

/// Table cells for optional numbers: empty when missing.
enum Cell {
    static func number(_ value: Double?, digits: Int) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(digits)f", value)
    }

    /// Full precision for CSV/TSV, rounded for the text table.
    static func value(_ value: Double?, digits: Int, format: OutputFormat) -> String {
        guard let value, value.isFinite else { return "" }
        return format == .table ? String(format: "%.\(digits)f", value) : String(value)
    }
}
