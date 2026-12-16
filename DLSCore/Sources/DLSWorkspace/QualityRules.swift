import Foundation

/// The columns of the size quality report (Figma 10): one rule per column, graded
/// for every size record. The thresholds are DLSKit's rules of thumb, written down
/// here so the report can say what it held each record to. They are not Malvern's
/// pass/fail criteria, and the fit rules use DLSKit's own cumulants fit
/// (`correlogramCheck`), not Malvern's Fit Error or In Range figures.
public enum QualityRule: String, Sendable, Hashable, CaseIterable, Identifiable {
    case intercept
    case polydispersity
    case countRate
    case inRange
    case cumulantsFit
    case multimodal
    case cumulantsVsDistribution

    public var id: Self { self }

    /// The column title, as in the Figma file.
    public var title: String {
        switch self {
        case .intercept: "Intercept"
        case .polydispersity: "PdI"
        case .countRate: "Count rate"
        case .inRange: "In range"
        case .cumulantsFit: "Cum. fit"
        case .multimodal: "Multimodal"
        case .cumulantsVsDistribution: "Cum. vs dist."
        }
    }

    /// What the rule checks and its limits, for the column's help tag.
    public var summary: String {
        switch self {
        case .intercept:
            "Correlogram intercept. Meets 0.85–1.0; fails below 0.5 or above 1.0."
        case .polydispersity:
            "Polydispersity index. Meets ≤ 0.5; fails above 0.7."
        case .countRate:
            "Mean count rate. Fails below 10 kcps; borderline when a subrun is a robust outlier and 10 % or more from the median."
        case .inRange:
            "Intensity in the outer three bins at either end of the size range. Meets below 1 %; fails at 5 % or more."
        case .cumulantsFit:
            "DLSKit's cumulants fit of the correlogram: residuals, baseline and drift."
        case .multimodal:
            "Intensity peaks. Meets with one; borderline with more."
        case .cumulantsVsDistribution:
            "Z-average against the main intensity peak. Meets within 15 %; fails beyond 30 %."
        }
    }
}

/// How a record does on one rule, mildest first.
public enum QualityGrade: Int, Sendable, Hashable, Comparable {
    case meets
    case borderline
    case fails

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .meets: "Meets rule"
        case .borderline: "Borderline"
        case .fails: "Fails"
        }
    }
}

/// One cell of the report: the grade, the value it was judged on, and, for a
/// record that misses, the probable cause.
public struct QualityRuleResult: Sendable, Hashable, Identifiable {
    public var rule: QualityRule
    /// Nil when the record lacks the number, so the rule did not run.
    public var grade: QualityGrade?
    public var value: String
    public var cause: String?
    /// True while the rule's check is still running (the cumulants fit), so its
    /// grade is not known yet rather than impossible to give.
    public var isPending: Bool

    public var id: QualityRule { rule }

    public init(rule: QualityRule, grade: QualityGrade?, value: String, cause: String? = nil, isPending: Bool = false) {
        self.rule = rule
        self.grade = grade
        self.value = value
        self.cause = cause
        self.isPending = isPending
    }

    static func notChecked(_ rule: QualityRule, _ reason: String = "Not in file") -> Self {
        Self(rule: rule, grade: nil, value: reason)
    }

    static func pending(_ rule: QualityRule) -> Self {
        Self(rule: rule, grade: nil, value: "Checking", isPending: true)
    }
}

/// A size record's row in the report.
public struct QualityRuleRow: Sendable, Hashable, Identifiable {
    public var id: DLSMeasurement.ID
    public var results: [QualityRuleResult]

    public init(id: DLSMeasurement.ID, results: [QualityRuleResult]) {
        self.id = id
        self.results = results
    }

    /// The worst grade of the rules that ran, or nil when none ran. A record
    /// whose fit is still running has no grade until the fit could no longer
    /// change it: a miss stands, but a pass waits for the fit.
    public var grade: QualityGrade? {
        let worst = results.compactMap(\.grade).max()
        if isPending, (worst ?? .meets) == .meets { return nil }
        return worst
    }

    /// True while a rule's check is still running.
    public var isPending: Bool { results.contains(where: \.isPending) }

    /// The rules that missed, worst first: what the record's advice is about.
    public var misses: [QualityRuleResult] {
        results.filter { ($0.grade ?? .meets) > .meets }
            .sorted { ($0.grade ?? .meets) > ($1.grade ?? .meets) }
    }

    public subscript(rule: QualityRule) -> QualityRuleResult? {
        results.first { $0.rule == rule }
    }
}

public enum QualityRuleLimits {
    public static let interceptMeets = 0.85...1.0
    public static let interceptFailsBelow = 0.5
    public static let interceptFailsAbove = 1.0
    public static let polydispersityMeetsAtMost = 0.5
    public static let polydispersityFailsAbove = 0.7
    public static let minimumCountRateKilocountsPerSecond = 10.0
    /// A subrun counts as far from the others only when it is both a robust
    /// outlier and at least this fraction away from the median count rate.
    public static let subrunOutlierFraction = 0.1
    /// Bins counted at each end of the size range for the in-range rule.
    public static let edgeBins = 3
    public static let edgePercentMeetsBelow = 1.0
    public static let edgePercentFailsAt = 5.0
    public static let zAverageVsPeakMeetsPercent = 15.0
    public static let zAverageVsPeakFailsPercent = 30.0
}

public extension DLSMeasurement {
    /// Whether the size quality report has a row for the record: a size record
    /// with results or a distribution.
    var hasQualityRuleRow: Bool { kind != .zeta && (size != nil || distribution != nil) }

    /// The record's row of the size quality report, or nil for zeta records.
    /// `correlogramCheck` is the result of `correlogramCheck(settings:)`, which the
    /// caller runs off the main actor; pass nil while it is still running.
    func qualityRuleRow(correlogramCheck: CorrelogramCheck?) -> QualityRuleRow? {
        guard hasQualityRuleRow else { return nil }
        return QualityRuleRow(id: id, results: QualityRule.allCases.map { rule in
            switch rule {
            case .intercept: interceptResult
            case .polydispersity: polydispersityResult
            case .countRate: countRateResult
            case .inRange: inRangeResult
            case .cumulantsFit: Self.fitResult(correlogramCheck, isAverage: origin.isAverage)
            case .multimodal: multimodalResult
            case .cumulantsVsDistribution: cumulantsVsDistributionResult
            }
        })
    }
}

private extension DLSMeasurement {
    typealias Limits = QualityRuleLimits

    var interceptResult: QualityRuleResult {
        guard let value = size?.intercept, value.isFinite else { return .notChecked(.intercept) }
        let text = Format.number(value, digits: 3)
        if Limits.interceptMeets.contains(value) {
            return QualityRuleResult(rule: .intercept, grade: .meets, value: text)
        }
        let fails = value < Limits.interceptFailsBelow || value > Limits.interceptFailsAbove
        let cause = value < Limits.interceptMeets.lowerBound
            ? "Below 0.85: low signal or very large particles."
            : "Above 1.0: multiple scattering or number fluctuations. The sample may be too concentrated."
        return QualityRuleResult(rule: .intercept, grade: fails ? .fails : .borderline, value: text, cause: cause)
    }

    var polydispersityResult: QualityRuleResult {
        guard let value = size?.polydispersityIndex, value.isFinite else { return .notChecked(.polydispersity) }
        let text = Format.number(value, digits: 3)
        if value < 0 {
            return QualityRuleResult(rule: .polydispersity, grade: .fails, value: text,
                                     cause: "Negative PdI: the cumulants fit failed. Re-analyse or exclude the record.")
        }
        if value <= Limits.polydispersityMeetsAtMost {
            return QualityRuleResult(rule: .polydispersity, grade: .meets, value: text)
        }
        let fails = value > Limits.polydispersityFailsAbove
        return QualityRuleResult(
            rule: .polydispersity, grade: fails ? .fails : .borderline, value: text,
            cause: fails
                ? "Very broad distribution: the sample may not suit DLS, and the Z-average is not meaningful."
                : "Broad distribution: rely on the size distribution rather than the Z-average."
        )
    }

    var countRateResult: QualityRuleResult {
        guard let value = size?.meanCountRateKilocountsPerSecond, value.isFinite else { return .notChecked(.countRate) }
        let text = "\(Format.number(value, digits: 1)) kcps"
        if value < Limits.minimumCountRateKilocountsPerSecond {
            return QualityRuleResult(rule: .countRate, grade: .fails, value: text,
                                     cause: "Too little scattering for a reliable result. Raise the concentration.")
        }
        if let subruns, subruns.count >= SubrunChronology.minimumCount {
            let chronology = SubrunChronology(subruns: subruns)
            // Subruns that agree very closely have a tiny MAD, which makes any small
            // wobble score high; a subrun also has to sit 10 % from the median.
            let median = chronology.medianKilocountsPerSecond ?? 0
            let outliers = chronology.entries.filter { entry in
                abs(entry.robustZ ?? 0) >= SubrunChronology.notableRobustZ
                    && median > 0 && abs(entry.meanCountRateKilocountsPerSecond - median) / median >= Limits.subrunOutlierFraction
            }
            if !outliers.isEmpty {
                let which = outliers.count == 1 ? "Subrun \(outliers[0].index) is" : "\(outliers.count) subruns are"
                return QualityRuleResult(rule: .countRate, grade: .borderline, value: text,
                                         cause: "\(which) far from the median count rate: dust or aggregates passing the beam.")
            }
        }
        return QualityRuleResult(rule: .countRate, grade: .meets, value: text)
    }

    var inRangeResult: QualityRuleResult {
        guard let distribution, let intensity = distribution.intensityPercent,
              intensity.count > 2 * Limits.edgeBins
        else { return .notChecked(.inRange, "No distribution") }
        // An unreadable bin leaves the edge share and the total unknown, so the
        // rule does not run rather than treating the bin as empty.
        guard intensity.allSatisfy(\.isFinite) else { return .notChecked(.inRange, "Unreadable distribution") }
        let finite = intensity.map { max($0, 0) }
        let total = finite.reduce(0, +)
        guard total > 0 else { return .notChecked(.inRange, "No distribution") }
        let low = finite.prefix(Limits.edgeBins).reduce(0, +) / total * 100
        let high = finite.suffix(Limits.edgeBins).reduce(0, +) / total * 100
        let edge = low + high
        let text = "\(Format.number(edge, digits: 1)) % at edges"
        if edge < Limits.edgePercentMeetsBelow {
            return QualityRuleResult(rule: .inRange, grade: .meets, value: text)
        }
        let cause = high >= low
            ? "Intensity at the top of the size range: large particles or sedimentation."
            : "Intensity at the bottom of the size range: noise or a weak signal."
        return QualityRuleResult(rule: .inRange, grade: edge >= Limits.edgePercentFailsAt ? .fails : .borderline,
                                 value: text, cause: cause)
    }

    static func fitResult(_ check: CorrelogramCheck?, isAverage: Bool) -> QualityRuleResult {
        switch check {
        case nil:
            return isAverage ? .notChecked(.cumulantsFit, "Average") : .pending(.cumulantsFit)
        case .notChecked?:
            return .notChecked(.cumulantsFit, "Not fitted")
        case .checked(let findings)?:
            let worst = findings.filter { $0.severity > .note }.max { $0.severity < $1.severity }
            guard let worst else {
                return QualityRuleResult(rule: .cumulantsFit, grade: .meets, value: "Clean")
            }
            return QualityRuleResult(rule: .cumulantsFit, grade: worst.severity == .problem ? .fails : .borderline,
                                     value: worst.title, cause: worst.detail)
        }
    }

    var multimodalResult: QualityRuleResult {
        guard let peaks = size?.intensityPeaks, !peaks.isEmpty else { return .notChecked(.multimodal) }
        // The files keep a fixed number of peak slots; unused ones have no area.
        let count = peaks.filter { ($0.areaPercent ?? 0) > 0 && $0.meanNanometers.isFinite && $0.meanNanometers > 0 }.count
        guard count > 0 else { return .notChecked(.multimodal) }
        let text = count == 1 ? "1 peak" : "\(count) peaks"
        if count == 1 {
            return QualityRuleResult(rule: .multimodal, grade: .meets, value: text)
        }
        return QualityRuleResult(rule: .multimodal, grade: .borderline, value: text,
                                 cause: "More than one population, or a noisy distribution. Read the distribution, not the Z-average.")
    }

    var cumulantsVsDistributionResult: QualityRuleResult {
        if let zAverage = size?.zAverageNanometers, zAverage.isFinite, zAverage <= 0 {
            return QualityRuleResult(rule: .cumulantsVsDistribution, grade: .fails,
                                     value: "\(Format.number(zAverage, digits: 1)) nm",
                                     cause: "Z-average is zero or negative: the cumulants fit failed. Re-analyse or exclude the record.")
        }
        guard let zAverage = size?.zAverageNanometers, zAverage.isFinite, zAverage > 0,
              let main = size?.intensityPeaks
                  .filter({ ($0.areaPercent ?? 0) > 0 && $0.meanNanometers.isFinite && $0.meanNanometers > 0 })
                  .max(by: { ($0.areaPercent ?? 0) < ($1.areaPercent ?? 0) })
        else { return .notChecked(.cumulantsVsDistribution) }
        let difference = abs(zAverage - main.meanNanometers) / main.meanNanometers * 100
        let text = "\(Format.number(difference, digits: 0)) % apart"
        if difference <= Limits.zAverageVsPeakMeetsPercent {
            return QualityRuleResult(rule: .cumulantsVsDistribution, grade: .meets, value: text)
        }
        return QualityRuleResult(
            rule: .cumulantsVsDistribution,
            grade: difference > Limits.zAverageVsPeakFailsPercent ? .fails : .borderline,
            value: text,
            cause: "Z-average and main peak differ by \(Format.number(difference, digits: 0)) %: a broad or multimodal sample, where the Z-average misleads."
        )
    }
}

// MARK: Advice

/// A one-line tip per record (Figma 25, Advice badges): the worst missed rule's
/// cause, or that the record meets every rule that ran.
public struct QualityAdvice: Sendable, Hashable {
    public var grade: QualityGrade?
    public var title: String
    public var detail: String

    public init(row: QualityRuleRow) {
        grade = row.grade
        if let worst = row.misses.first, let cause = worst.cause {
            title = "\(worst.rule.title): \(worst.value)"
            detail = cause
        } else if row.grade == nil, row.isPending {
            title = "Checking"
            detail = "The cumulants fit is still running."
        } else if row.grade == nil {
            title = "Not checked"
            detail = "The record has none of the numbers the rules read."
        } else {
            title = "Data meet quality criteria"
            detail = "Every rule that could run passed."
        }
    }
}

/// Counts for the report's summary cards.
public struct QualityRuleSummary: Sendable, Hashable {
    public var pass = 0
    public var check = 0
    public var fail = 0
    public var notChecked = 0
    /// Records with no miss yet whose fit is still running.
    public var checking = 0

    public init(rows: [QualityRuleRow]) {
        for row in rows {
            switch row.grade {
            case .meets?: pass += 1
            case .borderline?: check += 1
            case .fails?: fail += 1
            case nil:
                if row.isPending { checking += 1 } else { notChecked += 1 }
            }
        }
    }
}
