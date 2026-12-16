import DLSAnalysis
import Foundation

/// A dispersant the user built from components and saved to the library. Its
/// viscosity, refractive index and dielectric constant are computed at whatever
/// temperature a record was measured at, never stored, so a later fix to the model
/// reaches every record it is applied to. docs/dispersants.md has the model.
public struct SavedDispersant: Sendable, Hashable, Codable, Identifiable {
    public static let currentFormatVersion = 1

    public var id: UUID
    public var name: String
    public var mixture: DispersantMixture
    public var formatVersion: Int

    public init(id: UUID = UUID(), name: String, mixture: DispersantMixture, formatVersion: Int = SavedDispersant.currentFormatVersion) {
        self.id = id
        self.name = name
        self.mixture = mixture
        self.formatVersion = formatVersion
    }

    /// Why it can't be saved yet; empty when it can.
    public var problems: [String] {
        var problems: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("Enter a name.") }
        return problems + mixture.problems
    }

    /// What applying this dispersant to a record at `celsius` enters in its sample
    /// settings: the name, and the viscosity, refractive index and dielectric
    /// constant the model can give at that temperature.
    public func entry(atCelsius celsius: Double) -> DispersantEntry {
        let properties = mixture.properties(atCelsius: celsius)
        var notes: [String] = []
        let temperature = DispersantMixture.format(celsius)
        func take(_ value: MixtureValue, _ label: String) -> Double? {
            switch value {
            case .computed(let number):
                return number
            case .estimate(let number, let note):
                notes.append("The \(label) is an estimate: \(note)")
                return number
            case .unavailable(let reason):
                notes.append("No \(label) at \(temperature) °C: \(reason) The record's own value, if any, still applies.")
                return nil
            }
        }
        let settings = SampleProperties(
            dispersantName: name.trimmingCharacters(in: .whitespacesAndNewlines),
            dispersantRefractiveIndex: take(properties.refractiveIndex, "refractive index"),
            viscosityMillipascalSeconds: take(properties.viscosity, "viscosity"),
            dielectricConstant: take(properties.dielectricConstant, "dielectric constant")
        )
        return DispersantEntry(settings: settings, notes: notes)
    }

    public func encoded() throws -> Data {
        try RecipeJSON.encoder.encode(self)
    }

    /// Reads one dispersant. One from a newer DLSKit is refused.
    public static func decode(_ data: Data) throws -> SavedDispersant {
        let dispersant: SavedDispersant
        do {
            dispersant = try RecipeJSON.decoder.decode(SavedDispersant.self, from: data)
        } catch {
            throw DispersantFileError.notADispersant
        }
        guard dispersant.formatVersion <= currentFormatVersion else {
            throw DispersantFileError.newerVersion(dispersant.formatVersion)
        }
        return dispersant
    }
}

/// The sample settings a saved dispersant gives at one temperature, and what it
/// could not give or only estimated.
public struct DispersantEntry: Sendable, Hashable {
    /// The dispersant name, refractive index, viscosity and dielectric constant; a
    /// property the model can't give is nil.
    public var settings: SampleProperties
    public var notes: [String]

    /// `settings` written over `current`: the four dispersant fields are replaced,
    /// including with nil where the model has no value, so a value typed for a
    /// different dispersant never stays behind. Every other field is kept.
    public func applied(to current: SampleProperties) -> SampleProperties {
        var result = current
        result.dispersantName = settings.dispersantName
        result.dispersantRefractiveIndex = settings.dispersantRefractiveIndex
        result.viscosityMillipascalSeconds = settings.viscosityMillipascalSeconds
        result.dielectricConstant = settings.dielectricConstant
        return result
    }
}

public enum DispersantFileError: Error, LocalizedError, Equatable {
    case notADispersant
    case newerVersion(Int)
    case notALibrary
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notADispersant: "This is not a DLSKit dispersant."
        case .newerVersion(let version): "This dispersant library was saved by a newer DLSKit (format \(version)). Update DLSKit to use it."
        case .notALibrary: "This file is not a DLSKit dispersant library."
        case .damaged(let detail): "The dispersant library is damaged and could not be read (\(detail))."
        }
    }
}

/// Every saved dispersant: the app's `Dispersants.json`, kept beside `Recipes.json`
/// and written the same way. Entries this build can't read are kept as they were
/// and written back unchanged, so an older DLSKit never deletes them.
public struct DispersantLibraryFile: Sendable, Hashable {
    public static let formatName = "dlskit-dispersants"
    public static let currentVersion = 1

    public var dispersants: [SavedDispersant]
    /// Entries kept verbatim because this build can't read them.
    public var unreadable: [Data]

    public init(dispersants: [SavedDispersant] = [], unreadable: [Data] = []) {
        self.dispersants = dispersants
        self.unreadable = unreadable
    }

    public func encoded() throws -> Data {
        var entries: [Any] = []
        for dispersant in dispersants {
            entries.append(try JSONSerialization.jsonObject(with: dispersant.encoded()))
        }
        for data in unreadable {
            entries.append(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
        }
        let object: [String: Any] = ["format": Self.formatName, "version": Self.currentVersion, "dispersants": entries]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public static func decode(_ data: Data) throws -> DispersantLibraryFile {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == formatName else {
            throw DispersantFileError.notALibrary
        }
        guard let version = object["version"] as? Int else {
            throw DispersantFileError.damaged("missing library version")
        }
        guard version >= 1 else {
            throw DispersantFileError.damaged("unsupported library version \(version)")
        }
        guard version <= currentVersion else {
            throw DispersantFileError.newerVersion(version)
        }
        guard let entries = object["dispersants"] as? [Any] else { throw DispersantFileError.damaged("no dispersant list") }
        var file = DispersantLibraryFile()
        for entry in entries {
            let entryData = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .fragmentsAllowed])
            if let dispersant = try? SavedDispersant.decode(entryData) {
                file.dispersants.append(dispersant)
            } else {
                file.unreadable.append(entryData)
            }
        }
        return file
    }

    /// Adds `dispersant`, or replaces the saved one with its id.
    public mutating func save(_ dispersant: SavedDispersant) {
        if let index = dispersants.firstIndex(where: { $0.id == dispersant.id }) {
            dispersants[index] = dispersant
        } else {
            dispersants.append(dispersant)
        }
    }
}
