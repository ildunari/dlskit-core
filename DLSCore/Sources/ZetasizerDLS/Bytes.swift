import Foundation

struct Bytes {
    let data: [UInt8]
    var count: Int { data.count }
    init(_ data: Data) { self.data = Array(data) }
    init(_ data: [UInt8]) { self.data = data }
    func has(_ p: Int, _ n: Int) -> Bool { p >= 0 && n >= 0 && p <= count && n <= count - p }
    func u16(_ p: Int) -> UInt16? {
        guard has(p, 2) else { return nil }
        return UInt16(data[p]) | UInt16(data[p+1]) << 8
    }
    func u32(_ p: Int) -> UInt32? {
        guard has(p, 4) else { return nil }
        return UInt32(data[p]) | UInt32(data[p+1]) << 8 | UInt32(data[p+2]) << 16 | UInt32(data[p+3]) << 24
    }
    func u64(_ p: Int) -> UInt64? {
        guard let lo = u32(p), let hi = u32(p+4) else { return nil }
        return UInt64(lo) | UInt64(hi) << 32
    }
    func f32(_ p: Int) -> Double? { u32(p).map { Double(Float(bitPattern: $0)) } }
    func f64(_ p: Int) -> Double? { u64(p).map { Double(bitPattern: $0) } }
    func slice(_ p: Int, _ n: Int) throws -> [UInt8] {
        guard has(p,n) else { throw DLSImportError.invalid("out-of-bounds byte range \(p)+\(n)") }
        return Array(data[p..<p+n])
    }
    func string(_ p: Int) -> (String, Int)? {
        guard let n = u32(p).map(Int.init), n >= 2, n <= 4096, n % 2 == 0,
              has(p+4, n+1), data[p+4] == 1, u16(p+5+n-2) == 0,
              let s = String(data: Data(data[p+5..<p+5+n-2]), encoding: .utf16LittleEndian),
              !s.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return (s, p+5+n)
    }
    func array(_ p: Int, max: Int = 4096) -> ([Double], Int)? {
        guard let n = u32(p).map(Int.init), n <= max, has(p+4,4*n) else { return nil }
        var a = [Double](); a.reserveCapacity(n)
        for k in 0..<n {
            guard let v = f32(p+4+4*k), v.isFinite else { return nil }
            a.append(v)
        }
        return (a,p+4+4*n)
    }
}
