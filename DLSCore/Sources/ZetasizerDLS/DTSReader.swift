import Foundation

/// Native, read-only Zetasizer 7.12/7.13 Nano DTS importer. No third-party dependencies.
/// Schema 13 / size measurements only; unsupported layouts fail explicitly.
public enum DTSReader {
    public static func read(url: URL) throws -> DLSDocument {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 64*1024*1024 else { throw DLSImportError.invalid("file over 64 MiB") }
        return try read(data: Data(contentsOf: url, options: .mappedIfSafe), sourceName: url.lastPathComponent)
    }

    public static func read(data: Data, sourceName: String = "measurement.dts") throws -> DLSDocument {
        let cfb = try CompoundFile(data)
        let signature: [UInt8] = [0xc0,0xfe,0xe4,0xa2,0xb2,0x26,0xd6,0x11,0x99,0x1b,0,0x90,0x27,0x9b,0x77,0x0c]
        guard let h = cfb.streams["Header"], h.count == 24, h.u16(0) == 1,
              Array(h.data[2..<18]) == signature else { throw DLSImportError.unsupported("unknown Zetasizer Header") }
        let names = cfb.streams.keys.filter { $0.hasPrefix("REC") && UInt32($0.dropFirst(3)) != nil }
            .sorted { UInt32($0.dropFirst(3))! < UInt32($1.dropFirst(3))! }
        guard !names.isEmpty, names.count <= 4096 else { throw DLSImportError.invalid("missing or excessive records") }
        var records = [DLSRecord]()
        for name in names { records.append(try record(cfb.streams[name]!, stream: name)) }
        return DLSDocument(sourceName: sourceName, format: "Zetasizer DTS / CFB v3 / schema 13", records: records,
            warnings: [
                "Experimental reader: validated structurally on six 7.12/7.13 Nano files (296 size records), not paired vendor exports.",
                "Distribution/summary semantic assignments are inferred from structure, reference axes and peak consistency; volume/number conversions are stored vendor results, not independently reproduced.",
                "Correlation lag units and g1/g2 conventions remain unverified. Do not fit these curves using assumed units.",
                "No raw photon-event recovery, zeta results, new DLS fitting, or vendor-equivalent reprocessing is provided."
            ])
    }

    private static func peaks(_ b: Bytes, _ start: Int) -> (DLSPeaks, Int)? {
        guard let (m,p1) = b.array(start,max:10), let (a,p2) = b.array(p1,max:10),
              let (w,end) = b.array(p2,max:10), m.count == a.count, m.count == w.count,
              m.allSatisfy({ $0 >= 0 && $0 <= 100_000 }),
              a.allSatisfy({ $0 >= 0 && $0 <= 100.5 }), w.allSatisfy({ $0 >= 0 }),
              a.isEmpty || abs(a.reduce(0,+)-100) < 0.5 else { return nil }
        return (DLSPeaks(meansNM:m,areasPercent:a,widthsNM:w),end)
    }
    private static func summary(_ b: Bytes, _ p: Int) -> (DLSSizeSummary,[Double],Int)? {
        guard let z = b.f32(p), let pdi = b.f32(p+4), z > 0.1, z < 100_000,
              pdi >= 0, pdi < 5, let n = b.u32(p+8), n >= 10, n <= 400,
              let (curve,p1) = b.array(p+8,max:400), curve.allSatisfy({ $0 > -0.5 && $0 < 2 }),
              let (i,p2) = peaks(b,p1), let (number,p3) = peaks(b,p2), let (v,end) = peaks(b,p3) else { return nil }
        return (DLSSizeSummary(zAverageNM:z,polydispersityIndex:pdi,intensityPeaks:i,numberPeaks:number,volumePeaks:v,
                              source:ByteRange(offset:p,length:end-p)),curve,end)
    }
    private static func distributions(_ b: Bytes, _ p: Int) -> DLSDistributions? {
        guard b.u32(p) == 70, let (x,xEnd) = b.array(p,max:70),
              abs(x[0]-0.4) < 0.000001, abs(x[69]-10_000) < 0.01 else { return nil }
        let logStep = log(10_000/0.4)/69
        guard zip(x,x.dropFirst()).allSatisfy({ $1 > $0 && abs(log($1/$0)-logStep) < 0.00001 }),
              let (n,_) = b.array(p-568,max:70), n.count == 70,
              let (i,_) = b.array(p-284,max:70), i.count == 70,
              let (v,_) = b.array(xEnd,max:70), v.count == 70 else { return nil }
        for a in [n,i,v] {
            guard a.allSatisfy({ $0 >= 0 && $0 <= 100.5 }), a.reduce(0,+) <= 100.5 else { return nil }
        }
        return DLSDistributions(diametersNM:x,intensityPercent:i,numberPercent:n,volumePercent:v,
            diameterSource:ByteRange(offset:p,length:284), intensitySource:ByteRange(offset:p-284,length:284),
            numberSource:ByteRange(offset:p-568,length:284),volumeSource:ByteRange(offset:xEnd,length:284))
    }
    private static func curvePairs(_ b: Bytes, before stop: Int, endingAt: Int? = nil) -> [DLSCorrelation] {
        guard stop >= 12 else { return [] }
        var result = [DLSCorrelation]()
        for p in 0..<stop-8 {
            guard let n = b.u32(p), n >= 10, n <= 400,
                  let (y,p1) = b.array(p,max:400), y.allSatisfy({ $0 > -0.5 && $0 < 2 }),
                  let (x,end) = b.array(p1,max:400), end <= stop, x.count == y.count,
                  x.first! > 0, zip(x,x.dropFirst()).allSatisfy({ $1 > $0 }),
                  endingAt == nil || end == endingAt else { continue }
            result.append(DLSCorrelation(lagValues:x,values:y,
                lagSource:ByteRange(offset:p1,length:end-p1),valueSource:ByteRange(offset:p,length:p1-p),
                interpretation:"Stored dimensionless correlation; lag units and g1/g2 convention unverified"))
        }
        return result
    }
    private static func record(_ b: Bytes, stream: String) throws -> DLSRecord {
        guard b.count <= 4*1024*1024, b.u16(0) == 13, b.u16(2) == 1,
              let number = b.u32(12), let (version,p1) = b.string(16), ["7.12","7.13"].contains(version),
              let date = b.f64(p1), date.isFinite, date > 20_000, date < 100_000,
              let (serial,p2) = b.string(p1+8), let temperature = b.f32(p2+8),
              temperature.isFinite, temperature > -20, temperature < 150 else {
            throw DLSImportError.unsupported("\(stream): expected schema 13, kind 1, software 7.12/7.13 size record with valid header")
        }
        var sampleNames = [String]()
        let tail: [UInt8] = [2,0,0,0,1,0,0,2,0,0,0,1,0,0]
        if b.count > p2+46 {
            for p in p2..<min(b.count-46,p2+16_384) {
                guard let (material,end) = b.string(p), !material.isEmpty, b.has(end,46),
                      b.u32(end) == 1 || b.u32(end) == 2, b.u16(end+4) == 1,
                      Array(b.data[end+32..<end+46]) == tail,
                      let (name,_) = b.string(end+46), !name.isEmpty else { continue }
                sampleNames.append(name)
            }
        }
        var summaries = [(DLSSizeSummary,[Double],Int)](), curves = [DLSDistributions]()
        if b.count > 16 {
            for p in 0..<b.count-16 {
                if let s = summary(b,p) { summaries.append(s) }
                if b.u32(p) == 70, let d = distributions(b,p) { curves.append(d) }
            }
        }
        var warnings = [String]()
        if number != UInt32(stream.dropFirst(3)) { warnings.append("Record number differs from stream name") }
        if sampleNames.count != 1 { warnings.append("Sample name ambiguous or unavailable") }
        if summaries.count != 1 { warnings.append("Found \(summaries.count) summary candidates; results withheld") }
        if curves.count != 1 { warnings.append("Found \(curves.count) distribution candidates; results withheld") }
        let summary = summaries.count == 1 ? summaries[0] : nil
        let dist = curves.count == 1 ? curves[0] : nil
        if let dist, dist.intensityPercent.allSatisfy({ $0 == 0 }) {
            warnings.append("Stored intensity distribution is all zero; no distribution result available")
        } else if let dist, abs(dist.intensityPercent.reduce(0,+)-100) > 0.1 {
            warnings.append("Stored distribution total is below 100%; preserved without normalization")
        }
        var full: DLSCorrelation?, analysis: DLSCorrelation?
        if let dist {
            let start = dist.numberSource.offset
            let pairs = curvePairs(b,before:start)
            let fullPairs = pairs.filter { $0.values.count == 192 }
            if fullPairs.count == 1 { full = fullPairs[0] }
            else { warnings.append("Full correlation absent or ambiguous") }
            let shorter = pairs.filter { $0.lagSource.offset+$0.lagSource.length == start }
            if shorter.count == 1 { analysis = shorter[0] }
            else { warnings.append("Analysis correlation absent or ambiguous") }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let wallTime = formatter.string(from:Date(timeIntervalSince1970:((date-25569)*86400).rounded()))
        return DLSRecord(stream:stream,recordNumber:number,schema:13,measurementKind:1,softwareVersion:version,
            instrumentSerial:serial,sampleName:sampleNames.count == 1 ? sampleNames[0] : nil,
            measuredAtLocal:wallTime,oleDate:date,temperatureC:temperature,
            sizeSummary:summary?.0,distributions:dist,fullCorrelation:full,analysisCorrelation:analysis,
            summaryCorrelationValues:summary?.1,summaryCorrelationSource:summary.map { ByteRange(offset:$0.0.source.offset+8,length:4+4*$0.1.count) },warnings:warnings)
    }
}
