import DLSAnalysis
import Foundation

// Edit Result (Figma 13, Edit Result sheet; Zetasizer manual p. 9-13 to 9-14):
// change the dispersant, material, viscosity, temperature or model of one size
// record and save the outcome as a new derived record with a comment. The original
// is never changed. A record with a verified correlogram is re-fitted; a record
// without one (a text export) has its stored sizes rescaled. Averages are never
// re-analysed. docs/edit-result.md describes the rules.

/// How Edit Result makes the new record.
public enum ResultEditModel: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// Re-fit the stored correlogram: cumulants for Z-average and PdI, the CONTIN-style
    /// fit in General Purpose for the intensity distribution, and Mie volume and
    /// number when the material is known.
    case generalPurpose
    /// The same with the CONTIN fit in Multiple Narrow Modes.
    case multipleNarrowModes
    /// No correlogram to fit: the stored sizes are scaled to the new temperature,
    /// viscosity and refractive index through the Stokes–Einstein relation.
    case rescale

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .generalPurpose: ContinAnalyzer.Mode.generalPurpose.displayName
        case .multipleNarrowModes: ContinAnalyzer.Mode.multipleNarrowModes.displayName
        case .rescale: "Rescale stored sizes"
        }
    }

    var continMode: ContinAnalyzer.Mode? {
        switch self {
        case .generalPurpose: .generalPurpose
        case .multipleNarrowModes: .multipleNarrowModes
        case .rescale: nil
        }
    }

    /// The `Reanalysis.method` of a record this model made.
    public var methodName: String {
        switch self {
        case .generalPurpose, .multipleNarrowModes: "Edit Result, \(displayName)"
        case .rescale: "Edit Result, rescaled"
        }
    }
}

/// The dispersant the sheet's Dispersant menu chose.
public enum ResultEditDispersant: String, Sendable, Hashable, Codable {
    /// The record's own dispersant and values (Sample Settings over the file's).
    case asRecorded
    /// Water: refractive index 1.330 and water's viscosity at the new temperature.
    case water
}

/// What the Edit Result sheet changes. `settings` holds only what was typed or
/// chosen in the sheet; a nil field keeps the record's value.
public struct ResultEdit: Sendable, Hashable, Codable {
    public var settings: SampleProperties
    public var dispersant: ResultEditDispersant
    public var model: ResultEditModel
    /// The user's note, put first in the new record's comment.
    public var comment: String

    public init(
        settings: SampleProperties = SampleProperties(),
        dispersant: ResultEditDispersant = .asRecorded,
        model: ResultEditModel,
        comment: String = ""
    ) {
        self.settings = settings
        self.dispersant = dispersant
        self.model = model
        self.comment = comment
    }
}

/// Kept on a record Edit Result made (`Reanalysis.edit`), as `RecipeProvenance` is
/// kept on a recipe's results.
public struct ResultEditProvenance: Sendable, Hashable, Codable {
    public var model: ResultEditModel
    /// The entered values the record was made with: the sheet's changes over the
    /// record's Sample Settings. The file's values and water's reference values are
    /// left out, like a recipe's settings.
    public var settings: SampleProperties
    /// A hash of `settings`. Edits with other values get another hash, so they are
    /// not pooled as replicates.
    public var settingsFingerprint: String
    public var editedAt: Date

    public init(model: ResultEditModel, settings: SampleProperties, editedAt: Date) {
        self.model = model
        self.settings = settings
        var relevant = settings
        relevant.fitStartLagMicroseconds = nil
        relevant.fitEndLagMicroseconds = nil
        relevant.pH = nil
        relevant.flowRateMillilitersPerMinute = nil
        settingsFingerprint = "v2:\(AnalysisRecipe.hash(relevant))"
        self.editedAt = editedAt
    }
}

/// Whether Edit Result can work on a record, and how.
public enum ResultEditAvailability: Sendable, Hashable {
    /// The record has a verified correlogram: a full re-fit.
    case refit
    /// No correlogram to fit, but stored sizes to rescale.
    case rescale
    /// Edit Result does not apply; the reason is plain text.
    case unavailable(String)

    public var isAvailable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    /// The models the sheet's Model menu offers.
    public var models: [ResultEditModel] {
        switch self {
        case .refit: [.generalPurpose, .multipleNarrowModes]
        case .rescale: [.rescale]
        case .unavailable: []
        }
    }
}

public enum ResultEditError: Error, Equatable, Sendable {
    case unavailable(String)
    case modelNotAvailable(ResultEditModel)
    case invalidValue(String)
    /// Values the new record needs that neither the sheet, the Sample Settings nor
    /// the file gives. Nothing is assumed in their place.
    case missingInputs([SampleSetting])
    /// Values the stored sizes were computed with that the file doesn't store, so
    /// they can't be rescaled.
    case recordedInputsUnknown([SampleSetting])
    case invalidSizeRange(String)
}

extension ResultEditError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .modelNotAvailable(let model): "\(model.displayName) is not available for this record."
        case .invalidValue(let problem): problem
        case .missingInputs(let settings):
            "The new result needs the \(ResultEditor.andList(settings.map(\.longName))). Enter \(settings.count == 1 ? "it" : "them") above."
        case .recordedInputsUnknown(let settings):
            "The file doesn't store the \(ResultEditor.andList(settings.map(\.longName))) its sizes were computed with, so they can't be rescaled."
        case .invalidSizeRange(let problem): problem
        }
    }
}

/// One setting the edit changes, for the sheet's "was" notes and the comment.
public struct ResultEditChange: Sendable, Hashable, Identifiable {
    public var setting: SampleSetting
    /// The record's value before the edit (Sample Settings over the file's, plus
    /// water's reference values), in stored units.
    public var before: Double?
    public var after: Double?

    public var id: SampleSetting { setting }

    /// "viscosity 0.8872 → 0.95 mPa·s".
    public var text: String {
        func shown(_ value: Double?) -> String {
            value.map { String(format: "%.5g", $0 * setting.displayScale) } ?? "not set"
        }
        let unit = setting.unit.isEmpty ? "" : " \(setting.unit)"
        return "\(setting.longName) \(shown(before)) → \(shown(after))\(unit)"
    }
}

/// One row of the sheet's preview: a stored result before and after the edit.
public struct ResultEditComparison: Sendable, Hashable, Identifiable {
    public var title: String
    public var unit: String
    public var before: Double?
    public var after: Double?

    public var id: String { title }
}

/// Makes Edit Result's new record from one record, its Sample Settings and the
/// sheet's changes. Nothing is changed: the caller appends the result
/// (`Workspace.addEditedResult`).
public enum ResultEditor {
    /// A cumulants analyzer without the bootstrap, for the sheet's live preview. The
    /// bootstrap adds uncertainty only, so Z-average and PdI are the same.
    public static var previewCumulants: CumulantsAnalyzer {
        var options = CumulantsOptions()
        options.bootstrapReplicates = 0
        return CumulantsAnalyzer(options: options)
    }

    // MARK: What applies

    public static func availability(of measurement: DLSMeasurement) -> ResultEditAvailability {
        // Vendor and DLSKit averages alike: an average's curve belongs to one member.
        if measurement.origin.isAverage {
            return .unavailable("Averages are not re-analysed. Edit the records the average was made from.")
        }
        guard measurement.kind == .size else {
            return .unavailable("Edit Result works on size records. A zeta record is recalculated under Zeta Potential in the Analysis tab.")
        }
        if let correlogram = measurement.correlogram, !correlogram.values.isEmpty, correlogram.isValidated {
            return .refit
        }
        if hasStoredSizes(measurement) { return .rescale }
        return .unavailable("This record has no correlogram to fit and no stored sizes to rescale.")
    }

    static func hasStoredSizes(_ measurement: DLSMeasurement) -> Bool {
        measurement.size?.zAverageNanometers != nil
            || measurement.size?.intensityPeaks.isEmpty == false
            || measurement.distribution?.diametersNanometers.isEmpty == false
    }

    // MARK: Values

    /// The values around one edit.
    public struct Properties: Sendable, Hashable {
        /// What the stored results were computed with: the file's values (plus
        /// water's reference values). Rescaling starts from these.
        public var recorded: SampleProperties
        /// The record's values before the edit: Sample Settings over the file's.
        public var before: SampleProperties
        /// The values the new record is analysed with.
        public var after: SampleProperties
        /// The entered values: the sheet's changes over the Sample Settings.
        public var entered: SampleProperties
        /// What the new record stores as its own: the entered values over the
        /// file's, without water's reference layer.
        public var carried: SampleProperties
    }

    public static func properties(
        of measurement: DLSMeasurement,
        userSettings: SampleProperties,
        edit: ResultEdit
    ) -> Properties {
        let entered = enteredSettings(of: measurement, userSettings: userSettings, edit: edit)
        return Properties(
            recorded: SampleSettingsResolver.effective(measurement, override: SampleProperties()),
            before: SampleSettingsResolver.effective(measurement, override: userSettings),
            after: SampleSettingsResolver.effective(measurement, override: entered),
            entered: entered,
            carried: entered.overlaid(on: measurement.storedProperties)
        )
    }

    /// The sheet's changes over the Sample Settings, with Water applied when the
    /// Dispersant menu chose it.
    static func enteredSettings(of measurement: DLSMeasurement, userSettings: SampleProperties, edit: ResultEdit) -> SampleProperties {
        var entered = edit.settings.overlaid(on: userSettings)
        guard edit.dispersant == .water else { return entered }
        entered.dispersantName = "Water"
        if edit.settings.dispersantRefractiveIndex == nil {
            entered.dispersantRefractiveIndex = WaterProperties.refractiveIndex
        }
        // A viscosity entered or stored for the old dispersant would outrank water's
        // reference values, so water's value at the new temperature is entered in
        // its place. Without one the resolver supplies water's value and nothing is
        // stored, so it follows a later temperature edit.
        if edit.settings.viscosityMillipascalSeconds == nil, competingViscosity(measurement, userSettings) != nil {
            let temperature = entered.temperatureCelsius ?? measurement.storedProperties.temperatureCelsius
            entered.viscosityMillipascalSeconds = temperature.flatMap {
                SampleSettingsResolver.water(at: $0)?.viscosityMillipascalSeconds
            }
        }
        return entered
    }

    private static func competingViscosity(_ measurement: DLSMeasurement, _ userSettings: SampleProperties) -> Double? {
        userSettings.viscosityMillipascalSeconds ?? measurement.storedProperties.viscosityMillipascalSeconds
    }

    /// The temperature, viscosity and dispersant refractive index the new record
    /// still lacks. Both models need all three; none is assumed.
    public static func missingInputs(
        of measurement: DLSMeasurement,
        userSettings: SampleProperties,
        edit: ResultEdit
    ) -> [SampleSetting] {
        let after = properties(of: measurement, userSettings: userSettings, edit: edit).after
        var missing = SampleSettingsResolver.missingContinInputs(after)
        // Water was chosen over another liquid's viscosity, but water's table doesn't
        // cover this temperature: the old liquid's value must not stand in.
        if edit.dispersant == .water, edit.settings.viscosityMillipascalSeconds == nil,
           competingViscosity(measurement, userSettings) != nil,
           enteredSettings(of: measurement, userSettings: userSettings, edit: edit).viscosityMillipascalSeconds == nil,
           !missing.contains(.viscosity) {
            missing.append(.viscosity)
        }
        return missing
    }

    /// The values the stored sizes were computed with that the file lacks. Only a
    /// rescale needs them.
    public static func unknownRecordedInputs(of measurement: DLSMeasurement) -> [SampleSetting] {
        SampleSettingsResolver.missingContinInputs(SampleSettingsResolver.effective(measurement, override: SampleProperties()))
    }

    /// Everything that stops `edit` from being saved, in plain words. Empty when it can.
    public static func problems(
        of measurement: DLSMeasurement,
        userSettings: SampleProperties,
        edit: ResultEdit
    ) -> [String] {
        do {
            try check(measurement, userSettings: userSettings, edit: edit)
            return []
        } catch {
            return [(error as? LocalizedError)?.errorDescription ?? String(describing: error)]
        }
    }

    private static func check(_ measurement: DLSMeasurement, userSettings: SampleProperties, edit: ResultEdit) throws {
        let applies = Self.availability(of: measurement)
        if case .unavailable(let reason) = applies { throw ResultEditError.unavailable(reason) }
        guard applies.models.contains(edit.model) else { throw ResultEditError.modelNotAvailable(edit.model) }
        for setting in SampleSetting.allCases {
            if let value = edit.settings[keyPath: setting.keyPath], let problem = setting.problem(with: value) {
                throw ResultEditError.invalidValue("\(setting.longName.prefix(1).uppercased() + setting.longName.dropFirst()): \(problem)")
            }
        }
        let missing = missingInputs(of: measurement, userSettings: userSettings, edit: edit)
        guard missing.isEmpty else { throw ResultEditError.missingInputs(missing) }
        if edit.model == .rescale {
            let unknown = unknownRecordedInputs(of: measurement)
            guard unknown.isEmpty else { throw ResultEditError.recordedInputsUnknown(unknown) }
        } else if let problem = SampleSettingsResolver.sizeRangeProblem(properties(of: measurement, userSettings: userSettings, edit: edit).after) {
            throw ResultEditError.invalidSizeRange(problem)
        }
    }

    // MARK: Explaining

    /// The settings the edit changes, in sheet order.
    public static func changes(
        of measurement: DLSMeasurement,
        userSettings: SampleProperties,
        edit: ResultEdit
    ) -> [ResultEditChange] {
        let p = properties(of: measurement, userSettings: userSettings, edit: edit)
        let shown: [SampleSetting] = [.temperature, .viscosity, .dispersantRefractiveIndex, .materialRefractiveIndex, .materialAbsorption]
        return shown.compactMap { setting in
            let before = p.before[keyPath: setting.keyPath]
            let after = p.after[keyPath: setting.keyPath]
            guard !same(before, after) else { return nil }
            return ResultEditChange(setting: setting, before: before, after: after)
        }
    }

    /// Where the record's value of `setting` comes from before the edit: "entered"
    /// (Sample Settings), "file" or "water table"; nil when it has none.
    public static func source(of setting: SampleSetting, in measurement: DLSMeasurement, userSettings: SampleProperties) -> String? {
        if userSettings[keyPath: setting.keyPath] != nil { return "entered" }
        if measurement.storedProperties[keyPath: setting.keyPath] != nil { return "file" }
        if SampleSettingsResolver.waterReference(measurement, override: userSettings)?[keyPath: setting.keyPath] != nil {
            return "water table"
        }
        return nil
    }

    /// Notes the sheet shows under its fields.
    public static func notes(
        of measurement: DLSMeasurement,
        userSettings: SampleProperties,
        edit: ResultEdit
    ) -> [String] {
        let p = properties(of: measurement, userSettings: userSettings, edit: edit)
        var notes: [String] = []
        // A file's viscosity belongs to the file's temperature; a new temperature
        // doesn't change it.
        let stored = measurement.storedProperties
        if edit.dispersant == .asRecorded, p.entered.viscosityMillipascalSeconds == nil,
           stored.viscosityMillipascalSeconds != nil,
           let measured = stored.temperatureCelsius, let new = p.after.temperatureCelsius, abs(new - measured) > 0.05 {
            notes.append("The viscosity is still the file's value at \(format(measured)) °C. Enter it for \(format(new)) °C, or choose Water to use water's viscosity at \(format(new)) °C.")
        }
        return notes
    }

    /// The preview rows: Z-average, peak 1 and PdI of the original and the edited record.
    public static func comparison(original: DLSMeasurement, edited: DLSMeasurement) -> [ResultEditComparison] {
        let rows = [
            ResultEditComparison(
                title: "Z-Average", unit: "d.nm",
                before: original.size?.zAverageNanometers, after: edited.size?.zAverageNanometers
            ),
            ResultEditComparison(
                title: "Peak 1", unit: "d.nm",
                before: original.size?.intensityPeaks.first?.meanNanometers,
                after: edited.size?.intensityPeaks.first?.meanNanometers
            ),
            ResultEditComparison(
                title: "PdI", unit: "",
                before: original.size?.polydispersityIndex, after: edited.size?.polydispersityIndex
            ),
        ]
        return rows.filter { $0.before != nil || $0.after != nil }
    }

    // MARK: Making the record

    /// The new record's name: "PLGA-3 run 1 (re-fit)" or "(rescaled)".
    public static func newName(for measurement: DLSMeasurement, model: ResultEditModel) -> String {
        "\(measurement.displayName) (\(model == .rescale ? "rescaled" : "re-fit"))"
    }

    /// The new record. Throws the first of `problems` when the edit can't be made.
    /// `cumulants` is the fit for Z-average and PdI; the sheet's preview passes
    /// `previewCumulants`.
    public static func make(
        of measurement: DLSMeasurement,
        userSettings: SampleProperties = SampleProperties(),
        edit: ResultEdit,
        cumulants: CumulantsAnalyzer = CumulantsAnalyzer(),
        editedAt: Date = Date()
    ) throws -> DLSMeasurement {
        try check(measurement, userSettings: userSettings, edit: edit)
        let p = properties(of: measurement, userSettings: userSettings, edit: edit)
        let settings = SampleSettingsResolver.analysisSettings(p.after)

        let made: Made
        if let mode = edit.model.continMode {
            made = try refit(measurement, mode: mode, settings: settings, after: p.after, cumulants: cumulants)
        } else {
            made = try rescale(measurement, properties: p, settings: settings)
        }
        var record = made.record
        let notes = made.notes

        record.displayName = newName(for: measurement, model: edit.model)
        // check() made sure the temperature is known, so it is never an assumed 25 °C.
        record.temperatureCelsius = p.after.temperatureCelsius
        // As `Workspace.reanalysis`: the record keeps the entered values over the
        // file's, without water's reference layer, so water's viscosity is not frozen
        // onto it. The temperature lives on the record itself, and a fit range
        // belongs to the record it was chosen on.
        var carried = p.carried
        carried.temperatureCelsius = nil
        carried.fitStartLagMicroseconds = nil
        carried.fitEndLagMicroseconds = nil
        record.sampleProperties = carried
        record.reanalysis = Reanalysis(
            originalID: measurement.id,
            method: edit.model.methodName,
            edit: ResultEditProvenance(model: edit.model, settings: p.entered, editedAt: editedAt),
            algorithmVersion: "edit-1",
            softwareVersion: DLSWorkspaceVersion.current
        )

        var lines: [String] = []
        let note = edit.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { lines.append(note) }
        var changed = changes(of: measurement, userSettings: userSettings, edit: edit).map(\.text)
        if p.before.dispersantName != p.after.dispersantName {
            changed.insert("dispersant \(p.before.dispersantName ?? "not named") → \(p.after.dispersantName ?? "not named")", at: 0)
        }
        if p.before.materialName != p.after.materialName {
            changed.append("material \(p.before.materialName ?? "not named") → \(p.after.materialName ?? "not named")")
        }
        let summary = changed.isEmpty ? "No settings changed." : "Changed: \(changed.joined(separator: "; "))."
        lines.append("Edit Result of \(measurement.displayName), \(edit.model.displayName). \(summary)")
        lines += notes
        record.comment = lines.joined(separator: "\n")
        return record
    }

    /// A new record and the notes on how it was made.
    private typealias Made = (record: DLSMeasurement, notes: [String])

    /// Cumulants for Z-average, PdI and intercept; CONTIN for the intensity
    /// distribution and peaks; Mie for volume and number when the material is known.
    private static func refit(
        _ measurement: DLSMeasurement,
        mode: ContinAnalyzer.Mode,
        settings: AnalysisSettings,
        after: SampleProperties,
        cumulants: CumulantsAnalyzer
    ) throws -> Made {
        var record = try cumulants.reanalyze(measurement, settings: settings)
        let contin = try ContinAnalyzer(mode: mode).reanalyze(measurement, settings: settings)
        record.distribution = contin.distribution
        var size = record.size ?? SizeResults()
        size.intensityPeaks = contin.size?.intensityPeaks ?? []
        size.volumePeaks = []
        size.numberPeaks = []
        record.size = size

        var notes = [
            "Z-average, PdI and intercept from a cumulants fit, intensity distribution and peaks from a CONTIN \(mode.displayName) fit, both of the stored correlogram."
        ]
        if let comment = record.comment { notes.append(comment) }
        // The CONTIN comment's first line speaks of stored Z-average and PdI, which
        // this record replaced; its inputs and warnings still apply.
        notes += (contin.comment ?? "").split(separator: "\n").dropFirst().map(String.init)
        try addMie(to: &record, settings: settings, after: after, notes: &notes)
        return (record, notes)
    }

    /// Scales the stored sizes by the Stokes–Einstein ratio of the new values to the
    /// recorded ones. PdI, intercept and count rates stay as stored.
    private static func rescale(
        _ measurement: DLSMeasurement,
        properties p: Properties,
        settings: AnalysisSettings
    ) throws -> Made {
        guard let factor = rescaleFactor(from: p.recorded, to: p.after) else {
            throw ResultEditError.recordedInputsUnknown(unknownRecordedInputs(of: measurement))
        }
        var record = measurement
        record.id = UUID()
        func scaled(_ peaks: [SizeResults.Peak]) -> [SizeResults.Peak] {
            peaks.map {
                SizeResults.Peak(meanNanometers: $0.meanNanometers * factor, areaPercent: $0.areaPercent, widthNanometers: $0.widthNanometers.map { $0 * factor })
            }
        }
        if var size = record.size {
            size.zAverageNanometers = size.zAverageNanometers.map { $0 * factor }
            size.intensityPeaks = scaled(size.intensityPeaks)
            size.volumePeaks = scaled(size.volumePeaks)
            size.numberPeaks = scaled(size.numberPeaks)
            record.size = size
        }
        if var distribution = record.distribution {
            distribution.diametersNanometers = distribution.diametersNanometers.map { $0 * factor }
            record.distribution = distribution
        }
        var notes = [
            String(format: "No correlogram to fit: stored sizes multiplied by %.4f for the new temperature, viscosity and refractive index (Stokes–Einstein). PdI, intercept and count rates are the stored values.", factor),
        ]
        // The instrument's volume and number used its own sizes and optics. When
        // either changed they no longer describe the record: Mie redoes them, or
        // they are left out.
        let hasVolumeNumber = record.distribution?.volumePercent != nil || record.distribution?.numberPercent != nil
            || record.size?.volumePeaks.isEmpty == false || record.size?.numberPeaks.isEmpty == false
        let changed = abs(factor - 1) > 1e-9 || !p.after.hasSameMieOptics(as: p.recorded)
        if changed {
            let hasIntensity = record.distribution?.intensityPercent?.contains(where: { $0 > 0 }) == true
            if hasIntensity, SampleSettingsResolver.missingMieInputs(p.after).isEmpty {
                try addMie(to: &record, settings: settings, after: p.after, notes: &notes)
            } else if hasVolumeNumber {
                record.distribution?.volumePercent = nil
                record.distribution?.numberPercent = nil
                record.size?.volumePeaks = []
                record.size?.numberPeaks = []
                notes.append("The stored volume and number were left out: they belong to the old sizes and optics.")
            }
        }
        return (record, notes)
    }

    /// Volume and number from the record's intensity distribution, or a note naming
    /// the inputs Mie still needs.
    private static func addMie(
        to record: inout DLSMeasurement,
        settings: AnalysisSettings,
        after: SampleProperties,
        notes: inout [String]
    ) throws {
        let missing = SampleSettingsResolver.missingMieInputs(after)
        guard missing.isEmpty else {
            notes.append("No volume or number: they need the \(andList(missing.map(\.longName))).")
            return
        }
        let converted = try MieConversionAnalyzer().reanalyze(record, settings: settings)
        record.distribution = converted.distribution
        record.size?.volumePeaks = converted.size?.volumePeaks ?? []
        record.size?.numberPeaks = converted.size?.numberPeaks ?? []
        if let comment = converted.comment { notes.append(comment) }
    }

    /// The factor that turns sizes computed with `recorded` into sizes for `new`:
    /// d = kT q² / (3πηΓ), so d scales with T·q²/η at a fixed decay rate Γ. nil when
    /// a temperature, viscosity or refractive index is missing on either side. A
    /// wavelength or angle neither side gives is 633 nm and 173° on both, which
    /// cancels.
    public static func rescaleFactor(from recorded: SampleProperties, to new: SampleProperties) -> Double? {
        guard let t0 = recorded.temperatureCelsius, let t1 = new.temperatureCelsius,
              let eta0 = recorded.viscosityMillipascalSeconds, let eta1 = new.viscosityMillipascalSeconds,
              let n0 = recorded.dispersantRefractiveIndex, let n1 = new.dispersantRefractiveIndex,
              t0 > -273.15, t1 > -273.15, eta0 > 0, eta1 > 0, n0 > 0, n1 > 0 else { return nil }
        func q(_ index: Double, _ p: SampleProperties) -> Double {
            let wavelength = p.wavelengthNanometers ?? 633
            let angle = (p.scatteringAngleDegrees ?? 173) * Double.pi / 180
            return 4 * Double.pi * index / wavelength * sin(angle / 2)
        }
        let q0 = q(n0, recorded), q1 = q(n1, new)
        guard q0 > 0, q1 > 0 else { return nil }
        return (t1 + 273.15) / (t0 + 273.15) * (eta0 / eta1) * (q1 * q1) / (q0 * q0)
    }

    // MARK: Helpers

    static func same(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a - b) <= 1e-9 * max(1, abs(a), abs(b))
        default: false
        }
    }

    static func format(_ value: Double) -> String {
        String(format: "%.5g", value)
    }

    /// "a", "a and b", "a, b and c".
    static func andList(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }
}

extension Workspace {
    /// Makes Edit Result's record for `id` with its Sample Settings and appends it.
    /// The original stays as it was. Returns nil when `id` is not in the workspace.
    @discardableResult
    public mutating func addEditedResult(of id: DLSMeasurement.ID, edit: ResultEdit) throws -> DLSMeasurement? {
        guard let measurement = self[id: id] else { return nil }
        let result = try ResultEditor.make(of: measurement, userSettings: sampleSettings(for: id), edit: edit)
        add([result])
        return result
    }
}

extension DLSMeasurement {
    /// The CONTIN mode behind this record's distribution: the mode that fitted
    /// it (Multiple Narrow Modes also through Edit Result); General
    /// Purpose otherwise.
    public var continMode: ContinAnalyzer.Mode {
        if let mode = ContinAnalyzer.Mode(reanalysisMethod: reanalysis?.method) { return mode }
        if reanalysis?.edit?.model == .multipleNarrowModes { return .multipleNarrowModes }
        return .generalPurpose
    }
}
