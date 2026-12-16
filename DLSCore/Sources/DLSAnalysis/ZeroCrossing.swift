import Foundation

// Where a measured curve crosses zero: the isoelectric point of a zeta potential
// titration against pH, or the charge-reversal point against an additive's
// concentration. Pure numbers; DLSWorkspace (Titration.swift) gathers them from
// records. Method and limits: docs/titration.md.

/// One measured value at one x, such as a record's zeta potential at its pH.
public struct TitrationSample: Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// The samples at one x after replicates are averaged.
public struct TitrationLevel: Sendable, Hashable {
    /// The mean x of the samples merged into this level.
    public var x: Double
    /// The mean y.
    public var mean: Double
    /// The sample standard deviation of y (n − 1); nil for a single sample.
    public var standardDeviation: Double?
    public var count: Int
    /// The largest minus the smallest merged x: 0 unless a tolerance merged
    /// slightly different readings.
    public var xSpread: Double

    public init(x: Double, mean: Double, standardDeviation: Double?, count: Int, xSpread: Double = 0) {
        self.x = x
        self.mean = mean
        self.standardDeviation = standardDeviation
        self.count = count
        self.xSpread = xSpread
    }

    /// The standard error of the mean, SD / √n; nil for a single sample.
    public var standardError: Double? {
        standardDeviation.map { $0 / Double(count).squareRoot() }
    }
}

/// One place where the averaged curve changes sign.
public struct ZeroCrossing: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        /// Between two levels of opposite sign, by straight-line interpolation.
        case interpolated
        /// A level (or run of levels) measured at exactly 0 with opposite signs on
        /// either side. `x` is its mean x.
        case measuredZero
    }

    public enum Direction: String, Sendable, Hashable {
        /// Positive below the crossing, negative above it: the usual zeta-vs-pH shape.
        case positiveToNegative
        case negativeToPositive
    }

    public var x: Double
    public var kind: Kind
    public var direction: Direction
    /// The nearest nonzero levels on either side, lower x first.
    public var lower: TitrationLevel
    public var upper: TitrationLevel
    /// First-order standard error of `x` from the standard errors of the two
    /// bracketing means. Only for an interpolated crossing whose two levels both
    /// have two or more samples; nil otherwise. The x readings are taken as exact.
    public var standardError: Double?

    public init(x: Double, kind: Kind, direction: Direction, lower: TitrationLevel, upper: TitrationLevel, standardError: Double? = nil) {
        self.x = x
        self.kind = kind
        self.direction = direction
        self.lower = lower
        self.upper = upper
        self.standardError = standardError
    }
}

/// Where the straight line through the two end levels nearest zero would reach
/// zero, outside the measured range. Never an isoelectric point: it says which way
/// to extend the titration, not where the crossing is.
public struct ZeroExtrapolation: Sendable, Hashable {
    public enum Side: String, Sendable, Hashable {
        case belowRange, aboveRange
    }

    public var x: Double
    public var side: Side
    /// The two levels the line goes through, lower x first.
    public var from: [TitrationLevel]

    public init(x: Double, side: Side, from: [TitrationLevel]) {
        self.x = x
        self.side = side
        self.from = from
    }
}

public struct ZeroCrossingResult: Sendable, Hashable {
    public enum Outcome: Sendable, Hashable {
        /// Exactly one sign change in the measured range.
        case single
        /// More than one sign change. No one of them is picked as the answer.
        case multiple
        /// Every level has the same sign (or is 0 only at an end or where the curve
        /// touches 0 without changing sign).
        case noSignChange(allPositive: Bool)
        /// Fewer than two distinct x levels with a nonzero mean.
        case tooFewLevels
    }

    /// The averaged curve, sorted by x.
    public var levels: [TitrationLevel]
    public var crossings: [ZeroCrossing]
    /// Levels measured at exactly 0 that no sign change confirms: at either end of
    /// the range, or where the curve touches 0 and turns back.
    public var unconfirmedZeros: [TitrationLevel]
    /// Only when there is no crossing in range.
    public var extrapolation: ZeroExtrapolation?

    public init(levels: [TitrationLevel], crossings: [ZeroCrossing], unconfirmedZeros: [TitrationLevel], extrapolation: ZeroExtrapolation?) {
        self.levels = levels
        self.crossings = crossings
        self.unconfirmedZeros = unconfirmedZeros
        self.extrapolation = extrapolation
    }

    public var outcome: Outcome {
        switch crossings.count {
        case 1: return .single
        case 2...: return .multiple
        default:
            let nonzero = levels.filter { $0.mean != 0 }
            guard levels.count >= 2, let first = nonzero.first else { return .tooFewLevels }
            return .noSignChange(allPositive: first.mean > 0)
        }
    }

    /// The crossing when there is exactly one; nil for none or several.
    public var single: ZeroCrossing? {
        crossings.count == 1 ? crossings[0] : nil
    }

    /// The measured x range.
    public var range: ClosedRange<Double>? {
        guard let first = levels.first, let last = levels.last else { return nil }
        return first.x...last.x
    }

    /// The averaged curve's value at `x` by straight-line interpolation between the
    /// two levels around it; nil outside the measured range, which is never
    /// extrapolated.
    public func value(at x: Double) -> Double? {
        ZeroCrossingAnalysis.interpolate(levels, at: x)
    }
}

/// How close two x readings must be to count as replicates of one level.
public enum ZeroCrossingTolerance: Sendable, Hashable {
    /// Fixed absolute tolerance: `sample.x - start.x <= tolerance`.
    case absolute(Double)
    /// Per-level relative tolerance: `sample.x - start.x <= max(abs(start.x), abs(sample.x)) * fraction`.
    case relative(Double)

    func allows(_ x: Double, from start: Double) -> Bool {
        switch self {
        case .absolute(let tolerance):
            return x - start <= max(tolerance, 0)
        case .relative(let fraction):
            let scale = max(abs(start), abs(x))
            return x - start <= scale * max(fraction, 0)
        }
    }
}

public enum ZeroCrossingAnalysis {
    /// x readings closer than this to the first reading of a level count as the
    /// same level: half the 0.01 resolution of a pH meter, so 4.00 and 4.00 merge
    /// and 4.00 and 4.01 stay apart.
    public static let defaultPHTolerance = 0.005

    /// Averages samples that share an x. Samples are sorted by x; each level starts
    /// at its smallest x and takes every later sample within `xTolerance` of that
    /// start, so a level never spans more than `xTolerance`. Non-finite samples are
    /// dropped.
    public static func levels(_ samples: [TitrationSample], xTolerance: Double = 0) -> [TitrationLevel] {
        levels(samples, xTolerance: .absolute(xTolerance))
    }

    /// Averages samples that share an x using an absolute or per-level relative
    /// tolerance (`ZeroCrossingTolerance`). Non-finite samples are dropped.
    public static func levels(_ samples: [TitrationSample], xTolerance: ZeroCrossingTolerance) -> [TitrationLevel] {
        let sorted = samples.filter { $0.x.isFinite && $0.y.isFinite }.sorted { $0.x < $1.x }
        var groups: [[TitrationSample]] = []
        for sample in sorted {
            if let start = groups.last?.first, xTolerance.allows(sample.x, from: start.x) {
                groups[groups.count - 1].append(sample)
            } else {
                groups.append([sample])
            }
        }
        return groups.map { group in
            let n = Double(group.count)
            let meanX = group.map(\.x).reduce(0, +) / n
            let mean = group.map(\.y).reduce(0, +) / n
            var sd: Double?
            if group.count > 1 {
                let ss = group.map { ($0.y - mean) * ($0.y - mean) }.reduce(0, +)
                sd = (ss / (n - 1)).squareRoot()
            }
            let xs = group.map(\.x)
            return TitrationLevel(x: meanX, mean: mean, standardDeviation: sd, count: group.count,
                                  xSpread: (xs.max() ?? 0) - (xs.min() ?? 0))
        }
    }

    /// Every sign change of the averaged curve, in order of x.
    ///
    /// Between two neighbouring levels of opposite sign the crossing is placed by
    /// straight-line interpolation between those two means:
    /// `x0 = x1 − y1 (x2 − x1) / (y2 − y1)`. Levels measured at exactly 0 count
    /// only when the nearest nonzero levels on either side have opposite signs.
    /// Nothing outside the measured range is reported as a crossing; with no sign
    /// change, `extrapolation` says where the end segment would reach zero.
    public static func analyze(_ samples: [TitrationSample], xTolerance: Double = 0) -> ZeroCrossingResult {
        analyze(levels: levels(samples, xTolerance: .absolute(xTolerance)))
    }

    public static func analyze(_ samples: [TitrationSample], xTolerance: ZeroCrossingTolerance) -> ZeroCrossingResult {
        analyze(levels: levels(samples, xTolerance: xTolerance))
    }

    public static func analyze(levels: [TitrationLevel]) -> ZeroCrossingResult {
        let levels = levels.sorted { $0.x < $1.x }
        var crossings: [ZeroCrossing] = []
        var unconfirmed: [TitrationLevel] = []
        let nonzero = levels.indices.filter { levels[$0].mean != 0 }

        // Zeros before the first or after the last nonzero level: no sign change on
        // one side to confirm them.
        if let first = nonzero.first, let last = nonzero.last {
            unconfirmed += levels[..<first]
            unconfirmed += levels[(last + 1)...]
        } else {
            unconfirmed += levels
        }

        for (a, b) in zip(nonzero, nonzero.dropFirst()) {
            let lower = levels[a], upper = levels[b]
            let changes = (lower.mean > 0) != (upper.mean > 0)
            let direction: ZeroCrossing.Direction = lower.mean > 0 ? .positiveToNegative : .negativeToPositive
            if b == a + 1 {
                guard changes else { continue }
                let x = interpolatedZero(lower, upper)
                crossings.append(ZeroCrossing(x: x, kind: .interpolated, direction: direction,
                                              lower: lower, upper: upper, standardError: standardError(lower, upper)))
            } else {
                let zeros = levels[(a + 1)..<b]
                if changes {
                    let x = zeros.map(\.x).reduce(0, +) / Double(zeros.count)
                    crossings.append(ZeroCrossing(x: x, kind: .measuredZero, direction: direction, lower: lower, upper: upper))
                } else {
                    unconfirmed += zeros
                }
            }
        }

        let extrapolation = crossings.isEmpty ? extrapolate(levels) : nil
        return ZeroCrossingResult(levels: levels, crossings: crossings,
                                  unconfirmedZeros: unconfirmed.sorted { $0.x < $1.x }, extrapolation: extrapolation)
    }

    /// The y of the straight line between the two levels around `x`; the level's
    /// own mean at a level; nil outside the levels' range.
    public static func interpolate(_ levels: [TitrationLevel], at x: Double) -> Double? {
        let levels = levels.sorted { $0.x < $1.x }
        guard x.isFinite, let first = levels.first, let last = levels.last, x >= first.x, x <= last.x else { return nil }
        if let exact = levels.first(where: { $0.x == x }) { return exact.mean }
        guard let upperIndex = levels.firstIndex(where: { $0.x > x }), upperIndex > 0 else { return nil }
        let lower = levels[upperIndex - 1], upper = levels[upperIndex]
        let t = (x - lower.x) / (upper.x - lower.x)
        return lower.mean + t * (upper.mean - lower.mean)
    }

    // MARK: Pieces

    private static func interpolatedZero(_ lower: TitrationLevel, _ upper: TitrationLevel) -> Double {
        lower.x - lower.mean * (upper.x - lower.x) / (upper.mean - lower.mean)
    }

    /// With x0 = x1 + (x2 − x1) t and t = −y1 / (y2 − y1):
    /// ∂x0/∂y1 = −(x2 − x1) y2 / (y2 − y1)², ∂x0/∂y2 = (x2 − x1) y1 / (y2 − y1)²,
    /// so σx0 = (x2 − x1) √(y2² σ1² + y1² σ2²) / (y2 − y1)², with σ the standard
    /// errors of the two means.
    private static func standardError(_ lower: TitrationLevel, _ upper: TitrationLevel) -> Double? {
        guard lower.count >= 2, upper.count >= 2, let s1 = lower.standardError, let s2 = upper.standardError else { return nil }
        let dy = upper.mean - lower.mean
        let dx = upper.x - lower.x
        let spread = (upper.mean * upper.mean * s1 * s1 + lower.mean * lower.mean * s2 * s2).squareRoot()
        return abs(dx) * spread / (dy * dy)
    }

    /// The end of the range where |y| is smaller, if the last segment there is
    /// heading towards zero: the x where its line reaches zero.
    private static func extrapolate(_ levels: [TitrationLevel]) -> ZeroExtrapolation? {
        let nonzero = levels.filter { $0.mean != 0 }
        guard nonzero.count >= 2, let first = nonzero.first, let last = nonzero.last else { return nil }
        let atLow = abs(first.mean) <= abs(last.mean)
        let end = atLow ? nonzero[0] : nonzero[nonzero.count - 1]
        let inner = atLow ? nonzero[1] : nonzero[nonzero.count - 2]
        // Only when |y| falls towards that end; a flat or rising end says nothing.
        guard abs(end.mean) < abs(inner.mean), end.x != inner.x else { return nil }
        let x = end.x - end.mean * (end.x - inner.x) / (end.mean - inner.mean)
        guard x.isFinite else { return nil }
        let pair = [inner, end].sorted { $0.x < $1.x }
        return ZeroExtrapolation(x: x, side: atLow ? .belowRange : .aboveRange, from: pair)
    }
}
