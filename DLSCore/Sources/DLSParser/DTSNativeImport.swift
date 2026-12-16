import Foundation
import ZetasizerDLS

public extension DTSMeasurementFile {
    /// Decode the supported legacy size-measurement layout into typed values.
    /// This is distinct from the raw/string inventory initializer. It fails on
    /// unsupported schemas and preserves the native reader's scientific warnings.
    static func readSizeMeasurements(data: Data, sourceName: String = "measurement.dts") throws -> DLSDocument {
        try DTSReader.read(data: data, sourceName: sourceName)
    }

    static func readSizeMeasurements(contentsOf url: URL) throws -> DLSDocument {
        try DTSReader.read(url: url)
    }
}
