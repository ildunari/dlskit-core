import Foundation

/// A length-prefixed UTF-16LE string stored inside a `.dts` record.
///
/// Layout, confirmed on the Zenodo sample files: `uint32` byte length of the
/// UTF-16 payload including its terminating NUL, then a `0x01` flag byte, then
/// the UTF-16LE text and `00 00`.
public struct DTSStringField: Sendable, Equatable {
    public var byteOffset: Int
    public var byteLength: Int
    public var text: String

    public init(byteOffset: Int, byteLength: Int, text: String) {
        self.byteOffset = byteOffset
        self.byteLength = byteLength
        self.text = text
    }
}

/// A Malvern Zetasizer `.dts` measurement file.
///
/// This inventory lists compound-file streams and length-prefixed strings.
/// Pass each record's `raw` bytes to `DTSRecordDecoder.decode` for the mapped size
/// layout (docs/dts-format-spec.md).
public struct DTSMeasurementFile: Sendable, Equatable {
    public var majorVersion: Int
    public var sectorSize: Int
    public var header: Data
    public var deleted: Data
    public var records: [DTSRecord]

    public init(data: Data) throws {
        let compound = try CompoundFile(data: data)
        guard let header = compound.stream(named: "Header") else {
            throw CompoundFileError.missingStream("Header")
        }
        guard let deleted = compound.stream(named: "Deleted") else {
            throw CompoundFileError.missingStream("Deleted")
        }
        let records = compound.entries.compactMap { entry -> DTSRecord? in
            guard entry.kind == .stream, let index = recordIndex(entry.name) else { return nil }
            return DTSRecord(
                name: entry.name,
                index: index,
                raw: entry.data,
                strings: extractLengthPrefixedUTF16Strings(from: entry.data)
            )
        }
        .sorted { $0.index < $1.index }

        self.majorVersion = compound.majorVersion
        self.sectorSize = compound.sectorSize
        self.header = header
        self.deleted = deleted
        self.records = records
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }
}

/// OLE Automation date: days since 1899-12-30, including a fractional time of day.
/// Several `float64` values in `.dts` records use this encoding. Which field each
/// value belongs to is still unmapped.
public enum OLEAutomationDate {
    public static let unixEpochDay: Double = 25_569

    public static func date(from value: Double) -> Date {
        Date(timeIntervalSince1970: (value - unixEpochDay) * 86_400)
    }
}

public func extractLengthPrefixedUTF16Strings(from data: Data) -> [DTSStringField] {
    let bytes = [UInt8](data)
    var fields: [DTSStringField] = []
    var index = 0
    while index + 6 <= bytes.count {
        let length = Int(bytes[index])
            | (Int(bytes[index + 1]) << 8)
            | (Int(bytes[index + 2]) << 16)
            | (Int(bytes[index + 3]) << 24)
        let payloadStart = index + 5
        let payloadEnd = payloadStart + length
        if length >= 2,
           length % 2 == 0,
           length <= 8_192,
           payloadEnd <= bytes.count,
           bytes[index + 4] == 0x01,
           bytes[payloadEnd - 2] == 0,
           bytes[payloadEnd - 1] == 0
        {
            let text = decodeUTF16LE(Array(bytes[payloadStart..<(payloadEnd - 2)]))
            if isPlausibleMeasurementString(text) {
                fields.append(DTSStringField(byteOffset: index, byteLength: length, text: text))
                index = payloadEnd
                continue
            }
        }
        index += 1
    }
    return fields
}

private func recordIndex(_ name: String) -> Int? {
    guard name.hasPrefix("REC") else { return nil }
    return Int(name.dropFirst(3))
}

private func isPlausibleMeasurementString(_ text: String) -> Bool {
    guard !text.isEmpty, text.count <= 2_048 else { return false }
    return text.unicodeScalars.allSatisfy { scalar in
        scalar.value == 0x09 || scalar.value == 0x0A || scalar.value == 0x0D
            || (scalar.value >= 0x20 && scalar.value != 0x7F)
    }
}

