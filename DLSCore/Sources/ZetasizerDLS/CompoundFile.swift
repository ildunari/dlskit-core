import Foundation

/// Read-only CFB v3 adapter. Bounded chains, root directory traversal, mini streams.
/// No OLE activation, COM, vendor runtime, or executable content is ever loaded.
struct CompoundFile {
    let streams: [String: Bytes]
    init(_ input: Data) throws {
        let b = Bytes(input)
        guard b.count >= 512, b.count <= 64*1024*1024,
              Array(b.data.prefix(8)) == [0xd0,0xcf,0x11,0xe0,0xa1,0xb1,0x1a,0xe1] else {
            throw DLSImportError.invalid("missing CFB signature, short file, or file over 64 MiB")
        }
        guard b.u16(26) == 3, b.u16(28) == 0xfffe, b.u16(30) == 9,
              b.u16(32) == 6, b.u32(56) == 4096 else {
            throw DLSImportError.unsupported("only little-endian CFB v3 with 512/64-byte sectors is supported")
        }
        let sectorCount = b.count/512 - 1
        guard b.count % 512 == 0 else { throw DLSImportError.invalid("partial CFB sector") }
        func sector(_ id: UInt32) throws -> Bytes {
            guard Int(id) < sectorCount else { throw DLSImportError.invalid("sector index outside file") }
            return Bytes(try b.slice((Int(id)+1)*512,512))
        }
        let end: UInt32 = 0xfffffffe, free: UInt32 = 0xffffffff
        let fatCount = Int(b.u32(44)!), difatCount = Int(b.u32(72)!)
        guard fatCount > 0, fatCount <= sectorCount, difatCount <= sectorCount else {
            throw DLSImportError.invalid("invalid allocation-table counts")
        }
        var fatIDs = (0..<109).compactMap { k -> UInt32? in
            let id = b.u32(76+k*4)!; return id == free ? nil : id
        }
        var next = b.u32(68)!, seen = Set<UInt32>()
        for _ in 0..<difatCount {
            guard seen.insert(next).inserted else { throw DLSImportError.invalid("DIFAT cycle") }
            let s = try sector(next)
            for k in 0..<127 { let id = s.u32(k*4)!; if id != free { fatIDs.append(id) } }
            next = s.u32(508)!
        }
        guard next == end || (difatCount == 0 && next == free), fatIDs.count == fatCount,
              Set(fatIDs).count == fatIDs.count else { throw DLSImportError.invalid("invalid DIFAT termination/count") }
        var fat = [UInt32]()
        for id in fatIDs { let s = try sector(id); fat += (0..<128).map { s.u32(4*$0)! } }
        func chain(_ first: UInt32, table: [UInt32], max: Int) throws -> [UInt32] {
            var current = first, ids = [UInt32](), visited = Set<UInt32>()
            while current != end {
                guard Int(current) < table.count, ids.count < max, visited.insert(current).inserted else {
                    throw DLSImportError.invalid("allocation chain is cyclic, invalid, or too long")
                }
                ids.append(current); current = table[Int(current)]
            }
            return ids
        }
        func normal(_ first: UInt32, length: Int?) throws -> [UInt8] {
            let ids = try chain(first, table: fat, max: sectorCount)
            if let length, ids.count != (length+511)/512 { throw DLSImportError.invalid("stream chain size mismatch") }
            var bytes = [UInt8](); bytes.reserveCapacity(ids.count*512)
            for id in ids { bytes += try sector(id).data }
            return length.map { Array(bytes.prefix($0)) } ?? bytes
        }
        let dir = Bytes(try normal(b.u32(48)!, length: nil))
        guard dir.count >= 128, dir.data[66] == 5 else { throw DLSImportError.invalid("missing CFB root") }
        let miniLength64 = dir.u64(120)!
        guard miniLength64 <= UInt64(b.count) else { throw DLSImportError.invalid("oversized root mini stream") }
        let miniLength = Int(miniLength64), miniFATCount = Int(b.u32(64)!)
        guard miniLength <= b.count, miniFATCount <= sectorCount else { throw DLSImportError.invalid("oversized mini stream") }
        let mini = miniLength == 0 ? [] : try normal(dir.u32(116)!,length:miniLength)
        let mf = miniFATCount == 0 ? Bytes([]) : Bytes(try normal(b.u32(60)!, length:miniFATCount*512))
        let miniFAT = stride(from:0,to:mf.count,by:4).map { mf.u32($0)! }
        var totalStreamBytes = 0
        var result = [String: Bytes](), pending = [dir.u32(76)!], entriesSeen = Set<UInt32>()
        while let id = pending.popLast() {
            if id == free { continue }
            guard Int(id) < dir.count/128, entriesSeen.insert(id).inserted else {
                throw DLSImportError.invalid("directory cycle or invalid index")
            }
            let p = Int(id)*128, nameLength = Int(dir.u16(p+64)!)
            guard nameLength >= 2, nameLength <= 64, nameLength % 2 == 0,
                  dir.u16(p+nameLength-2) == 0,
                  let name = String(data: Data(try dir.slice(p,nameLength-2)),encoding:.utf16LittleEndian) else {
                throw DLSImportError.invalid("invalid CFB stream name")
            }
            pending += [dir.u32(p+68)!,dir.u32(p+72)!]
            guard dir.data[p+66] == 2 else { throw DLSImportError.unsupported("nested CFB storage") }
            let length64 = dir.u64(p+120)!
            guard length64 <= UInt64(b.count), result[name] == nil else { throw DLSImportError.invalid("oversized or duplicate stream") }
            let length = Int(length64), start = dir.u32(p+116)!
            totalStreamBytes += length
            guard totalStreamBytes <= b.count else { throw DLSImportError.invalid("overlapping/excessive logical streams") }
            let raw: [UInt8]
            if length == 0 { raw = [] }
            else if length >= 4096 { raw = try normal(start,length:length) }
            else {
                let ids = try chain(start,table:miniFAT,max:mini.count/64)
                guard ids.count == (length+63)/64 else { throw DLSImportError.invalid("mini chain size mismatch") }
                var bytes = [UInt8]()
                for m in ids {
                    guard Int(m)*64+64 <= mini.count else { throw DLSImportError.invalid("mini sector outside root stream") }
                    bytes += mini[Int(m)*64..<Int(m)*64+64]
                }
                raw = Array(bytes.prefix(length))
            }
            result[name] = Bytes(raw)
        }
        streams = result
    }
}
