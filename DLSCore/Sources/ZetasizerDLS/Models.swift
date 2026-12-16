import Foundation

public enum DLSImportError: Error, LocalizedError, Sendable {
    case invalid(String)
    case unsupported(String)
    public var errorDescription: String? {
        switch self {
        case .invalid(let s): return "Invalid DLS file: \(s)"
        case .unsupported(let s): return "Unsupported DLS file: \(s)"
        }
    }
}

/// Offsets are relative to the named, decoded CFB stream, not the outer file.
public struct ByteRange: Codable, Sendable {
    public let offset: Int
    public let length: Int
}

public struct DLSPeaks: Codable, Sendable {
    public let meansNM: [Double]
    public let areasPercent: [Double]
    public let widthsNM: [Double]
}

/// Stored vendor results, not a new fit or an arithmetic distribution mean.
public struct DLSSizeSummary: Codable, Sendable {
    public let zAverageNM: Double
    public let polydispersityIndex: Double
    public let intensityPeaks: DLSPeaks
    public let numberPeaks: DLSPeaks
    public let volumePeaks: DLSPeaks
    public let source: ByteRange
}

/// Original float32 bin values widened to Double. No resampling or renormalization.
public struct DLSDistributions: Codable, Sendable {
    public let diametersNM: [Double]
    public let intensityPercent: [Double]
    public let numberPercent: [Double]
    public let volumePercent: [Double]
    public let diameterSource: ByteRange
    public let intensitySource: ByteRange
    public let numberSource: ByteRange
    public let volumeSource: ByteRange
}

/// Units/physical convention are deliberately not promoted to validated API types.
/// In this corpus lag values are consistent with microseconds, and the full curve
/// resembles g2-1. The shorter stored analysis curve resembles g1. Neither convention
/// has been validated against an export from these same measurements.
public struct DLSCorrelation: Codable, Sendable {
    public let lagValues: [Double]
    public let values: [Double]
    public let lagSource: ByteRange
    public let valueSource: ByteRange
    public let interpretation: String
}

public struct DLSRecord: Codable, Sendable, Identifiable {
    public var id: String { stream }
    public let stream: String
    public let recordNumber: UInt32
    public let schema: UInt16
    public let measurementKind: UInt16
    public let softwareVersion: String
    public let instrumentSerial: String
    public let sampleName: String?
    /// Header wall-clock time without a known timezone. Its event meaning is not export-verified; never treat it as UTC.
    public let measuredAtLocal: String
    public let oleDate: Double
    public let temperatureC: Double
    public let sizeSummary: DLSSizeSummary?
    public let distributions: DLSDistributions?
    public let fullCorrelation: DLSCorrelation?
    public let analysisCorrelation: DLSCorrelation?
    /// Distinct stored curve inside the result block; may be a fit. Convention unverified.
    public let summaryCorrelationValues: [Double]?
    public let summaryCorrelationSource: ByteRange?
    public let warnings: [String]
}

public struct DLSDocument: Codable, Sendable {
    public let sourceName: String
    public let format: String
    public let records: [DLSRecord]
    public let warnings: [String]
}
