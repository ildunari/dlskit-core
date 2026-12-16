import Foundation

/// Errors from reading an OLE2 / CFB compound file (MS-CFB).
public enum CompoundFileError: Error, Equatable, Sendable {
    case truncated
    case badSignature
    case unsupportedMajorVersion(Int)
    case cycle
    case missingStream(String)
}

/// A reader for OLE2 compound files, version 3 (512-byte sectors).
///
/// Malvern `.dts` files are this container. Streams smaller than the mini-stream
/// cutoff (usually 4,096 bytes) live in the root mini stream; larger streams,
/// including each `REC` measurement, live in the regular FAT.
public struct CompoundFile: Sendable, Equatable {
    public static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]

    public enum ObjectKind: Sendable, Equatable {
        case root
        case storage
        case stream
        case unknown(UInt8)
    }

    public struct Entry: Sendable, Equatable {
        public var name: String
        public var kind: ObjectKind
        public var data: Data
    }

    public var majorVersion: Int
    public var sectorSize: Int
    public var miniSectorSize: Int
    public var entries: [Entry]

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { throw CompoundFileError.truncated }
        guard Array(bytes.prefix(8)) == Self.signature else { throw CompoundFileError.badSignature }
        guard bytes.count >= 512 else { throw CompoundFileError.truncated }

        _ = try readUInt16(bytes, 0x18)
        let major = Int(try readUInt16(bytes, 0x1A))
        guard major == 3 else { throw CompoundFileError.unsupportedMajorVersion(major) }
        let byteOrder = try readUInt16(bytes, 0x1C)
        guard byteOrder == 0xFFFE else { throw CompoundFileError.truncated }

        let sectorShift = Int(try readUInt16(bytes, 0x1E))
        let miniShift = Int(try readUInt16(bytes, 0x20))
        let sectorSize = 1 << sectorShift
        let miniSectorSize = 1 << miniShift
        // Version 3 files use 512-byte sectors and 64-byte mini sectors. Checking the
        // shifts also keeps a crafted shift (62) from overflowing sector offsets.
        guard sectorShift == 9, miniShift == 6, sectorSize == 512, miniSectorSize == 64 else { throw CompoundFileError.truncated }

        let maxSectors = (bytes.count - 512) / sectorSize
        let fatSectorCount = Int(try readUInt32(bytes, 0x2C))
        let firstDirectorySector = try readUInt32(bytes, 0x30)
        let miniCutoff = Int(try readUInt32(bytes, 0x38))
        let firstMiniFATSector = try readUInt32(bytes, 0x3C)
        let miniFATSectorCount = Int(try readUInt32(bytes, 0x40))
        let firstDIFATSector = try readUInt32(bytes, 0x44)
        let difatSectorCount = Int(try readUInt32(bytes, 0x48))
        guard fatSectorCount >= 0, fatSectorCount <= maxSectors,
              difatSectorCount >= 0, difatSectorCount <= maxSectors,
              miniFATSectorCount >= 0, miniFATSectorCount <= maxSectors else {
            throw CompoundFileError.truncated
        }

        let fat = try readFAT(
            bytes: bytes,
            sectorSize: sectorSize,
            fatSectorCount: fatSectorCount,
            firstDIFATSector: firstDIFATSector,
            difatSectorCount: difatSectorCount
        )

        let directoryBytes = try readChain(
            bytes: bytes,
            fat: fat,
            sectorSize: sectorSize,
            start: firstDirectorySector,
            count: nil
        )

        var rawEntries: [RawEntry] = []
        var offset = 0
        while offset + 128 <= directoryBytes.count {
            let entry = Array(directoryBytes[offset..<(offset + 128)])
            let nameLength = Int(try readUInt16(entry, 64))
            let objectType = entry[66]
            if objectType == 0 || nameLength == 0 {
                rawEntries.append(RawEntry(name: "", kind: .unknown(0), start: 0, size: 0, isEmpty: true))
            } else {
                let nameBytes = max(0, nameLength - 2)
                let name = decodeUTF16LE(Array(entry.prefix(min(nameBytes, 64))))
                let start = try readUInt32(entry, 116)
                // Version 3 stores the stream size in the low 32 bits.
                let sizeRaw = try readUInt32(entry, 120)
                let kind: ObjectKind
                switch objectType {
                case 1: kind = .storage
                case 2: kind = .stream
                case 5: kind = .root
                default: kind = .unknown(objectType)
                }
                let size: Int
                if kind == .storage {
                    size = 0
                } else {
                    guard let exactSize = Int(exactly: sizeRaw), exactSize <= bytes.count else {
                        throw CompoundFileError.truncated
                    }
                    size = exactSize
                }
                rawEntries.append(RawEntry(name: name, kind: kind, start: start, size: size, isEmpty: false))
            }
            offset += 128
        }

        guard let root = rawEntries.first, !root.isEmpty, root.kind == .root else { throw CompoundFileError.truncated }
        let miniStream = try readChain(
            bytes: bytes,
            fat: fat,
            sectorSize: sectorSize,
            start: root.start,
            count: root.size
        )
        let miniFAT = try readMiniFAT(
            bytes: bytes,
            fat: fat,
            sectorSize: sectorSize,
            start: firstMiniFATSector,
            sectorCount: miniFATSectorCount
        )

        var totalStreamBytes = 0
        var entries: [Entry] = []
        for raw in rawEntries where !raw.isEmpty {
            let payload: Data
            if raw.kind == .root {
                payload = Data(miniStream)
            } else if raw.size == 0 || raw.kind == .storage {
                payload = Data()
            } else {
                let (nextTotal, overflow) = totalStreamBytes.addingReportingOverflow(raw.size)
                guard !overflow, nextTotal <= bytes.count else { throw CompoundFileError.truncated }
                totalStreamBytes = nextTotal
                if raw.size < miniCutoff {
                    payload = Data(try readMiniChain(
                        miniStream: miniStream,
                        miniFAT: miniFAT,
                        miniSectorSize: miniSectorSize,
                        start: raw.start,
                        count: raw.size
                    ))
                } else {
                    payload = Data(try readChain(
                        bytes: bytes,
                        fat: fat,
                        sectorSize: sectorSize,
                        start: raw.start,
                        count: raw.size
                    ))
                }
            }
            entries.append(Entry(name: raw.name, kind: raw.kind, data: payload))
        }

        self.majorVersion = major
        self.sectorSize = sectorSize
        self.miniSectorSize = miniSectorSize
        self.entries = entries
    }

    public func stream(named name: String) -> Data? {
        entries.first { $0.kind == .stream && $0.name == name }?.data
    }
}

private struct RawEntry {
    var name: String
    var kind: CompoundFile.ObjectKind
    var start: UInt32
    var size: Int
    var isEmpty: Bool
}

private func isSpecialSector(_ value: UInt32) -> Bool {
    value >= 0xFFFFFFFA
}

private func sectorOffset(_ sector: UInt32, sectorSize: Int) -> Int {
    // Version 3: the 512-byte header occupies sector position -1, so sector 0 starts at 512.
    512 + Int(sector) * sectorSize
}

private func readUInt16(_ bytes: [UInt8], _ offset: Int) throws -> UInt16 {
    guard offset >= 0, offset + 2 <= bytes.count else { throw CompoundFileError.truncated }
    return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
}

private func readUInt32(_ bytes: [UInt8], _ offset: Int) throws -> UInt32 {
    guard offset >= 0, offset + 4 <= bytes.count else { throw CompoundFileError.truncated }
    return UInt32(bytes[offset])
        | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16)
        | (UInt32(bytes[offset + 3]) << 24)
}

private func readFAT(
    bytes: [UInt8],
    sectorSize: Int,
    fatSectorCount: Int,
    firstDIFATSector: UInt32,
    difatSectorCount: Int
) throws -> [UInt32] {
    var difat: [UInt32] = []
    for index in 0..<109 {
        let value = try readUInt32(bytes, 0x4C + index * 4)
        if !isSpecialSector(value) {
            difat.append(value)
        }
    }
    var sector = firstDIFATSector
    var remaining = difatSectorCount
    var seen = Set<UInt32>()
    while remaining > 0 && !isSpecialSector(sector) {
        if !seen.insert(sector).inserted { throw CompoundFileError.cycle }
        let chunk = try sectorBytes(bytes, sector: sector, sectorSize: sectorSize)
        let entryCount = sectorSize / 4
        guard entryCount > 1 else { throw CompoundFileError.truncated }
        for index in 0..<(entryCount - 1) {
            let value = try readUInt32(chunk, index * 4)
            if !isSpecialSector(value) {
                difat.append(value)
            }
        }
        sector = try readUInt32(chunk, (entryCount - 1) * 4)
        remaining -= 1
    }
    guard difat.count >= fatSectorCount else { throw CompoundFileError.truncated }
    var fat: [UInt32] = []
    fat.reserveCapacity(fatSectorCount * (sectorSize / 4))
    for fatSector in difat.prefix(fatSectorCount) {
        let chunk = try sectorBytes(bytes, sector: fatSector, sectorSize: sectorSize)
        for index in stride(from: 0, to: chunk.count, by: 4) {
            fat.append(try readUInt32(chunk, index))
        }
    }
    return fat
}

private func readMiniFAT(
    bytes: [UInt8],
    fat: [UInt32],
    sectorSize: Int,
    start: UInt32,
    sectorCount: Int
) throws -> [UInt32] {
    if sectorCount == 0 || isSpecialSector(start) {
        return []
    }
    let blob = try readChain(bytes: bytes, fat: fat, sectorSize: sectorSize, start: start, count: sectorCount * sectorSize)
    var miniFAT: [UInt32] = []
    miniFAT.reserveCapacity(blob.count / 4)
    for index in stride(from: 0, to: blob.count, by: 4) {
        miniFAT.append(try readUInt32(blob, index))
    }
    return miniFAT
}

private func sectorBytes(_ bytes: [UInt8], sector: UInt32, sectorSize: Int) throws -> [UInt8] {
    let offset = sectorOffset(sector, sectorSize: sectorSize)
    guard offset >= 0, offset + sectorSize <= bytes.count else { throw CompoundFileError.truncated }
    return Array(bytes[offset..<(offset + sectorSize)])
}

private func readChain(
    bytes: [UInt8],
    fat: [UInt32],
    sectorSize: Int,
    start: UInt32,
    count: Int?
) throws -> [UInt8] {
    if count == 0 {
        return []
    }
    if isSpecialSector(start) {
        throw CompoundFileError.truncated
    }
    var output: [UInt8] = []
    var sector = start
    var seen = Set<UInt32>()
    let limit = max(bytes.count / max(sectorSize, 1) + 2, 8)
    while !isSpecialSector(sector) {
        if !seen.insert(sector).inserted { throw CompoundFileError.cycle }
        if seen.count > limit { throw CompoundFileError.cycle }
        guard Int(sector) < fat.count else { throw CompoundFileError.truncated }
        output.append(contentsOf: try sectorBytes(bytes, sector: sector, sectorSize: sectorSize))
        sector = fat[Int(sector)]
        if let count, output.count >= count {
            return Array(output.prefix(count))
        }
    }
    if let count {
        guard output.count >= count else { throw CompoundFileError.truncated }
        return Array(output.prefix(count))
    }
    return output
}

private func readMiniChain(
    miniStream: [UInt8],
    miniFAT: [UInt32],
    miniSectorSize: Int,
    start: UInt32,
    count: Int
) throws -> [UInt8] {
    if count == 0 {
        return []
    }
    if isSpecialSector(start) {
        throw CompoundFileError.truncated
    }
    var output: [UInt8] = []
    var sector = start
    var seen = Set<UInt32>()
    while !isSpecialSector(sector) {
        if !seen.insert(sector).inserted { throw CompoundFileError.cycle }
        if seen.count > miniFAT.count + 2 { throw CompoundFileError.cycle }
        guard Int(sector) < miniFAT.count else { throw CompoundFileError.truncated }
        let offset = Int(sector) * miniSectorSize
        guard offset >= 0, offset + miniSectorSize <= miniStream.count else { throw CompoundFileError.truncated }
        output.append(contentsOf: miniStream[offset..<(offset + miniSectorSize)])
        sector = miniFAT[Int(sector)]
        if output.count >= count {
            return Array(output.prefix(count))
        }
    }
    guard output.count >= count else { throw CompoundFileError.truncated }
    return Array(output.prefix(count))
}

func decodeUTF16LE(_ bytes: [UInt8]) -> String {
    var units: [UInt16] = []
    units.reserveCapacity(bytes.count / 2)
    var index = 0
    while index + 1 < bytes.count {
        let unit = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
        if unit == 0 { break }
        units.append(unit)
        index += 2
    }
    return String(utf16CodeUnits: units, count: units.count)
}
