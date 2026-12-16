import Foundation

/// The measurement settings a record stores: what the SOP asked the instrument to
/// do and how it ran. Read-only facts from the file, shown in the inspector's
/// Measurement rows and the Extract SOP view (Figma 04 and 37). DLSKit never
/// changes them and never sends them to an instrument.
///
/// Several of these are decoded with medium confidence (docs/dts-format-spec.md):
/// the values match the measurement context in every supplied file, but Malvern
/// does not document the layout.
public struct InstrumentSettings: Sendable, Hashable, Codable {
    /// The SOP file the measurement ran from, as a Windows path.
    public var sopPath: String?
    /// The cuvette, such as "DTS0012".
    public var cellType: String?
    /// The temperature the SOP set, in °C. The measured temperature is
    /// `DLSMeasurement.temperatureCelsius`.
    public var targetTemperatureCelsius: Double?
    public var runCount: Int?
    public var runDurationSeconds: Double?
    public var totalDurationSeconds: Double?
    /// The share of sub-runs with the highest count rate the software drops as
    /// dust, in percent.
    public var subrunRejectionPercent: Double?
    /// Attenuator index, 0 (blocked) to 11 (open) on a Nano.
    public var attenuator: Int?
    /// The fraction of the laser that index lets through, 0 to 1.
    public var attenuatorTransmission: Double?
    public var measurementPositionMillimeters: Double?
    public var instrumentSerial: String?
    public var softwareVersion: String?

    public init(
        sopPath: String? = nil,
        cellType: String? = nil,
        targetTemperatureCelsius: Double? = nil,
        runCount: Int? = nil,
        runDurationSeconds: Double? = nil,
        totalDurationSeconds: Double? = nil,
        subrunRejectionPercent: Double? = nil,
        attenuator: Int? = nil,
        attenuatorTransmission: Double? = nil,
        measurementPositionMillimeters: Double? = nil,
        instrumentSerial: String? = nil,
        softwareVersion: String? = nil
    ) {
        self.sopPath = sopPath
        self.cellType = cellType
        self.targetTemperatureCelsius = targetTemperatureCelsius
        self.runCount = runCount
        self.runDurationSeconds = runDurationSeconds
        self.totalDurationSeconds = totalDurationSeconds
        self.subrunRejectionPercent = subrunRejectionPercent
        self.attenuator = attenuator
        self.attenuatorTransmission = attenuatorTransmission
        self.measurementPositionMillimeters = measurementPositionMillimeters
        self.instrumentSerial = instrumentSerial
        self.softwareVersion = softwareVersion
    }

    /// The SOP file's name without its folders, such as "PLGA size.sop".
    public var sopName: String? {
        guard let sopPath else { return nil }
        let name = sopPath.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init)
        return name?.isEmpty == false ? name : nil
    }

    /// True when the file stored none of these settings.
    public var isEmpty: Bool {
        self == InstrumentSettings()
    }
}
