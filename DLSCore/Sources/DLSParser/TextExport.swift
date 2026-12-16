import Foundation

public enum TextExportError: Error, Equatable, Sendable {
    case empty
    case noSeparator
    case noTable
}

/// One table from a Malvern text export. A file can hold several tables back to back.
public struct TextTable: Sendable, Equatable {
    public var headers: [String]
    public var rows: [[String]]

    public init(headers: [String], rows: [[String]]) {
        self.headers = headers
        self.rows = rows
    }

    public func columnIndex(_ name: String) -> Int? {
        headers.firstIndex { $0 == name }
    }

    public func string(row: Int, column: String) -> String? {
        guard rows.indices.contains(row), let index = columnIndex(column), rows[row].indices.contains(index) else {
            return nil
        }
        let value = rows[row][index]
        return value.isEmpty ? nil : value
    }

    public func double(row: Int, column: String) -> Double? {
        guard let value = string(row: row, column: column) else { return nil }
        return parseMalvernNumber(value)
    }

    public func headers(withPrefix prefix: String) -> [String] {
        headers.filter { $0.hasPrefix(prefix) }
    }
}

/// A tab- or comma-separated Malvern export.
///
/// The cheminfo samples are Windows-1252. `decode` accepts UTF-8 and falls back
/// to an explicit Windows-1252 mapping so degree/micro signs and Windows
/// punctuation are preserved consistently on macOS and Linux.
public struct TextExport: Sendable, Equatable {
    public var separator: Character
    public var tables: [TextTable]

    public init(separator: Character, tables: [TextTable]) {
        self.separator = separator
        self.tables = tables
    }

    public static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) {
            // Some Foundations keep a UTF-8 byte order mark, which would hide the
            // first header cell ("\u{FEFF}Record") from table detection.
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        }
        return decodeWindows1252(data)
    }

    /// Reads every byte as Windows-1252, the encoding of older Windows exports.
    public static func decodeWindows1252(_ data: Data) -> String {
        // Legacy Foundation encodings can return nil on Linux even for these
        // valid files. CP1252 differs from Latin-1 only at bytes 0x80...0x9F.
        // Mapping: https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1252.TXT
        // Preserve undefined CP1252 positions as their C1 controls instead of
        // discarding a byte or turning an otherwise readable export into "".
        let extensions: [UInt32] = [
            0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
            0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
            0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
            0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
        ]
        var text = ""
        text.reserveCapacity(data.count)
        for byte in data {
            let codePoint = (0x80...0x9F).contains(byte)
                ? extensions[Int(byte - 0x80)] : UInt32(byte)
            // Every byte and every explicit mapped value is a Unicode scalar.
            text.unicodeScalars.append(UnicodeScalar(codePoint)!)
        }
        return text
    }

    public static func parse(_ text: String) throws -> TextExport {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmedStart = normalized.drop(while: { $0 == "\n" })
        guard !trimmedStart.isEmpty else { throw TextExportError.empty }
        let separator = try detectSeparator(String(trimmedStart))
        let lines = splitLogicalRows(String(trimmedStart), separator: separator)
        guard !lines.isEmpty else { throw TextExportError.empty }
        var groups: [[String]] = []
        var current: [String] = []
        for line in lines {
            if isTableHeader(line, separator: separator), !current.isEmpty {
                groups.append(current)
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            groups.append(current)
        }
        let tables = groups.compactMap { group -> TextTable? in
            guard let headerLine = group.first, isTableHeader(headerLine, separator: separator) else { return nil }
            let headers = split(headerLine, separator: separator)
            let rows = group.dropFirst().map { split($0, separator: separator) }
            return TextTable(headers: headers, rows: rows)
        }
        guard !tables.isEmpty else { throw TextExportError.noTable }
        return TextExport(separator: separator, tables: tables)
    }

    public init(data: Data) throws {
        self = try Self.parse(Self.decode(data))
    }
}

/// Parses a Malvern numeric cell. Empty cells are `nil`. A comma is a decimal
/// mark when the cell has no period. Scientific notation (`1.02e4`) is accepted.
/// Non-finite values (`NaN`, `inf`) are rejected.
public func parseMalvernNumber(_ raw: String) -> Double? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let value = Double(trimmed) {
        return value.isFinite ? value : nil
    }
    if trimmed.contains(","), !trimmed.contains(".") {
        if let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")), value.isFinite {
            return value
        }
    }
    return nil
}

private func detectSeparator(_ text: String) throws -> Character {
    var tabs = 0
    var commas = 0
    var quoted = false
    var atCellStart = true
    var iterator = text.makeIterator()
    var pending: Character? = nil
    while let c = pending ?? iterator.next() {
        pending = nil
        if quoted {
            if c == "\"" {
                if let next = iterator.next() {
                    if next != "\"" { quoted = false; pending = next }
                } else {
                    quoted = false
                }
            }
        } else if c == "\"" && atCellStart {
            quoted = true
            atCellStart = false
        } else if c == "\t" {
            tabs += 1
            atCellStart = true
        } else if c == "," {
            commas += 1
            atCellStart = true
        } else if c == "\n" {
            if tabs > 0 || commas > 0 { break }
            atCellStart = true
        } else {
            atCellStart = false
        }
    }
    if tabs > 0, tabs >= commas {
        return "\t"
    }
    if commas > 0 {
        return ","
    }
    throw TextExportError.noSeparator
}

/// Splits normalized text into logical rows, preserving line breaks inside
/// quoted CSV/TSV cells. A quote opens a quoted cell only at a cell boundary,
/// so an unquoted inch mark inside a cell (`5" vial`) does not join rows.
private func splitLogicalRows(_ text: String, separator: Character) -> [String] {
    var rows: [String] = []
    var current = ""
    var quoted = false
    var atCellStart = true
    var iterator = text.makeIterator()
    var pending: Character? = nil
    while let c = pending ?? iterator.next() {
        pending = nil
        if quoted {
            if c == "\"" {
                current.append(c)
                if let next = iterator.next() {
                    if next == "\"" {
                        current.append(next)
                    } else {
                        quoted = false
                        pending = next
                    }
                } else {
                    quoted = false
                }
            } else {
                current.append(c)
            }
        } else if c == "\"" && atCellStart {
            quoted = true
            atCellStart = false
            current.append(c)
        } else if c == separator {
            atCellStart = true
            current.append(c)
        } else if c == "\n" {
            if !current.isEmpty {
                rows.append(current)
                current = ""
            }
            atCellStart = true
        } else {
            atCellStart = false
            current.append(c)
        }
    }
    if !current.isEmpty {
        rows.append(current)
    }
    return rows
}

private func isTableHeader(_ line: String, separator: Character) -> Bool {
    let cells = split(line, separator: separator)
    guard let first = cells.first else { return false }
    let startsATable = first == "Record" || first == "Type"
    return startsATable && line.contains("Sample")
}

/// Cells of one logical row. Quoted cells may contain the separator, quotes
/// escaped as `""`, or embedded line breaks; a plain split is used when the row
/// has no quotes.
private func split(_ line: String, separator: Character) -> [String] {
    guard line.contains("\"") else {
        return line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
    }
    var cells: [String] = []
    var cell = ""
    var quoted = false
    var chars = line.makeIterator()
    var pending: Character? = nil
    while let c = pending ?? chars.next() {
        pending = nil
        if quoted {
            if c == "\"" {
                if let next = chars.next() {
                    if next == "\"" { cell.append("\"") } else { quoted = false; pending = next }
                } else {
                    quoted = false
                }
            } else {
                cell.append(c)
            }
        } else if c == "\"" && cell.isEmpty {
            quoted = true
        } else if c == separator {
            cells.append(cell)
            cell = ""
        } else {
            cell.append(c)
        }
    }
    cells.append(cell)
    return cells
}

