import Foundation

/// One subrun of a size measurement, in the order the instrument acquired it.
///
/// A Zetasizer size measurement is a series of short correlator runs (eleven
/// 10-second subruns in the sample corpus). The instrument keeps every subrun but
/// builds the stored correlogram from a subset: with the 50% rejection setting,
/// the mean of the five lowest-count-rate subruns reproduces the stored curve
/// (docs/dts-format-spec.md, E5 and section 7.3). Only the summary numbers are
/// kept here; the per-subrun curves stay in the file.
public struct Subrun: Sendable, Hashable, Codable {
    /// Position in acquisition order, starting at 1 for the first subrun acquired.
    /// The app, the CLI and the findings text number subruns this way.
    public var index: Int
    /// The subrun's timestamp as the instrument wrote it (local wall time, no time
    /// zone, millisecond precision). The file does not say whether it marks the
    /// start or the end of the subrun. Nil when the format has no timestamp.
    public var timestampLocal: String?
    /// Seconds from the first subrun's timestamp to this one's. Nil when either
    /// timestamp is missing.
    public var elapsedSeconds: Double?
    public var durationSeconds: Double?
    /// The subrun's mean count rate in kilocounts per second (the file stores counts/s).
    public var meanCountRateKilocountsPerSecond: Double
    /// Whether this subrun is among those the instrument averaged into the stored
    /// correlogram. Recovered by reconstructing the stored curve from the subrun
    /// curves at import (`SubrunSelection.recover`); nil when that did not succeed,
    /// which means unknown, not "not used".
    public var selected: Bool?
    /// The subrun's own correlogram, on the record correlogram's lags and in its
    /// convention (g2 − 1 for .dts). The Count Rate sheet re-fits from the mean of
    /// the subruns the user keeps (`SubrunRefitAnalyzer`). Nil when the format has
    /// no subrun curves, and in projects saved before they were kept.
    public var correlation: [Double]?

    public init(
        index: Int,
        timestampLocal: String? = nil,
        elapsedSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        meanCountRateKilocountsPerSecond: Double,
        selected: Bool? = nil,
        correlation: [Double]? = nil
    ) {
        self.index = index
        self.timestampLocal = timestampLocal
        self.elapsedSeconds = elapsedSeconds
        self.durationSeconds = durationSeconds
        self.meanCountRateKilocountsPerSecond = meanCountRateKilocountsPerSecond
        self.selected = selected
        self.correlation = correlation
    }
}

/// Which subruns the instrument averaged into a stored correlogram, found by
/// checking that their mean curve reproduces it rather than by assuming a rule.
public enum SubrunSelection {
    /// Largest absolute difference allowed between the stored curve and the mean of
    /// the chosen subrun curves. The stored curve is Float32-rounded; the corpus
    /// agrees to 1.7e-7 (docs/dts-format-spec.md, 7.3).
    public static let tolerance = 1e-6

    /// The 0-based positions of the subruns whose mean curve reproduces
    /// `storedCurve`, or nil when no candidate does, or more than one does.
    ///
    /// Candidates are the k lowest-count-rate subruns for every k from 1 to n: the
    /// documented rejection discards the highest-rate subruns, and the reconstruction
    /// confirms or refutes that for each record. A candidate whose boundary falls
    /// between two equal count rates is skipped, since the subset would not be
    /// unique.
    public static func recover(
        curves: [[Double]],
        countRates: [Double],
        storedCurve: [Double],
        tolerance: Double = tolerance
    ) -> Set<Int>? {
        let n = curves.count
        guard n > 0, countRates.count == n, !storedCurve.isEmpty,
              curves.allSatisfy({ $0.count == storedCurve.count }),
              countRates.allSatisfy(\.isFinite) else { return nil }
        let order = countRates.indices.sorted { a, b in
            countRates[a] != countRates[b] ? countRates[a] < countRates[b] : a < b
        }
        var sums = Array(repeating: 0.0, count: storedCurve.count)
        var matches: [Set<Int>] = []
        for k in 1...n {
            let curve = curves[order[k - 1]]
            for i in sums.indices { sums[i] += curve[i] }
            if k < n, countRates[order[k - 1]] == countRates[order[k]] { continue }
            let count = Double(k)
            let reproduces = storedCurve.indices.allSatisfy { i in
                let difference = abs(sums[i] / count - storedCurve[i])
                return difference.isFinite && difference <= tolerance
            }
            if reproduces { matches.append(Set(order.prefix(k))) }
        }
        return matches.count == 1 ? matches[0] : nil
    }
}
