import Foundation

// Fits for a concentration series: the dilute-range line D(c) = D0(1 + kD·c) and
// a two-segment transition ("CMC-style") breakpoint against log10(c). Pure numbers
// in, numbers out: concentrations are in whatever unit the caller chose, and
// DLSWorkspace (`ConcentrationSeries`) gathers them from records.
// Method, intervals and limits: docs/concentration-series.md.

public enum ConcentrationAnalysisError: Error, Equatable, Sendable, LocalizedError {
    /// Fewer distinct concentrations than the fit needs.
    case tooFewConcentrations(needed: Int, found: Int)
    /// Fewer observations than the fit has parameters plus the residual degrees of freedom it needs.
    case tooFewObservations(needed: Int, found: Int)
    /// A transition fit uses log10(c), so every concentration must be above 0.
    case nonPositiveConcentration
    /// A value or concentration is NaN or infinite.
    case nonFiniteValue
    /// The fitted intercept is 0, so the relative slope is undefined.
    case zeroIntercept
    /// The design matrix is singular (all concentrations equal, for example).
    case singularFit

    public var errorDescription: String? {
        switch self {
        case let .tooFewConcentrations(needed, found):
            "The fit needs at least \(needed) different concentrations; it has \(found)."
        case let .tooFewObservations(needed, found):
            "The fit needs at least \(needed) values; it has \(found)."
        case .nonPositiveConcentration:
            "A transition fit uses log10(c), so every concentration must be above 0."
        case .nonFiniteValue:
            "A value or concentration is not a finite number."
        case .zeroIntercept:
            "The fitted value at c = 0 is 0, so kD (slope divided by intercept) is undefined."
        case .singularFit:
            "The fit is undetermined: the concentrations do not spread enough."
        }
    }
}

// MARK: Dilute-range line

/// One concentration's mean for the dilute fit: mean ± SD over `count` independent records.
public struct ConcentrationMean: Sendable, Hashable, Codable {
    public var concentration: Double
    public var mean: Double
    /// Sample SD (n − 1) of the records at this concentration; nil for one record.
    public var standardDeviation: Double?
    public var count: Int

    public init(concentration: Double, mean: Double, standardDeviation: Double? = nil, count: Int = 1) {
        self.concentration = concentration
        self.mean = mean
        self.standardDeviation = standardDeviation
        self.count = count
    }

    /// SD / √n, the standard error of the mean; nil without an SD.
    public var standardError: Double? {
        guard let standardDeviation, count > 0 else { return nil }
        return standardDeviation / Double(count).squareRoot()
    }
}

/// `y(c) = y0 (1 + k c)` fitted as the straight line `y = y0 + (y0 k) c`.
///
/// With y = D this is `D(c) = D0 (1 + kD c)`; `k` is in the inverse of the
/// concentration unit (mL/mg for mg/mL). A slope can come from particle
/// interactions, a viscosity that changes with concentration, or a model that no
/// longer applies; the fit does not say which.
public struct DiluteLinearFit: Sendable, Hashable, Codable {
    public struct Residual: Sendable, Hashable, Codable {
        public var concentration: Double
        public var observed: Double
        public var fitted: Double
        public var residual: Double { observed - fitted }
        /// The residual divided by the point's standard error, when the fit was weighted.
        public var standardized: Double?
    }

    /// y0: the value extrapolated to c = 0 (D0 for a diffusion fit).
    public var intercept: Double
    public var interceptStandardError: Double?
    /// dy/dc in y units per concentration unit.
    public var slope: Double
    public var slopeStandardError: Double?
    public var interceptSlopeCovariance: Double?
    /// k = slope / intercept, in inverse concentration units (kD for a diffusion fit).
    public var relativeSlope: Double
    /// Delta-method standard error of `relativeSlope` from the parameter covariance.
    public var relativeSlopeStandardError: Double?
    /// True when each point was weighted by n / SD² (1 / SEM²).
    public var isWeighted: Bool
    /// Points used, in increasing concentration.
    public var residuals: [Residual]
    public var degreesOfFreedom: Int
    /// Σ w r² / (m − 2): the scale the parameter covariance was multiplied by.
    /// Near 1 means the scatter matches the replicate SDs.
    public var residualVariance: Double?
    public var concentrationRange: ClosedRange<Double>
    public var notes: [String]

    public func predicted(at concentration: Double) -> Double {
        intercept + slope * concentration
    }
}

// MARK: Transition breakpoint

/// One record's value at its concentration. Transition fits use every independent
/// record, not only the means, so the residual scatter estimates the noise.
public struct ConcentrationObservation: Sendable, Hashable, Codable {
    public var concentration: Double
    public var value: Double

    public init(concentration: Double, value: Double) {
        self.concentration = concentration
        self.value = value
    }
}

public struct TransitionOptions: Sendable, Hashable, Codable {
    /// Breakpoint candidates between the 2nd and the (n − 2)th distinct concentration.
    public var gridCount: Int = 401
    /// Level of the profile interval on the breakpoint.
    public var confidenceLevel: Double = 0.95
    /// A two-segment fit whose nominal F-test p-value is above this is "no clear transition".
    public var significanceLevel: Double = 0.05
    /// An interval wider than this fraction of the searched log10 range is "no clear transition".
    public var maximumIntervalFraction: Double = 0.5

    public init(gridCount: Int = 401, confidenceLevel: Double = 0.95, significanceLevel: Double = 0.05, maximumIntervalFraction: Double = 0.5) {
        self.gridCount = gridCount
        self.confidenceLevel = confidenceLevel
        self.significanceLevel = significanceLevel
        self.maximumIntervalFraction = maximumIntervalFraction
    }
}

/// A continuous two-segment line in x = log10(c):
/// `y = a + b·x + d·max(0, x − x_b)`, with the breakpoint x_b profiled over a grid.
///
/// The breakpoint is a "transition concentration": where the trend of y against
/// log c changes. It is not proof of micellization or of any particular mechanism.
public struct TransitionFit: Sendable, Hashable, Codable {
    public struct ProfilePoint: Sendable, Hashable, Codable {
        public var log10Concentration: Double
        public var sumOfSquares: Double
    }

    /// The best breakpoint, as log10(c) and as c.
    public var breakpointLog10: Double
    public var breakpointConcentration: Double { pow(10, breakpointLog10) }
    /// The profile interval on the breakpoint: every grid point whose
    /// ΔSSE = SSE(x_b) − SSE_min ≤ s² · F(level; 1, N − 4), with s² = SSE_min / (N − 4).
    /// The ends are the outermost grid points inside; the set may have gaps.
    public var intervalLog10: ClosedRange<Double>
    public var intervalConcentration: ClosedRange<Double> {
        pow(10, intervalLog10.lowerBound)...pow(10, intervalLog10.upperBound)
    }
    /// True when the interval reaches the end of the searched range, so its true end is further out.
    public var intervalReachesLowerEnd: Bool
    public var intervalReachesUpperEnd: Bool
    /// The log10 range the breakpoint was searched over.
    public var searchRangeLog10: ClosedRange<Double>

    /// a in `y = a + b·x + d·max(0, x − x_b)`.
    public var intercept: Double
    /// Slope dy/dlog10(c) below the breakpoint (b).
    public var slopeBelow: Double
    /// Slope above the breakpoint (b + d).
    public var slopeAbove: Double
    /// One straight line over every point.
    public var lineIntercept: Double
    public var lineSlope: Double

    public var twoSegmentSumOfSquares: Double
    public var oneSegmentSumOfSquares: Double
    /// ((SSE1 − SSE2) / 2) / (SSE2 / (N − 4)).
    public var fStatistic: Double
    /// Nominal p-value of `fStatistic` on F(2, N − 4). The breakpoint is chosen by
    /// the fit, so the true p-value is larger; read it as a screen, not a test.
    public var nominalPValue: Double
    /// AIC(two segments, 4 parameters) − AIC(line, 2 parameters); negative favours two segments.
    public var deltaAIC: Double
    public var observationCount: Int
    public var concentrationCount: Int
    public var confidenceLevel: Double
    public var profile: [ProfilePoint]

    /// False when the improvement over one line is small or the interval spans
    /// most of the searched range: report "no clear transition".
    public var isClearTransition: Bool
    /// Why the transition is or isn't clear, in plain words.
    public var verdict: String

    public func predicted(atLog10 x: Double) -> Double {
        intercept + slopeBelow * x + (slopeAbove - slopeBelow) * max(0, x - breakpointLog10)
    }
}

public enum ConcentrationAnalysis {
    /// Weighted least squares of `y = y0 + s·c` over the means inside `range`
    /// (all of them when nil).
    ///
    /// Weights are n / SD² when every point has a positive SD, otherwise every point
    /// counts the same and a note says so. Standard errors come from the parameter
    /// covariance scaled by the residual variance (the weights are treated as
    /// relative), so they need at least three concentrations.
    public static func diluteFit(_ means: [ConcentrationMean], range: ClosedRange<Double>? = nil) throws -> DiluteLinearFit {
        guard means.allSatisfy({ $0.concentration.isFinite && $0.mean.isFinite }) else {
            throw ConcentrationAnalysisError.nonFiniteValue
        }
        let points = means
            .filter { range?.contains($0.concentration) ?? true }
            .sorted { $0.concentration < $1.concentration }
        let distinct = Set(points.map(\.concentration)).count
        guard distinct >= 3 else { throw ConcentrationAnalysisError.tooFewConcentrations(needed: 3, found: distinct) }

        var notes: [String] = []
        let weighted = points.allSatisfy { ($0.standardError ?? 0) > 0 }
        let weights = points.map { weighted ? 1 / pow($0.standardError!, 2) : 1 }
        if !weighted {
            notes.append("Unweighted: not every concentration has two or more records with a nonzero SD.")
        }
        let x = points.map(\.concentration), y = points.map(\.mean)
        guard let line = weightedLine(x: x, y: y, weights: weights) else { throw ConcentrationAnalysisError.singularFit }
        guard line.intercept != 0 else { throw ConcentrationAnalysisError.zeroIntercept }

        let m = points.count
        let dof = m - 2
        let wssr = zip(zip(x, y), weights).reduce(0.0) { sum, item in
            let ((xi, yi), wi) = item
            let r = yi - (line.intercept + line.slope * xi)
            return sum + wi * r * r
        }
        let scale: Double? = dof > 0 ? wssr / Double(dof) : nil
        let varA = scale.map { line.covariance.aa * $0 }
        let varB = scale.map { line.covariance.bb * $0 }
        let covAB = scale.map { line.covariance.ab * $0 }

        let a = line.intercept, b = line.slope
        let k = b / a
        var kSE: Double?
        if let varA, let varB, let covAB {
            // k = b / a: ∂k/∂a = −b/a², ∂k/∂b = 1/a.
            let variance = varB / (a * a) + (b * b) * varA / pow(a, 4) - 2 * b * covAB / pow(a, 3)
            kSE = variance >= 0 ? variance.squareRoot() : nil
        }
        let residuals = points.indices.map { i in
            DiluteLinearFit.Residual(
                concentration: x[i],
                observed: y[i],
                fitted: a + b * x[i],
                standardized: weighted ? (y[i] - (a + b * x[i])) * weights[i].squareRoot() : nil
            )
        }
        if dof == 1 { notes.append("Only one residual degree of freedom: the standard errors are very rough.") }
        return DiluteLinearFit(
            intercept: a,
            interceptStandardError: varA.map { $0.squareRoot() },
            slope: b,
            slopeStandardError: varB.map { $0.squareRoot() },
            interceptSlopeCovariance: covAB,
            relativeSlope: k,
            relativeSlopeStandardError: kSE,
            isWeighted: weighted,
            residuals: residuals,
            degreesOfFreedom: dof,
            residualVariance: scale,
            concentrationRange: x.first!...x.last!,
            notes: notes
        )
    }

    /// The continuous two-segment fit of `value` against log10(concentration).
    ///
    /// The breakpoint is profiled over `options.gridCount` points from the 2nd to
    /// the (n − 2)th distinct concentration (n distinct concentrations, at least 5),
    /// so each segment has data on both sides. For each candidate the other three
    /// parameters are an ordinary least-squares fit.
    public static func transition(_ observations: [ConcentrationObservation], options: TransitionOptions = TransitionOptions()) throws -> TransitionFit {
        guard observations.allSatisfy({ $0.concentration.isFinite && $0.value.isFinite }) else {
            throw ConcentrationAnalysisError.nonFiniteValue
        }
        guard observations.allSatisfy({ $0.concentration > 0 }) else { throw ConcentrationAnalysisError.nonPositiveConcentration }
        let x = observations.map { log10($0.concentration) }
        let y = observations.map(\.value)
        let levels = Array(Set(x)).sorted()
        let n = levels.count
        guard n >= 5 else { throw ConcentrationAnalysisError.tooFewConcentrations(needed: 5, found: n) }
        let count = observations.count
        guard count >= 6 else { throw ConcentrationAnalysisError.tooFewObservations(needed: 6, found: count) }

        // 1-based 2nd and (n − 2)th levels.
        let low = levels[1], high = levels[n - 3]
        let gridCount = max(2, options.gridCount)
        let grid = (0..<gridCount).map { low + (high - low) * Double($0) / Double(gridCount - 1) }

        guard let line = weightedLine(x: x, y: y, weights: Array(repeating: 1, count: count)) else {
            throw ConcentrationAnalysisError.singularFit
        }
        let sse1 = zip(x, y).reduce(0.0) { $0 + pow($1.1 - (line.intercept + line.slope * $1.0), 2) }

        var profile: [TransitionFit.ProfilePoint] = []
        var best: (xb: Double, sse: Double, beta: [Double])?
        for xb in grid {
            guard let fit = hingeFit(x: x, y: y, breakpoint: xb) else { continue }
            profile.append(TransitionFit.ProfilePoint(log10Concentration: xb, sumOfSquares: fit.sse))
            if best == nil || fit.sse < best!.sse { best = (xb, fit.sse, fit.beta) }
        }
        guard let best else { throw ConcentrationAnalysisError.singularFit }

        let dof = count - 4
        let sse2 = best.sse
        let level = min(max(options.confidenceLevel, 0.5), 0.999)
        let interval: ClosedRange<Double>
        let fStatistic: Double, pValue: Double
        // "Exact" is relative to the spread of y, so rescaling y (another unit) never
        // changes the verdict. Constant y gives sst = 0, and then both fits are exact.
        let mean = y.reduce(0, +) / Double(count)
        let sst = y.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
        let tiny = 1e-12 * sst
        if sse2 <= tiny, sse1 <= tiny {
            // One line is already exact, so every breakpoint fits equally well and
            // none is identified: the interval is the whole searched range.
            let points = profile.map(\.log10Concentration)
            interval = (points.min() ?? best.xb)...(points.max() ?? best.xb)
            fStatistic = 0
            pValue = 1
        } else if sse2 <= tiny {
            // Exact two-segment data: the minimum is sharp and the improvement is total.
            interval = best.xb...best.xb
            fStatistic = .infinity
            pValue = 0
        } else {
            let s2 = sse2 / Double(dof)
            let threshold = s2 * FitStatistics.fQuantileOneNumerator(level, denominatorDegrees: Double(dof))
            let inside = profile.filter { $0.sumOfSquares - sse2 <= threshold }.map(\.log10Concentration)
            interval = (inside.min() ?? best.xb)...(inside.max() ?? best.xb)
            fStatistic = max(0, (sse1 - sse2) / 2) / s2
            pValue = FitStatistics.fSurvival(fStatistic, numeratorDegrees: 2, denominatorDegrees: Double(dof))
        }
        let deltaAIC: Double = {
            guard sse1 > 0, sse2 > 0 else { return sse2 < sse1 ? -.infinity : 0 }
            return Double(count) * log(sse2 / sse1) + 2 * 2
        }()

        let span = high - low
        let step = span / Double(gridCount - 1)
        let reachesLow = interval.lowerBound <= low + step / 2
        let reachesHigh = interval.upperBound >= high - step / 2
        let fraction = span > 0 ? (interval.upperBound - interval.lowerBound) / span : 1
        var reasons: [String] = []
        if !(pValue <= options.significanceLevel) {
            reasons.append("two segments improve little on one line (nominal p = \(String(format: "%.3g", pValue)))")
        }
        if fraction > options.maximumIntervalFraction {
            reasons.append("the \(Int((level * 100).rounded()))% interval covers \(Int((fraction * 100).rounded()))% of the searched range")
        } else if reachesLow && reachesHigh {
            reasons.append("the interval reaches both ends of the searched range")
        }
        let clear = reasons.isEmpty
        var verdict = clear
            ? "Transition concentration near \(String(format: "%.3g", pow(10, best.xb))) (log10 c = \(String(format: "%.3f", best.xb))): the trend against log c changes there. This locates a change in the data, not its cause."
            : "No clear transition: " + reasons.joined(separator: "; ") + "."
        if clear, reachesLow || reachesHigh {
            verdict += " The interval runs to the \(reachesLow ? "lower" : "upper") end of the searched range, so that bound is open."
        }

        return TransitionFit(
            breakpointLog10: best.xb,
            intervalLog10: interval,
            intervalReachesLowerEnd: reachesLow,
            intervalReachesUpperEnd: reachesHigh,
            searchRangeLog10: low...high,
            intercept: best.beta[0],
            slopeBelow: best.beta[1],
            slopeAbove: best.beta[1] + best.beta[2],
            lineIntercept: line.intercept,
            lineSlope: line.slope,
            twoSegmentSumOfSquares: sse2,
            oneSegmentSumOfSquares: sse1,
            fStatistic: fStatistic,
            nominalPValue: pValue,
            deltaAIC: deltaAIC,
            observationCount: count,
            concentrationCount: n,
            confidenceLevel: level,
            profile: profile,
            isClearTransition: clear,
            verdict: verdict
        )
    }

    // MARK: Least squares

    struct Line {
        var intercept: Double
        var slope: Double
        /// (XᵀWX)⁻¹ entries.
        var covariance: (aa: Double, ab: Double, bb: Double)
    }

    static func weightedLine(x: [Double], y: [Double], weights: [Double]) -> Line? {
        let sw = weights.reduce(0, +)
        guard sw > 0 else { return nil }
        let xm = zip(weights, x).reduce(0) { $0 + $1.0 * $1.1 } / sw
        let ym = zip(weights, y).reduce(0) { $0 + $1.0 * $1.1 } / sw
        var sxx = 0.0, sxy = 0.0
        for i in x.indices {
            sxx += weights[i] * (x[i] - xm) * (x[i] - xm)
            sxy += weights[i] * (x[i] - xm) * (y[i] - ym)
        }
        guard sxx > 1e-300 else { return nil }
        let slope = sxy / sxx
        let intercept = ym - slope * xm
        // For y = a + b x: var(b) = 1/Sxx, var(a) = 1/Σw + x̄²/Sxx, cov(a, b) = −x̄/Sxx.
        return Line(intercept: intercept, slope: slope, covariance: (1 / sw + xm * xm / sxx, -xm / sxx, 1 / sxx))
    }

    /// Ordinary least squares of y on [1, x, max(0, x − xb)].
    static func hingeFit(x: [Double], y: [Double], breakpoint xb: Double) -> (beta: [Double], sse: Double)? {
        // Center x for conditioning; shift the intercept back afterwards.
        let center = x.reduce(0, +) / Double(x.count)
        let rows = x.map { [1, $0 - center, max(0, $0 - xb)] }
        guard let beta = leastSquares(rows: rows, y: y) else { return nil }
        let sse = zip(rows, y).reduce(0.0) { sum, item in
            let fitted = zip(item.0, beta).reduce(0) { $0 + $1.0 * $1.1 }
            return sum + pow(item.1 - fitted, 2)
        }
        return ([beta[0] - beta[1] * center, beta[1], beta[2]], sse)
    }

    /// Normal equations with partial pivoting; fine for the 2–3 parameters here.
    static func leastSquares(rows: [[Double]], y: [Double]) -> [Double]? {
        guard let p = rows.first?.count, p > 0 else { return nil }
        var a = Array(repeating: Array(repeating: 0.0, count: p + 1), count: p)
        for (row, yi) in zip(rows, y) {
            for i in 0..<p {
                for j in 0..<p { a[i][j] += row[i] * row[j] }
                a[i][p] += row[i] * yi
            }
        }
        let scale = (0..<p).map { a[$0][$0] }.max() ?? 0
        guard scale > 0 else { return nil }
        for column in 0..<p {
            guard let pivot = (column..<p).max(by: { abs(a[$0][column]) < abs(a[$1][column]) }),
                  abs(a[pivot][column]) > 1e-12 * scale else { return nil }
            a.swapAt(column, pivot)
            for row in 0..<p where row != column {
                let factor = a[row][column] / a[column][column]
                guard factor != 0 else { continue }
                for k in column...p { a[row][k] -= factor * a[column][k] }
            }
        }
        return (0..<p).map { a[$0][p] / a[$0][$0] }
    }
}

// MARK: Distributions

/// The few distribution functions the fits need, from the regularized incomplete
/// beta function (continued fraction, as in Numerical Recipes §6.4).
public enum FitStatistics {
    /// I_x(a, b).
    public static func regularizedIncompleteBeta(_ x: Double, a: Double, b: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        let front = exp(lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log(1 - x))
        if x < (a + 1) / (a + b + 2) {
            return front * continuedFraction(x, a: a, b: b) / a
        }
        return 1 - front * continuedFraction(1 - x, a: b, b: a) / b
    }

    private static func continuedFraction(_ x: Double, a: Double, b: Double) -> Double {
        let tiny = 1e-300
        var c = 1.0
        var d = 1 - (a + b) * x / (a + 1)
        if abs(d) < tiny { d = tiny }
        d = 1 / d
        var h = d
        for m in 1...300 {
            let m = Double(m)
            var numerator = m * (b - m) * x / ((a + 2 * m - 1) * (a + 2 * m))
            d = 1 + numerator * d; if abs(d) < tiny { d = tiny }
            c = 1 + numerator / c; if abs(c) < tiny { c = tiny }
            d = 1 / d
            h *= d * c
            numerator = -(a + m) * (a + b + m) * x / ((a + 2 * m) * (a + 2 * m + 1))
            d = 1 + numerator * d; if abs(d) < tiny { d = tiny }
            c = 1 + numerator / c; if abs(c) < tiny { c = tiny }
            d = 1 / d
            let delta = d * c
            h *= delta
            if abs(delta - 1) < 1e-15 { break }
        }
        return h
    }

    /// P(F > f) for F(d1, d2).
    public static func fSurvival(_ f: Double, numeratorDegrees d1: Double, denominatorDegrees d2: Double) -> Double {
        guard f.isFinite else { return f > 0 ? 0 : 1 }
        guard f > 0 else { return 1 }
        return regularizedIncompleteBeta(d2 / (d2 + d1 * f), a: d2 / 2, b: d1 / 2)
    }

    /// The `level` quantile of F(1, d2), which is the square of Student's t at
    /// (1 + level) / 2 with d2 degrees of freedom. Found by bisection.
    public static func fQuantileOneNumerator(_ level: Double, denominatorDegrees d2: Double) -> Double {
        var low = 0.0, high = 1.0
        while fSurvival(high, numeratorDegrees: 1, denominatorDegrees: d2) > 1 - level, high < 1e12 { high *= 2 }
        for _ in 0..<200 {
            let mid = (low + high) / 2
            if fSurvival(mid, numeratorDegrees: 1, denominatorDegrees: d2) > 1 - level { low = mid } else { high = mid }
            if high - low < 1e-12 * max(1, high) { break }
        }
        return (low + high) / 2
    }
}
