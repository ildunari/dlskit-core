import Foundation

// Controlled experiment comparison: two arms (fresh vs freeze-thawed, lot A vs
// lot B), each a list of independent preparations ("units"), each unit a list of
// technical repeats (one value per measured acquisition). Method and limits:
// docs/comparison.md.
//
// The unit of analysis is the preparation. Repeats are averaged inside their unit
// and never treated as independent, so measuring one preparation ten times does
// not narrow the interval. The interval is a t interval on the (log) preparation
// means: Welch–Satterthwaite unpaired, paired t on the differences when the caller
// pairs preparations. A seeded bootstrap is reported only as a check, and only
// with ten or more preparations per arm, where it is trustworthy. Callers must not pass averages or
// re-analyses as units or repeats; DLSWorkspace's `Comparison.swift` filters them
// out and reports how many it left out.

/// How the two arms are compared.
public enum ComparisonScale: String, Sendable, Hashable, Codable, CaseIterable {
    /// Ratio B/A of geometric means of unit means, for strictly positive
    /// quantities (Z-average, peak diameter, count rate). Estimated on log unit means.
    case ratio
    /// Difference B − A of unit means in the quantity's own unit, for signed
    /// quantities (zeta potential, which can sit near zero) and for PdI.
    case difference
}

/// One independent preparation and its technical repeats.
public struct ExperimentUnit: Sendable, Hashable, Codable {
    public var label: String
    /// One value per measured acquisition of this preparation.
    public var repeats: [Double]

    public init(label: String, repeats: [Double]) {
        self.label = label
        self.repeats = repeats
    }

    /// The mean of the repeats: the unit's single value in the comparison.
    public var mean: Double {
        repeats.reduce(0, +) / Double(repeats.count)
    }
}

/// One side of the comparison.
public struct ExperimentArm: Sendable, Hashable, Codable {
    public var name: String
    public var units: [ExperimentUnit]

    public init(name: String, units: [ExperimentUnit]) {
        self.name = name
        self.units = units
    }
}

public struct ExperimentComparisonOptions: Sendable, Hashable, Codable {
    public static let defaultSeed: UInt64 = 0x444C_534B_6974_2031  // "DLSKit 1"

    public var scale: ComparisonScale
    /// Pair unit i of arm A with unit i of arm B (same day, same stock split in
    /// two, …). Only the caller knows the design, so pairing is never inferred.
    public var paired: Bool
    /// Resamples and seed of the bootstrap check.
    public var resamples: Int
    public var seed: UInt64
    /// Two-sided coverage of the intervals, 0.95 by default.
    public var confidenceLevel: Double
    /// Optional equivalence margin, fixed before looking at the result. For
    /// `.ratio` a percentage (5 means a ratio within 0.95–1.05); for `.difference`
    /// an absolute amount in the quantity's unit (mV for zeta, PdI units).
    public var equivalenceMargin: Double?
    /// Below this many units in either arm no interval is reported. Values under 2
    /// are raised to 2: one preparation has no spread, so it can't carry an interval.
    public var minimumUnitsForPrecision: Int
    /// The bootstrap check runs only when every arm has at least this many units;
    /// with fewer, a percentile bootstrap has too few distinct resamples and its
    /// interval is too narrow.
    public var minimumUnitsForBootstrapCheck: Int

    public init(
        scale: ComparisonScale,
        paired: Bool = false,
        resamples: Int = 2000,
        seed: UInt64 = ExperimentComparisonOptions.defaultSeed,
        confidenceLevel: Double = 0.95,
        equivalenceMargin: Double? = nil,
        minimumUnitsForPrecision: Int = 3,
        minimumUnitsForBootstrapCheck: Int = 10
    ) {
        self.scale = scale
        self.paired = paired
        self.resamples = resamples
        self.seed = seed
        self.confidenceLevel = confidenceLevel
        self.equivalenceMargin = equivalenceMargin
        self.minimumUnitsForPrecision = max(2, minimumUnitsForPrecision)
        self.minimumUnitsForBootstrapCheck = minimumUnitsForBootstrapCheck
    }
}

public enum ExperimentComparisonError: Error, LocalizedError, Sendable, Equatable {
    case emptyArm(String)
    case emptyUnit(arm: String, unit: String)
    case nonFiniteValue(arm: String, unit: String)
    case nonPositiveValue(arm: String, unit: String)
    case pairingNeedsEqualUnitCounts(Int, Int)
    case invalidOption(String)

    public var errorDescription: String? {
        switch self {
        case .emptyArm(let arm):
            "\(arm) has no preparations to compare."
        case .emptyUnit(let arm, let unit):
            "\(unit) in \(arm) has no measured values."
        case .nonFiniteValue(let arm, let unit):
            "\(unit) in \(arm) has a value that is not a finite number."
        case .nonPositiveValue(let arm, let unit):
            "\(unit) in \(arm) has a value at or below zero, so a ratio can't be formed. Compare it as a difference."
        case .pairingNeedsEqualUnitCounts(let a, let b):
            "A paired comparison needs the same number of preparations in each arm (\(a) and \(b))."
        case .invalidOption(let message):
            message
        }
    }
}

/// What the comparison found. No p-value and no significance call: the effect,
/// its interval when there are enough preparations, and the descriptive numbers.
public struct ExperimentComparisonResult: Sendable, Hashable, Codable {
    public struct UnitSummary: Sendable, Hashable, Codable {
        public var label: String
        public var mean: Double
        public var repeatCount: Int
        /// SD of the technical repeats (n − 1); nil for one repeat.
        public var repeatStandardDeviation: Double?
    }

    public struct ArmSummary: Sendable, Hashable, Codable {
        public var name: String
        /// Independent preparations: the n that matters.
        public var unitCount: Int
        /// Measured acquisitions over all preparations.
        public var acquisitionCount: Int
        public var units: [UnitSummary]
        /// Mean of the unit means.
        public var mean: Double
        /// SD of the unit means (n − 1); nil for one unit.
        public var standardDeviation: Double?
    }

    public struct Interval: Sendable, Hashable, Codable {
        public var lower: Double
        public var upper: Double
        public var level: Double
    }

    public enum Equivalence: String, Sendable, Hashable, Codable {
        /// The whole interval lies inside the margin.
        case yes
        /// The whole interval lies outside the margin.
        case no
        /// The interval crosses a margin bound, or there is no interval.
        case inconclusive
    }

    public static let tooFewUnitsMessage = "too few independent preparations to estimate precision"

    public var armA: ArmSummary
    public var armB: ArmSummary
    public var scale: ComparisonScale
    public var paired: Bool
    /// `.ratio`: B/A, the exponential of the mean log difference.
    /// `.difference`: B − A in the quantity's unit.
    public var estimate: Double
    /// t interval over preparations (Welch, or paired t), back-transformed for a
    /// ratio; nil with too few preparations. Assumes the (log) preparation means
    /// are roughly normal.
    public var interval: Interval?
    /// Welch–Satterthwaite (unpaired) or n − 1 (paired) degrees of freedom; nil
    /// without an interval or when every preparation mean is identical.
    public var degreesOfFreedom: Double?
    /// Why there is no interval: `tooFewUnitsMessage`.
    public var precisionNote: String?
    public var equivalenceMargin: Double?
    /// From `interval`, never from the bootstrap check.
    public var equivalence: Equivalence?
    /// Percentile bootstrap over preparations, as a check on `interval`. Only when
    /// every arm has `minimumUnitsForBootstrapCheck` preparations.
    public var bootstrapCheck: Interval?
    /// Resamples and seed of `bootstrapCheck`; nil without it.
    public var resamples: Int?
    public var seed: UInt64?

    /// The estimate as a percentage change for a ratio (1.10 → +10 %).
    public var percentChange: Double? {
        scale == .ratio ? (estimate - 1) * 100 : nil
    }
}

public enum ExperimentComparison {
    public static func compare(
        _ a: ExperimentArm,
        _ b: ExperimentArm,
        options: ExperimentComparisonOptions
    ) throws -> ExperimentComparisonResult {
        try validate(a, options: options)
        try validate(b, options: options)
        guard options.resamples >= 100 else {
            throw ExperimentComparisonError.invalidOption("Use at least 100 bootstrap resamples.")
        }
        guard options.confidenceLevel > 0.5, options.confidenceLevel < 1 else {
            throw ExperimentComparisonError.invalidOption("The confidence level must be between 0.5 and 1.")
        }
        if let margin = options.equivalenceMargin {
            guard margin.isFinite, margin > 0, options.scale == .difference || margin < 100 else {
                throw ExperimentComparisonError.invalidOption("The equivalence margin must be above 0 (and below 100 % for a ratio).")
            }
        }
        if options.paired, a.units.count != b.units.count {
            throw ExperimentComparisonError.pairingNeedsEqualUnitCounts(a.units.count, b.units.count)
        }

        let meansA = a.units.map(\.mean)
        let meansB = b.units.map(\.mean)
        let transform: (Double) -> Double = options.scale == .ratio ? { Foundation.log($0) } : { $0 }
        let tA = meansA.map(transform)
        let tB = meansB.map(transform)
        let back: (Double) -> Double = options.scale == .ratio ? { Foundation.exp($0) } : { $0 }

        // On the transformed scale the effect is a mean difference; unpaired and
        // paired give the same point estimate when counts match, but the paired
        // bootstrap resamples the differences together.
        let differences = options.paired ? zip(tB, tA).map { $0 - $1 } : []
        let estimate: Double = options.paired ? mean(differences) : mean(tB) - mean(tA)

        let tail = (1 - options.confidenceLevel) / 2
        var interval: ExperimentComparisonResult.Interval?
        var degreesOfFreedom: Double?
        var note: String?
        if min(a.units.count, b.units.count) < max(2, options.minimumUnitsForPrecision) {
            note = ExperimentComparisonResult.tooFewUnitsMessage
        } else {
            // Standard error and degrees of freedom on the transformed scale.
            let se: Double
            if options.paired {
                let sd = standardDeviation(differences) ?? 0
                se = sd / Double(differences.count).squareRoot()
                degreesOfFreedom = Double(differences.count - 1)
            } else {
                let wA = variance(tA) / Double(tA.count)
                let wB = variance(tB) / Double(tB.count)
                se = (wA + wB).squareRoot()
                // Welch–Satterthwaite.
                let denominator = wA * wA / Double(tA.count - 1) + wB * wB / Double(tB.count - 1)
                degreesOfFreedom = denominator > 0 ? (wA + wB) * (wA + wB) / denominator : nil
            }
            if se > 0, let df = degreesOfFreedom {
                let q = StudentT.quantile(1 - tail, degreesOfFreedom: df)
                interval = .init(lower: back(estimate - q * se), upper: back(estimate + q * se), level: options.confidenceLevel)
            } else {
                // Every preparation mean (or paired difference) is identical: no spread.
                degreesOfFreedom = nil
                interval = .init(lower: back(estimate), upper: back(estimate), level: options.confidenceLevel)
            }
        }

        var bootstrapCheck: ExperimentComparisonResult.Interval?
        if min(a.units.count, b.units.count) >= max(options.minimumUnitsForBootstrapCheck, options.minimumUnitsForPrecision) {
            var rng = Xoshiro256StarStar(seed: options.seed)
            var statistics: [Double] = []
            statistics.reserveCapacity(options.resamples)
            for _ in 0..<options.resamples {
                if options.paired {
                    statistics.append(resampledMean(differences, using: &rng))
                } else {
                    // Resample preparations within each arm independently.
                    let rA = resampledMean(tA, using: &rng)
                    let rB = resampledMean(tB, using: &rng)
                    statistics.append(rB - rA)
                }
            }
            statistics.sort()
            bootstrapCheck = .init(
                lower: back(quantile(statistics, tail)),
                upper: back(quantile(statistics, 1 - tail)),
                level: options.confidenceLevel
            )
        }

        var equivalence: ExperimentComparisonResult.Equivalence?
        if let margin = options.equivalenceMargin {
            let bounds: ClosedRange<Double> = options.scale == .ratio
                ? (1 - margin / 100)...(1 + margin / 100)
                : (-margin)...margin
            if let interval {
                if bounds.contains(interval.lower) && bounds.contains(interval.upper) {
                    equivalence = .yes
                } else if interval.upper < bounds.lowerBound || interval.lower > bounds.upperBound {
                    equivalence = .no
                } else {
                    equivalence = .inconclusive
                }
            } else {
                equivalence = .inconclusive
            }
        }

        return ExperimentComparisonResult(
            armA: summary(a),
            armB: summary(b),
            scale: options.scale,
            paired: options.paired,
            estimate: back(estimate),
            interval: interval,
            degreesOfFreedom: degreesOfFreedom,
            precisionNote: note,
            equivalenceMargin: options.equivalenceMargin,
            equivalence: equivalence,
            bootstrapCheck: bootstrapCheck,
            resamples: bootstrapCheck == nil ? nil : options.resamples,
            seed: bootstrapCheck == nil ? nil : options.seed
        )
    }

    private static func validate(_ arm: ExperimentArm, options: ExperimentComparisonOptions) throws {
        guard !arm.units.isEmpty else { throw ExperimentComparisonError.emptyArm(arm.name) }
        for unit in arm.units {
            guard !unit.repeats.isEmpty else { throw ExperimentComparisonError.emptyUnit(arm: arm.name, unit: unit.label) }
            guard unit.repeats.allSatisfy(\.isFinite) else {
                throw ExperimentComparisonError.nonFiniteValue(arm: arm.name, unit: unit.label)
            }
            if options.scale == .ratio, !unit.repeats.allSatisfy({ $0 > 0 }) {
                throw ExperimentComparisonError.nonPositiveValue(arm: arm.name, unit: unit.label)
            }
        }
    }

    static func summary(_ arm: ExperimentArm) -> ExperimentComparisonResult.ArmSummary {
        let units = arm.units.map {
            ExperimentComparisonResult.UnitSummary(
                label: $0.label, mean: $0.mean, repeatCount: $0.repeats.count,
                repeatStandardDeviation: standardDeviation($0.repeats)
            )
        }
        let means = units.map(\.mean)
        return .init(
            name: arm.name,
            unitCount: units.count,
            acquisitionCount: arm.units.reduce(0) { $0 + $1.repeats.count },
            units: units,
            mean: mean(means),
            standardDeviation: standardDeviation(means)
        )
    }

    static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    /// Sample variance (n − 1); 0 for one value.
    static func variance(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let m = mean(values)
        return values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count - 1)
    }

    static func standardDeviation(_ values: [Double]) -> Double? {
        guard values.count > 1 else { return nil }
        let m = mean(values)
        return (values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count - 1)).squareRoot()
    }

    private static func resampledMean(_ values: [Double], using rng: inout Xoshiro256StarStar) -> Double {
        var total = 0.0
        for _ in values.indices { total += values[rng.index(below: values.count)] }
        return total / Double(values.count)
    }

    /// Linear interpolation between order statistics (Hyndman–Fan type 7) on sorted values.
    static func quantile(_ sorted: [Double], _ p: Double) -> Double {
        let position = p * Double(sorted.count - 1)
        let low = Int(position.rounded(.down))
        let high = min(low + 1, sorted.count - 1)
        let fraction = position - Double(low)
        return sorted[low] + (sorted[high] - sorted[low]) * fraction
    }
}

/// Student's t distribution, for the comparison's intervals. Written out so the
/// core needs no statistics library.
public enum StudentT {
    /// P(T ≤ t) with ν degrees of freedom (ν may be fractional, as Welch's is).
    public static func cdf(_ t: Double, degreesOfFreedom nu: Double) -> Double {
        let x = nu / (nu + t * t)
        let tail = 0.5 * regularizedIncompleteBeta(x, a: nu / 2, b: 0.5)
        return t >= 0 ? 1 - tail : tail
    }

    /// The t with P(T ≤ t) = p. Bisection on `cdf`, to about 1e-12 relative.
    public static func quantile(_ p: Double, degreesOfFreedom nu: Double) -> Double {
        precondition(p > 0 && p < 1 && nu > 0)
        if p == 0.5 { return 0 }
        if p < 0.5 { return -quantile(1 - p, degreesOfFreedom: nu) }
        var low = 0.0, high = 1.0
        while cdf(high, degreesOfFreedom: nu) < p, high < 1e15 { low = high; high *= 2 }
        for _ in 0..<200 {
            let mid = (low + high) / 2
            if cdf(mid, degreesOfFreedom: nu) < p { low = mid } else { high = mid }
            if high - low <= 1e-12 * max(1, high) { break }
        }
        return (low + high) / 2
    }

    /// I_x(a, b), by the continued fraction of Numerical Recipes (betacf, modified
    /// Lentz), using I_x(a, b) = 1 − I_{1−x}(b, a) where that converges faster.
    static func regularizedIncompleteBeta(_ x: Double, a: Double, b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let front = exp(lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log(1 - x))
        if x < (a + 1) / (a + b + 2) {
            return front * continuedFraction(x, a: a, b: b) / a
        }
        return 1 - front * continuedFraction(1 - x, a: b, b: a) / b
    }

    private static func continuedFraction(_ x: Double, a: Double, b: Double) -> Double {
        let tiny = 1e-300, epsilon = 1e-15
        let qab = a + b, qap = a + 1, qam = a - 1
        var c = 1.0
        var d = 1 - qab * x / qap
        if abs(d) < tiny { d = tiny }
        d = 1 / d
        var h = d
        for step in 1...500 {
            let m = Double(step), m2 = 2 * m
            var aa = m * (b - m) * x / ((qam + m2) * (a + m2))
            d = 1 + aa * d
            if abs(d) < tiny { d = tiny }
            c = 1 + aa / c
            if abs(c) < tiny { c = tiny }
            d = 1 / d
            h *= d * c
            aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
            d = 1 + aa * d
            if abs(d) < tiny { d = tiny }
            c = 1 + aa / c
            if abs(c) < tiny { c = tiny }
            d = 1 / d
            let delta = d * c
            h *= delta
            if abs(delta - 1) < epsilon { break }
        }
        return h
    }
}

/// xoshiro256** (Blackman & Vigna), seeded through SplitMix64. Written out here so
/// a seed gives the same resamples on every platform and Swift version; the
/// standard library's generators and `randomElement` make no such promise.
public struct Xoshiro256StarStar: Sendable {
    private var s: (UInt64, UInt64, UInt64, UInt64)

    public init(seed: UInt64) {
        var split = SplitMix64(state: seed)
        s = (split.next(), split.next(), split.next(), split.next())
    }

    public mutating func next() -> UInt64 {
        let result = rotl(s.1 &* 5, 7) &* 9
        let t = s.1 << 17
        s.2 ^= s.0
        s.3 ^= s.1
        s.1 ^= s.2
        s.0 ^= s.3
        s.2 ^= t
        s.3 = rotl(s.3, 45)
        return result
    }

    /// Uniform in 0..<bound, without modulo bias (Lemire's multiply-and-reject).
    public mutating func index(below bound: Int) -> Int {
        precondition(bound > 0)
        let n = UInt64(bound)
        var product = next().multipliedFullWidth(by: n)
        if product.low < n {
            let threshold = (0 &- n) % n
            while product.low < threshold {
                product = next().multipliedFullWidth(by: n)
            }
        }
        return Int(product.high)
    }

    /// Uniform in [0, 1) with 53 random bits.
    public mutating func nextUnit() -> Double {
        Double(next() >> 11) * 0x1.0p-53
    }

    private func rotl(_ x: UInt64, _ k: UInt64) -> UInt64 {
        (x << k) | (x >> (64 - k))
    }
}

/// SplitMix64 (Steele, Lea & Flood), used to expand one seed into xoshiro's state.
public struct SplitMix64: Sendable {
    public var state: UInt64

    public init(state: UInt64) {
        self.state = state
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
