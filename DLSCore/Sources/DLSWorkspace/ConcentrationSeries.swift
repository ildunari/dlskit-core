import DLSAnalysis
import Foundation

// A concentration for each record of a dilution or CMC-style series, the name
// parser that suggests them, and the series analysis over the fits in
// DLSAnalysis/ConcentrationAnalysis.swift. docs/concentration-series.md.

// MARK: Units

/// The concentration units a series accepts. Mass-per-volume and molar units are
/// never converted into each other: that needs a molar mass the record doesn't have.
public enum ConcentrationUnit: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case milligramsPerMilliliter = "mg/mL"
    case millimolar = "mM"
    case molar = "M"
    case percentWeightPerVolume = "% w/v"

    public var id: String { rawValue }
    public var symbol: String { rawValue }

    public enum Dimension: Sendable, Hashable {
        case massPerVolume, amountPerVolume
    }

    public var dimension: Dimension {
        switch self {
        case .milligramsPerMilliliter, .percentWeightPerVolume: .massPerVolume
        case .millimolar, .molar: .amountPerVolume
        }
    }

    /// The inverse unit kD is reported in: "mL/mg", "1/mM", "1/M", "1/(% w/v)".
    public var inverseSymbol: String {
        switch self {
        case .milligramsPerMilliliter: "mL/mg"
        case .millimolar: "1/mM"
        case .molar: "1/M"
        case .percentWeightPerVolume: "1/(% w/v)"
        }
    }

    /// Multiply a value in `self` by this to get it in `other`; nil across mass and
    /// molar units. 1 % w/v is 10 mg/mL; 1 M is 1000 mM.
    public func factor(to other: ConcentrationUnit) -> Double? {
        guard dimension == other.dimension else { return nil }
        func base(_ unit: ConcentrationUnit) -> Double {
            switch unit {
            case .milligramsPerMilliliter: 1
            case .percentWeightPerVolume: 10
            case .millimolar: 1
            case .molar: 1000
            }
        }
        return base(self) / base(other)
    }

    /// Reads "mg/mL", "mgmL", "mM", "M", "%", "% w/v" (as typed on a command line).
    public init?(text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        switch t {
        case "mM", "mmol/L", "mmol/l": self = .millimolar
        case "M", "mol/L", "mol/l": self = .molar
        default:
            switch t.lowercased().replacingOccurrences(of: " ", with: "") {
            case "mg/ml", "mgml", "mg_ml", "g/l": self = .milligramsPerMilliliter
            case "%", "%w/v", "%(w/v)", "w/v", "percent": self = .percentWeightPerVolume
            default: return nil
            }
        }
    }
}

// MARK: Entries

/// Whether a concentration is ready to use. Fits use only `.confirmed` entries.
public enum ConcentrationStatus: String, Sendable, Hashable, Codable {
    /// Read from the sample name by `ConcentrationNameParser`; shown as a suggestion until confirmed.
    case fromName
    /// Typed by the user, or a suggestion the user accepted.
    case confirmed
}

/// One record's concentration.
public struct ConcentrationEntry: Sendable, Hashable, Codable, Identifiable {
    public var recordID: DLSMeasurement.ID
    public var value: Double
    public var unit: ConcentrationUnit
    public var status: ConcentrationStatus
    /// The part of the sample name a suggestion was read from ("2.5_mgmL").
    public var matchedText: String?
    /// Why a suggestion may be wrong ("comma read as a decimal point").
    public var note: String?

    public var id: DLSMeasurement.ID { recordID }

    public init(recordID: DLSMeasurement.ID, value: Double, unit: ConcentrationUnit, status: ConcentrationStatus = .confirmed,
                matchedText: String? = nil, note: String? = nil) {
        self.recordID = recordID
        self.value = value
        self.unit = unit
        self.status = status
        self.matchedText = matchedText
        self.note = note
    }

    public var isConfirmed: Bool { status == .confirmed }
}

/// Concentrations for the records of a series, kept apart from the records and
/// their sample settings so it can be saved on its own. A plain value; the project
/// file can store it as JSON (`Codable`).
public struct ConcentrationSeries: Sendable, Hashable, Codable {
    public static let currentVersion = 1

    public var version: Int = ConcentrationSeries.currentVersion
    /// One entry per record, in the order they were added.
    public private(set) var entries: [ConcentrationEntry] = []

    public init(entries: [ConcentrationEntry] = []) {
        for entry in entries { set(entry) }
    }

    public var isEmpty: Bool { entries.isEmpty }

    public subscript(_ id: DLSMeasurement.ID) -> ConcentrationEntry? {
        entries.first { $0.recordID == id }
    }

    public var confirmedEntries: [ConcentrationEntry] { entries.filter(\.isConfirmed) }
    public var suggestedEntries: [ConcentrationEntry] { entries.filter { !$0.isConfirmed } }

    /// Adds or replaces the entry for its record.
    public mutating func set(_ entry: ConcentrationEntry) {
        if let index = entries.firstIndex(where: { $0.recordID == entry.recordID }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }

    /// A value the user typed: confirmed as it is.
    public mutating func setConcentration(_ value: Double, unit: ConcentrationUnit, for id: DLSMeasurement.ID) {
        set(ConcentrationEntry(recordID: id, value: value, unit: unit, status: .confirmed))
    }

    public mutating func remove(_ ids: some Sequence<DLSMeasurement.ID>) {
        let gone = Set(ids)
        entries.removeAll { gone.contains($0.recordID) }
    }

    /// Accepts the suggestions for `ids`. Returns how many changed.
    @discardableResult
    public mutating func confirm(_ ids: some Sequence<DLSMeasurement.ID>) -> Int {
        let wanted = Set(ids)
        var changed = 0
        for index in entries.indices where wanted.contains(entries[index].recordID) && !entries[index].isConfirmed {
            entries[index].status = .confirmed
            changed += 1
        }
        return changed
    }

    /// Accepts every suggestion: the explicit "Confirm all".
    @discardableResult
    public mutating func confirmAll() -> Int {
        confirm(entries.map(\.recordID))
    }

    /// Fills suggestions from the sample names of `measurements`, as `.fromName`.
    /// A record that already has an entry keeps it, unless `replacingSuggestions`
    /// and that entry is itself an unconfirmed suggestion. Confirmed entries are
    /// never touched. Returns the number of suggestions added or replaced.
    @discardableResult
    public mutating func suggestFromNames(_ measurements: [DLSMeasurement], replacingSuggestions: Bool = false) -> Int {
        let suggestions = ConcentrationNameParser.suggestions(for: measurements.map(\.sampleName))
        var count = 0
        for (m, suggestion) in zip(measurements, suggestions) {
            guard let suggestion else { continue }
            if let existing = self[m.id], existing.isConfirmed || !replacingSuggestions { continue }
            set(ConcentrationEntry(recordID: m.id, value: suggestion.value, unit: suggestion.unit, status: .fromName,
                                   matchedText: suggestion.matchedText, note: suggestion.note))
            count += 1
        }
        return count
    }
}

// MARK: Name parser

/// Suggests concentrations from sample names such as "DTAB_0.01M_NaCl_2.5_mgmL 1",
/// "SDS_0.015M_NaCl_1,4_mgmL 2", "F1_0.02mg/mL 1" or "DDM_2_10^-8_mgmL 1".
///
/// A suggestion is only that: names are free text, so every one is `.fromName`
/// until the user confirms it. Recognized: a number (with `.` or `,` as the decimal
/// mark, or `2e-8`), `10^-8`, or a mantissa joined to it (`2_10^-8`, `2x10^-8`),
/// followed by mg/mL (`mgmL`, `mg/mL`, `g/L`), mM (`mmol/L`), M (`mol/L`) or `%`
/// (`% w/v`). Other units (µM, µg/mL, v/v) are not read.
public enum ConcentrationNameParser {
    public struct Candidate: Sendable, Hashable {
        public var value: Double
        public var unit: ConcentrationUnit
        public var matchedText: String
        public var note: String?
    }

    // Swift Regex is not Sendable on every toolchain this builds with, so it is
    // compiled per call; names are short and series are small.
    private static func pattern() -> Regex<AnyRegexOutput> {
        // A number may not continue a word or another number ("F1", "C12", "10^-8").
        let prefix = #"(?:^|[^A-Za-z0-9.,^])"#
        let number = #"\d+(?:[.,]\d+)?"#
        let value = #"(?:(?<mant>\#(number))\s*[_x×*·]\s*10\s*\^\s*(?<exp1>[-−+]?\d+)|10\s*\^\s*(?<exp2>[-−+]?\d+)|(?<num>\#(number)(?:[eE][-+]?\d+)?))"#
        let unit = #"(?<unit>(?i:mg\s*/?\s*ml)|(?i:mmol\s*/\s*l)|mM|(?i:mol\s*/\s*l)|M|(?i:g\s*/\s*l)|%(?!\s*\(?\s*(?i:v\s*/\s*v))\s*(?:\(?\s*(?i:w\s*/\s*v)\s*\)?)?)"#
        return try! Regex(prefix + value + #"[\s_]*"# + unit + #"(?![A-Za-z])"#)
    }

    /// Every concentration-like token in `name`, left to right. A trailing replicate
    /// number is ignored.
    public static func candidates(in name: String) -> [Candidate] {
        candidates(inStem: ReplicateGrouping.parse(name).stem)
    }

    static func candidates(inStem stem: String) -> [Candidate] {
        var found: [Candidate] = []
        for match in stem.matches(of: pattern()) {
            func group(_ key: String) -> String? { match.output[key]?.substring.map(String.init) }
            var notes: [String] = []
            func decimal(_ text: String) -> Double? {
                if text.contains(",") { notes.append("comma read as a decimal point") }
                return Double(text.replacingOccurrences(of: ",", with: "."))
            }
            func exponent(_ text: String) -> Double? {
                Double(text.replacingOccurrences(of: "−", with: "-"))
            }
            let value: Double?
            if let mantissa = group("mant"), let exp = group("exp1") {
                guard let m = decimal(mantissa), let e = exponent(exp) else { continue }
                value = m * pow(10, e)
                notes.append("read \"\(mantissa)_10^\(exp)\" as \(mantissa) × 10^\(exp); check that \(mantissa) is not a label")
            } else if let exp = group("exp2") {
                value = exponent(exp).map { pow(10, $0) }
            } else if let text = group("num") {
                value = decimal(text)
            } else {
                value = nil
            }
            guard let value, value.isFinite, value >= 0, let unitText = group("unit"),
                  let unit = unit(from: unitText) else { continue }
            let text = String(stem[match.range]).trimmingCharacters(in: CharacterSet(charactersIn: " _-"))
            found.append(Candidate(value: value, unit: unit, matchedText: text, note: notes.isEmpty ? nil : notes.joined(separator: "; ")))
        }
        return found
    }

    private static func unit(from text: String) -> ConcentrationUnit? {
        let compact = text.replacingOccurrences(of: " ", with: "")
        if compact.hasPrefix("%") { return .percentWeightPerVolume }
        if compact == "mM" || compact.lowercased().hasPrefix("mmol") { return .millimolar }
        if compact == "M" || compact.lowercased().hasPrefix("mol") { return .molar }
        if compact.lowercased().hasPrefix("mg") || compact.lowercased().hasPrefix("g") { return .milligramsPerMilliliter }
        return nil
    }

    /// The suggestion for one name: its last concentration token, since a buffer or
    /// salt is usually named before the sample's own concentration
    /// ("DTAB_0.01M_NaCl_2.5_mgmL" → 2.5 mg/mL).
    public static func suggestion(for name: String) -> Candidate? {
        candidates(in: name).last
    }

    /// Suggestions for a series of names. When the names carry the same number of
    /// tokens in the same units and exactly one position changes across the series,
    /// that position is the concentration ("0.015M" salt stays, "0.8_mgmL" moves).
    /// Otherwise each name takes its last token.
    ///
    /// Before parsing, leading name tokens (split at `_` and spaces) that are the same
    /// in every name are set aside, so a shared label is not read as part of the
    /// concentration: in "DDM_2_10^-8_mgmL", "DDM_2_0,01_mgmL", … the "DDM_2_" is
    /// common, and the first reads as 10^-8 mg/mL, not 2 × 10^-8. If that leaves a
    /// name with nothing to read that had a concentration before, the whole names
    /// are parsed instead. A single name is parsed whole.
    public static func suggestions(for names: [String]) -> [Candidate?] {
        let stems = names.map { ReplicateGrouping.parse($0).stem }
        var all = stems.map { candidates(inStem: $0) }
        let trimmed = withoutSharedLeadingTokens(stems)
        if trimmed != stems {
            let reparsed = trimmed.map { candidates(inStem: $0) }
            if zip(all, reparsed).allSatisfy({ $0.isEmpty || !$1.isEmpty }) { all = reparsed }
        }
        let present = all.filter { !$0.isEmpty }
        if present.count > 1, let first = present.first, first.count > 1,
           present.allSatisfy({ $0.count == first.count && zip($0, first).allSatisfy { $0.unit == $1.unit } }) {
            let varying = (0..<first.count).filter { slot in Set(present.map { $0[slot].value }).count > 1 }
            if varying.count == 1 {
                let slot = varying[0]
                return all.map { $0.isEmpty ? nil : $0[slot] }
            }
        }
        return all.map(\.last)
    }

    /// Each name without the leading tokens every name shares, always keeping at
    /// least the last token. Names are returned unchanged when there are fewer than
    /// two, or nothing is shared.
    static func withoutSharedLeadingTokens(_ names: [String]) -> [String] {
        guard names.count > 1 else { return names }
        func isSeparator(_ c: Character) -> Bool { c == "_" || c.isWhitespace }
        let tokens = names.map { $0.split(whereSeparator: isSeparator) }
        guard let shortest = tokens.map(\.count).min(), shortest > 1 else { return names }
        var shared = 0
        while shared < shortest - 1, tokens.allSatisfy({ $0[shared] == tokens[0][shared] }) { shared += 1 }
        guard shared > 0 else { return names }
        // Cut each name just after its `shared`-th token.
        return zip(names, tokens).map { name, parts in
            String(name[parts[shared].startIndex...])
        }
    }
}

// MARK: Analysis

/// What a series is plotted and fitted against concentration.
public enum SeriesResponse: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// The derived count rate (kcps): the mean count rate divided by the
    /// attenuator's transmission, so records at different attenuator settings compare.
    case countRate
    /// The diffusion coefficient from the Z-average (µm²/s).
    case diffusion

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .countRate: "Derived count rate"
        case .diffusion: "Diffusion coefficient"
        }
    }
}

/// The quantity a fit actually used, with its unit.
public enum SeriesQuantity: String, Sendable, Hashable, Codable {
    case diffusion, zAverage, countRate

    public var title: String {
        switch self {
        case .diffusion: "D"
        case .zAverage: "Z-average"
        case .countRate: "Derived count rate"
        }
    }

    public var unit: String {
        switch self {
        case .diffusion: "µm²/s"
        case .zAverage: "d.nm"
        case .countRate: "kcps"
        }
    }
}

/// The independent records at one concentration and their statistics.
public struct ConcentrationLevel: Sendable, Hashable, Identifiable {
    /// In the series unit.
    public var concentration: Double
    public var recordIDs: [DLSMeasurement.ID]
    /// D in µm²/s from each record's Z-average, temperature and viscosity.
    public var diffusion: SummaryStatistics?
    public var zAverage: SummaryStatistics?
    /// The derived (attenuation-corrected) count rate in kcps.
    public var countRate: SummaryStatistics?
    /// The stored mean count rate in kcps, as measured at each record's attenuator.
    public var meanCountRate: SummaryStatistics?
    public var polydispersity: SummaryStatistics?
    public var temperature: SummaryStatistics?
    public var viscosity: SummaryStatistics?

    public var id: Double { concentration }

    public func statistics(_ quantity: SeriesQuantity) -> SummaryStatistics? {
        switch quantity {
        case .diffusion: diffusion
        case .zAverage: zAverage
        case .countRate: countRate
        }
    }
}

public struct ConcentrationSeriesOptions: Sendable, Hashable {
    /// The unit to fit in. nil takes the unit most confirmed entries use.
    public var unit: ConcentrationUnit?
    /// What the transition fit uses.
    public var response: SeriesResponse
    /// The dilute range for D(c) = D0(1 + kD c), in `unit`. nil fits every concentration.
    public var diluteRange: ClosedRange<Double>?
    public var transition: TransitionOptions

    public init(unit: ConcentrationUnit? = nil, response: SeriesResponse = .countRate,
                diluteRange: ClosedRange<Double>? = nil, transition: TransitionOptions = TransitionOptions()) {
        self.unit = unit
        self.response = response
        self.diluteRange = diluteRange
        self.transition = transition
    }
}

public struct ConcentrationSeriesResult: Sendable, Hashable {
    public struct Exclusion: Sendable, Hashable {
        public var recordID: DLSMeasurement.ID
        public var reason: String
    }

    public var unit: ConcentrationUnit
    public var levels: [ConcentrationLevel]
    public var excluded: [Exclusion]
    public var notes: [String]

    /// `.diffusion`, or `.zAverage` when a record has no viscosity or temperature.
    public var diluteQuantity: SeriesQuantity
    public var dilute: DiluteLinearFit?
    public var diluteError: String?
    /// The hydrodynamic diameter at infinite dilution: from D0 with the mean
    /// temperature and viscosity of the fitted records, or the fitted Z-average intercept.
    public var infiniteDilutionDiameterNanometers: Double?
    public var infiniteDilutionDiameterStandardError: Double?
    /// The temperature (°C) and viscosity (mPa·s) behind that diameter.
    public var referenceTemperatureCelsius: Double?
    public var referenceViscosityMillipascalSeconds: Double?

    public var transitionQuantity: SeriesQuantity
    public var transition: TransitionFit?
    public var transitionError: String?

    public var recordCount: Int { levels.reduce(0) { $0 + $1.recordIDs.count } }
}

public enum ConcentrationSeriesAnalysis {
    static let boltzmann = 1.380649e-23

    /// D in µm²/s from a diameter: D = kT / (3πηd).
    public static func diffusion(zAverageNanometers d: Double, temperatureCelsius t: Double, viscosityMillipascalSeconds eta: Double) -> Double? {
        guard d.isFinite, eta.isFinite, t.isFinite, d > 0, eta > 0, t > -273.15 else { return nil }
        let D = boltzmann * (t + 273.15) / (3 * .pi * eta * 1e-3 * d * 1e-9) * 1e12
        return D.isFinite && D > 0 ? D : nil
    }

    /// d in nm from D in µm²/s: the same Stokes–Einstein relation inverted.
    public static func diameter(diffusion D: Double, temperatureCelsius t: Double, viscosityMillipascalSeconds eta: Double) -> Double? {
        guard D.isFinite, eta.isFinite, t.isFinite, D > 0, eta > 0, t > -273.15 else { return nil }
        let d = boltzmann * (t + 273.15) / (3 * .pi * eta * 1e-3 * D * 1e-12) * 1e9
        return d.isFinite && d > 0 ? d : nil
    }

    /// Groups the confirmed records by concentration and runs both fits.
    ///
    /// Only independent measurements count: averages and re-analyses (including
    /// records edited in the Zetasizer software) repeat a measurement that is
    /// already there, so they are excluded with a reason, as are records with no
    /// confirmed concentration or one in a unit that can't be converted to `unit`.
    public static func analyze(
        _ series: ConcentrationSeries,
        in workspace: Workspace,
        recordIDs: [DLSMeasurement.ID]? = nil,
        options: ConcentrationSeriesOptions = ConcentrationSeriesOptions()
    ) -> ConcentrationSeriesResult {
        let ids = recordIDs ?? series.entries.map(\.recordID)
        var notes: [String] = []
        var excluded: [ConcentrationSeriesResult.Exclusion] = []
        var eligible: [(m: DLSMeasurement, entry: ConcentrationEntry)] = []
        for id in ids {
            guard let m = workspace[id: id] else { continue }
            func exclude(_ reason: String) { excluded.append(.init(recordID: id, reason: reason)) }
            if m.origin.isAverage { exclude("An average repeats records already counted."); continue }
            if let r = m.reanalysis { exclude("A re-analysis (\(r.method)) repeats a measurement already counted."); continue }
            guard m.kind == .size, m.size != nil else { exclude("Not a size record."); continue }
            guard let entry = series[id] else { exclude("No concentration entered."); continue }
            guard entry.isConfirmed else { exclude("Concentration suggested from the name, not confirmed."); continue }
            guard entry.value.isFinite, entry.value >= 0 else { exclude("Concentration is not a number of 0 or more."); continue }
            eligible.append((m, entry))
        }
        // The default unit comes only from records that can be fitted, so excluded
        // records (zeta, averages, …) never force a unit the size records can't use.
        let unit = options.unit ?? mostCommon(eligible.map(\.entry.unit)) ?? .milligramsPerMilliliter

        var included: [(m: DLSMeasurement, c: Double)] = []
        var converted = 0
        for (m, entry) in eligible {
            guard let factor = entry.unit.factor(to: unit) else {
                excluded.append(.init(recordID: m.id, reason: "Concentration in \(entry.unit.symbol), which can't be converted to \(unit.symbol) without a molar mass."))
                continue
            }
            if entry.unit == unit {
                included.append((m, entry.value))
            } else {
                // Round off the conversion's floating-point error (0.07 % w/v × 10 is
                // 0.7000000000000001 mg/mL), so a converted value lands on the same
                // level as the same concentration entered directly.
                converted += 1
                let value = entry.value * factor
                included.append((m, Double(String(format: "%.12g", value)) ?? value))
            }
        }
        if converted > 0 {
            notes.append("\(converted) concentration\(converted == 1 ? "" : "s") converted to \(unit.symbol).")
        }

        // Diffusion needs each record's temperature and viscosity.
        var diffusionByID: [DLSMeasurement.ID: Double] = [:]
        var temperatureByID: [DLSMeasurement.ID: Double] = [:]
        var viscosityByID: [DLSMeasurement.ID: Double] = [:]
        var missingViscosity = 0
        var missingZAverage = 0
        for (m, _) in included {
            let properties = workspace.effectiveProperties(of: m)
            // The level statistics report the effective values even when D can't be computed.
            if let t = properties.temperatureCelsius, t.isFinite { temperatureByID[m.id] = t }
            if let eta = properties.viscosityMillipascalSeconds, eta.isFinite, eta > 0 { viscosityByID[m.id] = eta }
            guard let z = m.size?.zAverageNanometers, z.isFinite, z > 0 else {
                missingZAverage += 1
                continue
            }
            guard let t = properties.temperatureCelsius, let eta = properties.viscosityMillipascalSeconds,
                  let d = diffusion(zAverageNanometers: z, temperatureCelsius: t, viscosityMillipascalSeconds: eta) else {
                missingViscosity += 1
                continue
            }
            diffusionByID[m.id] = d
        }
        let diffusionAvailable = missingViscosity == 0 && !diffusionByID.isEmpty
        if missingZAverage > 0 {
            notes.append("\(missingZAverage) record\(missingZAverage == 1 ? " has" : "s have") no Z-average, so \(missingZAverage == 1 ? "it is" : "they are") left out of the D and Z-average fits but still count in the count-rate fit.")
        }
        if missingViscosity > 0 {
            notes.append("\(missingViscosity) record\(missingViscosity == 1 ? " has" : "s have") no viscosity or temperature, so D can't be computed; the fits use the Z-average instead.")
        }

        var levels: [ConcentrationLevel] = []
        for c in Set(included.map(\.c)).sorted() {
            let members = included.filter { $0.c == c }.map(\.m)
            func stats(_ value: (DLSMeasurement) -> Double?) -> SummaryStatistics? {
                SummaryStatistics(members.compactMap(value))
            }
            levels.append(ConcentrationLevel(
                concentration: c,
                recordIDs: members.map(\.id),
                diffusion: diffusionAvailable ? stats { diffusionByID[$0.id] } : nil,
                zAverage: stats { $0.size?.zAverageNanometers.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } },
                countRate: stats { $0.size?.derivedCountRateKilocountsPerSecond },
                meanCountRate: stats { $0.size?.meanCountRateKilocountsPerSecond },
                polydispersity: stats { $0.size?.polydispersityIndex },
                temperature: stats { temperatureByID[$0.id] ?? $0.temperatureCelsius },
                viscosity: stats { viscosityByID[$0.id] }
            ))
        }

        // Dilute-range fit.
        let diluteQuantity: SeriesQuantity = diffusionAvailable ? .diffusion : .zAverage
        var result = ConcentrationSeriesResult(
            unit: unit, levels: levels, excluded: excluded, notes: notes,
            diluteQuantity: diluteQuantity, transitionQuantity: .countRate
        )
        let means = levels.compactMap { level -> ConcentrationMean? in
            guard let s = level.statistics(diluteQuantity) else { return nil }
            return ConcentrationMean(concentration: level.concentration, mean: s.mean, standardDeviation: s.standardDeviation, count: s.count)
        }
        do {
            let fit = try ConcentrationAnalysis.diluteFit(means, range: options.diluteRange)
            result.dilute = fit
            let fitted = levels.filter { fit.concentrationRange.contains($0.concentration) }
            if diluteQuantity == .diffusion {
                let ids = fitted.flatMap(\.recordIDs)
                let t = SummaryStatistics(ids.filter { diffusionByID[$0] != nil }.compactMap { temperatureByID[$0] })
                let eta = SummaryStatistics(ids.filter { diffusionByID[$0] != nil }.compactMap { viscosityByID[$0] })
                if fit.intercept <= 0 {
                    result.notes.append("D0 is not positive, so there is no diameter at infinite dilution: the range is probably not a dilute, linear regime.")
                }
                if let t, let eta, let d0 = diameter(diffusion: fit.intercept, temperatureCelsius: t.mean, viscosityMillipascalSeconds: eta.mean) {
                    result.infiniteDilutionDiameterNanometers = d0
                    result.infiniteDilutionDiameterStandardError = fit.interceptStandardError.map { d0 * $0 / fit.intercept }
                    result.referenceTemperatureCelsius = t.mean
                    result.referenceViscosityMillipascalSeconds = eta.mean
                    if t.maximum - t.minimum > 0.5 {
                        result.notes.append("The fitted records span \(Format.number(t.minimum, digits: 1))–\(Format.number(t.maximum, digits: 1)) °C; D depends on T/η, so part of the scatter is temperature.")
                    }
                }
            } else {
                if fit.intercept > 0 {
                    result.infiniteDilutionDiameterNanometers = fit.intercept
                    result.infiniteDilutionDiameterStandardError = fit.interceptStandardError
                } else {
                    result.notes.append("d0 is not positive, so there is no diameter at infinite dilution: the range is probably not a dilute, linear regime.")
                }
                result.notes.append("The dilute fit is of the Z-average, d(c) = d0(1 + k c); its k is not kD (to first order k ≈ −kD).")
            }
        } catch {
            result.diluteError = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }

        // Transition fit over every independent record.
        let transitionQuantity: SeriesQuantity = switch options.response {
        case .countRate: .countRate
        case .diffusion: diffusionAvailable ? .diffusion : .zAverage
        }
        result.transitionQuantity = transitionQuantity
        // The mean count rate depends on the attenuator, which the records don't carry,
        // so it never stands in for a missing derived rate.
        let missingDerived = included.filter { $0.m.size?.derivedCountRateKilocountsPerSecond?.isFinite != true }.count
        if transitionQuantity == .countRate, missingDerived > 0 {
            result.transitionError = "\(missingDerived) of \(included.count) records have no derived count rate. The mean count rate can't stand in, because it changes with the attenuator setting and the records don't say which attenuator they used. Fit D instead."
            return result
        }
        let observations = included.compactMap { item -> ConcentrationObservation? in
            let value: Double? = switch transitionQuantity {
            case .countRate: item.m.size?.derivedCountRateKilocountsPerSecond
            case .diffusion: diffusionByID[item.m.id]
            case .zAverage: item.m.size?.zAverageNanometers
            }
            // Same validity rule as the level statistics: a Z-average that is not finite
            // and positive was counted as missing above, so it is not fitted here either.
            guard let value, value.isFinite, transitionQuantity != .zAverage || value > 0 else { return nil }
            return ConcentrationObservation(concentration: item.c, value: value)
        }
        do {
            result.transition = try ConcentrationAnalysis.transition(observations, options: options.transition)
        } catch {
            result.transitionError = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        return result
    }

    private static func mostCommon(_ units: [ConcentrationUnit]) -> ConcentrationUnit? {
        var counts: [ConcentrationUnit: Int] = [:]
        for unit in units { counts[unit, default: 0] += 1 }
        // Ties go to the unit seen first.
        return units.first { counts[$0] == counts.values.max() }
    }
}
