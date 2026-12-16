import Foundation

/// A saved DLSKit project (`.dlskit`): every record in a workspace, the sample
/// settings, concentrations and Debye plot inputs the user entered, and how the
/// sidebar was grouped.
///
/// The file holds the imported records themselves, not links to the instrument
/// files, so a project opens on another Mac without them. It is JSON so it can be
/// read by scripts and diffed. Records are stored exactly as the workspace holds
/// them; nothing is re-analysed when a project is saved or opened.
/// The DLSKit workspace software version stamped onto derived records.
public enum DLSWorkspaceVersion {
    public static let current = "0.1.5"
}

/// Lossless JSON container for preserving unknown top-level keys across saves.
private enum RawJSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([RawJSONValue])
    case object([String: RawJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int64.self) {
            self = .integer(int)
        } else if let double = try? container.decode(Double.self) {
            self = .number(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([RawJSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: RawJSONValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .integer(let v): try container.encode(v)
        case .number(let v): try container.encode(v)
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }
}

private struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

public struct ProjectFile: Sendable, Hashable, Codable {
    /// The value of `format`, so a stray JSON file is refused with a clear message.
    public static let formatName = "dlskit-project"
    /// The newest layout this build writes and reads. Version 1 holds unstamped
    /// records; version 2 is written whenever any derived record carries stamped
    /// provenance (`settingsFingerprint` / `algorithmVersion` / `softwareVersion`),
    /// so shipped 0.1.4 refuses it instead of stripping those fields on autosave.
    public static let currentVersion = 2

    public var format: String
    public var version: Int
    /// DLSKit version that wrote this file (present on v2+ stamped files).
    public var softwareVersion: String?
    public var measurements: [DLSMeasurement]
    /// The user's settings per record, in record order. Entries for records no
    /// longer in the project (kept by the workspace for Undo) are not saved.
    public var sampleSettings: [SampleSettingsEntry]
    public var grouping: SidebarGrouping?
    /// Records left out of the batch review, in record order. Optional so projects
    /// saved before the batch review open unchanged; older builds ignore it.
    public var reviewExclusions: [ReviewExclusionEntry]?
    /// Confirmed concentrations of a concentration series, titration or Debye plot,
    /// for records in the file only. Suggestions read from sample names are not
    /// saved: the Concentration Series sheet reads them again whenever it opens, and
    /// nothing fits them. Optional like `reviewExclusions`: projects saved before it
    /// open with none, and older builds ignore it.
    public var concentrations: ConcentrationSeries?
    /// The Debye plot's inputs; nil when they are all still the defaults.
    public var molecularWeightSettings: MolecularWeightSettings?
    /// Unknown top-level JSON keys kept intact across open/re-save cycles.
    private var unknownFields: [String: RawJSONValue] = [:]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case format
        case version
        case softwareVersion
        case measurements
        case sampleSettings
        case grouping
        case reviewExclusions
        case concentrations
        case molecularWeightSettings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        version = try container.decode(Int.self, forKey: .version)
        softwareVersion = try container.decodeIfPresent(String.self, forKey: .softwareVersion)
        measurements = try container.decode([DLSMeasurement].self, forKey: .measurements)
        sampleSettings = try container.decode([SampleSettingsEntry].self, forKey: .sampleSettings)
        grouping = try container.decodeIfPresent(SidebarGrouping.self, forKey: .grouping)
        reviewExclusions = try container.decodeIfPresent([ReviewExclusionEntry].self, forKey: .reviewExclusions)
        concentrations = try container.decodeIfPresent(ConcentrationSeries.self, forKey: .concentrations)
        molecularWeightSettings = try container.decodeIfPresent(MolecularWeightSettings.self, forKey: .molecularWeightSettings)

        let known = Set(CodingKeys.allCases.map(\.rawValue))
        let dynamic = try decoder.container(keyedBy: AnyCodingKey.self)
        var extras: [String: RawJSONValue] = [:]
        for key in dynamic.allKeys where !known.contains(key.stringValue) {
            if let value = try? dynamic.decode(RawJSONValue.self, forKey: key) {
                extras[key.stringValue] = value
            }
        }
        unknownFields = extras
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(version, forKey: .version)
        try container.encodeIfPresent(softwareVersion, forKey: .softwareVersion)
        try container.encode(measurements, forKey: .measurements)
        try container.encode(sampleSettings, forKey: .sampleSettings)
        try container.encodeIfPresent(grouping, forKey: .grouping)
        try container.encodeIfPresent(reviewExclusions, forKey: .reviewExclusions)
        try container.encodeIfPresent(concentrations, forKey: .concentrations)
        try container.encodeIfPresent(molecularWeightSettings, forKey: .molecularWeightSettings)

        if !unknownFields.isEmpty {
            var dynamic = encoder.container(keyedBy: AnyCodingKey.self)
            for key in unknownFields.keys.sorted() {
                if let codingKey = AnyCodingKey(stringValue: key), let value = unknownFields[key] {
                    try dynamic.encode(value, forKey: codingKey)
                }
            }
        }
    }

    public struct SampleSettingsEntry: Sendable, Hashable, Codable {
        public var measurementID: DLSMeasurement.ID
        public var settings: SampleProperties

        public init(measurementID: DLSMeasurement.ID, settings: SampleProperties) {
            self.measurementID = measurementID
            self.settings = settings
        }
    }

    public struct ReviewExclusionEntry: Sendable, Hashable, Codable {
        public var measurementID: DLSMeasurement.ID
        public var exclusion: ReviewExclusion

        public init(measurementID: DLSMeasurement.ID, exclusion: ReviewExclusion) {
            self.measurementID = measurementID
            self.exclusion = exclusion
        }
    }

    public init(workspace: Workspace, grouping: SidebarGrouping? = nil, preserving previous: ProjectFile? = nil) {
        format = Self.formatName
        let hasStamped = workspace.measurements.contains { $0.reanalysis?.hasStampedProvenance == true }
        version = hasStamped ? Self.currentVersion : 1
        softwareVersion = hasStamped ? DLSWorkspaceVersion.current : nil
        measurements = workspace.measurements
        sampleSettings = workspace.measurements.compactMap { m in
            let settings = workspace.sampleSettings(for: m.id)
            return settings.isEmpty ? nil : SampleSettingsEntry(measurementID: m.id, settings: settings)
        }
        let exclusions = workspace.measurements.compactMap { m in
            workspace.reviewExclusion(for: m.id).map { ReviewExclusionEntry(measurementID: m.id, exclusion: $0) }
        }
        reviewExclusions = exclusions.isEmpty ? nil : exclusions
        let ids = Set(workspace.measurements.map(\.id))
        let entries = workspace.concentrations.confirmedEntries.filter { ids.contains($0.recordID) }
        concentrations = entries.isEmpty ? nil : ConcentrationSeries(entries: entries)
        molecularWeightSettings = workspace.molecularWeightSettings == MolecularWeightSettings() ? nil : workspace.molecularWeightSettings
        self.grouping = grouping
        self.unknownFields = previous?.unknownFields ?? [:]
    }

    /// The workspace this file describes. Settings and concentrations for ids that
    /// are not in the file are dropped, and a Debye standard or solvent naming such
    /// a record goes back to not chosen.
    public var workspace: Workspace {
        var workspace = Workspace(measurements: measurements)
        let ids = Set(measurements.map(\.id))
        for entry in sampleSettings where ids.contains(entry.measurementID) {
            workspace.setSampleSettings(entry.settings, for: [entry.measurementID])
        }
        for entry in reviewExclusions ?? [] where ids.contains(entry.measurementID) {
            workspace.setReviewExclusion(entry.exclusion, for: [entry.measurementID])
        }
        if let concentrations {
            workspace.concentrations = ConcentrationSeries(entries: concentrations.entries.filter { ids.contains($0.recordID) })
        }
        if var settings = molecularWeightSettings {
            if case .record(let id) = settings.standardCountRate, !ids.contains(id) { settings.standardCountRate = .none }
            if case .record(let id) = settings.solventCountRate, !ids.contains(id) { settings.solventCountRate = .none }
            workspace.molecularWeightSettings = settings
        }
        return workspace
    }

    // MARK: Reading and writing

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Doubles that are not finite (a failed fit) would otherwise stop the save.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ProjectFile {
        struct Header: Decodable {
            var format: String?
            var version: Int?
        }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let header: Header
        do {
            header = try decoder.decode(Header.self, from: data)
        } catch {
            throw ProjectFileError.notAProject
        }
        guard header.format == formatName else { throw ProjectFileError.notAProject }
        guard let version = header.version else {
            throw ProjectFileError.damaged("Missing project version.")
        }
        guard version >= 1 else {
            throw ProjectFileError.damaged("Unsupported project version \(version).")
        }
        guard version <= currentVersion else {
            throw ProjectFileError.newerVersion(version)
        }
        do {
            return try decoder.decode(ProjectFile.self, from: data)
        } catch {
            throw ProjectFileError.damaged(String(describing: error))
        }
    }
}

public enum ProjectFileError: Error, LocalizedError, Equatable {
    case notAProject
    case newerVersion(Int)
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notAProject:
            "This file is not a DLSKit project."
        case .newerVersion(let version):
            "This project was saved by a newer DLSKit (project format \(version)). Update DLSKit to open it."
        case .damaged(let detail):
            "The project file is damaged and could not be read (\(detail))."
        }
    }
}
