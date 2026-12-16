import Foundation

/// Errors from reading a SQLite 3 database file.
public enum SQLiteFileError: Error, LocalizedError, Equatable, Sendable {
    case notSQLite
    case unsupported(String)
    case malformed(String)
    case missingTable(String)

    public var errorDescription: String? {
        switch self {
        case .notSQLite: "The file is not a SQLite 3 database."
        case .unsupported(let reason): "Unsupported SQLite database: \(reason)."
        case .malformed(let reason): "Malformed SQLite database: \(reason)."
        case .missingTable(let name): "The SQLite database has no table named \(name)."
        }
    }
}

/// One stored value. SQLite is dynamically typed, so a column can hold any of these.
public enum SQLiteValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob([UInt8])

    public var int: Int64? {
        if case .integer(let value) = self { return value }
        return nil
    }

    /// An integer or real, as a Double.
    public var double: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .real(let value): value
        default: nil
        }
    }

    public var text: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    public var blob: [UInt8]? {
        if case .blob(let value) = self { return value }
        return nil
    }
}

/// A row of a table: its rowid and its values by column name.
public struct SQLiteRow: Sendable, Equatable {
    public var rowid: Int64
    public var values: [String: SQLiteValue]

    public subscript(_ column: String) -> SQLiteValue {
        values[column] ?? .null
    }
}

/// A read-only reader for SQLite 3 database files, in plain Swift.
///
/// ZS XPLORER `.zmes` files are SQLite databases. The system SQLite library is on
/// every Apple platform but not on the Linux CI runners, so this reads the file
/// format directly (https://www.sqlite.org/fileformat2.html): the 100-byte header,
/// table b-tree pages, overflow chains and the record format. It scans whole tables
/// and does not use indexes, run SQL, or read a write-ahead log; a database whose
/// header says it is in WAL mode is refused, because committed rows could still sit
/// in the separate `-wal` file.
public struct SQLiteFile: Sendable {
    public let pageSize: Int
    public let pageCount: Int
    private let bytes: [UInt8]
    private let usableSize: Int
    /// Table name → (root page, column names in declaration order, rowid alias column).
    private var tables: [String: (root: Int, columns: [String], rowidColumn: String?)] = [:]

    public static let headerString: [UInt8] = Array("SQLite format 3\0".utf8)

    public static func isSQLite(_ data: Data) -> Bool {
        data.count >= 100 && data.prefix(16).elementsEqual(headerString)
    }

    public init(data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.count >= 100, bytes.prefix(16).elementsEqual(Self.headerString) else {
            throw SQLiteFileError.notSQLite
        }
        let rawPageSize = Int(bytes[16]) << 8 | Int(bytes[17])
        let size = rawPageSize == 1 ? 65_536 : rawPageSize
        guard size >= 512, size <= 65_536, size & (size - 1) == 0 else {
            throw SQLiteFileError.malformed("page size \(rawPageSize)")
        }
        guard bytes[18] == 1 || bytes[18] == 2, bytes[19] == 1 || bytes[19] == 2 else {
            throw SQLiteFileError.unsupported("file format version \(bytes[18]).\(bytes[19])")
        }
        if bytes[18] == 2 || bytes[19] == 2 {
            throw SQLiteFileError.unsupported("write-ahead-log mode")
        }
        let reserved = Int(bytes[20])
        let encoding = Self.u32(bytes, 56)
        guard encoding == 0 || encoding == 1 else {
            throw SQLiteFileError.unsupported("text encoding \(encoding); only UTF-8 is read")
        }
        pageSize = size
        usableSize = size - reserved
        guard usableSize >= 480 else { throw SQLiteFileError.malformed("reserved space \(reserved)") }
        pageCount = bytes.count / size
        guard pageCount >= 1 else { throw SQLiteFileError.malformed("no pages") }

        // Page 1 holds the schema table: type, name, tbl_name, rootpage, sql.
        for row in try scan(root: 1) {
            let values = try Self.record(row.payload)
            guard values.count >= 5, values[0].text == "table", let name = values[1].text,
                  let root = values[3].int, let sql = values[4].text else { continue }
            let (columns, rowidColumn) = Self.columns(fromCreateTable: sql)
            tables[name] = (Int(root), columns, rowidColumn)
        }
    }

    public var tableNames: [String] { tables.keys.sorted() }

    /// Every row of a table, in rowid order.
    public func rows(of table: String) throws -> [SQLiteRow] {
        guard let info = tables[table] else { throw SQLiteFileError.missingTable(table) }
        return try scan(root: info.root).map { cell in
            let values = try Self.record(cell.payload)
            var named: [String: SQLiteValue] = [:]
            for (index, column) in info.columns.enumerated() {
                // Columns added by ALTER TABLE are missing from older rows: they read as NULL.
                named[column] = index < values.count ? values[index] : .null
            }
            // An INTEGER PRIMARY KEY column is stored as NULL; its value is the rowid.
            if let alias = info.rowidColumn { named[alias] = .integer(cell.rowid) }
            return SQLiteRow(rowid: cell.rowid, values: named)
        }
    }

    // MARK: - B-tree

    private struct Cell {
        var rowid: Int64
        var payload: [UInt8]
    }

    /// In-order walk of a table b-tree. A page reached twice means a cycle.
    private func scan(root: Int) throws -> [Cell] {
        var cells: [Cell] = []
        var visited = Set<Int>()
        try walk(page: root, depth: 0, visited: &visited, into: &cells)
        return cells
    }

    private func walk(page: Int, depth: Int, visited: inout Set<Int>, into cells: inout [Cell]) throws {
        guard depth < 64 else { throw SQLiteFileError.malformed("b-tree deeper than 64 levels") }
        guard page >= 1, page <= pageCount else { throw SQLiteFileError.malformed("page \(page) out of range") }
        guard visited.insert(page).inserted else { throw SQLiteFileError.malformed("page \(page) reached twice") }
        let start = (page - 1) * pageSize
        let header = page == 1 ? start + 100 : start
        let type = bytes[header]
        let cellCount = Int(Self.u16(bytes, header + 3))
        let isInterior = type == 0x05
        guard type == 0x05 || type == 0x0D else {
            throw SQLiteFileError.malformed("page \(page) is not a table b-tree page (type \(type))")
        }
        let pointers = header + (isInterior ? 12 : 8)
        guard pointers + 2 * cellCount <= start + pageSize else {
            throw SQLiteFileError.malformed("page \(page) cell count \(cellCount)")
        }
        for index in 0..<cellCount {
            let offset = start + Int(Self.u16(bytes, pointers + 2 * index))
            guard offset >= pointers, offset < start + usableSize else {
                throw SQLiteFileError.malformed("page \(page) cell pointer")
            }
            if isInterior {
                guard offset + 4 <= start + usableSize else { throw SQLiteFileError.malformed("page \(page) cell") }
                try walk(page: Int(Self.u32(bytes, offset)), depth: depth + 1, visited: &visited, into: &cells)
            } else {
                cells.append(try leafCell(at: offset, pageEnd: start + usableSize))
            }
        }
        if isInterior {
            try walk(page: Int(Self.u32(bytes, header + 8)), depth: depth + 1, visited: &visited, into: &cells)
        }
    }

    private func leafCell(at offset: Int, pageEnd: Int) throws -> Cell {
        var cursor = offset
        let payloadSize = try Self.varint(bytes, &cursor, limit: pageEnd)
        let rowid = try Self.varint(bytes, &cursor, limit: pageEnd)
        guard payloadSize >= 0, payloadSize <= Int64(bytes.count) else {
            throw SQLiteFileError.malformed("payload size \(payloadSize)")
        }
        let total = Int(payloadSize)
        let u = usableSize
        let maxLocal = u - 35
        var local = total
        if total > maxLocal {
            let minLocal = ((u - 12) * 32 / 255) - 23
            let k = minLocal + (total - minLocal) % (u - 4)
            local = k <= maxLocal ? k : minLocal
        }
        guard cursor + local <= pageEnd else { throw SQLiteFileError.malformed("cell overruns its page") }
        var payload = Array(bytes[cursor..<(cursor + local)])
        if local < total {
            guard cursor + local + 4 <= pageEnd else { throw SQLiteFileError.malformed("overflow pointer") }
            var next = Int(Self.u32(bytes, cursor + local))
            var seen = Set<Int>()
            while payload.count < total {
                guard next >= 1, next <= pageCount, seen.insert(next).inserted else {
                    throw SQLiteFileError.malformed("overflow chain")
                }
                let start = (next - 1) * pageSize
                let take = min(u - 4, total - payload.count)
                guard start + 4 + take <= bytes.count else { throw SQLiteFileError.malformed("overflow page") }
                payload.append(contentsOf: bytes[(start + 4)..<(start + 4 + take)])
                next = Int(Self.u32(bytes, start))
            }
        }
        return Cell(rowid: rowid, payload: payload)
    }

    // MARK: - Records

    /// Decodes a record: a header of serial types, then the values they describe.
    static func record(_ payload: [UInt8]) throws -> [SQLiteValue] {
        var cursor = 0
        let headerSize = Int(try varint(payload, &cursor, limit: payload.count))
        guard headerSize >= cursor, headerSize <= payload.count else {
            throw SQLiteFileError.malformed("record header size \(headerSize)")
        }
        var types: [Int64] = []
        while cursor < headerSize {
            types.append(try varint(payload, &cursor, limit: headerSize))
        }
        var body = headerSize
        var values: [SQLiteValue] = []
        values.reserveCapacity(types.count)
        for type in types {
            func take(_ count: Int) throws -> ArraySlice<UInt8> {
                guard count >= 0, body + count <= payload.count else {
                    throw SQLiteFileError.malformed("record value overruns its payload")
                }
                defer { body += count }
                return payload[body..<(body + count)]
            }
            switch type {
            case 0: values.append(.null)
            case 1...6:
                let width = [1, 2, 3, 4, 6, 8][Int(type) - 1]
                let raw = try take(width)
                var value = Int64(Int8(bitPattern: raw.first!))
                for byte in raw.dropFirst() { value = value << 8 | Int64(byte) }
                values.append(.integer(value))
            case 7:
                let raw = try take(8)
                let bits = raw.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                values.append(.real(Double(bitPattern: bits)))
            case 8: values.append(.integer(0))
            case 9: values.append(.integer(1))
            case 10, 11: throw SQLiteFileError.malformed("reserved serial type \(type)")
            default:
                guard type >= 12, type <= Int64(Int32.max) else { throw SQLiteFileError.malformed("serial type \(type)") }
                if type % 2 == 0 {
                    values.append(.blob(Array(try take(Int(type - 12) / 2))))
                } else {
                    values.append(.text(String(decoding: try take(Int(type - 13) / 2), as: UTF8.self)))
                }
            }
        }
        return values
    }

    /// SQLite's big-endian varint: up to eight 7-bit groups, then a full ninth byte.
    static func varint(_ bytes: [UInt8], _ cursor: inout Int, limit: Int) throws -> Int64 {
        var value: UInt64 = 0
        for index in 0..<9 {
            guard cursor < limit, cursor < bytes.count else { throw SQLiteFileError.malformed("truncated varint") }
            let byte = bytes[cursor]
            cursor += 1
            if index == 8 { return Int64(bitPattern: value << 8 | UInt64(byte)) }
            value = value << 7 | UInt64(byte & 0x7F)
            if byte & 0x80 == 0 { break }
        }
        return Int64(bitPattern: value)
    }

    /// Column names, in order, from a `CREATE TABLE` statement, and the column (if
    /// any) that is an alias for the rowid (`INTEGER PRIMARY KEY`).
    static func columns(fromCreateTable sql: String) -> ([String], String?) {
        guard let open = sql.firstIndex(of: "("), let close = sql.lastIndex(of: ")"), open < close else {
            return ([], nil)
        }
        var parts: [String] = []
        var depth = 0
        var current = ""
        var quote: Character?
        for character in sql[sql.index(after: open)..<close] {
            if let q = quote {
                if character == q { quote = nil }
            } else if character == "\"" || character == "'" || character == "`" {
                quote = character
            } else if character == "[" {
                quote = "]"
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
            } else if character == ",", depth == 0 {
                parts.append(current)
                current = ""
                continue
            }
            current.append(character)
        }
        parts.append(current)
        var columns: [String] = []
        var rowidColumn: String?
        let constraintWords = ["CONSTRAINT", "PRIMARY", "UNIQUE", "FOREIGN", "CHECK"]
        for part in parts {
            let definition = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = definition.split(whereSeparator: \.isWhitespace).first else { continue }
            if constraintWords.contains(first.uppercased()) { continue }
            let name = first.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`[]"))
            columns.append(name)
            let upper = definition.uppercased()
            let tokens = upper.split(whereSeparator: \.isWhitespace)
            if tokens.count > 1, tokens[1] == "INTEGER", upper.contains("PRIMARY KEY"), !upper.contains("DESC") {
                rowidColumn = name
            }
        }
        return (columns, rowidColumn)
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }
}
