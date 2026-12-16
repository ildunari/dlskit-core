import Foundation

/// Peak picking and integration for a flow-mode (SEC-DLS) trace: a detector signal
/// against elution time. docs/flow.md has the method, its choices and its limits.
///
/// The steps are the usual ones for a chromatogram (see for example Dyson,
/// *Chromatographic Integration Methods*, 2nd ed., RSC 1998):
///
/// 1. A straight baseline between the medians of the first and last `edgeFraction`
///    of the run, where nothing elutes.
/// 2. Noise as 1.4826 × the median absolute deviation of those edge points from the
///    baseline (a robust standard deviation).
/// 3. Elution regions: stretches where the smoothed, baseline-corrected signal stays
///    above `regionThreshold` × noise.
/// 4. Inside a region, every local maximum is a peak until it is merged: two
///    neighbours whose lower apex rises less than `minimumProminence` over the
///    valley between them are one peak.
/// 5. Neighbouring peaks are split by a perpendicular drop at the valley minimum;
///    the outer bounds are the region's ends.
/// 6. Each area is the trapezoid integral of the raw (unsmoothed) signal above the
///    baseline between the bounds.
public enum Chromatogram {
    public struct Options: Sendable, Equatable {
        /// Share of the run at each end used for the baseline and the noise.
        public var edgeFraction = 0.1
        /// Points in the centered moving average used to find maxima and valleys.
        /// Areas use the raw signal.
        public var smoothingPoints = 5
        /// A region starts where the smoothed signal rises above this many noise SDs.
        public var regionThreshold = 3.0
        /// A peak's apex must stand this many noise SDs above the baseline.
        public var minimumHeightNoise = 10.0
        /// A peak must reach this share of the tallest peak.
        public var minimumRelativeHeight = 0.005
        /// A shoulder lower than this share of its own height over the valley joins
        /// its neighbour.
        public var minimumProminence = 0.1

        public init() {}
    }

    public struct Baseline: Sendable, Equatable {
        /// The baseline at time `t` is `start + slope × (t − startTime)`.
        public var start: Double
        public var startTime: Double
        public var slope: Double
        /// Robust standard deviation of the edge points about the baseline.
        public var noise: Double

        public func value(at time: Double) -> Double { start + slope * (time - startTime) }
    }

    public struct Peak: Sendable, Equatable {
        /// Indices into the trace: first point, apex and last point of the peak.
        public var startIndex: Int
        public var apexIndex: Int
        public var endIndex: Int
        public var startTime: Double
        public var apexTime: Double
        public var endTime: Double
        /// Apex height above the baseline, from the smoothed signal.
        public var height: Double
        /// Integral of signal − baseline over the peak, in signal units × time units.
        public var area: Double
        /// This peak's share of the summed area of all peaks, in percent.
        public var areaPercent: Double
        /// The time span where the smoothed signal is at or above half the apex
        /// height, clipped to the peak's bounds: the slices "in" the peak.
        public var halfHeightStartIndex: Int
        public var halfHeightEndIndex: Int
    }

    public enum Failure: Error, Equatable, Sendable {
        case tooFewPoints
        case timesNotIncreasing
    }

    /// A straight line through the medians of the two ends of the run.
    public static func baseline(times: [Double], values: [Double], edgeFraction: Double = 0.1) -> Baseline? {
        let usable = zip(times, values).filter { $0.0.isFinite && $0.1.isFinite }
        guard usable.count >= 6 else { return nil }
        let edge = max(3, Int((Double(usable.count) * edgeFraction).rounded()))
        guard 2 * edge <= usable.count else { return nil }
        let head = Array(usable.prefix(edge)), tail = Array(usable.suffix(edge))
        let t0 = median(head.map(\.0)), t1 = median(tail.map(\.0))
        let y0 = median(head.map(\.1)), y1 = median(tail.map(\.1))
        let slope = t1 > t0 ? (y1 - y0) / (t1 - t0) : 0
        let line = Baseline(start: y0, startTime: t0, slope: slope, noise: 0)
        let deviations = (head + tail).map { abs($0.1 - line.value(at: $0.0)) }
        return Baseline(start: y0, startTime: t0, slope: slope, noise: 1.4826 * median(deviations))
    }

    /// Finds and integrates the peaks of one signal. Non-finite values count as
    /// baseline (no signal). Peaks come back in elution order.
    public static func peaks(times: [Double], values: [Double], options: Options = .init()) throws -> [Peak] {
        let count = min(times.count, values.count)
        guard count >= 10 else { throw Failure.tooFewPoints }
        guard times.prefix(count).allSatisfy(\.isFinite) else { throw Failure.timesNotIncreasing }
        for i in 1..<count where !(times[i] > times[i - 1]) { throw Failure.timesNotIncreasing }
        guard let baseline = baseline(times: Array(times.prefix(count)), values: Array(values.prefix(count)),
                                      edgeFraction: options.edgeFraction) else { throw Failure.tooFewPoints }
        let corrected = (0..<count).map { i in
            values[i].isFinite ? values[i] - baseline.value(at: times[i]) : 0
        }
        let smooth = movingAverage(corrected, points: options.smoothingPoints)
        guard let tallest = smooth.max(), tallest > 0 else { return [] }
        // A noiseless trace (synthetic data) has zero noise; the relative floor then rules.
        let noise = baseline.noise
        let regionFloor = max(options.regionThreshold * noise, 1e-12 * tallest)
        let heightFloor = max(options.minimumHeightNoise * noise, options.minimumRelativeHeight * tallest)

        // Regions above the floor.
        var regions: [ClosedRange<Int>] = []
        var start: Int?
        for i in 0..<count {
            if smooth[i] > regionFloor {
                if start == nil { start = i }
            } else if let s = start {
                regions.append(s...(i - 1))
                start = nil
            }
        }
        if let s = start { regions.append(s...(count - 1)) }

        var found: [(start: Int, apex: Int, end: Int)] = []
        for region in regions {
            // Local maxima of the smoothed signal inside the region.
            var maxima: [Int] = []
            for i in region {
                let left = i == region.lowerBound ? -Double.infinity : smooth[i - 1]
                let right = i == region.upperBound ? -Double.infinity : smooth[i + 1]
                if smooth[i] > left, smooth[i] >= right { maxima.append(i) }
            }
            guard !maxima.isEmpty else { continue }
            // Merge shoulders: drop the lower apex of a pair whose valley is too shallow.
            var merged = true
            while merged, maxima.count > 1 {
                merged = false
                var weakest: (index: Int, prominence: Double)?
                for k in 0..<(maxima.count - 1) {
                    let a = maxima[k], b = maxima[k + 1]
                    let valley = valleyIndex(smooth, from: a, to: b)
                    let lower = min(smooth[a], smooth[b])
                    let prominence = lower > 0 ? (lower - smooth[valley]) / lower : 0
                    if prominence < options.minimumProminence, prominence < (weakest?.prominence ?? .infinity) {
                        weakest = (smooth[a] < smooth[b] ? k : k + 1, prominence)
                    }
                }
                if let weakest {
                    maxima.remove(at: weakest.index)
                    merged = true
                }
            }
            // Perpendicular drops at the valleys.
            var bounds = [region.lowerBound]
            for k in 0..<(maxima.count - 1) {
                bounds.append(valleyIndex(smooth, from: maxima[k], to: maxima[k + 1]))
            }
            bounds.append(region.upperBound)
            for (k, apex) in maxima.enumerated() {
                found.append((bounds[k], apex, bounds[k + 1]))
            }
        }

        var peaks: [Peak] = []
        for (first, apex, last) in found where smooth[apex] >= heightFloor {
            var area = 0.0
            if last > first {
                for i in first..<last {
                    area += 0.5 * (corrected[i] + corrected[i + 1]) * (times[i + 1] - times[i])
                }
            }
            let half = 0.5 * smooth[apex]
            var lo = apex, hi = apex
            while lo > first, smooth[lo - 1] >= half { lo -= 1 }
            while hi < last, smooth[hi + 1] >= half { hi += 1 }
            peaks.append(Peak(
                startIndex: first, apexIndex: apex, endIndex: last,
                startTime: times[first], apexTime: times[apex], endTime: times[last],
                height: smooth[apex], area: area, areaPercent: 0,
                halfHeightStartIndex: lo, halfHeightEndIndex: hi
            ))
        }
        let total = peaks.reduce(0) { $0 + max(0, $1.area) }
        if total > 0 {
            for i in peaks.indices { peaks[i].areaPercent = 100 * max(0, peaks[i].area) / total }
        }
        return peaks
    }

    /// The lowest smoothed point strictly between two maxima.
    private static func valleyIndex(_ values: [Double], from a: Int, to b: Int) -> Int {
        guard b - a > 1 else { return a }
        var best = a + 1
        for i in (a + 1)..<b where values[i] < values[best] { best = i }
        return best
    }

    /// Centered moving average; the window shrinks at the ends.
    static func movingAverage(_ values: [Double], points: Int) -> [Double] {
        let half = max(0, points / 2)
        guard half > 0 else { return values }
        return values.indices.map { i in
            let lo = max(0, i - half), hi = min(values.count - 1, i + half)
            return values[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? 0.5 * (sorted[mid - 1] + sorted[mid]) : sorted[mid]
    }
}

/// Combining slice results over a peak of a flow-mode run.
public enum FlowSlices {
    /// The Z-average the pooled slices would give: the scattering-weighted harmonic
    /// mean `Σ wᵢ / Σ (wᵢ / Zᵢ)`. A cumulants fit returns the intensity-weighted mean
    /// decay rate, and the decay rate is proportional to 1/d (Koppel 1972; ISO
    /// 22412:2017), so pooling slices averages 1/Z with the scattered intensity as
    /// weight. Slices without a size or with a weight ≤ 0 are skipped; nil when none
    /// remain.
    public static func pooledZAverage(sizes: [Double?], weights: [Double]) -> Double? {
        var sumWeight = 0.0, sumInverse = 0.0
        for (size, weight) in zip(sizes, weights) {
            guard let size, size > 0, size.isFinite, weight > 0, weight.isFinite else { continue }
            sumWeight += weight
            sumInverse += weight / size
        }
        guard sumWeight > 0, sumInverse > 0 else { return nil }
        return sumWeight / sumInverse
    }

    /// The scattering-weighted arithmetic mean of a slice value such as PdI. Note
    /// that it is a mean of the slices' own widths, not the PdI of the pooled
    /// slices, which would also include the spread between slices.
    public static func weightedMean(_ values: [Double?], weights: [Double]) -> Double? {
        var sumWeight = 0.0, sum = 0.0
        for (value, weight) in zip(values, weights) {
            guard let value, value.isFinite, weight > 0, weight.isFinite else { continue }
            sumWeight += weight
            sum += weight * value
        }
        return sumWeight > 0 ? sum / sumWeight : nil
    }
}
