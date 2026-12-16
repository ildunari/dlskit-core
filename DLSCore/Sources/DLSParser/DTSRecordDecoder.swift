import Foundation

/// Confidence describes the field's semantic assignment, not floating-point precision.
public enum DTSFieldConfidence: String, Sendable, Equatable {
    case high
    case medium
    case low
}

/// The exact bytes supporting a decoded field. Offsets are relative to the REC stream.
public struct DTSFieldProvenance: Sendable, Equatable {
    public var byteRange: Range<Int>
    public var storageType: String
    public var confidence: DTSFieldConfidence
    public var evidence: String

    public init(byteRange: Range<Int>, storageType: String,
                confidence: DTSFieldConfidence, evidence: String) {
        self.byteRange = byteRange
        self.storageType = storageType
        self.confidence = confidence
        self.evidence = evidence
    }
}

/// Kind 1 is size and kind 2 is zeta in the supplied corpus; the paired vendor
/// exports confirm both. Other codes have no assignment.
public enum DTSRecordType: Sendable, Equatable {
    case size
    case zeta
    /// Kind 6: no measurement of its own, only the numbers of the records that follow
    /// it. In the corpus each one heads a temperature sweep.
    case sequence
    case unknown(UInt16)
}

public enum DTSOperationKind: Sendable, Equatable {
    case individual
    case average
    case unknown(UInt32)
}

/// An OLE Automation wall-clock value with no known originating time zone.
/// `localWallTime` has no UTC suffix or offset; `oleValue` preserves the source number.
public struct DTSLocalTimestamp: Sendable, Equatable {
    public var oleValue: Double
    public var localWallTime: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // UTC is solely a stable calendar projection of the serial day number.
        // It does not assign a time zone to the instrument's original wall clock.
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return formatter.string(
            from: Date(timeIntervalSince1970: (oleValue - 25_569) * 86_400))
    }

    /// The wall clock rounded to the nearest second, as the Zetasizer software prints it.
    /// Cutting `localWallTime` at the second instead shows 15:59:53 for a record the
    /// vendor export lists at 15:59:54 (Bizmut_DMSO.dts REC34 is 15:59:53.628).
    public var localWallTimeToSecond: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(
            from: Date(timeIntervalSince1970: ((oleValue - 25_569) * 86_400).rounded()))
    }

    public init(oleValue: Double) { self.oleValue = oleValue }
}

/// Stored arrays are preserved without normalization or resampling.
public struct DTSDistributions: Sendable, Equatable {
    public var diametersNanometers: [Double]
    public var intensityPercent: [Double]
    public var volumePercent: [Double]
    public var numberPercent: [Double]
    /// Per-bin hydrodynamic quantities on `diametersNanometers`, not new results
    /// estimated from the measured correlation by this decoder.
    public var relaxationTimesMicroseconds: [Double]? = nil
    public var diffusionCoefficientsSquareMicrometersPerSecond: [Double]? = nil
}

/// A stored correlation pair. Interpretation and units remain explicit annotations.
/// The processed and fitted field-correlation arrays retain their amplitude;
/// their zero-lag value has not been normalized to one.
public struct DTSCorrelation: Sendable, Equatable {
    public var lagValues: [Double]
    public var values: [Double]
    public var lagUnit: String?
    public var interpretation: String
}

/// Vendor peak results. The third array matches population standard deviations
/// of the associated contiguous diameter-bin intervals in the supplied corpus.
public struct DTSDistributionPeaks: Sendable, Equatable {
    public var meansNanometers: [Double]
    public var percentages: [Double]
    public var widthValues: [Double]
    public var standardDeviationsNanometers: [Double] { widthValues }
}

public enum DTSCoordinateUnit: String, Sendable, Equatable {
    case microseconds
    case squareMicrometersPerSecond
}

/// Peaks expressed on a transformed coordinate grid. Means and standard
/// deviations use `unit`; percentages always use percent. In average records,
/// these groups are copied from the first source acquisition and need not match
/// the number of peaks in the averaged diameter distribution.
public struct DTSCoordinatePeaks: Sendable, Equatable {
    public var means: [Double]
    public var percentages: [Double]
    public var standardDeviations: [Double]
    public var unit: DTSCoordinateUnit
}

/// One counted subrun block. Unassigned tail bytes remain in the parent record's
/// unknown ranges; no physical meaning is inferred from their numerical values.
public struct DTSSubrun: Sendable, Equatable {
    public var tagRaw: UInt16
    public var codeRaw: UInt32
    public var correlationValues: [Double]
    public var meanCountRateCountsPerSecond: Double
    public var durationSeconds: Double
    public var timestamp: DTSLocalTimestamp
    public var countRateCountsPerSecond: Double { meanCountRateCountsPerSecond }
}

/// One REC stream, preserving the original inventory API as well as mapped fields.
///
/// The legacy initializer performs no numeric decoding: all optional decoded fields
/// remain nil and the entire stream is unknown. Call `DTSRecordDecoder.decode` to
/// obtain a structurally decoded record. `index` always comes from the stream name;
/// `recordNumber` is the separate number stored in the record header.
public struct DTSRecord: Sendable, Equatable {
    public var name: String
    public var index: Int
    public var raw: Data
    public var strings: [DTSStringField]

    public var schemaVersion: UInt16? = nil
    public var measurementKindRaw: UInt16? = nil
    public var recordType: DTSRecordType? = nil
    public var recordNumber: UInt32? = nil
    public var softwareVersion: String? = nil
    public var instrumentSerial: String? = nil
    public var headerTimestamp: DTSLocalTimestamp? = nil
    public var operationKindRaw: UInt32? = nil
    public var operationKind: DTSOperationKind? = nil
    public var resultSoftwareVersion: String? = nil
    public var attenuationTransmissionFactor: Double? = nil
    public var numericBlockTagRaw: UInt16? = nil

    public var sampleName: String? = nil
    public var sampleComments: [String]? = nil
    public var sopPath: String? = nil
    public var dispersantName: String? = nil
    public var materialName: String? = nil
    public var cellType: String? = nil
    public var viscosityMilliPascalSeconds: Double? = nil
    public var temperatureCelsius: Double? = nil
    public var targetTemperatureCelsius: Double? = nil
    public var runDurationSeconds: UInt32? = nil
    public var runCount: UInt32? = nil
    public var totalDurationSeconds: UInt32? = nil
    public var subrunRejectionPercent: UInt32? = nil
    public var measurementPositionMillimeters: Double? = nil
    public var attenuator: UInt32? = nil
    public var dispersantRefractiveIndex: Double? = nil
    public var dispersantRefractiveIndexCoefficients: [Double]? = nil
    public var dispersantViscosityCoefficients: [Double]? = nil
    /// Dielectric constant as a polynomial in °C, highest power first (one constant
    /// for a user-defined dispersant). Zeta conversions need it.
    public var dispersantDielectricConstantCoefficients: [Double]? = nil
    public var materialRefractiveIndex: Double? = nil
    public var materialAbsorption: Double? = nil
    public var scatteringAngleDegrees: Double? = nil
    public var wavelengthNanometers: Double? = nil
    public var meanCountRateKilocountsPerSecond: Double? = nil
    public var derivedCountRateKilocountsPerSecond: Double? = nil

    /// Zeta records (kind 2) only; see DTSZetaBody.swift.
    public var zeta: DTSZetaResults? = nil
    /// Sequence records (kind 6) only: the record numbers they list, in order.
    public var sequenceMemberRecordNumbers: [UInt32]? = nil
    public var zetaDistribution: DTSZetaDistribution? = nil
    public var frequencySpectrum: DTSFrequencySpectrum? = nil
    public var phasePlot: DTSPhasePlot? = nil

    public var zAverageNanometers: Double? = nil
    public var polydispersityIndex: Double? = nil
    public var baselineNormalizedIntercept: Double? = nil
    public var normalizedBaseline: Double? = nil
    public var sizeMeritPercent: Double? = nil
    public var fitGridDilation: Double? = nil
    public var rawCorrelationIntercept: Double? = nil
    public var g1LinearIntercept: Double? = nil
    public var correlogram: DTSCorrelation? = nil
    public var analysisCorrelation: DTSCorrelation? = nil
    public var resultCorrelationValues: [Double]? = nil
    public var cumulantsFitCorrelation: DTSCorrelation? = nil
    public var cumulantsMeasuredCorrelation: DTSCorrelation? = nil
    public var correlationBaseline: Double? = nil
    public var subruns: [DTSSubrun]? = nil
    public var distributions: DTSDistributions? = nil
    public var intensityPeaks: DTSDistributionPeaks? = nil
    public var volumePeaks: DTSDistributionPeaks? = nil
    public var numberPeaks: DTSDistributionPeaks? = nil
    public var relaxationTimePeaks: DTSCoordinatePeaks? = nil
    public var diffusionCoefficientPeaks: DTSCoordinatePeaks? = nil
    public var timestamps: [String: DTSLocalTimestamp] = [:]
    public var metadataStrings: [String: String] = [:]

    public var provenance: [String: DTSFieldProvenance] = [:]
    public var warnings: [String] = []
    /// True when the schema is none of the mapped ones (7, 10, 12, 13), so the few
    /// schema-dependent gaps and tags were found by searching rather than read.
    public var isInferredLayout: Bool {
        guard let schemaVersion else { return false }
        return ![7, 10, 12, 13].contains(schemaVersion)
    }

    public init(name: String, index: Int, raw: Data, strings: [DTSStringField]) {
        self.name = name
        self.index = index
        self.raw = raw.startIndex == 0 ? raw : Data([UInt8](raw))
        self.strings = strings
    }

    public func strings(containing needle: String) -> [String] {
        strings.map(\.text).filter { $0.localizedStandardContains(needle) }
    }

    /// Sorted, nonoverlapping ranges covering exactly the bytes not claimed by a
    /// provenance entry. Raw bytes remain in `raw`, including every unknown range.
    public var unknownRanges: [Range<Int>] {
        let mapped = provenance.values.map(\.byteRange)
            .filter { $0.lowerBound >= 0 && $0.upperBound <= raw.count && !$0.isEmpty }
            .sorted { $0.lowerBound < $1.lowerBound }
        var cursor = 0
        var result: [Range<Int>] = []
        for range in mapped {
            if range.lowerBound > cursor { result.append(cursor..<range.lowerBound) }
            cursor = max(cursor, range.upperBound)
        }
        if cursor < raw.count { result.append(cursor..<raw.count) }
        return result
    }
}

public enum DTSRecordDecodingError: Error, LocalizedError, Sendable, Equatable {
    case recordTooLarge(Int)
    case truncated(offset: Int, byteCount: Int, available: Int)
    case malformed(offset: Int, reason: String)
    case unsupportedSchema(UInt16)
    case unsupportedSoftware(String)

    public var errorDescription: String? {
        switch self {
        case .recordTooLarge(let count): return "REC stream is over 4 MiB (\(count) bytes)."
        case .truncated(let offset, let count, let available):
            return "REC stream lacks \(count) bytes at offset \(offset); length is \(available)."
        case .malformed(let offset, let reason): return "Malformed REC stream at \(offset): \(reason)."
        case .unsupportedSchema(let schema): return "Unsupported REC schema \(schema)."
        case .unsupportedSoftware(let version): return "Unsupported Zetasizer software version \(version)."
        }
    }
}

/// Read-only, Foundation-only decoding of the mapped Nano REC layout (schemas 7, 10, 12 and 13).
/// This does not perform a new DLS fit or replace stored vendor results.
public enum DTSRecordDecoder {
    public static func decode(raw: Data, streamName: String = "REC1") throws -> DTSRecord {
        guard raw.count <= 4 * 1024 * 1024 else {
            throw DTSRecordDecodingError.recordTooLarge(raw.count)
        }
        let bytes = DTSRECBytes(raw)
        let schema = try bytes.u16(0)
        // 7: Zetasizer 6.x; 10: 7.01; 12: 7.10; 13: 7.11 and later. Differences are noted where read.
        // Any other schema is read by searching for the structures around the few places
        // where the known schemas differ (`isInferredLayout`), and the record says so.
        guard schema >= 1, schema <= 64 else { throw DTSRecordDecodingError.unsupportedSchema(schema) }
        let kind = try bytes.u16(2)
        let streamIndex = streamName.hasPrefix("REC") ? Int(streamName.dropFirst(3)) ?? 0 : 0
        var record = DTSRecord(name: streamName, index: streamIndex, raw: raw, strings: [])
        record.schemaVersion = schema
        record.measurementKindRaw = kind
        record.recordType = kind == 1 ? .size : kind == 2 ? .zeta : kind == 6 ? .sequence : .unknown(kind)
        record.mark("schemaVersion", 0..<2, "uint16 LE", .high,
                    "13 in all 296 Nielinger records and the Bizmut and CNF files; 12 in the Zetasizer 7.10 file (2020-03-16.dts); 10 in the Zetasizer 7.01 files (TestData/Schema10); 7 in the Zetasizer 6.12 trend file.")
        record.mark("measurementKindRaw", 2..<4, "uint16 LE", .high,
                    "Raw code: 1 for size and 2 for zeta, matching the paired vendor exports' record types.")
        guard kind == 1 || kind == 2 || kind == 6 else {
            record.warnings.append("Unmapped measurement kind \(kind); body retained as raw bytes.")
            return record
        }

        // Schema 7 stores the record number at 8 and the version at 12, four bytes earlier.
        let numberOffset: Int
        if record.isInferredLayout {
            let laterVersion = (try? bytes.string(16))?.0.text ?? ""
            numberOffset = laterVersion.hasPrefix("7.") || laterVersion.hasPrefix("6.") ? 12 : 8
        } else {
            numberOffset = schema == 7 ? 8 : 12
        }
        record.recordNumber = try bytes.u32(numberOffset)
        record.mark("recordNumber", numberOffset..<(numberOffset + 4), "uint32 LE", .high,
                    "Stored number matches the REC stream suffix in the Nielinger corpus and the trend file.")
        let (version, afterVersion) = try bytes.string(numberOffset + 4)
        guard version.text.hasPrefix("7.") || version.text.hasPrefix("6.") else {
            throw DTSRecordDecodingError.unsupportedSoftware(version.text)
        }
        record.softwareVersion = version.text
        record.addString(version, field: "softwareVersion", confidence: .high,
                         evidence: "Version string at REC offset 16 (12 in schema 7).")
        let date = try bytes.f64(afterVersion)
        guard date.isFinite, date > 20_000, date < 100_000 else {
            throw DTSRecordDecodingError.malformed(offset: afterVersion,
                                                   reason: "header date outside supported corpus range")
        }
        record.headerTimestamp = DTSLocalTimestamp(oleValue: date)
        record.mark("headerTimestamp", afterVersion..<(afterVersion + 8), "float64 LE OLE date", .medium,
                    "Serial day value gives a plausible measurement wall clock; time zone unknown.")
        let (serial, e) = try bytes.string(afterVersion + 8)
        record.instrumentSerial = serial.text
        record.addString(serial, field: "instrumentSerial", confidence: .high,
                         evidence: "Instrument serial immediately follows the header OLE date.")

        record.operationKindRaw = try bytes.u32(e)
        switch record.operationKindRaw {
        case 1: record.operationKind = .individual
        case 4:
            record.operationKind = .average
            record.warnings.append(
                "Average result: full correlations, subruns, mean count rate and postfit transformed grids/peaks retain the first source acquisition; size summaries, diameter distributions and derived count rate may be averaged across sources.")
        case .some(let code): record.operationKind = .unknown(code)
        case .none: break
        }
        record.mark("operationKindRaw", e..<(e + 4), "uint32 LE", .high,
                    "In the Nielinger corpus, 1 for 222 individual records and 4 for 74 records with explicit average-source comments; 1 in the paired files.")
        // A sequence record stores zeros here; only measurements have these settings.
        if kind != 6 {
            record.viscosityMilliPascalSeconds = try bytes.finiteF32(e + 4)
            record.mark("viscosityMilliPascalSeconds", (e + 4)..<(e + 8), "float32 LE", .medium,
                        "Values and solvent context support viscosity in mPa.s.")
            record.temperatureCelsius = try bytes.finiteF32(e + 8)
            record.mark("temperatureCelsius", (e + 8)..<(e + 12), "float32 LE", .medium,
                        "Measured-temperature candidate near the recorded setpoint.")
            record.runDurationSeconds = try bytes.u32(e + 12)
            record.mark("runDurationSeconds", (e + 12)..<(e + 16), "uint32 LE", .medium,
                        "Duration candidate; 10 s in the Nielinger corpus, where count times duration agrees with the total.")
            record.runCount = try bytes.u32(e + 16)
            record.mark("runCount", (e + 16)..<(e + 20), "uint32 LE", .medium,
                        "Run count; 11 in the Nielinger corpus, and the vendor export's Size Runs on the 7.10 file.")
            record.measurementPositionMillimeters = try bytes.finiteF32(e + 20)
            record.mark("measurementPositionMillimeters", (e + 20)..<(e + 24), "float32 LE", .medium,
                        "Position candidate; 4.2 mm matches Nano measurement context.")
            record.attenuator = try bytes.u32(e + 24)
            record.mark("attenuator", (e + 24)..<(e + 28), "uint32 LE", .medium,
                        "Integer candidate in the Nano attenuator range.")
            record.totalDurationSeconds = try bytes.u32(e + 28)
            record.mark("totalDurationSeconds", (e + 28)..<(e + 32), "uint32 LE", .medium,
                        "Total-duration candidate agrees with run duration times run count.")
            record.subrunRejectionPercent = try bytes.u32(e + 32)
            record.mark("subrunRejectionPercent", (e + 32)..<(e + 36), "uint32 LE", .medium,
                        "50-percent highest-rate rejection setting; in the Nielinger corpus floor(11 times 0.5) gives the five subruns that reconstruct the full curve.")
        }
        // A counted list of record numbers; empty in every measurement record, and the
        // records that follow a sequence record in kind 6. The rest of the header moves
        // down by its length.
        let listOffset = e + 52
        let listCount = Int(try bytes.u32(listOffset))
        guard listCount <= 4096 else {
            throw DTSRecordDecodingError.malformed(offset: listOffset, reason: "record list count over 4096")
        }
        try bytes.require(listOffset + 4, listCount * 4)
        if listCount > 0 {
            record.sequenceMemberRecordNumbers = try (0..<listCount).map { try bytes.u32(listOffset + 4 + 4 * $0) }
        }
        record.mark("sequenceMemberRecordNumbers", listOffset..<(listOffset + 4 + 4 * listCount),
                    "uint32 count + uint32 LE record numbers", .high,
                    "Empty in measurement records; the four kind-6 records of the trend file list exactly the record numbers that follow each of them.")
        if record.recordNumber != UInt32(exactly: streamIndex) {
            record.warnings.append("Stored record number differs from the REC stream suffix.")
        }
        let numericStart = try decodeMetadata(bytes, resultBlock: listOffset + 4 + 4 * listCount, into: &record)
        if record.isInferredLayout {
            record.warnings.append(
                "Zetasizer \(record.softwareVersion ?? "") wrote this record in a layout DLSKit has not seen (REC schema \(schema)). It was read by searching for the known structures, so compare its values with the Zetasizer software.")
        }
        if kind == 6 {
            if numericStart < raw.count {
                record.warnings.append("A sequence record has \(raw.count - numericStart) bytes after its settings; they were not read.")
            }
        } else if kind == 2 {
            try decodeZetaBody(bytes, at: numericStart, into: &record)
        } else {
            try decodeNumericBody(bytes, at: numericStart, into: &record)
        }
        return record
    }

    /// Fixed byte runs are relative to the end of a preceding variable structure.
    /// No absolute offset after the initial header is used as a record-wide locator.
    private static func decodeMetadata(_ bytes: DTSRECBytes, resultBlock r: Int,
                                       into record: inout DTSRecord) throws -> Int {
        record.timestamps["result"] = try timestamp(bytes, at: r,
            field: "timestamps.result", into: &record,
            evidence: "Result/audit timestamp; may differ from the original header after edits.")
        var cursor = r + 8
        record.resultSoftwareVersion = try text(bytes, at: &cursor,
            field: "resultSoftwareVersion", into: &record,
            evidence: "Software string in the result header; some 7.13 records contain 7.12 here.")
        guard let resultVersion = record.resultSoftwareVersion,
              resultVersion.hasPrefix("7.") || resultVersion.hasPrefix("6.") else {
            throw DTSRecordDecodingError.unsupportedSoftware(record.resultSoftwareVersion ?? "")
        }
        record.attenuationTransmissionFactor = try bytes.finiteF32(cursor)
        record.mark("attenuationTransmissionFactor", cursor..<(cursor + 4), "float32 LE", .high,
                    "Attenuator-specific transmission; mean rate divided by this factor equals stored derived rate for all individuals.")
        cursor += 4
        for _ in 0..<2 { _ = try text(bytes, at: &cursor, into: &record) }
        // Schema 10 has one byte less here than 12 and 13.
        if record.isInferredLayout {
            cursor = try locateAuditDate(bytes, after: cursor, gaps: [29, 28, 24] + Array(16...48))
        } else {
            try skip(bytes, at: &cursor, count: record.schemaVersion == 7 ? 24 : record.schemaVersion == 10 ? 28 : 29)
        }
        record.timestamps["sopAudit"] = try timestamp(bytes, at: cursor,
            field: "timestamps.sopAudit", into: &record,
            evidence: "OLE date in the SOP audit block immediately preceding user/action strings.")
        cursor += 8
        _ = try text(bytes, at: &cursor, field: "sopAuditUser", into: &record,
                     evidence: "User string adjacent to the SOP audit action.")
        _ = try text(bytes, at: &cursor, field: "sopAuditAction", into: &record,
                     evidence: "Literal SOP audit action, including Created.")
        try skip(bytes, at: &cursor, count: 8) // Opaque flags, explicitly NOT another date.
        record.sopPath = try text(bytes, at: &cursor, field: "sopPath", into: &record,
                                  evidence: "SOP path string; extension and path context identify its role.")
        _ = try text(bytes, at: &cursor, field: "sopPathCopy", into: &record,
                     evidence: "Second SOP path in the same audit block.")
        try skip(bytes, at: &cursor, count: 4)
        _ = try text(bytes, at: &cursor, field: "sopAuditUserCopy", into: &record,
                     evidence: "Second user string in the SOP audit block.")
        try bytes.expect([4, 0, 3, 0], at: cursor)
        cursor += 4
        cursor = try dispersant(bytes, at: cursor, isMain: true, into: &record)
        // The third byte is 1 throughout the Nielinger corpus and 0 in the Bizmut
        // (second instrument) and Zetasizer 7.10 files; its meaning is unknown.
        try bytes.expect([3, 0], at: cursor)
        cursor += 3
        record.materialRefractiveIndex = try bytes.finiteF32(cursor)
        record.materialAbsorption = try bytes.finiteF32(cursor + 4)
        record.mark("materialRefractiveIndex", cursor..<(cursor + 4), "float32 LE", .medium,
                    "Material block immediately precedes the named material; 1.59 matches polystyrene latex settings.")
        record.mark("materialAbsorption", (cursor + 4)..<(cursor + 8), "float32 LE", .medium,
                    "Material absorption setting beside refractive index; value preserved without a unit conversion.")
        cursor += 8
        record.materialName = try text(bytes, at: &cursor, field: "materialName", into: &record,
                                       evidence: "Named material in the optical-property block.")
        try skip(bytes, at: &cursor, count: 32)
        for _ in 0..<2 { _ = try text(bytes, at: &cursor, into: &record) }
        record.sampleName = try text(bytes, at: &cursor, field: "sampleName", into: &record,
                                     evidence: "Sample name after the material descriptor, before four comment strings.")
        var comments: [String] = []
        for index in 0..<4 {
            comments.append(try text(bytes, at: &cursor, field: "sampleComments[\(index)]", into: &record,
                evidence: "One of four stored sample comments; average records explicitly list their source record numbers."))
        }
        record.sampleComments = comments
        let b = cursor
        record.targetTemperatureCelsius = try bytes.finiteF64(b + 92)
        record.mark("targetTemperatureCelsius", (b + 92)..<(b + 100), "float64 LE", .medium,
                    "SOP temperature setpoint; distinct from the measured temperature in the result header.")
        // A string 277 bytes into the settings block lists report pages ("Expert
        // Advice (M)|Int Peak Stats (M)|…"); it is empty in most records, so the cell
        // descriptor sits 410 bytes after the comments only when it is.
        cursor = b + 277
        _ = try text(bytes, at: &cursor, field: "reportPages", into: &record,
                     evidence: "Pipe-separated report page names; empty in the Nielinger corpus.")
        try skip(bytes, at: &cursor, count: 126)
        record.cellType = try text(bytes, at: &cursor, field: "cellType", into: &record,
                                   evidence: "Cell descriptor string in the SOP settings block.")
        cursor = try dispersant(bytes, at: cursor + 36, isMain: false, into: &record)
        let q = cursor
        record.scatteringAngleDegrees = try bytes.finiteF64(q + 115)
        record.wavelengthNanometers = try bytes.finiteF64(q + 123)
        record.mark("scatteringAngleDegrees", (q + 115)..<(q + 123), "float64 LE", .high,
                    "173-degree optical geometry; stored duplicate and independent cumulants physics agree.")
        record.mark("wavelengthNanometers", (q + 123)..<(q + 131), "float64 LE", .high,
                    "632.7999878-nm optical wavelength; stored duplicates and independent cumulants physics agree.")
        cursor = q + 460
        for index in 0..<4 {
            _ = try text(bytes, at: &cursor, field: "analysisSettingText[\(index)]", into: &record,
                         evidence: "Variable analysis-setting description; edited water records contain nonempty text.")
        }
        try skip(bytes, at: &cursor, count: 11)
        _ = try text(bytes, at: &cursor, into: &record)
        for _ in 0..<2 {
            try skip(bytes, at: &cursor, count: 17)
            _ = try text(bytes, at: &cursor, into: &record)
        }
        // The repeated optics are read to verify the structural path, but the
        // chosen provenance points to the first explicit optical settings.
        let angleCopy = try bytes.finiteF64(cursor + 225)
        let wavelengthCopy = try bytes.finiteF64(cursor + 241)
        // Zeta records store a different angle in the copy; their first angle (12.8° on
        // the Bizmut instrument) is the one the vendor export prints.
        if record.recordType != .zeta,
           angleCopy != record.scatteringAngleDegrees || wavelengthCopy != record.wavelengthNanometers {
            record.warnings.append("Repeated optical settings differ; first settings have been preserved.")
        }
        try skip(bytes, at: &cursor, count: 294)
        _ = try text(bytes, at: &cursor, into: &record)
        _ = try text(bytes, at: &cursor, into: &record)
        if record.isInferredLayout {
            // Either the schema-7 shape (a gap, then the date) or the later one (410 bytes,
            // a string, then a gap); the date must be followed by a user and an action.
            if let found = try? locateAuditDate(bytes, after: cursor, gaps: [56] + Array(40...72)) {
                cursor = found
            } else {
                try skip(bytes, at: &cursor, count: 410)
                _ = try text(bytes, at: &cursor, into: &record)
                cursor = try locateAuditDate(bytes, after: cursor, gaps: [97, 71, 66] + Array(24...160))
            }
        } else if record.schemaVersion == 7 {
            // Schema 7 has 56 bytes here and no third string before the audit date.
            try skip(bytes, at: &cursor, count: 56)
        } else {
            try skip(bytes, at: &cursor, count: 410)
            _ = try text(bytes, at: &cursor, into: &record)
            // Schema 12 lacks 26 bytes of settings that schema 13 stores before the audit
            // date, and schema 10 five more.
            try skip(bytes, at: &cursor, count: record.schemaVersion == 10 ? 66 : record.schemaVersion == 12 ? 71 : 97)
        }
        record.timestamps["fileAudit"] = try timestamp(bytes, at: cursor,
            field: "timestamps.fileAudit", into: &record,
            evidence: "OLE date preceding the file user/action/path audit strings.")
        cursor += 8
        _ = try text(bytes, at: &cursor, field: "fileAuditUser", into: &record,
                     evidence: "User string in the file audit block.")
        _ = try text(bytes, at: &cursor, field: "fileAuditAction", into: &record,
                     evidence: "Literal file audit action, including Created or Edited.")
        try skip(bytes, at: &cursor, count: 8) // Opaque flags, explicitly NOT another date.
        _ = try text(bytes, at: &cursor, field: "sourcePath", into: &record,
                     evidence: "Source DTS file path in the audit block.")
        _ = try text(bytes, at: &cursor, field: "sourcePathCopy", into: &record,
                     evidence: "Second source DTS file path in the audit block.")
        try skip(bytes, at: &cursor, count: 4)
        _ = try text(bytes, at: &cursor, field: "fileAuditUserCopy", into: &record,
                     evidence: "Second user string in the file audit block.")
        // A sequence record ends here.
        if record.recordType == .sequence { return cursor }
        // Size bodies start with tag 28 (27 in schema 7), zeta bodies with tag 24 (23 in schema 10).
        let tag = try bytes.u16(cursor)
        let expectedTags: Set<UInt16>
        if record.isInferredLayout {
            expectedTags = record.recordType == .zeta ? [23, 24] : [27, 28]
        } else {
            expectedTags = [record.recordType == .zeta ? (record.schemaVersion == 10 ? 23 : 24) : record.schemaVersion == 7 ? 27 : 28]
        }
        guard expectedTags.contains(tag) else {
            throw DTSRecordDecodingError.malformed(offset: cursor,
                                                   reason: "unrecognized numerical-block tag")
        }
        record.numericBlockTagRaw = tag
        record.mark("numericBlockTagRaw", cursor..<(cursor + 2), "uint16 LE", .high,
                    record.recordType == .zeta
                        ? "Raw tag 24 (23 in schema 10) immediately precedes the counted phase-plot time array."
                        : "Raw tag 28 (27 in schema 7) immediately precedes the first counted 192-channel correlation array.")
        return cursor + 2
    }

    private static func dispersant(_ bytes: DTSRECBytes, at start: Int, isMain: Bool,
                                   into record: inout DTSRecord) throws -> Int {
        var cursor = start
        let name = try text(bytes, at: &cursor,
            field: isMain ? "dispersantName" : "referenceDispersantName", into: &record,
            evidence: isMain ? "Named sample dispersant descriptor." : "Reference dispersant descriptor in the SOP block.")
        if isMain { record.dispersantName = name }
        let mode = try bytes.u32(cursor + 8)
        guard mode == 1 || mode == 2 else {
            throw DTSRecordDecodingError.malformed(offset: cursor + 8,
                                                   reason: "unsupported dispersant descriptor mode")
        }
        try skip(bytes, at: &cursor, count: 12)
        for index in 0..<4 {
            let p = cursor
            guard isMain && index != 2 else {
                cursor = try bytes.coefficientsEnd(cursor)
                continue
            }
            let (values, end) = try bytes.coefficients(cursor)
            if isMain, index == 0 {
                record.dispersantRefractiveIndexCoefficients = values
                record.mark("dispersantRefractiveIndexCoefficients", p..<end,
                    "uint16 flag + uint32 count + float32 LE coefficients", .medium,
                    "Base-dispersant refractive-index coefficients; one constant in every file read so far.")
                if values.count == 1 {
                    record.dispersantRefractiveIndex = values[0]
                    record.mark("dispersantRefractiveIndex", (p + 6)..<(p + 10), "float32 LE", .medium,
                                "Base-dispersant refractive index; concentration-dependent salt correction is not applied.")
                }
            } else if isMain, index == 1 {
                record.dispersantDielectricConstantCoefficients = values
                record.mark("dispersantDielectricConstantCoefficients", p..<end,
                    "uint16 flag + uint32 count + float32 LE coefficients", .medium,
                    "Water's four coefficients give 78.5 at 25 °C as a polynomial in °C, highest power first; DMSO stores one constant, 48.9.")
            } else if isMain, index == 3 {
                record.dispersantViscosityCoefficients = values
                record.mark("dispersantViscosityCoefficients", p..<end,
                    "uint16 flag + uint32 count + float32 LE coefficients", .medium,
                    "Stored base-dispersant viscosity polynomial; coefficients preserved without evaluation.")
            }
            cursor = end
        }
        if mode == 2 {
            _ = try text(bytes, at: &cursor, into: &record)
            try skip(bytes, at: &cursor, count: 34)
            _ = try text(bytes, at: &cursor, into: &record)
            try skip(bytes, at: &cursor, count: 16)
            for _ in 0..<3 { cursor = try bytes.coefficientsEnd(cursor) }
            try skip(bytes, at: &cursor, count: 8)
        }
        try skip(bytes, at: &cursor, count: 1)
        return cursor
    }

    private static func text(_ bytes: DTSRECBytes, at cursor: inout Int,
                             field: String? = nil, into record: inout DTSRecord,
                             evidence: String = "") throws -> String {
        let (string, end) = try bytes.string(cursor)
        if let field {
            record.addString(string, field: field, confidence: .medium, evidence: evidence)
            record.metadataStrings[field] = string.text
        } else {
            record.strings.append(string)
        }
        cursor = end
        return string.text
    }

    static func timestamp(_ bytes: DTSRECBytes, at offset: Int, field: String,
                                  into record: inout DTSRecord, evidence: String) throws -> DTSLocalTimestamp {
        let value = try bytes.finiteF64(offset)
        guard value > 20_000, value < 100_000 else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "unsupported OLE wall-clock range")
        }
        record.mark(field, offset..<(offset + 8), "float64 LE OLE date", .medium,
                    evidence + " Originating time zone is unknown.")
        return DTSLocalTimestamp(oleValue: value)
    }

    /// "Zetasizer 7.05 (REC schema 11)" for a record whose schema is not one of the mapped
    /// ones, so a record that still fails to decode can say which software wrote it.
    public static func unmappedLayoutDescription(raw: Data) -> String? {
        let bytes = DTSRECBytes(raw)
        guard let schema = try? bytes.u16(0), ![7, 10, 12, 13].contains(schema) else { return nil }
        let version = [16, 12].lazy.compactMap { (try? bytes.string($0))?.0.text }
            .first { $0.hasPrefix("6.") || $0.hasPrefix("7.") || $0.hasPrefix("8.") }
        return version.map { "Zetasizer \($0) (REC schema \(schema))" } ?? "REC schema \(schema)"
    }

    /// For a schema not seen before: the first `start + gap` holding an OLE date in the
    /// supported range followed by a user string and a one-word action ("Created",
    /// "Edited"), which is how both audit blocks begin in every known schema.
    static func locateAuditDate(_ bytes: DTSRECBytes, after start: Int, gaps: [Int]) throws -> Int {
        for gap in gaps {
            let offset = start + gap
            guard let value = try? bytes.f64(offset), value.isFinite, value > 20_000, value < 100_000,
                  let (_, userEnd) = try? bytes.string(offset + 8),
                  let (action, _) = try? bytes.string(userEnd),
                  !action.text.isEmpty, action.text.count <= 32,
                  action.text.allSatisfy(\.isLetter) else { continue }
            return offset
        }
        throw DTSRecordDecodingError.malformed(offset: start, reason: "audit block not found in an unrecognized layout")
    }

    static func skip(_ bytes: DTSRECBytes, at cursor: inout Int, count: Int) throws {
        try bytes.require(cursor, count)
        cursor += count
    }

    /// Sequential body parser. Its start must come from the preceding metadata
    /// grammar, never from a search for plausible-looking floating-point values.
    private static func decodeNumericBody(_ bytes: DTSRECBytes, at start: Int,
                                          into record: inout DTSRecord) throws {
        var cursor = start
        let fullY = try array(bytes, at: &cursor, field: "correlogram.values", into: &record,
                              expectedCount: 192, confidence: .high,
                              evidence: "Stored full g2-1 curve; subrun reconstruction confirms the ordinate.")
        let fullX = try array(bytes, at: &cursor, field: "correlogram.lagValues", into: &record,
                              expectedCount: fullY.count, confidence: .high,
                              evidence: "Microsecond multi-tau lag schedule; independent cumulants physics confirms the unit.")
        try requireIncreasing(fullX, at: cursor, field: "full correlation lags")
        record.correlogram = DTSCorrelation(lagValues: fullX, values: fullY,
            lagUnit: "microseconds", interpretation: "Stored g2-1 with residual correlation baseline preserved")
        let processedY = try array(bytes, at: &cursor, field: "analysisCorrelation.values", into: &record,
            confidence: .high, evidence: "Square equals the full g2-1 curve at matching lags minus the stored baseline.")
        let processedX = try array(bytes, at: &cursor, field: "analysisCorrelation.lagValues", into: &record,
            expectedCount: processedY.count, confidence: .high,
            evidence: "Microsecond lag subset of the full correlation schedule.")
        try requireIncreasing(processedX, at: cursor, field: "analysis correlation lags")
        record.analysisCorrelation = DTSCorrelation(lagValues: processedX, values: processedY,
            lagUnit: "microseconds", interpretation: "Unnormalized field-correlation amplitude sqrt(stored g2-1 minus baseline)")

        let number = try array(bytes, at: &cursor, field: "distributions.numberPercent", into: &record,
            expectedCount: 70, confidence: .medium,
            evidence: "Array order and stored number-peak consistency; no paired vendor export.")
        let intensity = try array(bytes, at: &cursor, field: "distributions.intensityPercent", into: &record,
            expectedCount: 70, confidence: .medium,
            evidence: "Array order and stored intensity-peak consistency; no paired vendor export.")
        let diameters = try array(bytes, at: &cursor, field: "distributions.diametersNanometers", into: &record,
            expectedCount: 70, confidence: .high,
            evidence: "Shared 70-bin logarithmic diameter axis, 0.4 to 10000 nm.")
        let volume = try array(bytes, at: &cursor, field: "distributions.volumePercent", into: &record,
            expectedCount: 70, confidence: .medium,
            evidence: "Array order and stored volume-peak consistency; no paired vendor export.")
        let logStep = log(10_000.0 / 0.4) / 69
        guard abs(diameters[0] - 0.4) < 0.000001,
              abs(diameters[69] - 10_000) < 0.01,
              zip(diameters, diameters.dropFirst()).allSatisfy({
                  $0.0 > 0 && $0.1 > $0.0 && abs(log($0.1 / $0.0) - logStep) < 0.00001
              }) else {
            throw DTSRecordDecodingError.malformed(offset: cursor,
                reason: "distribution axis differs from the validated 70-bin logarithmic grid")
        }
        record.distributions = DTSDistributions(diametersNanometers: diameters,
            intensityPercent: intensity, volumePercent: volume, numberPercent: number)
        for (label, values) in [("Intensity", intensity), ("Volume", volume), ("Number", number)] {
            if values.contains(where: { $0 < 0 }) {
                record.warnings.append("\(label) distribution contains negative stored values; values have been preserved.")
            }
            if values.allSatisfy({ $0 == 0 }) {
                record.warnings.append("\(label) distribution is empty; zero values have been preserved.")
            } else if abs(values.reduce(0, +) - 100) > 0.1 {
                record.warnings.append("\(label) distribution total differs from 100%; values have not been normalized.")
            }
        }

        let subrunCountOffset = cursor
        let subrunCount = Int(try bytes.u32(cursor))
        cursor += 4
        guard subrunCount > 0, subrunCount <= 128 else {
            throw DTSRecordDecodingError.malformed(offset: subrunCountOffset,
                                                   reason: "subrun count outside the supported range 1...128")
        }
        record.mark("subrunCount", subrunCountOffset..<cursor, "uint32 LE", .high,
                    "Number of following counted subrun blocks.")
        // Schemas 7, 10 and 12 tag their subruns 3 and store 56 bytes after each curve;
        // schema 13 tags them 4 and stores 60. Count rate, duration and timestamp sit at
        // the same offsets in all of them.
        // An unseen schema goes by the first subrun's own tag.
        let usesShortSubruns = record.isInferredLayout
            ? (try bytes.u16(cursor)) == 3
            : (record.schemaVersion ?? 13) < 13
        let expectedTag: UInt16 = usesShortSubruns ? 3 : 4
        let subrunTailLength = usesShortSubruns ? 56 : 60
        var subruns: [DTSSubrun] = []
        for index in 0..<subrunCount {
            let tagOffset = cursor
            let tag = try bytes.u16(cursor)
            let code = try bytes.u32(cursor + 2)
            guard tag == expectedTag, code == 2 else {
                throw DTSRecordDecodingError.malformed(offset: cursor,
                                                       reason: "unrecognized subrun block prefix")
            }
            record.mark("subruns[\(index)].tagRaw", tagOffset..<(tagOffset + 2), "uint16 LE", .high,
                        "Raw subrun tag is 4 in schema 13 and 3 in schemas 7, 10 and 12.")
            record.mark("subruns[\(index)].codeRaw", (tagOffset + 2)..<(tagOffset + 6), "uint32 LE", .high,
                        "Raw subrun code is 2 in every file read so far.")
            cursor += 6
            let values = try array(bytes, at: &cursor, field: "subruns[\(index)].correlationValues", into: &record,
                expectedCount: 192, confidence: .high,
                evidence: "Counted subrun correlation; five selected subruns reconstruct the stored full curve.")
            try bytes.require(cursor, subrunTailLength)
            let countRate = try bytes.finiteF64(cursor)
            let duration = try bytes.finiteF64(cursor + 8)
            record.mark("subruns[\(index)].meanCountRateCountsPerSecond", cursor..<(cursor + 8),
                        "float64 LE", .high,
                        "Counts/s subrun rate; five selected values reproduce the stored mean rate in kcps.")
            record.mark("subruns[\(index)].durationSeconds", (cursor + 8)..<(cursor + 16),
                        "float64 LE", .medium,
                        "10-second subrun duration agrees with the header's run-duration setting.")
            let subrunTimestamp = try timestamp(bytes, at: cursor + 36,
                field: "subruns[\(index)].timestamp", into: &record,
                evidence: "Sequential OLE dates at subrun spacing within each measurement.")
            cursor += subrunTailLength
            subruns.append(DTSSubrun(tagRaw: tag, codeRaw: code, correlationValues: values,
                meanCountRateCountsPerSecond: countRate, durationSeconds: duration, timestamp: subrunTimestamp))
        }
        record.subruns = subruns

        record.zAverageNanometers = try bytes.finiteF32(cursor)
        record.mark("zAverageNanometers", cursor..<(cursor + 4), "float32 LE", .high,
                    "Independent weighted cumulants fit reproduces individual-record diameter; averages store averaged results.")
        record.polydispersityIndex = try bytes.finiteF32(cursor + 4)
        record.mark("polydispersityIndex", (cursor + 4)..<(cursor + 8), "float32 LE", .high,
                    "Independent weighted cumulants fit reproduces individual-record PdI, including stored clipping at 1.")
        cursor += 8
        record.resultCorrelationValues = try array(bytes, at: &cursor, field: "resultCorrelationValues", into: &record,
            expectedCount: processedX.count, confidence: .medium,
            evidence: "Stored modeled g1 curve on the analysis lag grid; retained separately from the fitting-window curve.")
        record.intensityPeaks = try peaks(bytes, at: &cursor, prefix: "intensityPeaks", into: &record)
        record.numberPeaks = try peaks(bytes, at: &cursor, prefix: "numberPeaks", into: &record)
        record.volumePeaks = try peaks(bytes, at: &cursor, prefix: "volumePeaks", into: &record)
        let fit = try array(bytes, at: &cursor, field: "cumulantsFitCorrelation.values", into: &record,
            confidence: .high,
            evidence: "Quadratic ln(g1) fit with residual row multiplier g1 squared reproduces this stored fitted curve.")
        let observed = try array(bytes, at: &cursor, field: "cumulantsMeasuredCorrelation.values", into: &record,
            expectedCount: fit.count, confidence: .high,
            evidence: "Measured g1 fitting window equals a prefix of the analysis g1 array.")
        let fitLags = try array(bytes, at: &cursor, field: "cumulantsFitCorrelation.lagValues", into: &record,
            expectedCount: fit.count, confidence: .high,
            evidence: "Microsecond lag schedule for the observed and fitted cumulants window.")
        try requireIncreasing(fitLags, at: cursor, field: "cumulants fit lags")
        record.cumulantsFitCorrelation = DTSCorrelation(lagValues: fitLags, values: fit,
            lagUnit: "microseconds", interpretation: "Stored fitted unnormalized field-correlation amplitude")
        record.cumulantsMeasuredCorrelation = DTSCorrelation(lagValues: fitLags, values: observed,
            lagUnit: "microseconds", interpretation: "Measured unnormalized field-correlation amplitude used in the stored fitting window")

        let c = cursor
        record.meanCountRateKilocountsPerSecond = try bytes.finiteF32(c)
        record.mark("meanCountRateKilocountsPerSecond", c..<(c + 4), "float32 LE", .high,
                    "Matches the mean of the five lowest-rate subruns across the Nielinger corpus after conversion to kcps.")
        record.g1LinearIntercept = try bytes.finiteF32(c + 4)
        record.mark("g1LinearIntercept", (c + 4)..<(c + 8), "float32 LE", .high,
                    "Linear intercept of sqrt(full g2-1 minus baseline), using full-channel indices 3..<11.")
        try bytes.require(c, 36)
        cursor = c + 36
        record.relaxationTimePeaks = try coordinatePeaks(bytes, at: &cursor,
            prefix: "relaxationTimePeaks", unit: .microseconds, into: &record)
        record.diffusionCoefficientPeaks = try coordinatePeaks(bytes, at: &cursor,
            prefix: "diffusionCoefficientPeaks", unit: .squareMicrometersPerSecond, into: &record)
        // The third transformed-peak triplet has no supported coordinate meaning.
        for _ in 0..<3 {
            cursor = try bytes.floatArrayEnd(cursor)
        }
        let relaxationTimes = try array(bytes, at: &cursor,
            field: "distributions.relaxationTimesMicroseconds", into: &record,
            expectedCount: 70, confidence: .high,
            evidence: "Per shared diameter bin, equals 1/(D q squared) in microseconds; independent physics confirms the assignment.")
        let diffusionCoefficients = try array(bytes, at: &cursor,
            field: "distributions.diffusionCoefficientsSquareMicrometersPerSecond", into: &record,
            expectedCount: 70, confidence: .high,
            evidence: "Per shared diameter bin, agrees with Stokes-Einstein diffusion in square micrometers per second.")
        record.distributions?.relaxationTimesMicroseconds = relaxationTimes
        record.distributions?.diffusionCoefficientsSquareMicrometersPerSecond = diffusionCoefficients
        // The final 70-bin transformed axis has no supported semantic name.
        cursor = try bytes.floatArrayEnd(cursor)
        let q = cursor
        try bytes.require(q, 68)
        let baseline = try bytes.f64(q + 36)
        guard baseline.isFinite else {
            throw DTSRecordDecodingError.malformed(offset: q + 36, reason: "nonfinite correlation baseline")
        }
        record.correlationBaseline = baseline
        record.mark("correlationBaseline", (q + 36)..<(q + 44), "float64 LE", .high,
                    "Full g2-1 at analysis lags minus analysis g1 squared equals this scalar.")
        record.baselineNormalizedIntercept = try bytes.finiteF64(q + 4)
        record.mark("baselineNormalizedIntercept", (q + 4)..<(q + 12), "float64 LE", .high,
                    "Equals (raw correlation intercept minus baseline)/(1 + baseline); vendor display naming is unpaired.")
        record.normalizedBaseline = try bytes.finiteF64(q + 12)
        record.mark("normalizedBaseline", (q + 12)..<(q + 20), "float64 LE", .high,
                    "Equals the stored correlation baseline divided by one plus that baseline.")
        record.sizeMeritPercent = try bytes.finiteF64(q + 20)
        record.mark("sizeMeritPercent", (q + 20)..<(q + 28), "float64 LE", .high,
                    "Equals 100 times baselineNormalizedIntercept, consistent with the manufacturer's size-merit formula.")
        record.rawCorrelationIntercept = try bytes.finiteF64(q + 44)
        record.mark("rawCorrelationIntercept", (q + 44)..<(q + 52), "float64 LE", .high,
                    "Linear regression intercept of full g2-1 at full-channel indices 2..<11.")
        record.derivedCountRateKilocountsPerSecond = try bytes.finiteF64(q + 52)
        record.mark("derivedCountRateKilocountsPerSecond", (q + 52)..<(q + 60), "float64 LE", .high,
                    "Equals mean rate divided by attenuation transmission for all 222 individual Nielinger records; averages store averaged results.")
        record.fitGridDilation = try bytes.finiteF64(q + 60)
        record.mark("fitGridDilation", (q + 60)..<(q + 68), "float64 LE", .medium,
                    "Stored 1.2 factor agrees with the geometrically dilated analysis lag grid; role inferred from repeated values.")
    }

    static func array(_ bytes: DTSRECBytes, at cursor: inout Int, field: String,
                              into record: inout DTSRecord, expectedCount: Int? = nil,
                              confidence: DTSFieldConfidence, evidence: String) throws -> [Double] {
        let start = cursor
        let (values, end) = try bytes.floatArray(start)
        if let expectedCount, values.count != expectedCount {
            throw DTSRecordDecodingError.malformed(offset: start,
                reason: "\(field) has \(values.count) values; expected \(expectedCount)")
        }
        record.mark(field, start..<end, "uint32 count + float32 LE array", confidence, evidence)
        cursor = end
        return values
    }

    private static func peaks(_ bytes: DTSRECBytes, at cursor: inout Int, prefix: String,
                              into record: inout DTSRecord) throws -> DTSDistributionPeaks {
        let means = try array(bytes, at: &cursor, field: "\(prefix).meansNanometers", into: &record,
            confidence: .medium, evidence: "Stored peak means agree with their associated distribution modes.")
        guard means.count <= 10 else {
            throw DTSRecordDecodingError.malformed(offset: cursor, reason: "too many stored peaks")
        }
        let percentages = try array(bytes, at: &cursor, field: "\(prefix).percentages", into: &record,
            expectedCount: means.count, confidence: .medium,
            evidence: "Stored areas are nonnegative percentages and sum to about 100 for nonempty peak groups.")
        let widths = try array(bytes, at: &cursor, field: "\(prefix).widthValues", into: &record,
            expectedCount: means.count, confidence: .high,
            evidence: "Matches population standard deviation in nm of an associated contiguous diameter-bin interval.")
        return DTSDistributionPeaks(meansNanometers: means, percentages: percentages, widthValues: widths)
    }

    private static func coordinatePeaks(_ bytes: DTSRECBytes, at cursor: inout Int,
                                        prefix: String, unit: DTSCoordinateUnit,
                                        into record: inout DTSRecord) throws -> DTSCoordinatePeaks {
        let percentages = try array(bytes, at: &cursor, field: "\(prefix).percentages", into: &record,
            confidence: .high,
            evidence: "Transformed intensity-peak areas; individual-record interval moments reproduce these results, while averages copy the first source.")
        guard percentages.count <= 10 else {
            throw DTSRecordDecodingError.malformed(offset: cursor, reason: "too many transformed-coordinate peaks")
        }
        let means = try array(bytes, at: &cursor, field: "\(prefix).means", into: &record,
            expectedCount: percentages.count, confidence: .high,
            evidence: "Weighted means on the \(unit.rawValue) coordinate grid; average records copy the first source acquisition.")
        let deviations = try array(bytes, at: &cursor, field: "\(prefix).standardDeviations", into: &record,
            expectedCount: percentages.count, confidence: .high,
            evidence: "Weighted population standard deviations on the \(unit.rawValue) coordinate grid; average records copy the first source acquisition.")
        return DTSCoordinatePeaks(means: means, percentages: percentages,
                                  standardDeviations: deviations, unit: unit)
    }

    private static func requireIncreasing(_ values: [Double], at offset: Int, field: String) throws {
        guard !values.isEmpty, values[0] > 0,
              zip(values, values.dropFirst()).allSatisfy({ $0.1 > $0.0 }) else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "\(field) is not positive and increasing")
        }
    }
}

extension DTSRecord {
    mutating func mark(_ name: String, _ range: Range<Int>, _ storage: String,
                       _ confidence: DTSFieldConfidence, _ evidence: String) {
        provenance[name] = DTSFieldProvenance(byteRange: range, storageType: storage,
                                              confidence: confidence, evidence: evidence)
    }

    mutating func addString(_ string: DTSStringField, field: String,
                           confidence: DTSFieldConfidence, evidence: String) {
        strings.append(string)
        mark(field, string.byteOffset..<(string.byteOffset + 5 + string.byteLength),
             "uint32 byte count + 0x01 + UTF-16LE including NUL", confidence, evidence)
    }
}

/// Bounds-checked unaligned little-endian reads; never binds a Data pointer to a
/// wider integer or Float type. Length arithmetic is bounded before allocation.
struct DTSRECBytes {
    let bytes: [UInt8]
    init(_ data: Data) { bytes = Array(data) }

    func require(_ offset: Int, _ count: Int) throws {
        guard offset >= 0, count >= 0, offset <= bytes.count, count <= bytes.count - offset else {
            throw DTSRecordDecodingError.truncated(offset: offset, byteCount: count, available: bytes.count)
        }
    }

    func u16(_ offset: Int) throws -> UInt16 {
        try require(offset, 2)
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    func u32(_ offset: Int) throws -> UInt32 {
        try require(offset, 4)
        return UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    func f32(_ offset: Int) throws -> Double { Double(Float(bitPattern: try u32(offset))) }

    func finiteF32(_ offset: Int) throws -> Double {
        let value = try f32(offset)
        guard value.isFinite else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "nonfinite float32")
        }
        return value
    }

    func f64(_ offset: Int) throws -> Double {
        try require(offset, 8)
        let bits = UInt64(try u32(offset)) | (UInt64(try u32(offset + 4)) << 32)
        return Double(bitPattern: bits)
    }

    func finiteF64(_ offset: Int) throws -> Double {
        let value = try f64(offset)
        guard value.isFinite else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "nonfinite float64")
        }
        return value
    }

    func expect(_ expected: [UInt8], at offset: Int) throws {
        try require(offset, expected.count)
        guard bytes[offset..<(offset + expected.count)].elementsEqual(expected) else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "unexpected structural prefix")
        }
    }

    func coefficients(_ offset: Int) throws -> ([Double], Int) {
        let end = try coefficientsEnd(offset)
        let count = Int(try u32(offset + 2))
        var values: [Double] = []
        for index in 0..<count { values.append(try finiteF32(offset + 6 + index * 4)) }
        return (values, end)
    }

    func coefficientsEnd(_ offset: Int) throws -> Int {
        guard try u16(offset) == 1 else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "invalid coefficient-array flag")
        }
        let count = Int(try u32(offset + 2))
        guard count < 20 else {
            throw DTSRecordDecodingError.malformed(offset: offset + 2, reason: "too many coefficient values")
        }
        try require(offset + 6, count * 4)
        return offset + 6 + count * 4
    }

    func string(_ offset: Int) throws -> (DTSStringField, Int) {
        let length = Int(try u32(offset))
        guard length >= 2, length <= 65_536, length.isMultiple(of: 2) else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "invalid UTF-16 byte length")
        }
        try require(offset, 5 + length)
        let start = offset + 5
        let end = start + length
        guard bytes[offset + 4] == 1, bytes[end - 2] == 0, bytes[end - 1] == 0 else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "invalid string flag or NUL terminator")
        }
        var units: [UInt16] = []
        units.reserveCapacity(length / 2 - 1)
        var cursor = start
        while cursor < end - 2 {
            let unit = try u16(cursor)
            if (0xD800...0xDBFF).contains(unit) {
                guard cursor + 2 < end - 2 else {
                    throw DTSRecordDecodingError.malformed(offset: cursor, reason: "unpaired UTF-16 high surrogate")
                }
                let low = try u16(cursor + 2)
                guard (0xDC00...0xDFFF).contains(low) else {
                    throw DTSRecordDecodingError.malformed(offset: cursor, reason: "unpaired UTF-16 high surrogate")
                }
                units.append(unit)
                units.append(low)
                cursor += 4
            } else {
                guard !(0xDC00...0xDFFF).contains(unit) else {
                    throw DTSRecordDecodingError.malformed(offset: cursor, reason: "unpaired UTF-16 low surrogate")
                }
                units.append(unit)
                cursor += 2
            }
        }
        return (DTSStringField(byteOffset: offset, byteLength: length,
                               text: String(decoding: units, as: UTF16.self)), end)
    }

    func floatArray(_ offset: Int, maximumCount: Int = 16_384) throws -> ([Double], Int) {
        let count = Int(try u32(offset))
        guard count <= maximumCount else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "array count exceeds supported maximum")
        }
        try require(offset + 4, count * 4)
        var values: [Double] = []
        values.reserveCapacity(count)
        for index in 0..<count { values.append(try finiteF32(offset + 4 + index * 4)) }
        return (values, offset + 4 + count * 4)
    }

    func floatArrayEnd(_ offset: Int, maximumCount: Int = 16_384) throws -> Int {
        let count = Int(try u32(offset))
        guard count <= maximumCount else {
            throw DTSRecordDecodingError.malformed(offset: offset, reason: "array count exceeds supported maximum")
        }
        try require(offset + 4, count * 4)
        return offset + 4 + count * 4
    }
}
