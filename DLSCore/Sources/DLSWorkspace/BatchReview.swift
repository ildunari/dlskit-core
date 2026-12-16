import DLSAnalysis
import Foundation

// MARK: Policy

/// The thresholds a batch review applies. They are DLSKit's choices, written down
/// so a report can say what it checked, not limits from ISO 22412 or Malvern:
/// change them to suit an instrument or an SOP and the report names the change.
public struct BatchReviewPolicy: Sendable, Hashable, Codable {
    public var name: String
    public var version: Int
    /// Repeats whose temperatures differ by more than this were not measured under
    /// the same conditions.
    public var temperatureToleranceCelsius: Double
    /// Viscosity, refractive index and dielectric constant may differ by this
    /// fraction (0.005 = 0.5 %) before the repeats count as different conditions.
    public var relativePropertyTolerance: Double
    public var wavelengthToleranceNanometers: Double
    public var angleToleranceDegrees: Double
    /// A Z-average RSD above this means the repeats disagree.
    public var zAverageRSDWarningPercent: Double
    /// A PdI sample SD above this (absolute, PdI has no unit) means the repeats disagree.
    public var polydispersitySDWarning: Double
    /// A zeta potential SD above this, in mV. Zeta can sit near zero, where an RSD
    /// means nothing, so its spread is judged in mV.
    public var zetaSDWarningMillivolts: Double
    /// Records with a modified z-score above this get a look-at-this finding.
    public var outlierModifiedZ: Double
    /// The outlier screen needs at least this many counted repeats. With three, one
    /// odd value moves the median and MAD too much for the score to mean anything.
    public var minimumRepeatsForOutlierScreen: Int
    /// The outlier screen never takes a size set's robust SD below this percentage
    /// of its median Z-average, so repeats that agree to within ordinary DLS
    /// repeatability aren't flagged, and a set whose other repeats match exactly
    /// still has a scale to judge the odd one against.
    public var outlierMinimumScalePercent: Double
    /// The same floor for zeta sets, in mV, since a percentage means nothing near 0 mV.
    public var outlierMinimumScaleMillivolts: Double
    /// Fewer counted repeats than this gets a note that the SD is very uncertain.
    public var minimumRepeats: Int
    /// Fit each size record's correlogram for the residual and baseline checks.
    public var runsCorrelogramChecks: Bool

    public init(
        name: String = "DLSKit default",
        version: Int = 1,
        temperatureToleranceCelsius: Double = 0.5,
        relativePropertyTolerance: Double = 0.005,
        wavelengthToleranceNanometers: Double = 1,
        angleToleranceDegrees: Double = 0.5,
        zAverageRSDWarningPercent: Double = 10,
        polydispersitySDWarning: Double = 0.1,
        zetaSDWarningMillivolts: Double = 5,
        outlierModifiedZ: Double = 3.5,
        minimumRepeatsForOutlierScreen: Int = 4,
        outlierMinimumScalePercent: Double = 1,
        outlierMinimumScaleMillivolts: Double = 1,
        minimumRepeats: Int = 3,
        runsCorrelogramChecks: Bool = true
    ) {
        self.name = name
        self.version = version
        self.temperatureToleranceCelsius = temperatureToleranceCelsius
        self.relativePropertyTolerance = relativePropertyTolerance
        self.wavelengthToleranceNanometers = wavelengthToleranceNanometers
        self.angleToleranceDegrees = angleToleranceDegrees
        self.zAverageRSDWarningPercent = zAverageRSDWarningPercent
        self.polydispersitySDWarning = polydispersitySDWarning
        self.zetaSDWarningMillivolts = zetaSDWarningMillivolts
        self.outlierModifiedZ = outlierModifiedZ
        self.minimumRepeatsForOutlierScreen = minimumRepeatsForOutlierScreen
        self.outlierMinimumScalePercent = outlierMinimumScalePercent
        self.outlierMinimumScaleMillivolts = outlierMinimumScaleMillivolts
        self.minimumRepeats = minimumRepeats
        self.runsCorrelogramChecks = runsCorrelogramChecks
    }

    public static let `default` = BatchReviewPolicy()

    /// "DLSKit default v1", for report headers.
    public var label: String { "\(name) v\(version)" }
}

// MARK: Exclusions

/// A record the user left out of a batch's statistics, and why. The record itself
/// stays in the workspace, unchanged; only the batch summary stops counting it.
public struct ReviewExclusion: Sendable, Hashable, Codable {
    public var reason: String

    public init(reason: String) {
        self.reason = reason
    }
}

// MARK: Result

/// How a record or a set of repeats came out of the review, mildest first.
public enum ReviewVerdict: Int, Sendable, Hashable, Comparable, CaseIterable {
    /// Every check ran and none found anything.
    case pass
    /// The checks that ran found nothing, but some could not run (`notAssessed`).
    /// Never shown as a pass: missing evidence is not good evidence.
    case incomplete
    case warning
    case problem

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .pass: "Pass"
        case .incomplete: "Not fully checked"
        case .warning: "Warning"
        case .problem: "Problem"
        }
    }

    init(findings: [QualityFinding], notAssessed: [String]) {
        switch findings.map(\.severity).max() {
        case .problem?: self = .problem
        case .warning?: self = .warning
        default: self = notAssessed.isEmpty ? .pass : .incomplete
        }
    }
}

/// One measured record in a set of repeats.
public struct BatchReviewMember: Sendable, Hashable, Identifiable {
    public enum Inclusion: Sendable, Hashable {
        case counted
        /// The user left it out, with their reason.
        case excluded(String)
        /// The same measurement as `of`, imported twice. Counting it would count one
        /// run twice, so it is left out automatically.
        case duplicate(of: DLSMeasurement.ID)

        public var isCounted: Bool { self == .counted }
    }

    public var id: DLSMeasurement.ID
    public var findings: [QualityFinding]
    /// Checks that could not run on this record, each with the reason.
    public var notAssessed: [String]
    public var verdict: ReviewVerdict
    public var inclusion: Inclusion
    /// How this record stands in for its measurement, when that needs saying
    /// (an edited copy whose original is not in the workspace).
    public var note: String?
}

/// A record that belongs with a set of repeats but is not a measurement of its own:
/// an average, or a re-analysis of a record that is already counted.
public struct BatchReviewRelated: Sendable, Hashable, Identifiable {
    public var id: DLSMeasurement.ID
    public var reason: String
}

/// One set of repeats: measured records of one type that share a sample name.
public struct BatchReviewGroup: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var kind: MeasurementKind
    public var members: [BatchReviewMember]
    /// Findings about the set as a whole: different conditions, repeats that
    /// disagree, too few repeats, a grouping worth confirming.
    public var findings: [QualityFinding]
    /// Set-level checks that could not run, with the reason: a condition no record
    /// gives, or that some records don't, so the repeats can't be shown to match.
    /// Like a record's, these make the set "not fully checked".
    public var notAssessed: [String]
    /// Set-level checks skipped by design, which don't make the set "not fully
    /// checked": the outlier screen needs more repeats than a usual triplicate,
    /// and every triplicate would otherwise read that way.
    public var notes: [String]
    public var related: [BatchReviewRelated]
    /// Statistics over every measured record (duplicates left out), before review.
    public var measuredSummary: ReplicateSummary
    /// Statistics over the counted records only: what the reviewed result is.
    public var countedSummary: ReplicateSummary
    /// Median and MAD of the main value (Z-average or zeta) over the counted records.
    public var countedRobust: RobustStatistics?

    public var countedIDs: [DLSMeasurement.ID] { members.filter(\.inclusion.isCounted).map(\.id) }
    /// Measured records, duplicates left out: the "before review" denominator.
    public var measuredCount: Int { members.filter { if case .duplicate = $0.inclusion { false } else { true } }.count }

    /// The worst of the set's own findings and its counted members' verdicts.
    public var verdict: ReviewVerdict {
        // Only averages or re-analyses, with nothing measured to judge.
        if members.isEmpty { return .incomplete }
        let counted = members.filter(\.inclusion.isCounted).map(\.verdict)
        return ([ReviewVerdict(findings: findings, notAssessed: notAssessed)] + counted).max() ?? .pass
    }

    /// The value the set is judged on: Z-average for size, zeta potential for zeta.
    public var mainValue: SummaryValue? { BatchReview.mainValue(for: kind) }
}

/// Quality review of every set of repeats in a workspace at once: each record's
/// own checks, whether the repeats were measured under the same conditions, how
/// far they agree, and which records the user left out and why.
///
/// It starts from measured records only. Averages and re-analyses are listed
/// with the set they belong to but never counted, so one measurement counts once:
/// an original, its edited copy saved by the instrument and two re-analyses are a
/// single repeat. Grouping by sample name is a suggestion; the review says when
/// a set spans files or days so the user can confirm it is one preparation.
/// Nothing in the workspace changes.
public struct BatchReview: Sendable, Hashable {
    public var policy: BatchReviewPolicy
    public var groups: [BatchReviewGroup]
    /// What no record in this batch could be checked for, said once.
    public var limitations: [String]

    public var recordCount: Int { groups.reduce(0) { $0 + $1.members.count + $1.related.count } }

    /// Reviews `ids` (every record when nil) with the workspace's sample settings
    /// and exclusions. With correlogram checks on, this fits each size record's
    /// correlogram (milliseconds each); run it off the main actor.
    ///
    /// `correlogramChecks` are results from `correlogramChecks(_:ids:)` to reuse, so
    /// a change of exclusions doesn't fit every correlogram again; a record missing
    /// from it is checked here.
    public init(
        _ workspace: Workspace,
        ids: Set<DLSMeasurement.ID>? = nil,
        policy: BatchReviewPolicy = .default,
        correlogramChecks: [DLSMeasurement.ID: CorrelogramCheck] = [:]
    ) {
        self.policy = policy
        // A record listed twice under one ID is one record: reviewed once.
        var listed = Set<DLSMeasurement.ID>()
        let records = workspace.measurements.filter { (ids?.contains($0.id) ?? true) && listed.insert($0.id).inserted }
        let (measured, related, duplicates) = Self.classify(records, workspace: workspace)

        var groups: [BatchReviewGroup] = []
        // By the name the user sees, so renaming a record moves it to another set,
        // as the grouping note suggests. An imported record's name is its sample name.
        for nameGroup in ReplicateGrouping.groups(measured.map { ($0.id, $0.displayName) }) {
            let memberIDs = Set(nameGroup.memberIDs)
            let members = measured.filter { memberIDs.contains($0.id) }
            var kinds: [MeasurementKind] = []
            for m in members where !kinds.contains(m.kind) { kinds.append(m.kind) }
            for kind in kinds {
                groups.append(Self.review(
                    id: Self.setID(name: nameGroup.id, kind: kind),
                    name: nameGroup.name,
                    kind: kind,
                    records: members.filter { $0.kind == kind },
                    workspace: workspace,
                    policy: policy,
                    checks: correlogramChecks,
                    duplicates: duplicates
                ))
            }
        }

        // Averages and re-analyses join the set of their original, or the set
        // their name points to; anything left over gets a set of its own.
        for (m, reason) in related {
            var sources: Set<DLSMeasurement.ID> = []
            if let original = m.reanalysis?.originalID { sources.insert(original) }
            if case .average(let ids) = m.origin { sources.formUnion(ids) }
            let stem = ReplicateGrouping.parse(m.sampleName).stem.lowercased()
            // A member counts as the source too when it is another re-analysis of
            // the same original, standing in for it.
            func isSource(_ id: DLSMeasurement.ID) -> Bool {
                sources.contains(id) || workspace[id: id]?.reanalysis?.originalID.map(sources.contains) == true
            }
            let index = groups.firstIndex { g in g.kind == m.kind && g.members.contains { isSource($0.id) } }
                ?? groups.firstIndex { g in g.kind == m.kind && g.name.lowercased() == stem }
            if let index {
                groups[index].related.append(BatchReviewRelated(id: m.id, reason: reason))
            } else {
                groups.append(BatchReviewGroup(
                    id: "related|\(m.id)", name: m.sampleName, kind: m.kind, members: [], findings: [],
                    notAssessed: ["No measured records of this sample are in the review."], notes: [], related: [BatchReviewRelated(id: m.id, reason: reason)],
                    measuredSummary: ReplicateSummary([]), countedSummary: ReplicateSummary([]), countedRobust: nil
                ))
            }
        }
        self.groups = groups

        var limitations: [String] = []
        if records.contains(where: { $0.kind == .size }) {
            limitations.append("Count-rate drift and dust spikes across a record's subruns are not judged here yet; each record's Quality tab (and dlskit subruns) lists its subruns. The correlogram baseline checks catch some of the same problems.")
        }
        if !policy.runsCorrelogramChecks {
            limitations.append("Correlogram fit and baseline checks were turned off for this review.")
        }
        self.limitations = limitations
    }

    /// What the correlogram checks depend on: each size record with a correlogram,
    /// and the analysis settings its fit uses. When this changes (a sample setting
    /// edited, undone or redone, or records added), redo `correlogramChecks`.
    /// Settings are written out as text, so a NaN the project file kept compares
    /// equal to itself and the value stays stable between view updates.
    public static func correlogramInputs(_ workspace: Workspace) -> [DLSMeasurement.ID: String] {
        var inputs: [DLSMeasurement.ID: String] = [:]
        for m in workspace.measurements where m.kind == .size && m.correlogram != nil {
            inputs[m.id] = String(describing: workspace.analysisSettings(for: m))
        }
        return inputs
    }

    /// The correlogram checks a review of `ids` runs, to pass back in as
    /// `correlogramChecks`. Slow (a cumulants fit per size record); run it off the
    /// main actor. Results depend on the sample settings, so redo them after an edit.
    /// Stops early, with what it has, when its task is cancelled.
    public static func correlogramChecks(_ workspace: Workspace, ids: Set<DLSMeasurement.ID>? = nil) -> [DLSMeasurement.ID: CorrelogramCheck] {
        var checks: [DLSMeasurement.ID: CorrelogramCheck] = [:]
        var listed = Set<DLSMeasurement.ID>()
        let records = workspace.measurements.filter { (ids?.contains($0.id) ?? true) && listed.insert($0.id).inserted }
        // Only the records the review counts or excludes: averages, re-analyses of
        // a reviewed original and duplicate copies are listed, never checked.
        let (measured, _, duplicates) = classify(records, workspace: workspace)
        for m in measured where m.kind == .size && m.correlogram != nil && duplicates[m.id] == nil {
            if Task.isCancelled { break }
            checks[m.id] = m.correlogramCheck(settings: workspace.analysisSettings(for: m))
        }
        return checks
    }

    /// Splits the reviewed records into measured ones and related ones (averages,
    /// re-analyses of a reviewed original), and finds duplicate copies among the
    /// measured ones.
    private static func classify(
        _ records: [DLSMeasurement],
        workspace: Workspace
    ) -> (measured: [DLSMeasurement], related: [(DLSMeasurement, String)], duplicates: [DLSMeasurement.ID: DLSMeasurement.ID]) {
        // Only records in this review: a re-analysis whose original was left out
        // of the selection is the copy being reviewed, so it is counted.
        let present = Set(records.map(\.id))

        // Measured records stand for one measurement each. A re-analysis whose
        // original is here repeats that measurement; one whose original is missing
        // (an edited .dts copy without its original) is the only copy we have.
        var measured: [DLSMeasurement] = []
        var related: [(DLSMeasurement, String)] = []
        // Re-analyses of one original that isn't here: the first stands for the
        // measurement and the others are listed with it.
        var standIn: [DLSMeasurement.ID: DLSMeasurement] = [:]
        for m in records {
            if m.origin.isAverage {
                related.append((m, "Average record: summarizes other records, so it is not a repeat."))
            } else if let reanalysis = m.reanalysis, let original = reanalysis.originalID, present.contains(original) {
                let name = workspace[id: original]?.displayName ?? "another record"
                related.append((m, "Re-analysis (\(reanalysis.method)) of \(name): the same measurement, so it is not a separate repeat."))
            } else if let reanalysis = m.reanalysis, let original = reanalysis.originalID, let first = standIn[original] {
                related.append((m, "Re-analysis (\(reanalysis.method)) of the same measurement as \(first.displayName), so it is not a separate repeat."))
            } else {
                if let original = m.reanalysis?.originalID { standIn[original] = m }
                measured.append(m)
            }
        }

        // Duplicates: the same measurement imported twice, recognised by its time,
        // stored results and conditions (without a time, by file and record label).
        // Found before the split into sets, so renaming one copy can't count it twice.
        // The correlogram must match too, so a copy can reuse its first copy's
        // correlogram check.
        var firstCopies: [String: [DLSMeasurement]] = [:]
        var duplicates: [DLSMeasurement.ID: DLSMeasurement.ID] = [:]
        for m in measured {
            let key = identity(m, properties: workspace.carriedProperties(of: m))
            if let first = firstCopies[key]?.first(where: { sameCurve($0.correlogram, m.correlogram) }) {
                duplicates[m.id] = first.id
            } else {
                firstCopies[key, default: []].append(m)
            }
        }
        return (measured, related, duplicates)
    }

    /// A set's ID: the name group's ID and the kind's part, length-prefixed so a
    /// `|` in a name or type can't make two sets' IDs equal.
    private static func setID(name: String, kind: MeasurementKind) -> String {
        key([name, idPart(kind)])
    }

    /// A kind's part of a set ID. Other types keep their name exactly, so two that
    /// differ only in case still give two different IDs.
    private static func idPart(_ kind: MeasurementKind) -> String {
        if case .other(let name) = kind { return "other:\(name)" }
        return kind.displayName.lowercased()
    }

    /// The value a set is judged on: Z-average for size, zeta potential for zeta.
    public static func mainValue(for kind: MeasurementKind) -> SummaryValue? {
        switch kind {
        case .size: .zAverage
        case .zeta: .zetaPotential
        case .other: nil
        }
    }

    // MARK: One set

    private static func review(
        id: String,
        name: String,
        kind: MeasurementKind,
        records: [DLSMeasurement],
        workspace: Workspace,
        policy: BatchReviewPolicy,
        checks: [DLSMeasurement.ID: CorrelogramCheck],
        duplicates: [DLSMeasurement.ID: DLSMeasurement.ID]
    ) -> BatchReviewGroup {
        var members: [BatchReviewMember] = records.map { m in
            // A duplicate copy shares its first copy's results and conditions, so it
            // reuses that copy's correlogram check rather than fitting again.
            let check = checks[m.id] ?? duplicates[m.id].flatMap { checks[$0] }
            let (findings, notAssessed) = recordChecks(m, workspace: workspace, policy: policy, check: check)
            var inclusion = BatchReviewMember.Inclusion.counted
            if let first = duplicates[m.id] {
                inclusion = .duplicate(of: first)
            } else if let exclusion = workspace.reviewExclusion(for: m.id) {
                inclusion = .excluded(exclusion.reason)
            }
            let note = m.reanalysis.map { r in
                let place = r.originalID.flatMap { workspace[id: $0] } != nil ? "this review" : "this workspace"
                return "Re-analysed copy (\(r.method)); its original is not in \(place), so this copy stands for the measurement."
            }
            return BatchReviewMember(
                id: m.id, findings: findings, notAssessed: notAssessed,
                verdict: ReviewVerdict(findings: findings, notAssessed: notAssessed),
                inclusion: inclusion, note: note
            )
        }

        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let counted = members.filter(\.inclusion.isCounted).compactMap { byID[$0.id] }
        let measured = members.filter { if case .duplicate = $0.inclusion { false } else { true } }.compactMap { byID[$0.id] }
        var findings: [QualityFinding] = []
        var notes: [String] = []
        // Other record types have no condition model, so nothing is compared for them.
        let (conditions, notAssessed) = kind == .size || kind == .zeta
            ? conditionFindings(counted, workspace: workspace, policy: policy)
            : ([], [])
        findings += conditions
        findings += groupingFindings(measured)

        let main = mainValue(for: kind)
        let robust = main.flatMap { value in RobustStatistics(counted.compactMap { value.value(in: $0) }) }

        // Spread of the counted repeats.
        let summary = ReplicateSummary(counted)
        if kind == .size {
            if let rsd = summary[.zAverage]?.relativeStandardDeviationPercent, rsd > policy.zAverageRSDWarningPercent {
                findings.append(QualityFinding(
                    id: "spread-zavg", title: "Repeats disagree: Z-average RSD \(Format.number(rsd, digits: 1)) %",
                    detail: "Above \(Format.number(policy.zAverageRSDWarningPercent, digits: 0)) %. The sample may be changing, settling or contaminated, or the repeats may not be the same sample.",
                    severity: .warning))
            }
            if let sd = summary[.polydispersity]?.standardDeviation, sd > policy.polydispersitySDWarning {
                findings.append(QualityFinding(
                    id: "spread-pdi", title: "Repeats disagree: PdI SD \(Format.number(sd, digits: 3))",
                    detail: "Above \(Format.number(policy.polydispersitySDWarning, digits: 2)). The width of the distribution changes between repeats.",
                    severity: .warning))
            }
        } else if kind == .zeta, let sd = summary[.zetaPotential]?.standardDeviation, sd > policy.zetaSDWarningMillivolts {
            findings.append(QualityFinding(
                id: "spread-zeta", title: "Repeats disagree: zeta SD \(Format.number(sd, digits: 1)) mV",
                detail: "Above \(Format.number(policy.zetaSDWarningMillivolts, digits: 0)) mV. Zeta is judged by its SD in mV, since an RSD is meaningless near 0 mV.",
                severity: .warning))
        }

        // How many repeats there are to judge.
        switch counted.count {
        case 0:
            if !members.isEmpty {
                findings.append(QualityFinding(id: "count-none", title: "No counted records",
                    detail: "Every record in this set is excluded or a duplicate, so it has no result.", severity: .warning))
            }
        case 1:
            findings.append(QualityFinding(id: "count-one", title: "Single measurement",
                detail: "Only one counted record, so there is no SD and nothing to compare it with.", severity: .note))
        case let n where n < policy.minimumRepeats:
            findings.append(QualityFinding(id: "count-few", title: "Only \(n) counted repeats",
                detail: "With fewer than \(policy.minimumRepeats) repeats the SD is very uncertain.", severity: .note))
        default:
            break
        }

        // Outlier screen on the main value. It flags, never excludes.
        if let main, let robust {
            // Counted records that give the value, not counted records: one without
            // a Z-average adds nothing to the median and MAD.
            if robust.count >= policy.minimumRepeatsForOutlierScreen {
                let floor = kind == .zeta
                    ? policy.outlierMinimumScaleMillivolts
                    : policy.outlierMinimumScalePercent / 100 * abs(robust.median)
                for index in members.indices where members[index].inclusion.isCounted {
                    guard let m = byID[members[index].id], let x = main.value(in: m), x.isFinite, let z = robust.modifiedZ(x, minimumScale: floor),
                          abs(z) > policy.outlierModifiedZ else { continue }
                    members[index].findings.append(QualityFinding(
                        id: "outlier",
                        title: "\(main.title) far from the other repeats",
                        detail: "Modified z-score \(Format.number(z, digits: 1)) against the set's median (\(Format.number(robust.median, digits: 1)) \(main.unit)); the policy flags beyond ±\(Format.number(policy.outlierModifiedZ, digits: 1)). Check the record before excluding it: a far value says where to look, not what went wrong.",
                        severity: .warning))
                    members[index].findings.sort { $0.severity > $1.severity }
                    members[index].verdict = ReviewVerdict(findings: members[index].findings, notAssessed: members[index].notAssessed)
                }
            } else if robust.count > 1 {
                notes.append("Outlier screen: needs \(policy.minimumRepeatsForOutlierScreen) or more counted repeats with a \(main.title).")
            }
        }

        return BatchReviewGroup(
            id: id, name: name, kind: kind, members: members,
            findings: findings.sorted { $0.severity > $1.severity },
            notAssessed: notAssessed, notes: notes, related: [],
            measuredSummary: ReplicateSummary(measured), countedSummary: summary, countedRobust: robust
        )
    }

    /// A record's own checks: the stored-number findings, the correlogram checks,
    /// and what could not be checked.
    private static func recordChecks(
        _ m: DLSMeasurement,
        workspace: Workspace,
        policy: BatchReviewPolicy,
        check: CorrelogramCheck?
    ) -> ([QualityFinding], [String]) {
        // NaN or infinity (a failed fit the project file keeps) is no result, so no
        // threshold applies to it; it is listed below as not assessed instead.
        // Only here: elsewhere such a value still shows as a flag.
        var finite = m
        func clean(_ value: inout Double?) { if value?.isFinite == false { value = nil } }
        if var size = finite.size {
            clean(&size.zAverageNanometers)
            clean(&size.polydispersityIndex)
            clean(&size.intercept)
            clean(&size.meanCountRateKilocountsPerSecond)
            finite.size = size
        }
        if var zeta = finite.zeta {
            clean(&zeta.conductivityMilliSiemensPerCentimeter)
            finite.zeta = zeta
        }
        var findings = finite.qualityFindings()
        var notAssessed: [String] = []
        // NaN or infinity (a failed fit the project file keeps) is no result either.
        func missing(_ value: Double?) -> Bool { !(value?.isFinite ?? false) }
        switch m.kind {
        case .size:
            if missing(m.size?.zAverageNanometers) { notAssessed.append("Z-average: not stored or not a number.") }
            // A diameter of zero or less, or a negative PdI, is a failed fit, not a size.
            if let z = m.size?.zAverageNanometers, z.isFinite, z <= 0 {
                findings.append(QualityFinding(
                    id: "z-average-not-positive",
                    title: "Z-average is not a positive size (\(Format.number(z, digits: 1)) nm)",
                    detail: "A diameter must be above zero; this is a failed fit. Exclude the record or re-analyse it.",
                    severity: .problem))
            }
            if let pdi = m.size?.polydispersityIndex, pdi.isFinite, pdi < 0 {
                findings.append(QualityFinding(
                    id: "pdi-negative",
                    title: "PdI is negative (\(Format.number(pdi, digits: 3)))",
                    detail: "A polydispersity index can't be below zero; this is a failed fit. Exclude the record or re-analyse it.",
                    severity: .problem))
            }
            if missing(m.size?.polydispersityIndex) { notAssessed.append("PdI: not stored or not a number.") }
            if missing(m.size?.intercept) { notAssessed.append("Intercept: not stored or not a number, so signal quality is not checked.") }
            if missing(m.size?.meanCountRateKilocountsPerSecond) { notAssessed.append("Count rate: not stored or not a number.") }
            if policy.runsCorrelogramChecks {
                if m.correlogram == nil {
                    notAssessed.append("Correlogram checks: the record has no correlogram.")
                } else {
                    switch check ?? m.correlogramCheck(settings: workspace.analysisSettings(for: m)) {
                    case .checked(let more): findings += more
                    case .notChecked(let reason): notAssessed.append("Correlogram checks: \(reason)")
                    }
                }
            }
        case .zeta:
            if missing(m.zeta?.zetaPotentialMillivolts) { notAssessed.append("Zeta potential: not stored or not a number.") }
            if missing(m.zeta?.conductivityMilliSiemensPerCentimeter) { notAssessed.append("Conductivity: not stored or not a number.") }
            if let conductivity = m.zeta?.conductivityMilliSiemensPerCentimeter, conductivity.isFinite, conductivity < 0 {
                findings.append(QualityFinding(
                    id: "conductivity-negative",
                    title: "Conductivity is negative (\(Format.number(conductivity, digits: 3)) mS/cm)",
                    detail: "A conductivity can't be below zero; the stored value is wrong. Check the record before using its result.",
                    severity: .problem))
            }
        case .other(let name):
            notAssessed.append("\(name.isEmpty ? "This record type" : name) has no quality checks yet.")
        }
        return (findings.sorted { $0.severity > $1.severity }, notAssessed)
    }

    /// What makes two records the same measurement: the instrument's timestamp,
    /// stored results and conditions when there is a timestamp, otherwise the file and record label.
    private static func identity(_ m: DLSMeasurement, properties p: SampleProperties) -> String {
        // Every stored number and condition the review checks for this record type,
        // so two records that differ in any of them are never taken for one measurement.
        // Settings the type doesn't use are left out, as the condition checks ignore them too.
        var numbers: [Double?] = [
            m.size?.zAverageNanometers, m.size?.polydispersityIndex, m.size?.intercept, m.size?.meanCountRateKilocountsPerSecond,
            m.zeta?.zetaPotentialMillivolts, m.zeta?.conductivityMilliSiemensPerCentimeter, m.temperatureCelsius,
            p.temperatureCelsius, p.viscosityMillipascalSeconds,
        ]
        let optics = [p.dispersantRefractiveIndex, p.materialRefractiveIndex, p.materialAbsorption, p.wavelengthNanometers, p.scatteringAngleDegrees]
        var words = [p.dispersantName?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""]
        switch m.kind {
        case .size:
            numbers += optics
        case .zeta:
            numbers.append(p.dielectricConstant)
            let model = zetaModel(p)
            words.append(model.rawValue)
            if model.needsKappaA { numbers += [p.ionicStrengthMolesPerLiter, p.particleRadiusNanometers] }
        case .other:
            numbers += optics + [p.dielectricConstant]
        }
        // Missing, NaN and each infinity stay distinct, so a copy with a bad
        // value is never folded into one that simply lacks it.
        func part(_ value: Double?) -> String {
            guard let value else { return "none" }
            if value.isNaN { return "nan" }
            if value.isInfinite { return value > 0 ? "+inf" : "-inf" }
            return WorkspaceExport.number(value)
        }
        let results = numbers.map(part) + words
        // The type too, since the sets are split by type afterwards.
        let kind = idPart(m.kind)
        if let time = m.measuredAtLocal, !time.isEmpty {
            return key(["time", kind, m.sampleName.lowercased(), time] + results)
        }
        return key(["source", kind, m.source.fileName, m.source.record] + results)
    }

    /// Whether two correlograms are the same curve, with NaN equal to NaN (the
    /// project file keeps non-finite values, and `==` would call two copies different).
    private static func sameCurve(_ a: Correlogram?, _ b: Correlogram?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        func same(_ x: [Double], _ y: [Double]) -> Bool {
            x.count == y.count && zip(x, y).allSatisfy { $0 == $1 || ($0.isNaN && $1.isNaN) }
        }
        let baselines = a.baseline == b.baseline || (a.baseline?.isNaN == true && b.baseline?.isNaN == true)
        return same(a.lagMicroseconds, b.lagMicroseconds) && same(a.values, b.values)
            && a.interpretation == b.interpretation && a.isValidated == b.isValidated && baselines
    }

    /// The zeta conversion a record uses: no model means Smoluchowski.
    private static func zetaModel(_ p: SampleProperties) -> ZetaPotentialModel { p.zetaModel ?? .smoluchowski }

    /// Joins parts with each one prefixed by its length, so a separator inside a
    /// file, sample or type name can't make two different lists give one key.
    private static func key(_ parts: [String]) -> String {
        parts.map { "\($0.count):\($0)" }.joined(separator: "|")
    }

    // MARK: Set-level checks

    /// Compares the conditions each counted record was measured under: the values
    /// the file stored and the user entered, never water's reference values, so a
    /// value nobody gave is reported as unknown rather than assumed equal.
    ///
    /// The conditions a result depends on (temperature, viscosity, and the
    /// dispersant refractive index for size or dielectric constant for zeta) are
    /// not assessed when some or all records don't give them, which makes the set
    /// "not fully checked". For pure water, viscosity and dielectric constant
    /// follow from the temperature, so those count as known when the temperature
    /// is. The refractive index does not: the size fit never assumes it, so it
    /// must be given.
    private static func conditionFindings(
        _ records: [DLSMeasurement],
        workspace: Workspace,
        policy: BatchReviewPolicy
    ) -> (findings: [QualityFinding], notAssessed: [String]) {
        // A single record has nothing to differ from, but a condition it doesn't
        // give still leaves its result unchecked.
        guard !records.isEmpty else { return ([], []) }
        var findings: [QualityFinding] = []
        var notAssessed: [String] = []
        // A value the settings panel would refuse (not a finite number, below
        // absolute zero, a viscosity of zero, an angle past 180°) can still arrive
        // from a file or project.
        // It is a problem, and is then treated as not given.
        var properties = records.map { workspace.carriedProperties(of: $0) }
        // Only the settings this record type's reviewed results depend on: not the
        // CONTIN size range (the review doesn't judge distributions), and Henry's
        // inputs only for records whose model uses them.
        let used: [SampleSetting] = records.first?.kind == .zeta
            ? [.temperature, .viscosity, .dielectricConstant, .ionicStrength, .particleRadius]
            : [.temperature, .viscosity, .dispersantRefractiveIndex, .wavelength, .scatteringAngle,
               .materialRefractiveIndex, .materialAbsorption]
        for setting in used {
            var impossible: [Double] = []
            var reason: String?
            for index in properties.indices {
                if setting == .ionicStrength || setting == .particleRadius, !Self.zetaModel(properties[index]).needsKappaA { continue }
                // NaN or infinity counts too: a fit given it would not use a default.
                guard let value = properties[index][keyPath: setting.keyPath],
                      let problem = setting.problem(with: value) else { continue }
                impossible.append(value)
                reason = problem
                properties[index][keyPath: setting.keyPath] = nil
            }
            guard let reason else { continue }
            let label = setting.longName.prefix(1).uppercased() + setting.longName.dropFirst()
            let unit = setting.unit.isEmpty ? "" : " \(setting.unit)"
            let shown = impossible.map { Format.number($0 * setting.displayScale, digits: 2) + unit }.joined(separator: ", ")
            findings.append(QualityFinding(
                id: "condition-impossible-\(setting.rawValue)",
                title: "\(label) is not possible: \(shown)",
                detail: "\(reason) The value came from the file or project; correct it in the sample settings.",
                severity: .problem))
        }
        // Water's values at each record's temperature, for pure-water records.
        let water = properties.map { p -> SampleProperties? in
            guard SampleSettingsResolver.isWater(p.dispersantName), let t = p.temperatureCelsius else { return nil }
            // Only what the analyzers fill in for water themselves: viscosity and
            // dielectric constant, never the refractive index.
            return SampleSettingsResolver.water(at: t)
        }

        func compare(
            _ id: String,
            _ name: String,
            _ unit: String,
            digits: Int,
            severity: QualitySeverity,
            required: Bool = true,
            followsFromWater: Bool = false,
            fallback: Double? = nil,
            _ stored: (SampleProperties) -> Double?,
            differ: (Double, Double) -> Bool
        ) {
            // A pure-water record that doesn't give a value uses water's at its
            // temperature, so water's stands in for it. That is compared even when
            // no record gives the value: a temperature difference inside its own
            // tolerance can still move water's viscosity past the relative one.
            // NaN or infinity (kept by the project file) is no value either.
            func get(_ p: SampleProperties) -> Double? { stored(p).flatMap { $0.isFinite ? $0 : nil } }
            // A value the fits fill in when it is missing (the Zetasizer Nano's
            // wavelength and angle) is compared as that value.
            let given = properties.compactMap { get($0) ?? fallback }
            let values = followsFromWater
                ? zip(properties, water).compactMap { get($0.0) ?? $0.1.flatMap(get) }
                : given
            if let low = values.min(), let high = values.max(), differ(low, high) {
                let suffix = unit.isEmpty ? "" : " \(unit)"
                findings.append(QualityFinding(
                    id: "condition-\(id)",
                    title: "\(name.prefix(1).uppercased() + name.dropFirst()) differs: \(Format.number(low, digits: digits))–\(Format.number(high, digits: digits))\(suffix)",
                    detail: severity == .problem
                        ? "These repeats were not measured under the same conditions, so their mean ± SD mixes conditions. Exclude the odd ones out, or check the sample settings."
                        : "Only volume and number distributions depend on this, but the repeats should still agree.",
                    severity: severity))
            }
            if required {
                let unknown = zip(properties, water).filter { get($0.0) == nil && !(followsFromWater && $0.1.flatMap(get) != nil) }.count
                if unknown > 0 {
                    let label = name.prefix(1).uppercased() + name.dropFirst()
                    notAssessed.append(properties.count == 1
                        ? "\(label): the record doesn't give it."
                        : unknown == properties.count
                        ? "\(label): no record gives it, so the repeats can't be shown to match."
                        : "\(label): unknown for \(unknown) of \(properties.count) records, so those can't be compared with the others.")
                }
            }
        }

        let relative = { (low: Double, high: Double) in high - low > policy.relativePropertyTolerance * max(abs(low), abs(high)) }
        compare("temperature", "temperature", "°C", digits: 1, severity: .problem, \.temperatureCelsius) {
            $1 - $0 > policy.temperatureToleranceCelsius
        }
        compare("viscosity", "viscosity", "mPa·s", digits: 4, severity: .problem, followsFromWater: true, \.viscosityMillipascalSeconds, differ: relative)
        let zeta = records.first?.kind == .zeta
        // The zeta conversion doesn't use the dispersant refractive index.
        if !zeta {
            compare("dispersant-ri", "dispersant refractive index", "", digits: 3, severity: .problem, followsFromWater: true,
                    \.dispersantRefractiveIndex, differ: relative)
        }
        if !zeta {
            // The size fits use the wavelength and angle (through q); the zeta
            // conversion doesn't. Missing ones are fitted at the defaults, so they
            // are compared as those.
            let defaults = AnalysisSettings()
            compare("wavelength", "wavelength", "nm", digits: 1, severity: .problem, required: false,
                    fallback: defaults.wavelengthNanometers, \.wavelengthNanometers) {
                $1 - $0 > policy.wavelengthToleranceNanometers
            }
            compare("angle", "detector angle", "°", digits: 1, severity: .problem, required: false,
                    fallback: defaults.scatteringAngleDegrees, \.scatteringAngleDegrees) {
                $1 - $0 > policy.angleToleranceDegrees
            }
        }
        if zeta {
            compare("dielectric", "dielectric constant", "", digits: 2, severity: .problem, followsFromWater: true, \.dielectricConstant, differ: relative)
            // The model that turned mobility into potential (no model means
            // Smoluchowski, as the analysis settings resolve it), and the Henry
            // inputs, compared only between records whose model uses them.
            let models = Set(properties.map(Self.zetaModel))
            let henry = zip(records, properties).filter { Self.zetaModel($0.1).needsKappaA }
            // The radius the conversion uses: the stored one, else half the Z-average,
            // as ZetaAnalyzer falls back to. A Z-average of zero or less gives no radius.
            func radius(_ m: DLSMeasurement, _ p: SampleProperties) -> Double? {
                if let r = p.particleRadiusNanometers { return r }
                guard let z = m.size?.zAverageNanometers, z.isFinite, z > 0 else { return nil }
                return z / 2
            }
            let inputs: [(String, String, String, Int, (DLSMeasurement, SampleProperties) -> Double?)] = [
                ("ionic-strength", "ionic strength", "mol/L", 4, { $1.ionicStrengthMolesPerLiter }),
                ("particle-radius", "particle radius", "nm", 1, radius),
            ]
            for (id, name, unit, digits, value) in inputs {
                let found = henry.map { value($0.0, $0.1).flatMap { $0.isFinite ? $0 : nil } }
                let values = found.compactMap { $0 }
                // Henry's function can't be applied without the input, so a record
                // missing it has a potential the review can't vouch for.
                let unknown = found.count - values.count
                if unknown > 0 {
                    let label = name.prefix(1).uppercased() + name.dropFirst()
                    notAssessed.append(found.count == 1
                        ? "\(label): the record uses Henry's function but doesn't give it."
                        : unknown == found.count
                        ? "\(label): no record using Henry's function gives it, so the repeats can't be shown to match."
                        : "\(label): unknown for \(unknown) of \(found.count) records using Henry's function, so those can't be compared with the others.")
                }
                if let low = values.min(), let high = values.max(), relative(low, high) {
                    findings.append(QualityFinding(
                        id: "condition-\(id)",
                        title: "\(name.prefix(1).uppercased() + name.dropFirst()) differs: \(Format.number(low, digits: digits))–\(Format.number(high, digits: digits)) \(unit)",
                        detail: "These repeats were converted with Henry's function using different inputs, so their mean ± SD mixes conditions.",
                        severity: .problem))
                }
            }
            if models.count > 1 {
                findings.append(QualityFinding(
                    id: "condition-zeta-model",
                    title: "Zeta models differ: \(models.map(\.displayName).sorted().joined(separator: ", "))",
                    detail: "These potentials were converted from mobility with different models, so their mean ± SD mixes methods.",
                    severity: .problem))
            }
        } else {
            compare("material-ri", "material refractive index", "", digits: 3, severity: .warning, required: false, \.materialRefractiveIndex, differ: relative)
            compare("material-absorption", "material absorption", "", digits: 3, severity: .warning, required: false, \.materialAbsorption, differ: relative)
        }

        // Pure-water aliases ("Water", "H2O") are one dispersant to the analyzers.
        let names = properties.map { p -> String in
            if SampleSettingsResolver.isWater(p.dispersantName) { return "water" }
            return p.dispersantName?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        }
        let known = Set(names.filter { !$0.isEmpty })
        let unnamed = names.filter(\.isEmpty).count
        if unnamed > 0 {
            notAssessed.append(names.count == 1
                ? "Dispersant: the record doesn't name it."
                : unnamed == names.count
                ? "Dispersant: no record names it, so the repeats can't be shown to use the same one."
                : "Dispersant: not named for \(unnamed) of \(names.count) records, so those can't be compared with the others.")
        }
        if known.count > 1 {
            let shown = Set(properties.compactMap { $0.dispersantName?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }).sorted()
            findings.append(QualityFinding(
                id: "condition-dispersant",
                title: "Dispersants differ: \(shown.joined(separator: ", "))",
                detail: "These repeats were measured in different dispersants, so their mean ± SD mixes conditions.",
                severity: .problem))
        }
        // Warn when entered Sample Settings override a conflicting stored condition
        // on a record whose stored numbers were not recomputed with those overrides.
        let overrideChecked: [SampleSetting] = zeta
            ? [.temperature, .viscosity, .dielectricConstant]
            : [.temperature, .viscosity, .dispersantRefractiveIndex]
        var overriddenSettings: [SampleSetting] = []
        var overriddenRecords = 0
        for m in records {
            let entered = workspace.sampleSettings(for: m.id)
            guard !entered.isEmpty else { continue }
            let storedWater = SampleSettingsResolver.waterReference(m, override: SampleProperties())
            var recordOverridden = false
            for setting in overrideChecked {
                guard let overrideValue = entered[keyPath: setting.keyPath], overrideValue.isFinite else { continue }
                let storedValue = m.storedProperties[keyPath: setting.keyPath] ?? storedWater?[keyPath: setting.keyPath]
                guard let storedValue, storedValue.isFinite else { continue }
                if abs(overrideValue - storedValue) > 1e-9 * max(1, abs(overrideValue), abs(storedValue)) {
                    recordOverridden = true
                    if !overriddenSettings.contains(setting) { overriddenSettings.append(setting) }
                }
            }
            if recordOverridden { overriddenRecords += 1 }
        }
        if overriddenRecords > 0 {
            let names = overriddenSettings.map(\.longName).joined(separator: ", ")
            findings.append(QualityFinding(
                id: "condition-override-unrecomputed",
                title: "Sample settings override stored \(names) without re-analysis",
                detail: "Entering Sample Settings does not recompute stored results. Re-analyse the \(overriddenRecords == 1 ? "affected record" : "\(overriddenRecords) affected records") so the reported results match the updated conditions.",
                severity: .warning))
        }
        return (findings, notAssessed)
    }

    /// A set grouped by name alone may hold separate preparations that share a
    /// name. Spanning files or days is the clue worth showing.
    private static func groupingFindings(_ records: [DLSMeasurement]) -> [QualityFinding] {
        guard records.count > 1 else { return [] }
        let files = Set(records.map(\.source.fileName))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let days = Set(records.compactMap { $0.measuredAtLocal.flatMap(MeasurementTime.date(fromLocal:)) }
            .map { calendar.startOfDay(for: $0) })
        var spans: [String] = []
        if files.count > 1 { spans.append("\(files.count) files") }
        if days.count > 1 { spans.append("\(days.count) days") }
        guard !spans.isEmpty else { return [] }
        return [QualityFinding(
            id: "grouping",
            title: "Grouped by name across \(spans.joined(separator: " and "))",
            detail: "Check these are repeats of one preparation. Separate preparations that share a name should be reviewed apart; rename one to split the set.",
            severity: .note)]
    }
}

// MARK: Export

public extension BatchReview {
    /// One row per record: every measured record, duplicate, average and
    /// re-analysis, with whether it was counted and why not, its findings and the
    /// checks that could not run, and its set's counted and measured totals and
    /// statistics. Nothing is left out, so the denominators can be checked.
    func csv(_ workspace: Workspace, separator: WorkspaceExport.Separator = .comma) -> String {
        func cell(_ value: String) -> String { WorkspaceExport.cell(value, separator) }
        let header = [
            "Set", "Type", "Set result", "Counted in set", "Measured in set", "Set value", "Set mean", "Set SD", "Set RSD %",
            "Set median", "Set findings", "Set not assessed", "Set notes", "Name", "File", "Record", "Measured", "Counted",
            "Not counted because", "Record result", "Record findings", "Record not assessed",
            "Z-Average (d.nm)", "PdI", "Zeta (mV)", "Temperature (°C)", "Policy",
        ]
        var lines = [header.map(cell).joined(separator: separator.rawValue)]
        for group in groups {
            let main = group.mainValue
            let stats = main.flatMap { group.countedSummary[$0] }
            let setColumns: [String] = [
                cell(group.name), cell(group.kind.displayName), cell(group.verdict.title),
                String(group.countedIDs.count), String(group.measuredCount),
                cell(main.map { $0.unit.isEmpty ? $0.title : "\($0.title) (\($0.unit))" } ?? ""),
                WorkspaceExport.number(stats?.mean), WorkspaceExport.number(stats?.standardDeviation),
                stats?.relativeStandardDeviationPercent.map { Format.number($0, digits: 2) } ?? "",
                WorkspaceExport.number(group.countedRobust?.median),
                cell(group.findings.map(\.title).joined(separator: "; ")),
                cell(group.notAssessed.joined(separator: " ")),
                cell(group.notes.joined(separator: " ")),
            ]
            func recordColumns(_ id: DLSMeasurement.ID, counted: Bool, because: String, result: String, findings: String, notAssessed: String) -> [String] {
                let m = workspace[id: id]
                return [
                    cell(m?.displayName ?? ""), cell(m?.source.fileName ?? ""), cell(m?.source.record ?? ""),
                    cell(m?.measuredAtLocal ?? ""), counted ? "yes" : "no", cell(because), cell(result),
                    cell(findings), cell(notAssessed),
                    WorkspaceExport.number(m?.size?.zAverageNanometers), WorkspaceExport.number(m?.size?.polydispersityIndex),
                    // The temperature the review compared: a Sample Settings override wins over the file's.
                    WorkspaceExport.number(m?.zeta?.zetaPotentialMillivolts),
                    WorkspaceExport.number(m.flatMap { workspace.carriedProperties(of: $0).temperatureCelsius }),
                    cell(policy.label),
                ]
            }
            for member in group.members {
                let because: String = switch member.inclusion {
                case .counted: ""
                case .excluded(let reason): "Excluded: \(reason)"
                case .duplicate(let first): "Duplicate of \(workspace[id: first]?.displayName ?? "another record")"
                }
                let record = recordColumns(
                    member.id, counted: member.inclusion.isCounted, because: because, result: member.verdict.title,
                    findings: member.findings.map(\.title).joined(separator: "; "),
                    notAssessed: ([member.note].compactMap { $0 } + member.notAssessed).joined(separator: " "))
                lines.append((setColumns + record).joined(separator: separator.rawValue))
            }
            for item in group.related {
                let record = recordColumns(item.id, counted: false, because: item.reason, result: "", findings: "", notAssessed: "")
                lines.append((setColumns + record).joined(separator: separator.rawValue))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
