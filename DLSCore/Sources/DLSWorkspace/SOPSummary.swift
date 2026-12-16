import Foundation

/// The measurement settings one record stores, laid out like the Zetasizer SOP
/// they came from (Figma 37, Extract SOP). It is a read-only summary: DLSKit does
/// not write .sop files and never sends settings to an instrument.
///
/// Rows show only what the file stored. A missing value is left out rather than
/// filled with a default, so the summary never claims a setting the file lacks.
public struct SOPSummary: Sendable, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { label }

        public init(_ label: String, _ value: String) {
            self.label = label
            self.value = value
        }
    }

    public struct Section: Sendable, Hashable, Identifiable {
        public var title: String
        public var rows: [Row]
        public var id: String { title }
    }

    /// The record's name, used as the summary's title and the export file name.
    public var recordName: String
    public var sections: [Section]

    public init(_ measurement: DLSMeasurement) {
        recordName = measurement.displayName
        let instrument = measurement.instrument ?? InstrumentSettings()
        let sample = measurement.sampleProperties

        var sampleRows: [Row] = []
        if let material = Self.substance(sample.materialName, sample.materialRefractiveIndex, sample.materialAbsorption) {
            sampleRows.append(Row("Material", material))
        }
        if let dispersant = Self.substance(sample.dispersantName, sample.dispersantRefractiveIndex, nil) {
            sampleRows.append(Row("Dispersant", dispersant))
        }
        if let viscosity = sample.viscosityMillipascalSeconds {
            sampleRows.append(Row("Viscosity", "\(Format.number(viscosity, digits: 4)) cP"))
        }
        if let target = instrument.targetTemperatureCelsius {
            sampleRows.append(Row("Temperature", "\(Format.number(target, digits: 1)) °C"))
        }

        var measurementRows: [Row] = [Row("Type", measurement.kind.displayName)]
        if let angle = sample.scatteringAngleDegrees {
            measurementRows.append(Row("Angle", Self.angle(angle)))
        }
        if let runs = Self.runs(instrument) {
            measurementRows.append(Row("Runs", runs))
        }
        if let total = instrument.totalDurationSeconds {
            measurementRows.append(Row("Total duration", "\(Format.number(total, digits: 0)) s"))
        }
        if let rejection = instrument.subrunRejectionPercent {
            measurementRows.append(Row("Sub-run rejection", "\(Format.number(rejection, digits: 0)) %"))
        }

        var cellRows: [Row] = []
        if let cell = instrument.cellType, !cell.isEmpty {
            cellRows.append(Row("Cell", cell))
        }
        if let position = instrument.measurementPositionMillimeters {
            cellRows.append(Row("Position", "\(Format.number(position, digits: 2)) mm"))
        }
        if let attenuator = Self.attenuator(instrument) {
            cellRows.append(Row("Attenuator", attenuator))
        }

        var instrumentRows: [Row] = []
        if let serial = instrument.instrumentSerial, !serial.isEmpty {
            instrumentRows.append(Row("Serial", serial))
        }
        if let software = instrument.softwareVersion, !software.isEmpty {
            instrumentRows.append(Row("Software", software))
        }
        if let wavelength = sample.wavelengthNanometers {
            instrumentRows.append(Row("Laser", "\(Format.number(wavelength, digits: 1)) nm"))
        }

        var fileRows: [Row] = []
        if let name = instrument.sopName {
            fileRows.append(Row("SOP", name))
        }
        if let path = instrument.sopPath, path != instrument.sopName {
            fileRows.append(Row("Path", path))
        }
        fileRows.append(Row("Data file", "\(measurement.source.fileName) · \(measurement.source.record)"))

        sections = [
            Section(title: "Sample", rows: sampleRows),
            Section(title: "Measurement", rows: measurementRows),
            Section(title: "Cell", rows: cellRows),
            Section(title: "Instrument", rows: instrumentRows),
            Section(title: "Source", rows: fileRows),
        ].filter { !$0.rows.isEmpty }
    }

    /// True when the record stored no instrument settings, so the summary has only
    /// the sample and source rows any record has.
    public static func hasInstrumentSettings(_ measurement: DLSMeasurement) -> Bool {
        measurement.instrument.map { !$0.isEmpty } ?? false
    }

    /// Plain text for Copy and Export: one "Label: value" line per row under each
    /// section title.
    public var text: String {
        var lines = ["SOP settings: \(recordName)", "Read from the data file by DLSKit. Not an instrument SOP file."]
        for section in sections {
            lines.append("")
            lines.append(section.title)
            for row in section.rows {
                lines.append("  \(row.label): \(row.value)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Values

    /// "11 × 10 s", or just the count or duration when only one is stored.
    public static func runs(_ instrument: InstrumentSettings) -> String? {
        switch (instrument.runCount, instrument.runDurationSeconds) {
        case let (count?, seconds?): "\(count) × \(Format.number(seconds, digits: 0)) s"
        case let (count?, nil): "\(count)"
        case let (nil, seconds?): "\(Format.number(seconds, digits: 0)) s each"
        case (nil, nil): nil
        }
    }

    /// "7 · 3.0 % T": the attenuator index and how much light it lets through.
    public static func attenuator(_ instrument: InstrumentSettings) -> String? {
        guard let index = instrument.attenuator else { return nil }
        guard let transmission = instrument.attenuatorTransmission else { return "\(index)" }
        let percent = transmission * 100
        let digits = percent < 10 ? 1 : 0
        return "\(index) · \(Format.number(percent, digits: digits)) % T"
    }

    /// "173° backscatter" or "90° side scatter" for the Zetasizer's two detectors.
    public static func angle(_ degrees: Double) -> String {
        let text = "\(Format.number(degrees, digits: degrees.rounded() == degrees ? 0 : 1))°"
        if abs(degrees - 173) < 0.5 { return "\(text) backscatter" }
        if abs(degrees - 90) < 0.5 { return "\(text) side scatter" }
        if abs(degrees - 12.8) < 0.5 { return "\(text) forward scatter" }
        return text
    }

    /// "Water · RI 1.330", or whichever of the name, index and absorption the file
    /// stored; nil when it stored none of them.
    private static func substance(_ name: String?, _ index: Double?, _ absorption: Double?) -> String? {
        var parts: [String] = []
        if let name, !name.isEmpty { parts.append(name) }
        var optics: [String] = []
        if let index { optics.append("RI \(Format.number(index, digits: 3))") }
        if let absorption { optics.append("absorption \(Format.number(absorption, digits: 3))") }
        if !optics.isEmpty { parts.append(optics.joined(separator: ", ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
