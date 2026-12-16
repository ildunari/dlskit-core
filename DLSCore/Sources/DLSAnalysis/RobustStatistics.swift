import Foundation

/// Median and median absolute deviation (MAD) of a few repeat measurements, with
/// the modified z-score of Iglewicz and Hoaglin (1993) for spotting one that sits
/// far from the rest.
///
/// The modified z-score is `0.6745 (x − median) / MAD`, which is `(x − median)`
/// divided by the robust SD `MAD / 0.6745`; 0.6745 makes it comparable to an
/// ordinary z-score for normal data, and Iglewicz and Hoaglin suggest looking at
/// values above 3.5. A score is a reason to look at a record, not a reason to drop
/// it: it cannot say why the value differs.
///
/// When more than half the values are equal the MAD is zero. The majority then
/// agree exactly, and the scale that matters is how far apart repeats can sit by
/// chance, which the caller gives as `minimumScale` (an instrument's
/// repeatability, say). Without one the score falls back to
/// `(x − median) / (1.253314 · meanAD)`, where meanAD is the mean absolute
/// deviation about the median (1.253314 = √(π/2) makes it estimate the SD for
/// normal data). That fallback includes the far value itself, so with four values
/// it can never exceed about 3.2; pass a `minimumScale` to screen small sets.
public struct RobustStatistics: Sendable, Hashable {
    public var count: Int
    public var median: Double
    /// The unscaled MAD: the median of |x − median|.
    public var medianAbsoluteDeviation: Double
    /// The mean of |x − median|, the fallback scale when the MAD is zero.
    public var meanAbsoluteDeviation: Double

    /// nil when there are no finite values.
    public init?(_ values: [Double]) {
        let finite = values.filter(\.isFinite).sorted()
        guard !finite.isEmpty else { return nil }
        let median = Self.median(ofSorted: finite)
        let deviations = finite.map { abs($0 - median) }
        count = finite.count
        self.median = median
        medianAbsoluteDeviation = Self.median(ofSorted: deviations.sorted())
        meanAbsoluteDeviation = deviations.reduce(0, +) / Double(deviations.count)
    }

    /// The modified z-score of `value` against these statistics. The robust SD is
    /// never taken below `minimumScale`, so repeats that agree to within the
    /// instrument's own scatter aren't flagged for differing by less than that.
    /// nil when there is no scale: every value was the same and no minimum is given.
    public func modifiedZ(_ value: Double, minimumScale: Double = 0) -> Double? {
        let floor = minimumScale.isFinite ? max(minimumScale, 0) : 0
        let scale: Double
        if medianAbsoluteDeviation > 0 {
            scale = max(medianAbsoluteDeviation / 0.6745, floor)
        } else if floor > 0 {
            scale = floor
        } else {
            scale = 1.253314 * meanAbsoluteDeviation
        }
        return scale > 0 ? (value - median) / scale : nil
    }

    static func median(ofSorted values: [Double]) -> Double {
        let middle = values.count / 2
        return values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
    }
}
