import Foundation

/// A ZS XPLORER `.zmes` measurement file.
///
/// The file is a SQLite database written through Entity Framework (ZS XPLORER 4.1 in
/// the test files). Each result is a row of `StandardRecords`. Its values are rows
/// of `RecordParameterData`, each pointing at a node of a parameter tree
/// (`RecordParameterTreeNodes`) whose node types (`RecordParameterTypes`) carry a
/// friendly name, such as "Z-Average (nm)", and a data type code. This reader turns
/// each record into a flat list of parameters addressed by the friendly names along
/// their tree path, so "Size Analysis Result › Size Analysis Result › Cumulants Result
/// › Cumulants Result › Z-Average (nm)". The data type codes and the array encoding
/// follow cheminfo's zmes-parser (MIT), whose snapshot output the tests compare against.
public struct ZMESFile: Sendable {
    public struct Record: Sendable {
        public var id: Int64
        public var guid: String
        /// The result type's friendly name, such as "Size Measurement Result".
        public var resultType: String
        public var createdDateTime: String?
        public var parameters: [Parameter]

        /// Every value stored under the path, in the file's order. A peak list has one
        /// value per peak on each of its fields.
        public func values(_ path: String...) -> [Value] {
            parameters.first { $0.path == path }?.values ?? []
        }

        public func number(_ path: String...) -> Double? {
            parameters.first { $0.path == path }?.values.first?.number
        }

        public func text(_ path: String...) -> String? {
            parameters.first { $0.path == path }?.values.first?.text
        }

        public func doubles(_ path: String...) -> [Double]? {
            parameters.first { $0.path == path }?.values.first?.doubles
        }

        public func numbers(_ path: String...) -> [Double] {
            (parameters.first { $0.path == path }?.values ?? []).compactMap(\.number)
        }
    }

    public struct Parameter: Sendable {
        /// Friendly names from the record's root (excluded) down to this node.
        public var path: [String]
        public var dataType: Int
        public var unitsURN: String?
        public var values: [Value]
    }

    public enum Value: Sendable, Equatable {
        case number(Double)
        case integer(Int64)
        case boolean(Bool)
        case text(String)
        case doubles([Double])
        /// A blob this reader cannot decode; kept with its length so it is not silent.
        case undecodedBlob(Int)

        public var number: Double? {
            switch self {
            case .number(let value): value
            case .integer(let value): Double(value)
            default: nil
            }
        }

        public var text: String? {
            if case .text(let value) = self { return value }
            return nil
        }

        public var doubles: [Double]? {
            if case .doubles(let value) = self { return value }
            return nil
        }

        public var boolean: Bool? {
            if case .boolean(let value) = self { return value }
            return nil
        }
    }

    public var schemaVersion: Int64?
    public var records: [Record]

    public static func isZMES(_ data: Data) -> Bool {
        SQLiteFile.isSQLite(data)
    }

    public init(data: Data) throws {
        let database = try SQLiteFile(data: data)
        for table in ["StandardRecords", "RecordParameterData", "RecordParameterTreeNodes", "RecordParameterTypes"]
            where !database.tableNames.contains(table) {
            throw SQLiteFileError.missingTable(table)
        }
        schemaVersion = try? database.rows(of: "SchemaMeta").first?["CurrentVersion"].int

        struct ParameterType { var name: String; var dataType: Int; var units: String? }
        var types: [Int64: ParameterType] = [:]
        for row in try database.rows(of: "RecordParameterTypes") {
            types[row.rowid] = ParameterType(
                name: row["FriendlyName"].text ?? row["UniformResourceName"].text ?? "",
                dataType: Int(row["ParameterDataType"].int ?? 0),
                units: row["DataUnitsUrn"].text
            )
        }
        struct Node { var typeID: Int64; var parent: Int64? }
        var nodes: [Int64: Node] = [:]
        for row in try database.rows(of: "RecordParameterTreeNodes") {
            guard let type = row["ParameterTypeId"].int else { continue }
            nodes[row.rowid] = Node(typeID: type, parent: row["ParentNodeId"].int)
        }
        func path(of node: Int64) -> [String] {
            var names: [String] = []
            var current: Int64? = node
            var guardCount = 0
            while let id = current, let entry = nodes[id], guardCount < 64 {
                names.append(types[entry.typeID]?.name ?? "")
                current = entry.parent
                guardCount += 1
            }
            // Drop the root: it is the record's result type.
            return Array(names.reversed().dropFirst())
        }

        // Data rows per record, per tree node, in the file's Index order.
        var data: [Int64: [Int64: [(index: Int64, row: SQLiteRow)]]] = [:]
        for row in try database.rows(of: "RecordParameterData") {
            guard let record = row["RecordId"].int, let node = row["ParameterTreeNodeId"].int else { continue }
            data[record, default: [:]][node, default: []].append((row["Index"].int ?? 0, row))
        }

        records = try database.rows(of: "StandardRecords").map { row in
            let rootType = row["RootParameterTypeId"].int ?? 0
            let byNode = data[row.rowid] ?? [:]
            let parameters = byNode.keys.sorted().compactMap { node -> Parameter? in
                guard let entry = nodes[node], let type = types[entry.typeID] else { return nil }
                let values = byNode[node]!.sorted { $0.index < $1.index }
                    .compactMap { Self.value(of: $0.row, dataType: type.dataType) }
                return Parameter(path: path(of: node), dataType: type.dataType, unitsURN: type.units, values: values)
            }
            return Record(
                id: row.rowid,
                guid: row["Guid"].text ?? "",
                resultType: types[rootType]?.name ?? "",
                createdDateTime: row["CreatedDateTime"].text,
                parameters: parameters
            )
        }
    }

    /// The value in the column the data type names (codes from zmes-parser).
    static func value(of row: SQLiteRow, dataType: Int) -> Value? {
        switch dataType {
        case 1, 2:
            return row["Data_Int32"].int.map(Value.integer)
        case 4, 5, 50:
            // SQLite stores single and double as REAL; either column can hold the value.
            guard let value = row["Data_Double"].double ?? row["Data_Single"].double, value.isFinite else {
                return nil
            }
            return .number(value)
        case 6:
            return row["Data_Boolean"].int.map { .boolean($0 != 0) }
        case 7:
            return (row["Data_Int64"].int ?? row["Data_Int32"].int).map(Value.integer)
        case 9:
            return row["Data_Int64"].int.map(Value.integer)
        case 16, 17, 32, 42, 48:
            return row["Data_Text"].text.map(Value.text)
        case 70:
            guard let blob = row["Data_Blob"].blob else { return nil }
            return decodeDoubleArray(blob).map(Value.doubles) ?? .undecodedBlob(blob.count)
        default:
            return nil
        }
    }

    /// Decodes a serialized `System.Double[]`.
    ///
    /// The blob starts with a type header naming `System.Double[]`, then
    /// `07 00 00 01 01 00`, then the element count as one length byte followed by
    /// that many little-endian bytes (`02 ea 01` is 490, `00` is empty), then one
    /// 14-byte entry per element: the marker `06 01 01 01 02 01` and a little-endian
    /// float64. Anything that does not fit this exactly returns nil.
    static func decodeDoubleArray(_ blob: [UInt8]) -> [Double]? {
        guard let typeName = "System.Double[]".data(using: .utf8).map(Array.init),
              blob.firstRange(of: typeName) != nil else { return nil }
        let header: [UInt8] = [0x07, 0x00, 0x00, 0x01, 0x01, 0x00]
        guard let headerRange = blob.lastRange(of: header, before: blob.count) else { return nil }
        var cursor = headerRange.upperBound
        guard cursor < blob.count else { return nil }
        let width = Int(blob[cursor])
        cursor += 1
        guard width <= 4, cursor + width <= blob.count else { return nil }
        var count = 0
        for (shift, byte) in blob[cursor..<(cursor + width)].enumerated() {
            count |= Int(byte) << (8 * shift)
        }
        cursor += width
        let marker: [UInt8] = [0x06, 0x01, 0x01, 0x01, 0x02, 0x01]
        guard blob.count - cursor == count * 14 else { return nil }
        var values: [Double] = []
        values.reserveCapacity(count)
        for index in 0..<count {
            let entry = cursor + index * 14
            guard blob[entry..<(entry + 6)].elementsEqual(marker) else { return nil }
            var bits: UInt64 = 0
            for (shift, byte) in blob[(entry + 6)..<(entry + 14)].enumerated() {
                bits |= UInt64(byte) << (8 * UInt64(shift))
            }
            let value = Double(bitPattern: bits)
            guard value.isFinite else { return nil }
            values.append(value)
        }
        return values
    }
}

private extension Array where Element == UInt8 {
    /// The last occurrence of `pattern` that starts before the first array entry.
    /// The 14-byte entries never contain the header bytes `07 00 00 01 01 00` at a
    /// marker position, but a float could, so the search stops at the first marker.
    func lastRange(of pattern: [UInt8], before end: Int) -> Range<Int>? {
        let marker: [UInt8] = [0x06, 0x01, 0x01, 0x01, 0x02, 0x01]
        let limit = Swift.min(end, firstRange(of: marker)?.lowerBound ?? end)
        guard limit >= pattern.count else { return nil }
        for start in stride(from: limit - pattern.count, through: 0, by: -1)
            where self[start..<(start + pattern.count)].elementsEqual(pattern) {
            return start..<(start + pattern.count)
        }
        return nil
    }
}
