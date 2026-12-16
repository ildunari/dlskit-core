import DLSAnalysis
import Foundation

/// A saved, reusable analysis: the sample settings to use and the analyses to run,
/// in order, on every record it is applied to.
///
/// A recipe is applied by `RecipeRunner`. Like every analysis in DLSKit it never
/// changes a record: each step appends a new re-analysis record, and that record
/// carries a copy of the recipe it came from (`RecipeProvenance`), so a result can
/// be explained and run again later even after the recipe was edited or deleted.
///
/// The design follows SpectrumKit's batch recipes (one shared library file, a
/// version that goes up on every saved change, an FNV-1a fingerprint, results that
/// never replace originals), adapted to DLS: the steps are DLSKit's analyzers, and
/// the sample settings are part of the recipe because they scale every size.
public struct AnalysisRecipe: Sendable, Hashable, Codable, Identifiable {
    /// The newest recipe layout this build reads and writes.
    public static let currentFormatVersion = 1

    public var id: UUID
    public var name: String
    /// Free text: what the recipe is for, which samples it suits.
    public var notes: String
    /// Goes up by one each time a changed recipe is saved to the library, so two
    /// results made by "the same" recipe can be told apart.
    public var version: Int
    /// The recipe layout. A recipe from a newer DLSKit is refused rather than run
    /// with fields this build would ignore.
    public var formatVersion: Int
    /// Values used for every record. A nil field keeps each record's own value (the
    /// user's Sample Settings, then the file's), so a recipe that leaves temperature
    /// empty uses each record's measured temperature.
    public var settings: SampleProperties
    public var steps: [RecipeStep]

    public init(
        id: UUID = UUID(),
        name: String,
        notes: String = "",
        version: Int = 1,
        settings: SampleProperties = SampleProperties(),
        steps: [RecipeStep] = []
    ) {
        self.id = id
        self.name = name
        self.notes = notes
        self.version = version
        formatVersion = Self.currentFormatVersion
        self.settings = settings
        self.steps = steps
    }

    /// Problems that stop the recipe from running, in plain words. Empty when it can run.
    public var problems: [String] {
        var problems: [String] = []
        if formatVersion > Self.currentFormatVersion {
            problems.append("This recipe was saved by a newer DLSKit (recipe format \(formatVersion)). Update DLSKit to run it.")
        }
        if steps.isEmpty { problems.append("Add at least one analysis step.") }
        if steps.first?.input == .previousStep {
            problems.append("The first step has no previous step to analyse.")
        }
        for setting in SampleSetting.allCases {
            if let value = settings[keyPath: setting.keyPath], let problem = setting.problem(with: value) {
                problems.append("\(setting.longName.prefix(1).uppercased() + setting.longName.dropFirst()): \(problem)")
            }
        }
        if let problem = SampleSettingsResolver.sizeRangeProblem(settings),
           settings.minimumDiameterNanometers != nil || settings.maximumDiameterNanometers != nil {
            problems.append(problem)
        }
        return problems
    }

    // MARK: Identity

    /// What decides the results: the settings and the steps. The name, notes, id and
    /// version are left out, so renaming a recipe keeps its fingerprint and two
    /// recipes with the same science share one.
    private struct ScientificContent: Encodable {
        var formatVersion: Int
        var settings: SampleProperties
        var steps: [Step]

        struct Step: Encodable {
            var analysis: RecipeAnalysis
            var input: RecipeStepInput
        }
    }

    /// A 16-digit hexadecimal FNV-1a hash of the settings and steps. It tells whether
    /// two results were made with the same analysis; it is a change check within
    /// DLSKit, not a cryptographic hash, and is not meant to match other software.
    public var fingerprint: String {
        let content = ScientificContent(
            formatVersion: formatVersion,
            settings: settings,
            steps: steps.map { .init(analysis: $0.analysis, input: $0.input) }
        )
        return Self.hash(content)
    }

    /// FNV-1a over the sorted-keys JSON of `value`, as 16 hexadecimal digits.
    static func hash(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let data = (try? encoder.encode(value)) ?? Data()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    // MARK: Changes

    /// What differs from `other` in settings and steps, one plain line each
    /// ("Viscosity: 0.8872 → 1.1 mPa·s"). Empty when both give the same results.
    public func changes(from other: AnalysisRecipe) -> [String] {
        var lines: [String] = []
        func text(_ value: Double?, _ setting: SampleSetting) -> String {
            guard let value else { return "record's value" }
            let shown = String(format: "%g", value * setting.displayScale)
            return setting.unit.isEmpty ? shown : "\(shown) \(setting.unit)"
        }
        for setting in SampleSetting.allCases {
            let old = other.settings[keyPath: setting.keyPath]
            let new = settings[keyPath: setting.keyPath]
            if old != new {
                let name = setting.longName.prefix(1).uppercased() + setting.longName.dropFirst()
                lines.append("\(name): \(text(old, setting)) → \(text(new, setting))")
            }
        }
        func named(_ value: String?) -> String { value ?? "record's value" }
        if other.settings.dispersantName != settings.dispersantName {
            lines.append("Dispersant: \(named(other.settings.dispersantName)) → \(named(settings.dispersantName))")
        }
        if other.settings.materialName != settings.materialName {
            lines.append("Material: \(named(other.settings.materialName)) → \(named(settings.materialName))")
        }
        if other.settings.zetaModel != settings.zetaModel {
            lines.append("Zeta model: \(other.settings.zetaModel?.displayName ?? "record's value") → \(settings.zetaModel?.displayName ?? "record's value")")
        }
        let oldSteps = other.steps.map(\.summary)
        let newSteps = steps.map(\.summary)
        if oldSteps != newSteps {
            lines.append("Steps: \(oldSteps.isEmpty ? "none" : oldSteps.joined(separator: ", ")) → \(newSteps.isEmpty ? "none" : newSteps.joined(separator: ", "))")
        }
        return lines
    }

    // MARK: Reading and writing

    /// One recipe as pretty JSON, for sharing or for `dlskit recipe run`.
    public func encoded() throws -> Data {
        try RecipeJSON.encoder.encode(self)
    }

    /// Reads one recipe. A recipe from a newer DLSKit is refused.
    public static func decode(_ data: Data) throws -> AnalysisRecipe {
        let recipe: AnalysisRecipe
        do {
            recipe = try RecipeJSON.decoder.decode(AnalysisRecipe.self, from: data)
        } catch {
            throw RecipeFileError.notARecipe
        }
        guard recipe.formatVersion >= 1 else {
            throw RecipeFileError.damaged("Unsupported recipe format version \(recipe.formatVersion).")
        }
        guard recipe.formatVersion <= currentFormatVersion else {
            throw RecipeFileError.newerVersion(recipe.formatVersion)
        }
        return recipe
    }
}

/// Where a step takes its record from.
public enum RecipeStepInput: String, Sendable, Hashable, Codable, CaseIterable {
    /// The record the recipe is applied to.
    case measurement
    /// The record the step before this one made from it, so a Mie conversion can
    /// convert the CONTIN distribution made one step earlier.
    case previousStep
}

/// One analysis in a recipe.
public struct RecipeStep: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var analysis: RecipeAnalysis
    public var input: RecipeStepInput

    public init(id: UUID = UUID(), _ analysis: RecipeAnalysis, input: RecipeStepInput = .measurement) {
        self.id = id
        self.analysis = analysis
        self.input = input
    }

    /// "CONTIN, General Purpose" or "Mie conversion of the previous step".
    public var summary: String {
        input == .previousStep ? "\(analysis.title) of the previous step" : analysis.title
    }
}

/// The analyses a recipe can run: DLSKit's analyzers with the options the app and
/// the `dlskit` command line offer.
public enum RecipeAnalysis: Sendable, Hashable, Codable {
    case cumulants(CumulantsStep)
    case contin(ContinStep)
    case mie(MieStep)
    case zeta

    public struct CumulantsStep: Sendable, Hashable, Codable {
        public enum Order: String, Sendable, Hashable, Codable, CaseIterable { case second, third }
        public enum Fit: String, Sendable, Hashable, Codable, CaseIterable {
            case nonlinear, logLinear

            public var displayName: String { self == .nonlinear ? "Nonlinear" : "Log-linear" }
        }

        public var order: Order
        public var fit: Fit

        public init(order: Order = .second, fit: Fit = .nonlinear) {
            self.order = order
            self.fit = fit
        }
    }

    public struct ContinStep: Sendable, Hashable, Codable {
        public var mode: ContinAnalyzer.Mode

        public init(mode: ContinAnalyzer.Mode = .generalPurpose) {
            self.mode = mode
        }
    }

    public struct MieStep: Sendable, Hashable, Codable {
        public enum Polarization: String, Sendable, Hashable, Codable, CaseIterable {
            case perpendicular, parallel, unpolarized

            public var displayName: String { rawValue.capitalized }
            var mie: MiePolarization {
                switch self {
                case .perpendicular: .perpendicular
                case .parallel: .parallel
                case .unpolarized: .unpolarized
                }
            }
        }

        public var polarization: Polarization

        public init(polarization: Polarization = .perpendicular) {
            self.polarization = polarization
        }
    }

    /// The analyzer that runs this step.
    public var analyzer: any MeasurementAnalyzer {
        switch self {
        case .cumulants(let step):
            var options = CumulantsOptions()
            options.order = step.order == .second ? .second : .third
            options.method = step.fit == .nonlinear ? .nonlinear : .logarithmic
            // The record keeps Z-average, PdI and intercept, not their bootstrap
            // uncertainty, so a batch skips the 200 resamples per record.
            options.bootstrapReplicates = 0
            return CumulantsAnalyzer(options: options)
        case .contin(let step):
            return ContinAnalyzer(mode: step.mode)
        case .mie(let step):
            return MieConversionAnalyzer(polarization: step.polarization.mie)
        case .zeta:
            return ZetaAnalyzer()
        }
    }

    /// The analyzer's name with the step's options, as a person reads it.
    public var title: String {
        // The Cumulants and Mie analyzers' names already say an order, fit or
        // polarization other than the default.
        analyzer.name
    }

    /// The record type this analysis reads.
    public var kind: MeasurementKind {
        if case .zeta = self { return .zeta }
        return .size
    }

    /// One of each, with the app's defaults, for an "Add Step" menu.
    public static let templates: [RecipeAnalysis] = [
        .cumulants(CumulantsStep()),
        .contin(ContinStep()),
        .mie(MieStep()),
        .zeta,
    ]
}

extension ContinAnalyzer.Mode: Codable {}

/// Where a re-analysis record came from when a recipe made it.
public struct RecipeProvenance: Sendable, Hashable, Codable {
    /// The recipe as it was when it ran.
    public var recipe: AnalysisRecipe
    /// `recipe.fingerprint`, kept so a record can be matched without recomputing it.
    public var fingerprint: String
    /// The step, counted from 0, that made the record.
    public var stepIndex: Int
    /// A hash of the entered settings the step used: the recipe's values over the
    /// record's Sample Settings. Results made after the Sample Settings changed get
    /// a different hash, so they are not pooled as replicates. The file's own
    /// values are left out: replicates of one sample differ slightly in measured
    /// temperature, and that must not split them. nil in records made before this
    /// was kept.
    public var settingsFingerprint: String?
    /// Shared by every record one run made, so they can be found and removed together.
    public var runID: UUID
    public var ranAt: Date

    public init(
        recipe: AnalysisRecipe,
        stepIndex: Int,
        settings: SampleProperties? = nil,
        settingsFingerprint: String? = nil,
        runID: UUID,
        ranAt: Date
    ) {
        self.recipe = recipe
        fingerprint = recipe.fingerprint
        self.stepIndex = stepIndex
        if let settingsFingerprint {
            self.settingsFingerprint = settingsFingerprint
        } else if let settings {
            if recipe.steps.indices.contains(stepIndex) {
                let analyzer = recipe.steps[stepIndex].analysis.analyzer
                self.settingsFingerprint = analyzer.relevantFingerprint(
                    for: settings,
                    settings: SampleSettingsResolver.analysisSettings(settings)
                )
            } else {
                self.settingsFingerprint = AnalysisRecipe.hash(settings)
            }
        } else {
            self.settingsFingerprint = nil
        }
        self.runID = runID
        self.ranAt = ranAt
    }

    /// "PS latex in water v3, step 2 of 3".
    public var summary: String {
        "\(recipe.name) v\(recipe.version), step \(stepIndex + 1) of \(recipe.steps.count)"
    }
}

public enum RecipeFileError: Error, LocalizedError, Equatable {
    case notARecipe
    case newerVersion(Int)
    case notALibrary
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notARecipe: "This file is not a DLSKit analysis recipe."
        case .newerVersion(let version): "This recipe was saved by a newer DLSKit (recipe format \(version)). Update DLSKit to use it."
        case .notALibrary: "This file is not a DLSKit recipe library."
        case .damaged(let detail): "The recipe library is damaged and could not be read (\(detail))."
        }
    }
}

/// Every saved recipe: the app's `Recipes.json` and the file `dlskit recipe` reads.
/// Recipes this build can't read (a newer format, a damaged entry) are kept as they
/// were and written back unchanged, so an older DLSKit never deletes them.
public struct RecipeLibraryFile: Sendable, Hashable {
    public static let formatName = "dlskit-recipes"
    public static let currentVersion = 1

    public var recipes: [AnalysisRecipe]
    /// Entries kept verbatim because this build can't read or run them.
    public var unreadable: [Data]

    public init(recipes: [AnalysisRecipe] = [], unreadable: [Data] = []) {
        self.recipes = recipes
        self.unreadable = unreadable
    }

    public func encoded() throws -> Data {
        var entries: [Any] = []
        for recipe in recipes {
            entries.append(try JSONSerialization.jsonObject(with: recipe.encoded()))
        }
        for data in unreadable {
            entries.append(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
        }
        let object: [String: Any] = ["format": Self.formatName, "version": Self.currentVersion, "recipes": entries]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public static func decode(_ data: Data) throws -> RecipeLibraryFile {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == formatName else {
            throw RecipeFileError.notALibrary
        }
        guard let version = object["version"] as? Int else {
            throw RecipeFileError.damaged("missing library version")
        }
        guard version >= 1 else {
            throw RecipeFileError.damaged("unsupported library version \(version)")
        }
        guard version <= currentVersion else {
            throw RecipeFileError.newerVersion(version)
        }
        guard let entries = object["recipes"] as? [Any] else { throw RecipeFileError.damaged("no recipe list") }
        var file = RecipeLibraryFile()
        for entry in entries {
            // A scalar (null, a string) is no recipe, but is kept like any other
            // unreadable entry; Foundation only serializes it as a fragment.
            let entryData = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .fragmentsAllowed])
            if let recipe = try? AnalysisRecipe.decode(entryData) {
                file.recipes.append(recipe)
            } else {
                file.unreadable.append(entryData)
            }
        }
        return file
    }

    /// Adds `recipe`, or replaces the saved one with its id. A replacement whose
    /// settings or steps changed gets the next version number.
    public mutating func save(_ recipe: AnalysisRecipe) {
        var recipe = recipe
        if let index = recipes.firstIndex(where: { $0.id == recipe.id }) {
            let old = recipes[index]
            if old.fingerprint != recipe.fingerprint {
                recipe.version = max(recipe.version, old.version + 1)
            }
            recipes[index] = recipe
        } else {
            recipes.append(recipe)
        }
    }

    /// Finds a recipe by id, exact name, or a name that matches ignoring case.
    /// Several matches are refused rather than guessed.
    public func recipe(named query: String) throws -> AnalysisRecipe {
        if let id = UUID(uuidString: query), let match = recipes.first(where: { $0.id == id }) { return match }
        let exact = recipes.filter { $0.name == query }
        if exact.count == 1 { return exact[0] }
        let loose = exact.isEmpty ? recipes.filter { $0.name.caseInsensitiveCompare(query) == .orderedSame } : exact
        if loose.count == 1 { return loose[0] }
        if loose.isEmpty { throw RecipeLookupError.notFound(query) }
        throw RecipeLookupError.ambiguous(query, loose.count)
    }

    /// Starting points offered by New Recipe: the app's defaults, with no sample
    /// settings filled in, so nothing about the solvent is assumed.
    public static let starterRecipes: [AnalysisRecipe] = [
        AnalysisRecipe(
            name: "Cumulants",
            notes: "Z-average, PdI and intercept refitted from each correlogram (ISO 22412).",
            steps: [RecipeStep(.cumulants(.init()))]
        ),
        AnalysisRecipe(
            name: "Size distribution",
            notes: "Cumulants, then the CONTIN-style intensity distribution and its Mie volume and number distributions. Fill in the material and dispersant before running.",
            steps: [
                RecipeStep(.cumulants(.init())),
                RecipeStep(.contin(.init())),
                RecipeStep(.mie(.init()), input: .previousStep),
            ]
        ),
        AnalysisRecipe(
            name: "Zeta potential",
            notes: "Zeta potential from each record's mobility with the model in the settings.",
            steps: [RecipeStep(.zeta)]
        ),
    ]
}

public enum RecipeLookupError: Error, LocalizedError, Equatable {
    case notFound(String)
    case ambiguous(String, Int)

    public var errorDescription: String? {
        switch self {
        case .notFound(let name): "No saved recipe is called \"\(name)\"."
        case .ambiguous(let name, let count): "\(count) saved recipes are called \"\(name)\". Use the recipe's id instead."
        }
    }
}

enum RecipeJSON {
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }
}
