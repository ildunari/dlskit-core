import Foundation

/// Descriptive statistics of a record's subrun count rates in acquisition order.
///
/// This describes the series; it does not classify it. A subrun far from the
/// median, or a trend across the run, can come from dust or other transient
/// scatterers, from aggregation or sedimentation, from thermal equilibration, or
/// from attenuator and position changes. The findings say what the numbers are and
/// leave the cause to the user. Subrun means over 10 s cannot show spikes inside a
/// subrun. Method and limits: docs/subruns.md.
public struct SubrunChronology: Sendable, Hashable, Codable {
    /// Subruns needed before robust scores and a trend are reported.
    public static let minimumCount = 4
    /// |robust z| at or above this is named in the findings. A display threshold
    /// (Iglewicz and Hoaglin's 3.5 for the modified z-score), not a test.
    public static let notableRobustZ = 3.5
    /// 1.4826 × MAD estimates the standard deviation of normally distributed data.
    public static let madScale = 1.4826

    public struct Entry: Sendable, Hashable, Codable {
        public var index: Int
        public var meanCountRateKilocountsPerSecond: Double
        public var elapsedSeconds: Double?
        public var selected: Bool?
        /// (rate − median) / (1.4826 × MAD). Nil with fewer than four subruns or a
        /// zero MAD.
        public var robustZ: Double?
    }

    /// An ordinary least-squares line of ln(count rate) against elapsed time.
    public struct Trend: Sendable, Hashable, Codable {
        /// The fitted change per minute, as a percentage: (exp(slope × 60 s) − 1) × 100.
        public var percentPerMinute: Double
        /// Coefficient of determination of the line on the log scale; nil when every
        /// rate is equal.
        public var rSquared: Double?
        /// Time from the first to the last subrun timestamp.
        public var spanSeconds: Double
    }

    public var entries: [Entry]
    public var medianKilocountsPerSecond: Double?
    /// Median absolute deviation from the median, unscaled, in kcps.
    public var madKilocountsPerSecond: Double?
    /// Highest over lowest subrun count rate. Nil when the lowest is not positive.
    public var maxToMinRatio: Double?
    public var trend: Trend?
    public var allMeanKilocountsPerSecond: Double?
    /// Mean count rate of the subruns the stored result used, when known.
    public var selectedMeanKilocountsPerSecond: Double?
    public var selectedCount: Int?
    /// (selected mean − all mean) / all mean × 100: how far the stored result's
    /// subrun set sits from the whole acquisition.
    public var selectionShiftPercent: Double?
    /// Plain sentences describing the series, for the app and the CLI.
    public var findings: [String]

    public init(subruns: [Subrun]) {
        let ordered = subruns.sorted { $0.index < $1.index }
        let rates = ordered.map(\.meanCountRateKilocountsPerSecond)
        let n = rates.count
        var findings: [String] = []

        let median = Self.median(rates)
        medianKilocountsPerSecond = median
        let mad = median.flatMap { m in Self.median(rates.map { abs($0 - m) }) }
        madKilocountsPerSecond = mad
        let scale = mad.map { $0 * Self.madScale }
        let scoring = n >= Self.minimumCount && (scale ?? 0) > 0
        entries = ordered.map { run in
            Entry(
                index: run.index,
                meanCountRateKilocountsPerSecond: run.meanCountRateKilocountsPerSecond,
                elapsedSeconds: run.elapsedSeconds,
                selected: run.selected,
                robustZ: scoring ? (run.meanCountRateKilocountsPerSecond - median!) / scale! : nil
            )
        }

        if let low = rates.min(), let high = rates.max(), low > 0 {
            maxToMinRatio = high / low
        } else {
            maxToMinRatio = nil
        }
        allMeanKilocountsPerSecond = n > 0 ? rates.reduce(0, +) / Double(n) : nil

        let known = ordered.allSatisfy { $0.selected != nil }
        let used = ordered.filter { $0.selected == true }
        if n > 0, known, !used.isEmpty {
            selectedCount = used.count
            let mean = used.map(\.meanCountRateKilocountsPerSecond).reduce(0, +) / Double(used.count)
            selectedMeanKilocountsPerSecond = mean
            selectionShiftPercent = allMeanKilocountsPerSecond.flatMap { all in all > 0 ? (mean - all) / all * 100 : nil }
        } else {
            selectedCount = nil
            selectedMeanKilocountsPerSecond = nil
            selectionShiftPercent = nil
        }

        trend = Self.trend(ordered)

        // Findings, in reading order.
        guard n > 0 else {
            self.findings = ["This record has no subruns."]
            return
        }
        if let median, let ratio = maxToMinRatio {
            findings.append("\(n) subruns; median count rate \(Self.kcps(median)) kcps; highest to lowest ratio \(Self.fixed(ratio, 2)).")
        } else if let median {
            findings.append("\(n) subruns; median count rate \(Self.kcps(median)) kcps; the lowest rate is not positive, so no ratio.")
        }
        if n < Self.minimumCount {
            findings.append("With fewer than \(Self.minimumCount) subruns, robust scores and a trend are not computed.")
        } else if !scoring {
            findings.append("At least half the subruns share the median count rate (MAD is zero), so robust scores are not defined.")
        } else {
            let notable = entries.filter { abs($0.robustZ ?? 0) >= Self.notableRobustZ }
            if notable.isEmpty {
                findings.append("No subrun count rate is \(Self.fixed(Self.notableRobustZ, 1)) or more robust SDs from the median.")
            }
            for entry in notable {
                let z = entry.robustZ ?? 0
                let use: String = switch entry.selected {
                case true?: "it was used in the stored result"
                case false?: "it was not used in the stored result"
                case nil: "whether it was used in the stored result is unknown"
                }
                findings.append("Subrun \(entry.index) count rate is \(Self.fixed(abs(z), 1)) robust SDs \(z > 0 ? "above" : "below") the median; \(use).")
            }
        }
        if let trend {
            let fit = trend.rSquared.map { " (R² \(Self.fixed($0, 2)))" } ?? ""
            findings.append("Descriptive trend of log count rate over \(Self.fixed(trend.spanSeconds, 0)) s: \(Self.signed(trend.percentPerMinute, 2))%/min\(fit).")
        } else if n >= Self.minimumCount {
            if ordered.contains(where: { $0.elapsedSeconds == nil }) {
                findings.append("Subrun timestamps are missing, so no trend over time is computed.")
            } else if rates.contains(where: { $0 <= 0 }) {
                findings.append("A subrun count rate is not positive, so no log-rate trend is computed.")
            } else {
                findings.append("The subrun timestamps do not span any time, so no trend is computed.")
            }
        }
        if let selectedMean = selectedMeanKilocountsPerSecond, let all = allMeanKilocountsPerSecond, let shift = selectionShiftPercent, let used = selectedCount {
            if used == n {
                findings.append("The stored result used all \(n) subruns.")
            } else {
                findings.append("The stored result used \(used) of \(n) subruns; their mean count rate is \(Self.kcps(selectedMean)) kcps against \(Self.kcps(all)) kcps for all \(n) (\(Self.signed(shift, 1))%).")
            }
        } else {
            findings.append("Which subruns the stored result used is unknown, so its dependence on the selection cannot be shown.")
        }
        self.findings = findings
    }

    // MARK: Helpers

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    static func trend(_ ordered: [Subrun]) -> Trend? {
        guard ordered.count >= minimumCount else { return nil }
        var points: [(t: Double, y: Double)] = []
        for run in ordered {
            guard let t = run.elapsedSeconds, t.isFinite,
                  run.meanCountRateKilocountsPerSecond > 0 else { return nil }
            points.append((t, log(run.meanCountRateKilocountsPerSecond)))
        }
        let n = Double(points.count)
        let meanT = points.map(\.t).reduce(0, +) / n
        let meanY = points.map(\.y).reduce(0, +) / n
        let sxx = points.map { ($0.t - meanT) * ($0.t - meanT) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let sxy = points.map { ($0.t - meanT) * ($0.y - meanY) }.reduce(0, +)
        let syy = points.map { ($0.y - meanY) * ($0.y - meanY) }.reduce(0, +)
        let slope = sxy / sxx
        let rSquared: Double? = syy > 0 ? (sxy * sxy) / (sxx * syy) : nil
        let span = (points.map(\.t).max() ?? 0) - (points.map(\.t).min() ?? 0)
        return Trend(percentPerMinute: (exp(slope * 60) - 1) * 100, rSquared: rSquared, spanSeconds: span)
    }

    static func fixed(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    static func signed(_ value: Double, _ digits: Int) -> String {
        let text = fixed(value, digits)
        return value >= 0 && !text.hasPrefix("-") ? "+" + text : text
    }

    static func kcps(_ value: Double) -> String {
        fixed(value, abs(value) >= 100 ? 1 : 2)
    }
}

extension DLSMeasurement {
    /// The descriptive subrun chronology, or nil when the record has no subruns.
    public var subrunChronology: SubrunChronology? {
        subruns.map(SubrunChronology.init(subruns:))
    }
}
