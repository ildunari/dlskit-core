import Foundation

/// A batch report built from the Quality Report's review (`BatchReview`): what was
/// measured, which records count and why the others don't, each set's result with
/// its independent n, the conditions and where each value came from, every finding
/// with a next check, and what could not be assessed. Everything shown is derived
/// from typed results, so the prose is the same every time for the same workspace.
///
/// `json()` is the machine-readable evidence; `html()` renders the same values as
/// one self-contained page (no fonts, scripts or images from the network). The
/// report never changes the workspace, and redaction only changes the copy written.
public struct BatchReport: Sendable, Hashable, Codable {
    public static let format = "dlskit-batch-report"
    public static let formatVersion = 1

    public struct Options: Sendable, Hashable {
        public var title: String
        public var generatedAt: Date
        /// The app or CLI version that wrote the report.
        public var software: String?
        /// Replace sample names, display names and file names with neutral labels.
        public var redactsNames: Bool

        public init(title: String = "Batch report", generatedAt: Date = Date(), software: String? = nil, redactsNames: Bool = false) {
            self.title = title
            self.generatedAt = generatedAt
            self.software = software
            self.redactsNames = redactsNames
        }
    }

    public struct Totals: Sendable, Hashable, Codable {
        /// Sets that have at least one measured record.
        public var sets: Int
        /// Measured records, duplicates left out: the "before review" count.
        public var measured: Int
        public var counted: Int
        public var excluded: Int
        public var duplicates: Int
        /// Averages and re-analyses listed with a set but never counted.
        public var related: Int
    }

    /// One statistic over a set's records, with the text the page shows.
    public struct Statistic: Sendable, Hashable, Codable {
        public var quantity: String
        public var unit: String
        /// What the number is: how it was weighted and where it came from.
        public var basis: String
        public var n: Int
        public var mean: Double
        public var standardDeviation: Double?
        public var relativeStandardDeviationPercent: Double?
        public var median: Double?
        /// "123.4 ± 2.1 d.nm", rounded as the page shows it.
        public var text: String
    }

    /// A finding, written as observation then the check that would tell the
    /// possible causes apart.
    public struct Finding: Sendable, Hashable, Codable {
        public var id: String
        public var severity: String
        public var title: String
        public var observation: String
        public var nextCheck: String?
    }

    /// One sample or optics setting across a set's counted records.
    public struct Condition: Sendable, Hashable, Codable {
        public var setting: String
        public var unit: String
        /// Each distinct value with where it came from, in record order. More than
        /// one value means the repeats were not measured under the same conditions.
        public var entries: [ConditionEntry]

        /// The distinct values given, as shown.
        public var values: [String] { entries.compactMap(\.value) }
    }

    /// One value of a condition and its sources: "file", "entered", "re-analysis
    /// settings", "water reference value", or "not given" (with no value).
    public struct ConditionEntry: Sendable, Hashable, Codable {
        public var value: String?
        public var sources: [String]
    }

    public struct Value: Sendable, Hashable, Codable {
        public var quantity: String
        public var unit: String
        public var value: Double
        public var text: String
    }

    public struct Record: Sendable, Hashable, Codable {
        public var id: String
        public var name: String
        public var file: String
        public var record: String
        public var measuredAt: String?
        public var counted: Bool
        public var notCountedBecause: String?
        public var verdict: String
        /// Where the stored results came from: the instrument, a re-analysis, a recipe.
        public var resultSource: String
        public var values: [Value]
        public var findings: [Finding]
        public var notAssessed: [String]
        public var note: String?
    }

    public struct Related: Sendable, Hashable, Codable {
        public var id: String
        public var name: String
        public var file: String
        public var record: String
        public var resultSource: String
        public var reason: String
    }

    public struct SampleSet: Sendable, Hashable, Codable {
        public var id: String
        public var name: String
        public var type: String
        public var verdict: String
        public var counted: Int
        public var measured: Int
        /// One or two sentences: the result and its denominators.
        public var summary: String
        /// The main value over the counted records: the reviewed result.
        public var result: Statistic?
        /// The same over every measured record, before review.
        public var measuredResult: Statistic?
        public var conditions: [Condition]
        /// The same over every measured record, when the page also shows the result
        /// before review; nil otherwise.
        public var measuredConditions: [Condition]?
        public var findings: [Finding]
        public var notAssessed: [String]
        public var notes: [String]
        public var records: [Record]
        public var related: [Related]
        /// Each record's result and the curves behind it (`BatchReportPlots.swift`).
        /// Optional so a report saved before plots decodes.
        public var plots: [Plot]?
    }

    public struct Redaction: Sendable, Hashable, Codable {
        public var names: Bool
        public var note: String
    }

    /// One per-record check and the rule that raises it.
    public struct Criterion: Sendable, Hashable, Codable {
        public var check: String
        public var rule: String
        public var severity: String
    }

    public var format: String = BatchReport.format
    public var formatVersion: Int = BatchReport.formatVersion
    public var title: String
    public var generatedAt: Date
    public var software: String?
    public var policy: BatchReviewPolicy
    /// The per-record checks behind each record's verdict. The thresholds are
    /// fixed in the quality checks, not part of `policy`.
    public var recordCriteria: [Criterion]
    public var redaction: Redaction?
    public var totals: Totals
    /// What no record in the batch could be checked for, and what the report itself
    /// does not establish.
    public var limitations: [String]
    public var sets: [SampleSet]

    /// Builds the report for `review`, which was made from `workspace`.
    public init(_ review: BatchReview, workspace: Workspace, options: Options = Options()) {
        title = options.title
        generatedAt = options.generatedAt
        software = options.software
        policy = review.policy
        recordCriteria = Self.recordCriteria(runsCorrelogramChecks: review.policy.runsCorrelogramChecks)

        let members = review.groups.flatMap(\.members)
        totals = Totals(
            // Every set the page shows, including one with only related records.
            sets: review.groups.filter { !$0.members.isEmpty || !$0.related.isEmpty }.count,
            measured: review.groups.reduce(0) { $0 + $1.measuredCount },
            counted: members.filter(\.inclusion.isCounted).count,
            excluded: members.filter { if case .excluded = $0.inclusion { true } else { false } }.count,
            duplicates: members.filter { if case .duplicate = $0.inclusion { true } else { false } }.count,
            related: review.groups.reduce(0) { $0 + $1.related.count }
        )
        limitations = review.limitations + Self.reportLimitations
        sets = review.groups.map { Self.set($0, workspace: workspace) }

        if options.redactsNames {
            var redactor = Redactor()
            // Every set's label first, in set order, before any record aliases.
            for group in review.groups { _ = redactor.label(forSet: group.name) }
            for group in review.groups {
                let label = redactor.label(forSet: group.name)
                for id in group.members.map(\.id) + group.related.map(\.id) {
                    guard let m = workspace[id: id] else { continue }
                    // "Batch 7 2" becomes "Sample A 2" through the set name; any other
                    // name, such as "Patient X - Batch 7", needs its own entry.
                    for name in [m.displayName, m.sampleName] where !Redactor.onlyAddsNumbers(to: group.name, in: name) {
                        redactor.alias(name, as: label)
                    }
                    redactor.file(m.source.fileName)
                }
            }
            // Records named in the text without being in the review: the original of
            // a selected re-analysis, an average's members, the first of a duplicate.
            for group in review.groups {
                let label = redactor.label(forSet: group.name)
                for member in group.members {
                    if case .duplicate(let first) = member.inclusion { redactor.register(workspace[id: first], as: label, setName: group.name) }
                }
                for id in group.members.map(\.id) + group.related.map(\.id) {
                    guard let m = workspace[id: id] else { continue }
                    var referenced: [DLSMeasurement.ID] = []
                    if let original = m.reanalysis?.originalID { referenced.append(original) }
                    if case .average(let ids) = m.origin { referenced += ids }
                    for other in referenced { redactor.register(workspace[id: other], as: label, setName: group.name) }
                }
            }
            self = redactor.apply(to: self)
            redaction = Redaction(
                names: true,
                note: "Sample names and file names are replaced with labels (Sample A, File 1) everywhere, including inside exclusion reasons and notes. Numbers and times are unchanged, and the project itself is not changed."
            )
        }
    }

    static let reportLimitations = [
        "Sets are grouped by sample name; there is no sample sheet yet, so two preparations that share a name are one set, and a renamed record moves to another set.",
        "Source files are identified by name and record, not by a content hash, so this report cannot show that a file is unchanged since it was analysed.",
        "The review thresholds are DLSKit's policy, named above; they have not been calibrated against a blind-reviewed set of measurements.",
    ]

    // MARK: Building

    /// The record-level rules of `qualityFlags`, `BatchReview` and the cumulants
    /// fit checks. A record passes when every check ran and none was raised;
    /// a note alone does not lower its verdict.
    static func recordCriteria(runsCorrelogramChecks: Bool) -> [Criterion] {
        var list = [
            Criterion(check: "Intercept (size)", rule: "Outside 0.85–1.0", severity: "warning"),
            Criterion(check: "PdI (size)", rule: "Above 0.5", severity: "warning"),
            Criterion(check: "PdI (size)", rule: "Above 0.7", severity: "problem"),
            Criterion(check: "PdI (size)", rule: "Below 0 (a failed fit)", severity: "problem"),
            Criterion(check: "Z-average (size)", rule: "0 nm or less (a failed fit)", severity: "problem"),
            Criterion(check: "Count rate (size)", rule: "Below 10 kcps; no upper limit is applied", severity: "problem"),
            Criterion(check: "Conductivity (zeta)", rule: "Above 10 mS/cm", severity: "warning"),
            Criterion(check: "Conductivity (zeta)", rule: "Below 0", severity: "problem"),
            Criterion(check: "Missing result", rule: "A stored result the record checks read is missing (size: Z-average, PdI, intercept, count rate; zeta: potential, conductivity): the record is Incomplete, never Pass", severity: "incomplete"),
            Criterion(check: "Missing condition (set)", rule: "A condition the set's results depend on is not given: the set is Incomplete; the record's own verdict is unchanged", severity: "incomplete"),
        ]
        list.append(runsCorrelogramChecks
            ? Criterion(check: "Correlogram fit (size)", rule: "The cumulants fit's own checks: residuals, baseline offset, drift and noise, a negative PdI, a poorly determined fit; a curve that has not settled or a fit that turns upward is a note", severity: "note, warning or problem")
            : Criterion(check: "Correlogram fit (size)", rule: "Not run for this report", severity: "not run"))
        return list
    }

    static func set(_ group: BatchReviewGroup, workspace: Workspace) -> SampleSet {
        let counted = group.countedIDs.compactMap { workspace[id: $0] }
        let main = group.mainValue
        let result = main.flatMap { statistic($0, group.countedSummary[$0], median: group.countedRobust?.median) }
        let measuredResult = main.flatMap { statistic($0, group.measuredSummary[$0], median: nil) }

        var showsBeforeReview = false
        var summary: String
        if group.members.isEmpty {
            summary = "No measured record of this sample is in the review, so there is no result."
        } else {
            summary = "\(group.countedIDs.count) of \(group.measuredCount) measured record\(group.measuredCount == 1 ? "" : "s") counted."
            if let result {
                summary += " \(result.quantity) \(result.text) (\(result.basis); n = \(result.n) independent measurement\(result.n == 1 ? "" : "s"))."
            }
            let excluded = group.members.compactMap { member -> String? in
                if case .excluded(let reason) = member.inclusion { return reason }
                return nil
            }
            if !excluded.isEmpty {
                summary += " Excluded by the reviewer: " + excluded.map { "“\($0)”" }.joined(separator: ", ") + "."
            }
            if let measuredResult, measuredResult.text != result?.text || measuredResult.n != result?.n {
                summary += " Before review: \(measuredResult.quantity) \(measuredResult.text) over \(measuredResult.n)."
                showsBeforeReview = true
            }
        }

        var set = SampleSet(
            id: group.id, name: group.name, type: group.kind.displayName, verdict: group.verdict.title,
            counted: group.countedIDs.count, measured: group.measuredCount,
            summary: summary, result: result, measuredResult: measuredResult,
            // The main value is a Z-average, so a CONTIN or Mie result's conditions are
            // those of the record its copied Z-average came from. The re-analysis's own
            // are listed too: the review's condition checks judge them, and its
            // distributions were made with them.
            conditions: conditions(withSources(counted, workspace: workspace), kind: group.kind, workspace: workspace),
            // The result before review rests on every measured record's conditions.
            measuredConditions: showsBeforeReview
                ? conditions(withSources(group.members.filter { if case .duplicate = $0.inclusion { false } else { true } }
                    .compactMap { workspace[id: $0.id] }, workspace: workspace),
                             kind: group.kind, workspace: workspace)
                : nil,
            findings: group.findings.map(finding), notAssessed: group.notAssessed, notes: group.notes,
            records: group.members.compactMap { member in
                guard let m = workspace[id: member.id] else { return nil }
                let because: String? = switch member.inclusion {
                case .counted: nil
                case .excluded(let reason): "Excluded: \(reason)"
                case .duplicate(let first): "Duplicate of \(workspace[id: first]?.displayName ?? "another record")"
                }
                return Record(
                    id: m.id.uuidString, name: m.displayName, file: m.source.fileName, record: m.source.record,
                    measuredAt: m.measuredAtLocal, counted: member.inclusion.isCounted, notCountedBecause: because,
                    verdict: member.verdict.title, resultSource: resultSource(m, workspace: workspace), values: values(m),
                    findings: member.findings.map(finding), notAssessed: member.notAssessed, note: member.note
                )
            },
            related: group.related.compactMap { item in
                guard let m = workspace[id: item.id] else { return nil }
                return Related(id: m.id.uuidString, name: m.displayName, file: m.source.fileName, record: m.source.record,
                               resultSource: resultSource(m, workspace: workspace), reason: item.reason)
            }
        )
        let drawn = Self.plots(for: set, group: group, workspace: workspace)
        set.plots = drawn.isEmpty ? nil : drawn
        return set
    }

    static func statistic(_ value: SummaryValue, _ s: SummaryStatistics?, median: Double?) -> Statistic? {
        guard let s else { return nil }
        var text = WorkspaceExport.formatted(s.mean, value)
        if let sd = s.standardDeviation { text += " ± " + WorkspaceExport.formatted(sd, value) }
        if !value.unit.isEmpty { text += " " + value.unit }
        return Statistic(
            quantity: value.title, unit: value.unit, basis: basis(value, hasSD: s.standardDeviation != nil), n: s.count, mean: s.mean,
            standardDeviation: s.standardDeviation, relativeStandardDeviationPercent: s.relativeStandardDeviationPercent,
            median: median, text: text
        )
    }

    /// What kind of number a summary value is, so an intensity-weighted mean is
    /// never read as a number or volume size.
    /// A single value has no SD, so its basis says so.
    static func basis(_ value: SummaryValue, hasSD: Bool = true) -> String {
        let statistic = hasSD ? "mean ± SD of the stored" : "the single stored value of the"
        switch value {
        case .zAverage: return "\(statistic) Z-averages, an intensity-weighted cumulants size"
        case .zetaPotential: return "\(statistic) zeta potentials, converted from mobility"
        default: return "\(statistic) values"
        }
    }

    static func values(_ m: DLSMeasurement) -> [Value] {
        let shown: [SummaryValue] = switch m.kind {
        case .size: [.zAverage, .polydispersity, .intercept, .countRate]
        case .zeta: [.zetaPotential, .conductivity]
        case .other: []
        }
        var values = shown.compactMap { kind -> Value? in
            guard let v = kind.value(in: m), v.isFinite else { return nil }
            return Value(quantity: kind.title, unit: kind.unit, value: v, text: WorkspaceExport.formatted(v, kind))
        }
        if let derived = m.size?.derivedCountRateKilocountsPerSecond, derived.isFinite {
            values.append(Value(quantity: "Derived count rate", unit: "kcps", value: derived, text: Format.number(derived, digits: 1)))
        }
        if let sd = m.zeta?.zetaDeviationMillivolts, sd.isFinite {
            values.append(Value(quantity: "Zeta deviation", unit: "mV", value: sd, text: Format.number(sd, digits: 1)))
        }
        return values
    }


    /// The record whose settings made `m`'s Z-average and PdI. CONTIN and Mie
    /// re-analyses copy those from the record they analysed, so their conditions are
    /// that record's, followed back to whatever fitted them.
    static func cumulantsSource(of m: DLSMeasurement, workspace: Workspace) -> DLSMeasurement {
        var current = m
        var seen: Set<DLSMeasurement.ID> = [m.id]
        while current.kind == .size, madeByDLSKit(current), let r = current.reanalysis,
              r.method.hasPrefix("CONTIN") || r.method.hasPrefix("Mie conversion"),
              let id = r.originalID, !seen.contains(id), let original = workspace[id: id] {
            seen.insert(id)
            current = original
        }
        return current
    }

    /// Each record's `cumulantsSource` and, when that is another record, the record
    /// itself, without repeats.
    static func withSources(_ records: [DLSMeasurement], workspace: Workspace) -> [DLSMeasurement] {
        var seen: Set<DLSMeasurement.ID> = []
        var list: [DLSMeasurement] = []
        for m in records {
            for r in [cumulantsSource(of: m, workspace: workspace), m] where seen.insert(r.id).inserted {
                list.append(r)
            }
        }
        return list
    }

    /// Where a record's results came from.
    static func resultSource(_ m: DLSMeasurement, workspace: Workspace) -> String {
        // The instrument's saved averages list no members; DLSKit's own list theirs.
        var average: String?
        if case .average(let ids) = m.origin {
            average = ids.isEmpty
                // A record keeps no note of which importer read it, and a mapped table
                // can have any file name, so the file is named rather than the software.
                ? "Average stored in the imported file"
                : "Average of \(ids.count) record\(ids.count == 1 ? "" : "s") made in DLSKit"
        }
        guard let r = m.reanalysis else {
            return average ?? "Stored in the imported file"
        }
        let analysis: String
        if let p = r.recipe {
            // The step's own title carries its options ("Mie conversion, parallel
            // polarization"); the method name alone does not.
            let step = p.recipe.steps.indices.contains(p.stepIndex) ? p.recipe.steps[p.stepIndex].summary : r.method
            analysis = "Recipe “\(p.recipe.name)” version \(p.recipe.version), step \(p.stepIndex + 1) (\(step)); recipe fingerprint \(p.fingerprint)"
        } else {
            let original = r.originalID.flatMap { workspace[id: $0]?.displayName }
            analysis = "Re-analysis: \(r.method)" + (original.map { " of \($0)" } ?? "")
        }
        // Values an analyzer copies from the record it analysed: CONTIN and Mie fill
        // in distributions only; Cumulants refits the correlogram but keeps the
        // count rates; Zeta recalculates the potential and keeps the conductivity.
        let copied: String
        if !madeByDLSKit(m) {
            copied = ""
        } else if m.kind == .size, r.method.hasPrefix("CONTIN") || r.method.hasPrefix("Mie conversion") {
            copied = ". This analysis made the distributions only; the Z-average, PdI, intercept and count rates shown are the original record's"
        } else if m.kind == .size, r.method.hasPrefix("Cumulants") {
            copied = ". The count rates shown are the original record's"
        } else if m.kind == .zeta, r.method == "Zeta" {
            copied = ". The conductivity shown is the original record's"
        } else {
            copied = ""
        }
        // The analyzer's own note (Cumulants keeps its fitted channel range there).
        let comment = m.comment.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let note = madeByDLSKit(m) && !comment.isEmpty ? ". Analysis note: \(comment)" : ""
        return (average.map { "\($0); \(analysis)" } ?? analysis) + copied + note
    }

    /// The settings the set's results depend on, with each value's origin. Values are
    /// what the file stored and the user entered, plus water's reference values
    /// where the analysis would use them, labelled as such.
    static func conditions(_ records: [DLSMeasurement], kind: MeasurementKind, workspace: Workspace) -> [Condition] {
        guard !records.isEmpty else { return [] }
        let settings: [SampleSetting] = switch kind {
        case .size: [.temperature, .viscosity, .dispersantRefractiveIndex, .wavelength, .scatteringAngle, .materialRefractiveIndex, .materialAbsorption]
        case .zeta: [.temperature, .viscosity, .dielectricConstant]
        case .other: [.temperature]
        }
        var rows: [Condition] = []
        rows.append(textCondition("Dispersant", records) { m in
            workspace.carriedProperties(of: m).dispersantName.flatMap { $0.isEmpty ? nil : $0 }
        } source: { m in
            guard let entered = workspace.sampleSettings(for: m.id).dispersantName else {
                return storedSource(m, workspace: workspace) { $0.storedProperties.dispersantName }
            }
            // Entering a dispersant recomputes no stored result, and the name decides
            // whether water's values were used, so name the one the result was made with.
            let stored = m.storedProperties.dispersantName.flatMap { $0.isEmpty ? nil : $0 }
            guard stored != entered else { return "entered" }
            guard let stored else { return "entered; the stored result named no dispersant" }
            return "entered; the stored result used \(stored) (\(storedSource(m, workspace: workspace) { $0.storedProperties.dispersantName }))"
        })
        for setting in settings {
            rows.append(numericCondition(setting, records, workspace: workspace))
        }
        if kind == .zeta {
            // Henry-type models need κa: show their inputs for the records that use them.
            // Also a record whose stored potential was converted with one, even if a
            // model entered later says otherwise.
            let henry = records.filter { m in
                (workspace.carriedProperties(of: m).zetaModel ?? .smoluchowski).needsKappaA
                    || m.zeta?.conversion?.model.needsKappaA == true
            }
            if !henry.isEmpty {
                rows.append(numericCondition(.ionicStrength, henry, workspace: workspace))
                // The conversion falls back to half the Z-average for a missing radius.
                rows.append(numericCondition(.particleRadius, henry, workspace: workspace) { m in
                    guard let z = m.size?.zAverageNanometers, z.isFinite, z > 0 else { return nil }
                    return z / 2
                })
            }
        }
        if kind == .zeta {
            rows.append(textCondition("Zeta model", records) { m in
                // The model the review judged: entered over stored (a DLSKit conversion's
                // model counts as stored); none means Smoluchowski, as the conversion resolves it.
                (workspace.carriedProperties(of: m).zetaModel ?? .smoluchowski).displayName
            } source: { m in
                if let entered = workspace.sampleSettings(for: m.id).zetaModel {
                    // The model the stored potential was converted with, when it differs.
                    var used: (name: String, source: String)?
                    if madeByDLSKit(m) {
                        if let model = m.zeta?.conversion?.model {
                            used = (model.displayName, m.sampleProperties.zetaModel == nil ? "default when none is given" : "re-analysis settings")
                        }
                    } else if let model = m.storedProperties.zetaModel {
                        used = (model.displayName, "file")
                    } else {
                        // An imported potential that names no model may come from any
                        // conversion, or from none, so its model is unknown.
                        return "entered; the stored result names no model"
                    }
                    if let used, used.name != entered.displayName {
                        return "entered; the stored result used \(used.name) (\(used.source))"
                    }
                    return "entered"
                }
                if m.storedProperties.zetaModel == nil { return "default when none is given" }
                // A re-analysis carries every given model in its sample properties; a
                // Smoluchowski found only in its conversion is the analyzer's default.
                if m.reanalysis != nil, m.sampleProperties.zetaModel == nil, m.zeta?.conversion?.model == .smoluchowski {
                    return "default when none is given"
                }
                return storedSource(m, workspace: workspace) { $0.storedProperties.zetaModel }
            })
        }
        return rows
    }

    static func numericCondition(
        _ setting: SampleSetting, _ records: [DLSMeasurement], workspace: Workspace,
        halfZAverage: ((DLSMeasurement) -> Double?)? = nil
    ) -> Condition {
        var entries = Entries()
        // `fitUsed`: the stored value a result was made with, when the user entered a
        // different value afterwards. Entering a setting does not recompute a stored
        // result, so both are shown.
        var raw: [(value: Double?, source: String, fitUsed: (value: Double, source: String)?)] = []
        for m in records {
            let entered = workspace.sampleSettings(for: m.id)[keyPath: setting.keyPath]
            let stored = m.storedProperties[keyPath: setting.keyPath]
            let effective = workspace.effectiveProperties(of: m)[keyPath: setting.keyPath]
            let value: Double?
            var source: String
            if let entered { value = entered; source = "entered" }
            else if let stored, let half = halfZAverage?(m), m.sampleProperties[keyPath: setting.keyPath] == nil,
                    abs(stored - half) <= 1e-9 * max(abs(stored), abs(half)) {
                // A DLSKit zeta conversion that fell back to half the Z-average keeps
                // that radius in its conversion; it was inferred, not given.
                value = stored; source = "half the Z-average"
            }
            else if let stored {
                value = stored
                source = storedSource(m, workspace: workspace) { $0.storedProperties[keyPath: setting.keyPath] }
            }
            else if let effective { value = effective; source = "water reference value" }
            else if let half = halfZAverage?(m) { value = half; source = "half the Z-average" }
            else if let fallback = Self.opticalDefault(setting, m) { value = fallback; source = "Zetasizer default used by the fits" }
            else if let assumed = Self.cumulantsAssumption(setting, m, workspace: workspace) { value = assumed; source = "assumed by the Cumulants fit" }
            else if let assumed = Self.zetaAssumption(setting, m) { value = assumed; source = "assumed by the zeta conversion" }
            else { value = nil; source = "not given" }
            // Entering a setting recomputes no stored result, and can change a value
            // indirectly (water's viscosity follows an entered temperature). So when
            // Sample Settings are entered, the value the result was made with is
            // worked out without them and shown beside a different current value.
            var fitUsed: (value: Double, source: String)?
            let hasStoredWaterReference = SampleSettingsResolver.waterReference(m, override: SampleProperties())?[keyPath: setting.keyPath] != nil
            if workspace.sampleSettings(for: m.id) != SampleProperties(),
               stored != nil || madeByDLSKit(m) || hasStoredWaterReference,
               let used = Self.valueTheResultUsed(setting, m, workspace: workspace, halfZAverage: halfZAverage), used.value.isFinite,
               // Relative, so a tiny setting (an ionic strength of 6e-10 M) still differs.
               value.map({ abs(used.value - $0) > 1e-9 * max(abs(used.value), abs($0)) }) ?? true {
                fitUsed = used
            }
            // An assumption that now gives a different value follows an entered value
            // (water's viscosity at an entered temperature), so it is water's value now.
            if let fitUsed, fitUsed.source == source, entered == nil { source = "water reference value" }
            raw.append((value, source, fitUsed))
        }
        // Enough decimals that values the review tells apart are shown apart, and
        // that a small nonzero value is never shown as zero.
        let finite = Set(raw.compactMap { $0.value.flatMap { $0.isFinite ? $0 * setting.displayScale : nil } }
            + raw.compactMap { $0.fitUsed.map { $0.value * setting.displayScale } })
        func roundsToZero(_ v: Double, _ places: Int) -> Bool { v != 0 && abs(v) < 0.5 * pow(10, -Double(places)) }
        var places = digits(setting)
        while places < 6, Set(finite.map { Format.number($0, digits: places) }).count < finite.count
            || finite.contains(where: { roundsToZero($0, places) }) { places += 1 }
        // Values still alike at six decimals (6e-10 and 7e-10 M) switch to enough
        // significant digits to tell them apart.
        var significant: Int?
        if Set(finite.map { Format.number($0, digits: places) }).count < finite.count {
            significant = (3...15).first { n in Set(finite.map { String(format: "%.\(n)g", $0) }).count == finite.count } ?? 15
        }
        func shown(_ v: Double) -> String {
            let x = v * setting.displayScale
            if let significant { return String(format: "%.\(significant)g", x) }
            return roundsToZero(x, places) ? String(format: "%.3g", x) : Format.number(x, digits: places)
        }
        for (value, source, fitUsed) in raw {
            let text = value.flatMap { $0.isFinite ? shown($0) : nil }
            var source = text == nil && value != nil ? "not a finite number" : source
            if let fitUsed {
                source += "; the stored result used \(shown(fitUsed.value)) (\(fitUsed.source))"
            }
            entries.add(text, source: source)
        }
        return Condition(setting: title(setting), unit: setting.unit, entries: entries.list)
    }

    /// The wavelength and angle the size fits use when no record gives one
    /// (`SampleSettingsResolver.analysisSettings`). Only a DLSKit re-analysis's
    /// result used them; an instrument result was measured with optics the file
    /// may not record, so its values stay not given.
    static func opticalDefault(_ setting: SampleSetting, _ m: DLSMeasurement) -> Double? {
        guard m.kind == .size, madeByDLSKit(m) else { return nil }
        let defaults = SampleSettingsResolver.analysisSettings(SampleProperties())
        switch setting {
        case .wavelength: return defaults.wavelengthNanometers
        case .scatteringAngle: return defaults.scatteringAngleDegrees
        default: return nil
        }
    }

    /// What `CumulantsAnalyzer.inputs` assumed for a value nothing gave: 25 °C, and
    /// water's viscosity and refractive index when the dispersant may be water.
    /// The re-analysis doesn't store assumed values, so they are recovered here.
    static func cumulantsAssumption(_ setting: SampleSetting, _ m: DLSMeasurement, workspace: Workspace) -> Double? {
        guard m.kind == .size, madeByDLSKit(m), m.reanalysis?.method.hasPrefix("Cumulants") == true else { return nil }
        let dispersant = workspace.carriedProperties(of: m).dispersantName
        let mayAssumeWater = dispersant == nil || SampleSettingsResolver.isWater(dispersant)
        let temperature = workspace.carriedProperties(of: m).temperatureCelsius ?? m.temperatureCelsius ?? 25
        switch setting {
        case .temperature: return 25
        case .viscosity: return mayAssumeWater ? SampleSettingsResolver.water(at: temperature)?.viscosityMillipascalSeconds : nil
        case .dispersantRefractiveIndex: return mayAssumeWater ? 1.330 : nil
        default: return nil
        }
    }

    /// What a DLSKit zeta conversion used for a value nothing gave (25 °C, water's
    /// viscosity and dielectric constant). Its conversion keeps them; the record's
    /// stored properties leave them out so they never read as file values.
    static func zetaAssumption(_ setting: SampleSetting, _ m: DLSMeasurement) -> Double? {
        guard m.kind == .zeta, madeByDLSKit(m), m.reanalysis?.method == "Zeta", let c = m.zeta?.conversion else { return nil }
        switch setting {
        case .temperature: return c.temperatureCelsius
        case .viscosity: return c.viscosityCentipoise
        case .dielectricConstant: return c.dielectricConstant
        default: return nil
        }
    }

    /// The value `m`'s stored result was made with, from the record alone: its
    /// stored value, else what a DLSKit analysis assumed, else water's value at the
    /// record's own temperature. Sample Settings are left out on purpose.
    static func valueTheResultUsed(
        _ setting: SampleSetting, _ m: DLSMeasurement, workspace: Workspace, halfZAverage: ((DLSMeasurement) -> Double?)?
    ) -> (value: Double, source: String)? {
        let bare = Workspace(measurements: [m])
        if let stored = m.storedProperties[keyPath: setting.keyPath] {
            if let half = halfZAverage?(m), m.sampleProperties[keyPath: setting.keyPath] == nil,
               abs(stored - half) <= 1e-9 * max(abs(stored), abs(half)) { return (stored, "half the Z-average") }
            return (stored, storedSource(m, workspace: workspace) { $0.storedProperties[keyPath: setting.keyPath] })
        }
        if let v = opticalDefault(setting, m) { return (v, "Zetasizer default used by the fits") }
        if let v = cumulantsAssumption(setting, m, workspace: bare) { return (v, "assumed by the Cumulants fit") }
        if let v = zetaAssumption(setting, m) { return (v, "assumed by the zeta conversion") }
        if let v = SampleSettingsResolver.effective(m, override: SampleProperties())[keyPath: setting.keyPath] {
            return (v, "water reference value")
        }
        if let v = halfZAverage?(m) { return (v, "half the Z-average") }
        return nil
    }

    /// Distinct values in record order, each with every source that gave it.
    struct Entries {
        var list: [ConditionEntry] = []

        mutating func add(_ value: String?, source: String) {
            if let index = list.firstIndex(where: { $0.value == value }) {
                if !list[index].sources.contains(source) { list[index].sources.append(source) }
            } else {
                list.append(ConditionEntry(value: value, sources: [source]))
            }
        }
    }

    /// Where a stored value came from. A DLSKit re-analysis stores the settings it
    /// was run with, entered or from the file, so its value is from the file only
    /// when it matches the file value of the instrument record the chain of
    /// re-analyses started from.
    static func storedSource<T: Equatable>(_ m: DLSMeasurement, workspace: Workspace, _ value: (DLSMeasurement) -> T?) -> String {
        // A Zetasizer edit is an instrument record: its values are the file's.
        guard madeByDLSKit(m) else { return "file" }
        var record = m
        var seen: Set<DLSMeasurement.ID> = [m.id]
        while madeByDLSKit(record) {
            guard let id = record.reanalysis?.originalID, seen.insert(id).inserted,
                  let original = workspace[id: id] else { return "re-analysis settings" }
            record = original
        }
        if let fileValue = value(record), fileValue == value(m) { return "file" }
        return "re-analysis settings"
    }

    /// A re-analysis DLSKit ran, as opposed to a copy edited in the Zetasizer
    /// software, which the importer also links to its original.
    static func madeByDLSKit(_ m: DLSMeasurement) -> Bool {
        guard let r = m.reanalysis else { return false }
        return r.method != DTSImporter.editedMethod
    }

    static func textCondition(_ name: String, _ records: [DLSMeasurement], value: (DLSMeasurement) -> String?, source: (DLSMeasurement) -> String) -> Condition {
        var entries = Entries()
        for m in records {
            let v = value(m)
            entries.add(v, source: v == nil ? "not given" : source(m))
        }
        return Condition(setting: name, unit: "", entries: entries.list)
    }

    static func title(_ setting: SampleSetting) -> String {
        switch setting {
        case .dispersantRefractiveIndex: "Dispersant refractive index"
        case .materialRefractiveIndex: "Material refractive index"
        case .materialAbsorption: "Material absorption"
        default: setting.title
        }
    }

    static func digits(_ setting: SampleSetting) -> Int {
        switch setting {
        case .temperature, .wavelength, .scatteringAngle, .particleRadius, .minimumDiameter, .maximumDiameter: 1
        case .viscosity, .materialRefractiveIndex, .dispersantRefractiveIndex, .materialAbsorption: 4
        case .dielectricConstant, .ionicStrength, .pH: 2
        }
    }

    static func finding(_ f: QualityFinding) -> Finding {
        Finding(id: f.id, severity: f.severity.title, title: f.title, observation: f.detail, nextCheck: nextCheck(for: f.id))
    }

    /// The check that would tell the possible causes of a finding apart. A finding
    /// says what the numbers show, never what caused it.
    public static func nextCheck(for id: String) -> String? {
        let rules: [(prefix: String, check: String)] = [
            ("intercept", "Check the concentration and count rate, and repeat with a fresh aliquot."),
            ("pdi-negative", "The stored fit failed; re-run Cumulants on this record before using its result."),
            ("pdi", "Look at the size distribution, and compare with a filtered or freshly prepared repeat."),
            ("count-rate-low", "Measure a more concentrated sample or for longer, and check the attenuator setting."),
            ("count-rate-high", "Dilute the sample and repeat."),
            ("range", "Widen the size range in Sample Settings and look at the distribution again."),
            ("conductivity-negative", "Check the record in the instrument software; a negative conductivity is not physical."),
            ("conductivity", "Consider the Monomodal model, or a lower ionic strength."),
            ("fit-baseline-short", "Inspect a longer acquisition, or an independent repeat, before relying on baseline-dependent results."),
            ("fit-baseline", "Inspect the record's subruns and an independent repeat; filtering the sample tells dust apart from real aggregates."),
            ("fit-drift", "Inspect the record's subruns in acquisition order; a steady trend points to a changing sample, single jumps to dust."),
            ("fit-noise", "Inspect the record's subruns and count rate; repeat with a filtered sample if the signal was strong."),
            ("fit-residuals", "Compare with the CONTIN distribution, or with the third-order cumulants fit."),
            ("fit-negative-pdi", "Compare with the third-order cumulants fit, or a shorter fit range."),
            ("fit-conditioning", "Treat the fit's uncertainties as unreliable; compare with an independent repeat."),
            ("fit-not-decaying", "Compare with the third-order cumulants fit or the CONTIN distribution."),
            ("fit-bootstrap", "Compare with an independent repeat; the fit moves when its noise is resampled."),
            ("z-average-not-positive", "The stored fit failed; re-run Cumulants on this record before using its result."),
            ("condition-impossible", "Correct the value in Sample Settings; it is treated as not given until then."),
            ("condition-override-unrecomputed", "Re-analyse the affected record with the updated Sample Settings so its stored results match."),
            ("condition", "Confirm the values in Sample Settings; if they really differ, report the conditions as separate sets."),
            ("spread", "Look at the individual repeats in measurement order; a trend points to a changing sample, one far value to that record."),
            ("outlier", "Inspect that record's correlogram and subruns before excluding it. The flag says it is far from the others, not why."),
            ("count-none", "Measure the sample; there is nothing to summarise."),
            ("count-one", "Measure at least three independent repeats."),
            ("count-few", "Measure at least three independent repeats."),
            ("grouping", "Confirm these records are one preparation, or rename some to split the set."),
            ("import-", "Check the record in the instrument software."),
        ]
        return rules.first { id.hasPrefix($0.prefix) }?.check
    }
}

private extension QualitySeverity {
    var title: String {
        switch self {
        case .note: "note"
        case .warning: "warning"
        case .problem: "problem"
        }
    }
}

// MARK: Redaction

/// Replaces names in every text of a report with neutral labels. Longer names
/// are replaced first, so "Batch 10" is never partly replaced as "Batch 1".
private struct Redactor {
    private var setLabels: [String: String] = [:]
    private var replacements: [String: String] = [:]
    private var fileLabels: [String: String] = [:]

    mutating func label(forSet name: String) -> String {
        if let label = setLabels[name] { return label }
        let label = "Sample " + Self.letters(setLabels.count)
        setLabels[name] = label
        // A set's own name always maps to its label, even if a renamed record in
        // another set registered it as an alias first.
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { replacements[trimmed] = label }
        return label
    }

    mutating func alias(_ name: String, as label: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, replacements[trimmed] == nil else { return }
        replacements[trimmed] = label
    }

    /// A record referenced from the text: its names map to `label` unless they
    /// already have one, and its file gets a file label.
    mutating func register(_ m: DLSMeasurement?, as label: String, setName: String) {
        guard let m else { return }
        for name in [m.displayName, m.sampleName] where !Self.onlyAddsNumbers(to: setName, in: name) {
            alias(name, as: label)
        }
        file(m.source.fileName)
    }

    mutating func file(_ name: String) {
        guard !name.isEmpty, fileLabels[name] == nil else { return }
        // Only a known format's extension is kept: importers read the contents,
        // so "run.PatientAlice" is accepted and its extension could name someone.
        let ext = (name as NSString).pathExtension.lowercased()
        fileLabels[name] = "File \(fileLabels.count + 1)" + (Self.keptExtensions.contains(ext) ? ".\(ext)" : "")
    }

    static let keptExtensions: Set<String> = ["dts", "zmes", "csv", "tsv", "txt", "xlsx", "json", "dlskit"]

    /// A, B, …, Z, AA, AB, …
    static func letters(_ index: Int) -> String {
        var n = index
        var text = ""
        repeat {
            text = String(UnicodeScalar(UInt8(65 + n % 26))) + text
            n = n / 26 - 1
        } while n >= 0
        return text
    }

    /// Names shorter than this are replaced in running text only as whole tokens
    /// with the same case (`shortMatch`), so a sample called "A" doesn't rewrite
    /// every word; one of digits only is replaced only where a whole field is it.
    static let shortestReplacedInText = 3

    /// `name` at `index`, ignoring case. A name that starts or ends with a letter
    /// must not continue a word, so a sample called "oil" leaves "foil" alone.
    /// Digits may follow a name ("Prep" still catches "Prep2"), which errs
    /// towards hiding it.
    static func match(_ name: String, in text: String, at index: String.Index) -> Range<String.Index>? {
        guard let match = text[index...].range(of: name, options: [.anchored, .caseInsensitive]) else { return nil }
        if name.first?.isLetter == true, index > text.startIndex, text[text.index(before: index)].isLetter { return nil }
        if name.last?.isLetter == true, match.upperBound < text.endIndex, text[match.upperBound].isLetter { return nil }
        // Digits likewise must not continue a number, so a sample called "633"
        // leaves "633.0 nm" and "1633" alone.
        if name.first?.isNumber == true, index > text.startIndex {
            let previous = text[text.index(before: index)]
            if previous.isNumber || previous == "." || previous == "," { return nil }
        }
        if name.last?.isNumber == true, match.upperBound < text.endIndex {
            let next = text[match.upperBound]
            if next.isNumber { return nil }
            let after = text.index(after: match.upperBound)
            if next == "." || next == ",", after < text.endIndex, text[after].isNumber { return nil }
        }
        return match
    }

    /// "12" or "1.5": a short name that would rewrite counts and values.
    static func isDigitsOnly(_ name: String) -> Bool {
        name.allSatisfy { $0.isNumber || $0 == "." || $0 == "," }
    }

    /// A short name that isn't only digits ("AB", "P1", "🧪") only as a whole token with the same
    /// letter case, so "AB spilled" is caught while "ABC", "ab" and "Z-average"
    /// are left alone. A short name of digits only ("12") is never matched in
    /// running text, since it would rewrite counts and values.
    static func shortMatch(_ name: String, in text: String, at index: String.Index) -> Range<String.Index>? {
        guard !isDigitsOnly(name),
              let match = text[index...].range(of: name, options: .anchored) else { return nil }
        // Any punctuation or symbol ends a token ("AB—spilled", "«AB»", "⚠️AB", "AB→repeat")
        // except the ASCII hyphen, so "Z-average" stays a word.
        func separates(_ c: Character) -> Bool { c.isWhitespace || ((c.isPunctuation || c.isSymbol) && c != "-") }
        // A name with no letters or digits ("🧪") delimits itself, so "🧪spilled" is caught.
        if !name.contains(where: { $0.isLetter || $0.isNumber }) { return match }
        if index > text.startIndex, !separates(text[text.index(before: index)]) { return nil }
        if match.upperBound < text.endIndex {
            let next = text[match.upperBound]
            // "AB." ends a sentence; "AB.5" does not.
            if next == "." {
                let after = text.index(after: match.upperBound)
                if after < text.endIndex, text[after].isLetter || text[after].isNumber { return nil }
            } else if !separates(next) { return nil }
        }
        return match
    }

    /// `name` at `index` as `redact` matches it: `match` for a name of three or
    /// more characters, `shortMatch` for a shorter one.
    static func find(_ name: String, in text: String, at index: String.Index) -> Range<String.Index>? {
        name.count >= shortestReplacedInText ? match(name, in: text, at: index) : shortMatch(name, in: text, at: index)
    }

    /// Whether `redact` would find `name` somewhere in `text`.
    static func occurs(_ name: String, in text: String) -> Bool {
        var index = text.startIndex
        while index < text.endIndex {
            if find(name, in: text, at: index) != nil { return true }
            index = text.index(after: index)
        }
        return false
    }

    /// Whether `text` is the set name plus only numbers, spaces and punctuation
    /// ("Batch 7 2", "batch 7 (3)"), so replacing the set name inside it leaves
    /// nothing that could identify the sample. Any letter left over, as in
    /// "Patient X - Batch 7", means the whole name needs its own label.
    static func onlyAddsNumbers(to name: String, in text: String) -> Bool {
        guard occurs(name, in: text) else { return false }
        var index = text.startIndex
        while index < text.endIndex {
            if let range = find(name, in: text, at: index) {
                index = range.upperBound
                continue
            }
            let c = text[index]
            guard c.isNumber || c.isWhitespace || c.isPunctuation else { return false }
            index = text.index(after: index)
        }
        return true
    }

    func redact(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let exact = replacements[trimmed] ?? fileLabels[trimmed] { return exact }
        if let exact = (replacements.first { $0.key.caseInsensitiveCompare(trimmed) == .orderedSame }
            ?? fileLabels.first { $0.key.caseInsensitiveCompare(trimmed) == .orderedSame })?.value { return exact }
        let all: [(String, String)] = replacements.map { ($0.key, $0.value) } + fileLabels.map { ($0.key, $0.value) }
        let scanned = all.filter { (name: String, _) in
            name.count >= Self.shortestReplacedInText || !Self.isDigitsOnly(name)
        }
        let pairs = scanned.sorted { (a: (String, String), b: (String, String)) -> Bool in
            a.0.count != b.0.count ? a.0.count > b.0.count : a.0 < b.0
        }
        guard !pairs.isEmpty else { return text }
        // One pass, longest name first at each position, so a label written in
        // (such as "Sample A") is never read again as a name.
        var out = ""
        var index = text.startIndex
        scan: while index < text.endIndex {
            // Case-insensitive, so "secret prep" in a typed reason is caught too.
            for (name, label) in pairs {
                if let match = Self.find(name, in: text, at: index) {
                    out += label
                    index = match.upperBound
                    continue scan
                }
            }
            out.append(text[index])
            index = text.index(after: index)
        }
        return out
    }

    /// The record labels importers write ("12", "REC12", "Record 12", "Table 1,
    /// row 3") hold no name. Anything else may be a stream label and is scanned.
    static func isRecordNumber(_ record: String) -> Bool {
        record.range(of: #"^(REC ?|Record |Line |Table \d+, row )?\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func apply(to report: BatchReport) -> BatchReport {
        var r = report
        func f(_ x: BatchReport.Finding) -> BatchReport.Finding {
            var x = x
            x.title = redact(x.title)
            x.observation = redact(x.observation)
            return x
        }
        r.sets = r.sets.enumerated().map { index, set in
            var set = set
            // A set's id is built from its sample name.
            set.id = "set-\(index + 1)"
            set.name = redact(set.name)
            // An unknown record type is the file's own text and may hold a name.
            set.type = redact(set.type)
            set.summary = redact(set.summary)
            set.findings = set.findings.map(f)
            set.notAssessed = set.notAssessed.map(redact)
            set.notes = set.notes.map(redact)
            // Plots name records by row number only; a file's unit text is the one
            // string they take from a file.
            set.plots = set.plots?.map { plot in
                var plot = plot
                plot.y.label = redact(plot.y.label)
                return plot
            }
            func conditions(_ list: [BatchReport.Condition]) -> [BatchReport.Condition] {
                list.map { c in
                    var c = c
                    // Numbers and model names are never sample names. A dispersant name
                    // is a chemical, not a sample name, unless it matches one.
                    // Sources can quote one too ("the stored result used … (file)").
                    c.entries = c.entries.map { e in
                        var e = e
                        if c.setting == "Dispersant" { e.value = e.value.map(redact) }
                        e.sources = e.sources.map(redact)
                        return e
                    }
                    return c
                }
            }
            set.conditions = conditions(set.conditions)
            set.measuredConditions = set.measuredConditions.map(conditions)
            set.records = set.records.map { rec in
                var rec = rec
                rec.name = redact(rec.name)
                rec.file = fileLabels[rec.file] ?? redact(rec.file)
                // Unread records use the stream name, often the sample name, as their record.
                // A record number is kept; a stream label may hold a name.
                if !Self.isRecordNumber(rec.record) { rec.record = redact(rec.record) }
                rec.notCountedBecause = rec.notCountedBecause.map(redact)
                rec.resultSource = redact(rec.resultSource)
                rec.findings = rec.findings.map(f)
                rec.notAssessed = rec.notAssessed.map(redact)
                rec.note = rec.note.map(redact)
                return rec
            }
            set.related = set.related.map { rel in
                var rel = rel
                rel.name = redact(rel.name)
                rel.file = fileLabels[rel.file] ?? redact(rel.file)
                // A record number is kept; a stream label may hold a name.
                if !Self.isRecordNumber(rel.record) { rel.record = redact(rel.record) }
                rel.resultSource = redact(rel.resultSource)
                rel.reason = redact(rel.reason)
                return rel
            }
            return set
        }
        r.limitations = r.limitations.map(redact)
        r.title = redact(r.title)
        // A custom policy can be named anything, a sample name included.
        r.policy.name = redact(r.policy.name)
        return r
    }
}

// MARK: JSON

public extension BatchReport {
    /// The report as JSON with sorted keys and ISO 8601 times, so two runs over the
    /// same workspace differ only in `generatedAt`.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(self)
    }
}
