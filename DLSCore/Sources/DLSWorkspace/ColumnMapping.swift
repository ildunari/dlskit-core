import DLSParser
import Foundation

/// What one column of a generic text or CSV table holds, chosen in the column
/// mapping sheet (iOS Figma 03, iPadOS 04). Each role has one unit, which the
/// sheet shows, so the values go into the record without conversion.
public enum ColumnRole: String, CaseIterable, Sendable, Codable, Identifiable {
    case skip
    case recordName
    case type
    case measuredAt
    case temperature
    case zAverage
    case polydispersity
    case intercept
    case countRate
    case zetaPotential
    case mobility
    case conductivity

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .skip: "Skip"
        case .recordName: "Record name"
        case .type: "Type"
        case .measuredAt: "Date and time"
        case .temperature: "Temperature"
        case .zAverage: "Z-average"
        case .polydispersity: "PdI"
        case .intercept: "Intercept"
        case .countRate: "Count rate"
        case .zetaPotential: "Zeta potential"
        case .mobility: "Mobility"
        case .conductivity: "Conductivity"
        }
    }

    /// The unit the column's numbers must be in, or "" for none.
    public var unit: String {
        switch self {
        case .temperature: "°C"
        case .zAverage: "d.nm"
        case .countRate: "kcps"
        case .zetaPotential: "mV"
        case .mobility: "µm·cm/Vs"
        case .conductivity: "mS/cm"
        default: ""
        }
    }

    /// Whether the column holds numbers (as opposed to names, types or dates).
    public var isNumeric: Bool {
        switch self {
        case .skip, .recordName, .type, .measuredAt: false
        default: true
        }
    }

    /// Whether the role fills in a size or zeta result. Temperature is a number
    /// but not a result, so a table of names and temperatures can't be imported.
    public var isResult: Bool {
        isNumeric && self != .temperature
    }

    /// The role a header most likely means, from the Malvern and common spellings
    /// ("Z-Ave (d.nm)", "ZP · mV", "Temp", "Cond"). nil when nothing matches, so
    /// the sheet asks for a role instead of guessing.
    public static func suggested(for header: String) -> ColumnRole? {
        let h = header.lowercased()
        // Whole words, so "Condition", "Template" and "Updated" don't read as
        // conductivity, temperature or a date.
        let words = h.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func word(_ options: String...) -> Bool { words.contains { options.contains($0) } }
        func wordPrefix(_ prefix: String) -> Bool { words.contains { $0.hasPrefix(prefix) } }
        func has(_ phrases: String...) -> Bool { phrases.contains { h.contains($0) } }
        // Only headers that name the record: "Sample Temperature", "Sample Type",
        // "File Name" and "Dispersant Name" describe something else.
        let nameHeaders: Set<String> = ["sample", "name", "sample name", "record name", "sample id"]
        if nameHeaders.contains(h.trimmingCharacters(in: .whitespaces)) || h.hasPrefix("sample name") || h.hasPrefix("record name") {
            return .recordName
        }
        if has("z-ave", "z-avg", "z ave", "z avg", "zave", "z-average", "z average", "z_ave", "z_avg", "z_average") { return .zAverage }
        if word("pdi") || wordPrefix("polydisp") { return .polydispersity }
        if word("intercept") { return .intercept }
        if has("count rate", "count_rate") || word("kcps") { return .countRate }
        if word("zeta", "zp") { return .zetaPotential }
        if word("mob") || wordPrefix("mobilit") { return .mobility }
        if word("cond") || wordPrefix("conductiv") { return .conductivity }
        if word("temp", "t") || wordPrefix("temperat") { return .temperature }
        if word("date", "time", "timestamp") || has("measured_at", "measured at") { return .measuredAt }
        if h == "type" || h.hasPrefix("type ") || h.hasPrefix("measurement type") || h.hasPrefix("sample type") { return .type }
        return nil
    }
}

public enum ColumnTableError: Error, LocalizedError, Sendable, Equatable {
    case empty
    case noColumns

    public var errorDescription: String? {
        switch self {
        case .empty: "The file has no text."
        case .noColumns: "No columns were found. Columns must be split by tabs, semicolons or commas."
        }
    }
}

/// How the bytes of a table file become text.
public enum ColumnTextEncoding: String, CaseIterable, Sendable, Codable, Identifiable {
    /// UTF-16 when the file starts with its byte order mark, else UTF-8, else
    /// Windows-1252 (as `TextExport.decode`).
    case automatic
    case utf8
    case utf16
    case windows1252

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "Automatic"
        case .utf8: "UTF-8"
        case .utf16: "UTF-16"
        case .windows1252: "Windows Latin 1"
        }
    }

    public func decode(_ data: Data) -> String {
        switch self {
        case .automatic:
            if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
                return ColumnTextEncoding.utf16.decode(data)
            }
            return TextExport.decode(data)
        case .utf8:
            let text = String(decoding: data, as: UTF8.self)
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        case .utf16:
            let text = String(data: data, encoding: .utf16) ?? ""
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        case .windows1252:
            return TextExport.decodeWindows1252(data)
        }
    }
}

/// A generic table read from a text or CSV file: any headers, any order. Unlike
/// `TextExport`, it does not need Malvern's "Record"/"Sample Name" header row.
public struct ColumnTable: Sendable, Equatable {
    public var separator: Character
    /// Every non-empty line, split into cells. The first one is the header row when
    /// the file has one.
    public var lines: [[String]]

    public init(separator: Character, lines: [[String]]) {
        self.separator = separator
        self.lines = lines
    }

    /// Reads a table from file bytes. `separator` nil picks the tab, semicolon or
    /// comma that splits the first line into the most cells; a semicolon wins ties
    /// with a comma, since files with decimal commas use semicolons between cells.
    /// When no separator splits the first line, `allowsSingleColumn` reads the
    /// file as one column (a list of Z-averages, say) instead of throwing; the
    /// mapping sheet allows it, while the general importer keeps such files as
    /// unrecognized.
    public init(data: Data, separator: Character? = nil, encoding: ColumnTextEncoding = .automatic, allowsSingleColumn: Bool = false) throws {
        let text = encoding.decode(data)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = Self.rows(text)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = rawLines.first else { throw ColumnTableError.empty }
        let chosen: Character
        if let separator {
            chosen = separator
        } else {
            let counts = Self.separators.map { candidate in (candidate, Self.split(first, separator: candidate).count - 1) }
            // max(by:) keeps the first of equal counts, so earlier separators win ties.
            if let best = counts.max(by: { $0.1 < $1.1 }), best.1 > 0 {
                chosen = best.0
            } else if allowsSingleColumn {
                // A tab, so commas inside the one column stay part of its cells.
                chosen = "\t"
            } else {
                throw ColumnTableError.noColumns
            }
        }
        self.init(separator: chosen, lines: rawLines.map { Self.split($0, separator: chosen) })
    }

    /// The text split into rows at line breaks outside quotes, so a quoted cell
    /// can hold a line break ("sample\none") without splitting its row. As in
    /// `split`, a quote opens a quoted cell only at the start of a cell, so an
    /// inch mark inside a name (5" vial) doesn't join lines. A doubled quote
    /// inside a quoted cell closes and reopens it, which leaves it quoted.
    static func rows(_ text: String) -> [String] {
        var rows: [String] = []
        var current = ""
        var quoted = false
        for character in text {
            if character == "\"" {
                if quoted {
                    quoted = false
                } else {
                    let previous = current.last { $0 != " " }
                    let startsCell = previous == nil || previous.map { separators.contains($0) || $0 == "\"" } == true
                    if startsCell { quoted = true }
                }
            }
            if character == "\n", !quoted {
                rows.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        rows.append(current)
        return rows
    }

    /// The separators a table can use, in the order automatic detection prefers them.
    public static let separators: [Character] = ["\t", ";", ","]

    /// The number of columns: the widest line.
    public var columnCount: Int { lines.map(\.count).max() ?? 0 }

    /// Cells of one line, honoring double quotes around a cell that contains the
    /// separator, with `""` for a quote inside.
    static func split(_ line: String, separator: Character) -> [String] {
        var cells: [String] = []
        var cell = ""
        var quoted = false
        var chars = Array(line)[...]
        while let c = chars.popFirst() {
            if quoted {
                if c == "\"" {
                    if chars.first == "\"" {
                        cell.append("\"")
                        chars.removeFirst()
                    } else {
                        quoted = false
                    }
                } else {
                    cell.append(c)
                }
            } else if c == "\"" && cell.trimmingCharacters(in: .whitespaces).isEmpty {
                cell = ""
                quoted = true
            } else if c == separator {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(c)
            }
        }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

/// The choices in the column mapping sheet, and the records they produce.
public struct ColumnMapping: Sendable, Equatable {
    /// One role per column, in column order.
    public var roles: [ColumnRole?]
    /// The first line names the columns rather than holding a record.
    public var hasHeaderRow: Bool
    /// Numbers use a comma as the decimal mark ("0,412").
    public var decimalComma: Bool

    public init(roles: [ColumnRole?], hasHeaderRow: Bool = true, decimalComma: Bool = false) {
        self.roles = roles
        self.hasHeaderRow = hasHeaderRow
        self.decimalComma = decimalComma
    }

    /// The mapping the sheet opens with: roles guessed from the headers (nil where
    /// nothing matches), a header row when the first line holds no numbers, and a
    /// decimal comma when the cells are split by semicolons and hold commas.
    public static func suggested(for table: ColumnTable) -> ColumnMapping {
        let first = table.lines.first ?? []
        let hasHeader = !first.isEmpty && first.allSatisfy { parseMalvernNumber($0) == nil }
        var roles: [ColumnRole?] = (0..<table.columnCount).map { index in
            guard hasHeader, index < first.count else { return nil }
            return ColumnRole.suggested(for: first[index])
        }
        // A role belongs to one column; later columns that guessed it again ask.
        var taken = Set<ColumnRole>()
        for index in roles.indices {
            guard let role = roles[index] else { continue }
            if taken.contains(role) { roles[index] = nil } else { taken.insert(role) }
        }
        let body = table.lines.dropFirst(hasHeader ? 1 : 0)
        let numericColumns = roles.indices.filter { roles[$0]?.isNumeric == true }
        let decimalComma = table.separator != ","
            && usesDecimalComma(body, columns: numericColumns)
        return ColumnMapping(roles: roles, hasHeaderRow: hasHeader, decimalComma: decimalComma)
    }

    /// Whether the cells in `columns` write decimals with a comma: at least one
    /// "0,412" and no "0.412". Only result columns count, so a record named "1,2"
    /// can't turn every "50.5" into 505. A cell that also reads as grouped
    /// thousands ("1,234") is no evidence either way, so it can't scale a count
    /// rate down by 1000.
    static func usesDecimalComma(_ lines: ArraySlice<[String]>, columns: [Int]) -> Bool {
        var comma = false
        for line in lines {
            for index in columns where index < line.count {
                let cell = line[index].trimmingCharacters(in: .whitespaces)
                // "1.234" could be a decimal or grouped thousands, so it is no
                // evidence either way.
                let pointGrouped = cell.firstMatch(of: #/^[-+]?[1-9]\d{0,2}(\.\d{3})+$/#) != nil
                if cell.contains("."), !pointGrouped, parseMalvernNumber(cell) != nil { return false }
                if cell.contains(","), !isGroupedThousands(cell),
                   Double(cell.replacingOccurrences(of: ",", with: ".")) != nil {
                    comma = true
                }
                // "1.234,5": points group thousands and the comma is the decimal mark.
                if cell.firstMatch(of: #/^[-+]?[1-9]\d{0,2}(\.\d{3})+,\d+$/#) != nil {
                    comma = true
                }
            }
        }
        return comma
    }

    /// "1,234" or "12,345,678.5": commas between groups of three digits, the
    /// first group without a leading zero, so "0,412" is not one.
    static func isGroupedThousands(_ cell: String) -> Bool {
        cell.firstMatch(of: #/^[-+]?[1-9]\d{0,2}(,\d{3})+(\.\d+)?$/#) != nil
    }

    /// The column titles: the header cells, or "Column N" without a header row.
    public func headers(of table: ColumnTable) -> [String] {
        (0..<table.columnCount).map { index in
            if hasHeaderRow, let first = table.lines.first, index < first.count, !first[index].isEmpty {
                return first[index]
            }
            return "Column \(index + 1)"
        }
    }

    /// Gives a column a role. A role belongs to one column, so another column that
    /// had it is left without one and asks again. Skip can go on any number.
    public mutating func assign(_ role: ColumnRole, toColumn index: Int) {
        guard roles.indices.contains(index) else { return }
        if role != .skip, let other = roles.firstIndex(of: role), other != index {
            roles[other] = nil
        }
        roles[index] = role
    }

    /// Columns still without a role, which the import skips.
    public var unassigned: [Int] {
        roles.indices.filter { roles[$0] == nil }
    }

    /// Whether Import can run: a result column is mapped and at least one of its
    /// cells reads as a number, so some record gets a size or zeta result.
    public func canImport(_ table: ColumnTable) -> Bool {
        guard roles.contains(where: { $0?.isResult == true }) else { return false }
        return measurements(from: table, fileName: "").contains { $0.size != nil || $0.zeta != nil }
    }

    /// Whether this mapping reads a result from `table` that none of `records` has,
    /// such as a "Z-Ave" column the Malvern text importer doesn't know. The importer
    /// uses it to send a partly recognized table to the mapping sheet rather than
    /// drop that column.
    public func recoversResults(missingFrom records: [DLSMeasurement], in table: ColumnTable) -> Bool {
        let mapped = measurements(from: table, fileName: "")
        return Set(roles.compactMap { $0 }).filter(\.isResult).contains { role in
            mapped.contains { Self.has(role, $0) } && !records.contains { Self.has(role, $0) }
        }
    }

    static func has(_ role: ColumnRole, _ measurement: DLSMeasurement) -> Bool {
        switch role {
        case .zAverage: measurement.size?.zAverageNanometers != nil
        case .polydispersity: measurement.size?.polydispersityIndex != nil
        case .intercept: measurement.size?.intercept != nil
        case .countRate: measurement.size?.meanCountRateKilocountsPerSecond != nil
        case .zetaPotential: measurement.zeta?.zetaPotentialMillivolts != nil
        case .mobility: measurement.zeta?.mobility != nil
        case .conductivity: measurement.zeta?.conductivityMilliSiemensPerCentimeter != nil
        case .temperature: measurement.temperatureCelsius != nil
        case .skip, .recordName, .type, .measuredAt: false
        }
    }

    func dataLines(of table: ColumnTable) -> ArraySlice<[String]> {
        table.lines.dropFirst(hasHeaderRow ? 1 : 0)
    }

    /// "1.234", "1.234,5", or "1.234.567,89": periods between groups of three digits,
    /// the first group without a leading zero, with an optional comma decimal tail.
    static func isPointGroupedThousands(_ cell: String) -> Bool {
        cell.firstMatch(of: #/^[-+]?[1-9]\d{0,2}(\.\d{3})+(,\d+)?$/#) != nil
    }

    func number(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let value: Double?
        if decimalComma {
            if !trimmed.contains(".") {
                value = Double(trimmed.replacingOccurrences(of: ",", with: "."))
            } else if Self.isPointGroupedThousands(trimmed) {
                value = Double(trimmed.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
            } else {
                value = nil
            }
        } else if let plain = Double(trimmed) {
            value = plain
        } else {
            // With a decimal point, a comma can only group thousands: "1,234.5".
            value = Self.isGroupedThousands(trimmed) ? Double(trimmed.replacingOccurrences(of: ",", with: "")) : nil
        }
        // "NaN" and "inf" parse as numbers but are not results.
        return value.flatMap { $0.isFinite ? $0 : nil }
    }

    /// The records the mapping produces, one per data line, in file order. A line
    /// with no value in any mapped column is left out. Cells that should hold a
    /// number but don't are left empty and noted on the record.
    public func measurements(from table: ColumnTable, fileName: String) -> [DLSMeasurement] {
        var result: [DLSMeasurement] = []
        for (offset, cells) in dataLines(of: table).enumerated() {
            let lineNumber = offset + (hasHeaderRow ? 2 : 1)
            func cell(_ role: ColumnRole) -> String? {
                guard let index = roles.firstIndex(of: role), index < cells.count else { return nil }
                let value = cells[index].trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
            var warnings: [String] = []
            func value(_ role: ColumnRole) -> Double? {
                guard let raw = cell(role) else { return nil }
                guard let number = number(raw) else {
                    warnings.append("\(role.title) \"\(raw)\" on line \(lineNumber) is not a number, so it was left out.")
                    return nil
                }
                return number
            }
            let mapped = roles.indices.contains { index in
                (roles[index].map { $0 != .skip } ?? false)
                    && index < cells.count && !cells[index].trimmingCharacters(in: .whitespaces).isEmpty
            }
            guard mapped else { continue }

            let size = SizeResults(
                zAverageNanometers: value(.zAverage),
                polydispersityIndex: value(.polydispersity),
                intercept: value(.intercept),
                meanCountRateKilocountsPerSecond: value(.countRate)
            )
            let zeta = ZetaResults(
                zetaPotentialMillivolts: value(.zetaPotential),
                mobility: value(.mobility),
                conductivityMilliSiemensPerCentimeter: value(.conductivity)
            )
            let hasSize = size != SizeResults()
            let hasZeta = zeta != ZetaResults()
            let kind: MeasurementKind = cell(.type).map { MeasurementKind(typeName: $0) }
                ?? (hasZeta && !hasSize ? .zeta : .size)
            let name = cell(.recordName) ?? "Line \(lineNumber)"
            var measurement = DLSMeasurement(
                sampleName: name,
                kind: kind,
                source: MeasurementSource(fileName: fileName, record: "Line \(lineNumber)")
            )
            measurement.temperatureCelsius = value(.temperature)
            measurement.measuredAtLocal = cell(.measuredAt)
            if hasSize { measurement.size = size }
            if hasZeta { measurement.zeta = zeta }
            measurement.importWarnings = warnings
            result.append(measurement)
        }
        return result
    }
}

/// A saved mapping, offered again when a file with the same headers is opened
/// ("Template detected" in the Mac Figma file, 14 Text import mapping).
public struct ColumnMappingTemplate: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// The header cells the template was saved from, as they appear in the file.
    public var headers: [String]
    public var roles: [ColumnRole?]
    public var decimalComma: Bool
    /// The separator, stored as a string because `Character` isn't `Codable`.
    public var separator: String
    /// The text encoding the file was read with. nil in templates saved before
    /// the encoding was stored, which read as `.automatic`.
    public var encoding: ColumnTextEncoding?

    public init(name: String, headers: [String], mapping: ColumnMapping, separator: Character, encoding: ColumnTextEncoding = .automatic, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.headers = headers
        self.roles = mapping.roles
        self.decimalComma = mapping.decimalComma
        self.separator = String(separator)
        self.encoding = encoding
    }

    /// Whether `table` has the same header row, ignoring case and spaces at the ends.
    public func matches(_ table: ColumnTable) -> Bool {
        guard let first = table.lines.first, first.count == headers.count else { return false }
        return zip(first, headers).allSatisfy { Self.key($0) == Self.key($1) }
    }

    /// The mapping this template gives for a table it matches.
    public var mapping: ColumnMapping {
        ColumnMapping(roles: roles, hasHeaderRow: true, decimalComma: decimalComma)
    }

    private static func key(_ header: String) -> String {
        header.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
