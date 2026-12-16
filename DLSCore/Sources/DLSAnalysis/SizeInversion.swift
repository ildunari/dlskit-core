import Foundation

/// All lengths in the result are hydrodynamic **diameters**, in nanometers.
public struct SizeInversionParameters: Sendable, Equatable {
    public var temperatureCelsius: Double
    public var viscosityPascalSeconds: Double
    public var solventRefractiveIndex: Double
    /// Vacuum wavelength, not wavelength inside the solvent.
    public var wavelengthNanometers: Double
    public var scatteringAngleDegrees: Double

    public init(
        temperatureCelsius: Double,
        viscosityPascalSeconds: Double,
        solventRefractiveIndex: Double,
        wavelengthNanometers: Double = 633,
        scatteringAngleDegrees: Double = 173
    ) {
        self.temperatureCelsius = temperatureCelsius
        self.viscosityPascalSeconds = viscosityPascalSeconds
        self.solventRefractiveIndex = solventRefractiveIndex
        self.wavelengthNanometers = wavelengthNanometers
        self.scatteringAngleDegrees = scatteringAngleDegrees
    }
}

public enum SizeCorrelationKind: String, Sendable, Codable {
    case g1
    case g2MinusOne
    case g2
}

public enum SizeInversionMethod: String, Sendable, Codable {
    /// Nonnegative Tikhonov inversion with curvature regularization and GCV.
    case contin
    /// Exactly zero regularization. This can produce unstable, narrow spikes.
    case nnls
    /// The automatically chosen CONTIN alpha multiplied by narrowAlphaFactor.
    case multipleNarrowModes
    /// Alpha at the corner of the L-curve (log roughness against log residual) over
    /// the candidate alphas, as Malvern describes its Protein Analysis model
    /// (technical note TN101101). `lCurveCorner` has the rule.
    case lCurve
}

public enum SizeInversionBaseline: Sendable, Equatable {
    /// Zero for g1 and g2-1; one for g2.
    case theoretical
    /// Additive baseline in the units of the supplied correlation.
    case fixed(Double)
    /// Median of the last fraction of channels. Requires a truly decayed tail.
    case estimateTail(fraction: Double)
}

public struct SizeInversionOptions: Sendable, Equatable {
    public var inputKind: SizeCorrelationKind = .g2MinusOne
    public var method: SizeInversionMethod = .contin
    public var minimumDiameterNanometers: Double = 0.3
    public var maximumDiameterNanometers: Double = 10_000
    public var binCount: Int = 100
    public var baseline: SizeInversionBaseline = .theoretical
    /// Siegert beta, above the additive baseline. Nil estimates an early intercept.
    /// Ignored for g1. Raw fitted amplitudes are retained; see fittedIntercept.
    public var intercept: Double? = nil
    /// A specified alpha bypasses automatic selection and the narrow-mode factor.
    /// The objective uses alpha squared. NNLS requires nil or zero.
    public var alpha: Double? = nil
    public var alphaCandidateCount: Int = 25
    public var minimumAlphaScale: Double = 1e-5
    public var maximumAlphaScale: Double = 10
    /// Choose the largest alpha within this fraction of the best GCV score.
    public var gcvSmoothingTolerance: Double = 0.05
    public var narrowAlphaFactor: Double = 0.05
    /// Optional scalar uncertainty in input-correlation units. Per-channel values
    /// supplied to fit take precedence. Nil estimates noise from tail differences.
    public var noiseStandardDeviation: Double? = nil
    /// The g2 prefix ends at its first channel at or below this signal/noise ratio.
    public var minimumSignalToNoise: Double = 3
    public var solverRelativeTolerance: Double = 1e-11
    public var solverIterationLimit: Int = 4_000
    /// Smaller basins remain in the distribution but are omitted from the peak list.
    public var minimumPeakIntensityPercent: Double = 1
    /// Treat the distribution as zero just outside the size grid when measuring
    /// curvature, as CONTIN does. False leaves the ends free, which costs less
    /// curvature for intensity piled into the first or last bin.
    public var zeroEnds: Bool = true
    /// For g2 and g2 − 1, refine the field fit against the intensity correlation at
    /// every lag, so a slow mode in the tail the field fit had to drop still counts.
    public var refineOnIntensityCorrelation: Bool = true
    public var refinementIterationLimit: Int = 20

    public init() {}
}

public enum SizeInversionError: Error, Sendable, Equatable {
    case shape
    case invalidParameter(String)
    case insufficientUsableSamples(Int)
    case noSignal
    case numericalFailure
    case solverDidNotConverge
}

public enum SizeInversionWarning: String, Sendable, Codable {
    case baselineEstimatedFromTail
    case interceptEstimated
    case noiseEstimatedFromTail
    case weakTailExcluded
    case alphaAtSearchBoundary
    case unconvergedCandidatesExcluded
    case amplitudeDiffersFromOne
    case distributionTouchesGridBoundary
    case limitedLagWindow
    /// The g2 refinement used lags past the field fit's prefix.
    case refinedOnIntensityCorrelation
}

public struct SizeDistributionPeak: Sendable, Equatable {
    public let modeDiameterNanometers: Double
    public let meanDiameterNanometers: Double
    /// Width is the intensity-weighted arithmetic standard deviation, not FWHM.
    public let standardDeviationNanometers: Double
    public let geometricMeanDiameterNanometers: Double
    public let logDiameterStandardDeviation: Double
    public let intensityPercent: Double
    public let lowerBinIndex: Int
    public let upperBinIndex: Int
}

public struct SizeInversionAlphaDiagnostic: Sendable, Equatable {
    public let alpha: Double
    /// RSS of the weighted, 1/sqrt(m)-scaled g1 system.
    public let weightedResidualSumOfSquares: Double
    public let roughnessSquared: Double
    public let effectiveDegreesOfFreedom: Double
    public let gcvScore: Double
    public let iterations: Int
    public let kktResidual: Double
    public let converged: Bool
}

public struct SizeInversionQuality: Sendable, Equatable {
    /// All channels, in the same units as the original input (including omitted tails).
    public let residualRMSE: Double
    public let normalizedRMSE: Double
    public let rSquared: Double
    /// Retained channels in transformed g1 units, with max-normalized weights.
    public let weightedFieldRMSE: Double
    /// Original-domain residuals divided by the supplied/estimated sigma.
    /// This is a descriptive statistic, not a formal reduced chi-square p-value.
    public let meanSquaredStandardizedResidual: Double
    public let effectiveDegreesOfFreedom: Double
    public let usedSampleCount: Int
    public let excludedSampleCount: Int
    /// Intensity in the outer 5% of bins at each end (at least two bins per end).
    public let boundaryIntensityPercent: Double
    public let solverKKTResidual: Double
    public let solverIterations: Int
}

public struct SizeInversionResult: Sendable, Equatable {
    public let diametersNanometers: [Double]
    /// Intensity mass of each equal-log-width bin, summing to one.
    public let intensityFractions: [Double]
    /// Density per unit natural-log diameter. Integral is approximated by sum*dlog.
    public let intensityDensityPerLogDiameter: [Double]
    /// Unnormalized NNLS coefficients. These, not intensityFractions, produce the fit.
    public let coefficients: [Double]
    public let fieldAmplitude: Double
    /// K * coefficients at every original lag, without the input baseline.
    public let fittedG1: [Double]
    /// Same representation and baseline as the original input.
    public let fittedCorrelation: [Double]
    /// Original input minus fittedCorrelation, at every original lag.
    public let residuals: [Double]
    public let chosenAlpha: Double
    public let baseline: Double
    /// Beta used in the Siegert transformation; one for g1.
    public let intercept: Double
    /// Extrapolated g2 amplitude beta * fieldAmplitude^2; for g1, fieldAmplitude.
    public let fittedIntercept: Double
    public let arithmeticMeanDiameterNanometers: Double
    public let geometricMeanDiameterNanometers: Double
    public let logDiameterStandardDeviation: Double
    public let peaks: [SizeDistributionPeak]
    public let unreportedPeakIntensityPercent: Double
    public let quality: SizeInversionQuality
    /// Ascending alpha. Includes the final reduced-alpha narrow-mode solve.
    public let alphaDiagnostics: [SizeInversionAlphaDiagnostic]
    public let warnings: [SizeInversionWarning]

    public var intensityPercents: [Double] { intensityFractions.map { 100 * $0 } }
}

/// A compact CONTIN-style algorithm, not a port of Provencher's CONTIN or a
/// reproduction of Malvern's proprietary algorithms. No mutable global state.
public enum SizeInversion {
    public static func fit(
        lagTimesSeconds: [Double],
        correlation: [Double],
        parameters: SizeInversionParameters,
        options: SizeInversionOptions = .init(),
        standardDeviations: [Double]? = nil
    ) throws -> SizeInversionResult {
        try validate(times: lagTimesSeconds, values: correlation, parameters: parameters,
                     options: options, standardDeviations: standardDeviations)
        let count = lagTimesSeconds.count
        let bins = options.binCount
        var warnings: [SizeInversionWarning] = []
        let baseline: Double
        switch options.baseline {
        case .theoretical:
            baseline = options.inputKind == .g2 ? 1 : 0
        case .fixed(let value):
            baseline = value
        case .estimateTail(let fraction):
            let tailCount = max(3, Int(ceil(Double(count) * fraction)))
            baseline = median(Array(correlation.suffix(tailCount)))
            warnings.append(.baselineEstimatedFromTail)
        }
        let signal = correlation.map { $0 - baseline }
        guard signal.allSatisfy(\.isFinite) else { throw SizeInversionError.numericalFailure }
        let sigma: [Double]
        if let standardDeviations {
            sigma = standardDeviations
        } else if let value = options.noiseStandardDeviation {
            sigma = Array(repeating: value, count: count)
        } else {
            sigma = Array(repeating: estimateNoise(signal), count: count)
            warnings.append(.noiseEstimatedFromTail)
        }
        let beta: Double
        if options.inputKind == .g1 {
            beta = 1
        } else if let intercept = options.intercept {
            beta = intercept
        } else {
            beta = try estimateIntercept(times: lagTimesSeconds, signal: signal)
            warnings.append(.interceptEstimated)
        }

        let usedCount: Int
        if options.inputKind == .g1 {
            usedCount = count
        } else {
            usedCount = signal.indices.first(where: {
                signal[$0] <= options.minimumSignalToNoise * sigma[$0]
            }) ?? count
            if usedCount < count { warnings.append(.weakTailExcluded) }
        }
        guard usedCount >= 8 else { throw SizeInversionError.insufficientUsableSamples(usedCount) }
        guard signal.prefix(usedCount).contains(where: { $0 > 0 }) else {
            throw SizeInversionError.noSignal
        }

        let grid = makeGrid(options: options)
        let h = (log(options.maximumDiameterNanometers) - log(options.minimumDiameterNanometers))
            / Double(bins - 1)
        let gamma = try decayRates(diameters: grid, parameters: parameters)
        var kernel = [Double](repeating: 0, count: count * bins)
        for row in 0..<count {
            for column in 0..<bins {
                kernel[row * bins + column] = exp(-lagTimesSeconds[row] * gamma[column])
            }
        }

        var field = [Double](repeating: 0, count: usedCount)
        var weights = [Double](repeating: 0, count: usedCount)
        // Compute log weights before max-normalizing so very small input sigma
        // cannot overflow an otherwise well-scaled weighted least-squares fit.
        var logWeights = [Double](repeating: 0, count: usedCount)
        for row in 0..<usedCount {
            if options.inputKind == .g1 {
                field[row] = signal[row]
                logWeights[row] = -log(sigma[row])
            } else {
                field[row] = sqrt(signal[row] / beta)
                logWeights[row] = log(2) + 0.5 * (log(beta) + log(signal[row])) - log(sigma[row])
            }
        }
        guard field.allSatisfy(\.isFinite), let maxLogWeight = logWeights.max() else {
            throw SizeInversionError.numericalFailure
        }
        let scale = 1 / sqrt(Double(usedCount))
        var design = [Double](repeating: 0, count: usedCount * bins)
        var target = [Double](repeating: 0, count: usedCount)
        for row in 0..<usedCount {
            weights[row] = exp(logWeights[row] - maxLogWeight)
            let factor = weights[row] * scale
            target[row] = factor * field[row]
            for column in 0..<bins { design[row * bins + column] = factor * kernel[row * bins + column] }
        }
        let penaltyScale = pow(h, -2.5)
        // With zero ends, the stencil also runs over two virtual zero bins past each
        // end of the grid, so a spike in an end bin costs as much curvature as one in
        // the middle. Free ends charge an end-bin spike one sixth of that, which pulls
        // weak or poorly sampled populations onto the grid edges.
        let padding = options.zeroEnds ? 2 : 0
        let penaltyRows = bins - 2 + 2 * padding
        var penalty = [Double](repeating: 0, count: penaltyRows * bins)
        var penaltyGram = [Double](repeating: 0, count: bins * bins)
        let stencil = [penaltyScale, -2 * penaltyScale, penaltyScale]
        for row in 0..<penaltyRows {
            for i in 0..<3 {
                let column = row + i - padding
                guard column >= 0, column < bins else { continue }
                penalty[row * bins + column] = stencil[i]
                for j in 0..<3 {
                    let other = row + j - padding
                    guard other >= 0, other < bins else { continue }
                    penaltyGram[column * bins + other] += stencil[i] * stencil[j]
                }
            }
        }
        var gram = [Double](repeating: 0, count: bins * bins)
        var rhs = [Double](repeating: 0, count: bins)
        for row in 0..<usedCount {
            let start = row * bins
            for i in 0..<bins {
                let value = design[start + i]
                rhs[i] += value * target[row]
                for j in 0...i { gram[i * bins + j] += value * design[start + j] }
            }
        }
        for i in 0..<bins {
            for j in 0..<i { gram[j * bins + i] = gram[i * bins + j] }
        }
        guard gram.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite),
              penaltyGram.allSatisfy(\.isFinite) else { throw SizeInversionError.numericalFailure }

        struct Candidate {
            let x: [Double]
            let diagnostic: SizeInversionAlphaDiagnostic
        }
        func solve(alpha: Double, initial: [Double]?) throws -> Candidate {
            // Each regularization candidate is a full solve; stop between them when
            // the task running the inversion is cancelled (CancellationError).
            try Task.checkCancellation()
            let alphaSquared = alpha * alpha
            guard alphaSquared.isFinite else { throw SizeInversionError.invalidParameter("alpha is too large") }
            var hessian = gram
            for i in hessian.indices { hessian[i] += alphaSquared * penaltyGram[i] }
            guard hessian.allSatisfy(\.isFinite) else { throw SizeInversionError.numericalFailure }
            var augmented = design
            var augmentedTarget = target
            if alpha > 0 {
                augmented.append(contentsOf: penalty.map { alpha * $0 })
                augmentedTarget.append(contentsOf: repeatElement(0.0, count: penaltyRows))
            }
            let leastSquares = InversionLeastSquaresSystem(
                matrix: augmented, values: augmentedTarget,
                rows: augmentedTarget.count, columns: bins
            )
            let solution = InversionNNLS.solve(
                hessian: hessian, rhs: rhs, count: bins, initial: initial,
                relativeTolerance: options.solverRelativeTolerance,
                maxIterations: options.solverIterationLimit, leastSquares: leastSquares
            )
            let x = solution.x
            var rss = 0.0
            for row in 0..<usedCount {
                var predicted = 0.0
                for column in 0..<bins { predicted += design[row * bins + column] * x[column] }
                let residual = predicted - target[row]
                rss += residual * residual
            }
            var roughness = 0.0
            for row in 0..<penaltyRows {
                var value = 0.0
                for column in 0..<bins { value += penalty[row * bins + column] * x[column] }
                roughness += value * value
            }
            let threshold = 1e-10 * (x.max() ?? 0)
            let active = x.indices.filter { x[$0] > threshold }
            let df = InversionNNLS.degreesOfFreedom(
                dataGram: gram, hessian: hessian, active: active, count: bins,
                leastSquares: leastSquares, dataRows: usedCount
            ) ?? .nan
            let denominator = 1 - df / Double(usedCount)
            let gcv = df.isFinite && denominator > 1e-8 ? rss / (denominator * denominator) : .infinity
            return Candidate(x: x, diagnostic: .init(
                alpha: alpha, weightedResidualSumOfSquares: rss,
                roughnessSquared: roughness, effectiveDegreesOfFreedom: df,
                gcvScore: gcv, iterations: solution.iterations,
                kktResidual: solution.kktResidual, converged: solution.converged
            ))
        }

        var candidates: [Candidate] = []
        var chosen: Candidate
        if options.method == .nnls || options.alpha != nil {
            chosen = try solve(alpha: options.method == .nnls ? 0 : options.alpha!, initial: nil)
            candidates.append(chosen)
        } else {
            var traceGram = 0.0
            var tracePenalty = 0.0
            for i in 0..<bins {
                traceGram += gram[i * bins + i]
                tracePenalty += penaltyGram[i * bins + i]
            }
            let alphaScale = sqrt(traceGram / tracePenalty)
            guard alphaScale.isFinite, alphaScale > 0 else { throw SizeInversionError.noSignal }
            var initial: [Double]? = Array(repeating: 1 / Double(bins), count: bins)
            let lo = log(options.minimumAlphaScale)
            let hi = log(options.maximumAlphaScale)
            for index in (0..<options.alphaCandidateCount).reversed() {
                let alpha = alphaScale * exp(lo + (hi - lo) * Double(index)
                                             / Double(options.alphaCandidateCount - 1))
                let candidate = try solve(alpha: alpha, initial: initial)
                candidates.append(candidate)
                if candidate.diagnostic.converged { initial = candidate.x }
            }
            let valid = candidates.filter {
                $0.diagnostic.converged && $0.diagnostic.gcvScore.isFinite
            }
            guard let best = valid.min(by: { $0.diagnostic.gcvScore < $1.diagnostic.gcvScore }) else {
                throw SizeInversionError.solverDidNotConverge
            }
            if options.method == .lCurve {
                // Ascending alpha, so the curve runs from the close, rough end to the
                // smooth, poorly fitting end.
                let ascending = valid.sorted { $0.diagnostic.alpha < $1.diagnostic.alpha }
                let corner = lCurveCorner(
                    residualSumsOfSquares: ascending.map(\.diagnostic.weightedResidualSumOfSquares),
                    roughnessSquares: ascending.map(\.diagnostic.roughnessSquared)
                )
                chosen = corner.map { ascending[$0] } ?? best
            } else {
                let limit = best.diagnostic.gcvScore * (1 + options.gcvSmoothingTolerance)
                chosen = valid.filter { $0.diagnostic.gcvScore <= limit }.max(by: {
                    $0.diagnostic.alpha < $1.diagnostic.alpha
                }) ?? best
            }
            if valid.count != candidates.count { warnings.append(.unconvergedCandidatesExcluded) }
            if chosen.diagnostic.alpha == candidates.first?.diagnostic.alpha
                || chosen.diagnostic.alpha == candidates.last?.diagnostic.alpha {
                warnings.append(.alphaAtSearchBoundary)
            }
            if options.method == .multipleNarrowModes {
                chosen = try solve(alpha: chosen.diagnostic.alpha * options.narrowAlphaFactor, initial: chosen.x)
                candidates.append(chosen)
            }
        }
        guard chosen.diagnostic.converged else { throw SizeInversionError.solverDidNotConverge }
        guard chosen.x.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw SizeInversionError.numericalFailure }
        if options.inputKind != .g1, options.refineOnIntensityCorrelation {
            let refined = refineOnIntensityCorrelation(
                start: chosen.x, kernel: kernel, signal: signal, sigma: sigma, beta: beta,
                rowScale: scale / exp(maxLogWeight), penalty: penalty, penaltyRows: penaltyRows,
                alpha: chosen.diagnostic.alpha, options: options
            )
            if refined.x != chosen.x {
                chosen = Candidate(x: refined.x, diagnostic: chosen.diagnostic)
                if refined.usedRows > usedCount { warnings.append(.refinedOnIntensityCorrelation) }
            }
        }
        let amplitude = chosen.x.reduce(0, +)
        guard amplitude.isFinite, amplitude > 1e-15 else { throw SizeInversionError.noSignal }
        let fractions = chosen.x.map { $0 / amplitude }
        var fittedG1 = [Double](repeating: 0, count: count)
        var fitted = [Double](repeating: 0, count: count)
        var residuals = [Double](repeating: 0, count: count)
        var residualSquares = 0.0
        var standardizedSquares = 0.0
        for row in 0..<count {
            for column in 0..<bins { fittedG1[row] += kernel[row * bins + column] * chosen.x[column] }
            fitted[row] = baseline + (options.inputKind == .g1 ? fittedG1[row] : beta * fittedG1[row] * fittedG1[row])
            residuals[row] = correlation[row] - fitted[row]
            residualSquares += residuals[row] * residuals[row]
            let standardized = residuals[row] / sigma[row]
            standardizedSquares += standardized * standardized
        }
        guard fitted.allSatisfy(\.isFinite), residualSquares.isFinite,
              chosen.diagnostic.effectiveDegreesOfFreedom.isFinite else {
            throw SizeInversionError.numericalFailure
        }
        guard standardizedSquares.isFinite else {
            throw SizeInversionError.invalidParameter("uncertainties produce unrepresentable standardized residuals")
        }
        let rmse = sqrt(residualSquares / Double(count))
        let meanObserved = correlation.reduce(0, +) / Double(count)
        let totalSquares = correlation.reduce(0) { $0 + ($1 - meanObserved) * ($1 - meanObserved) }
        let signalRange = (correlation.max() ?? 0) - (correlation.min() ?? 0)
        let rSquared = totalSquares > 1e-30 ? 1 - residualSquares / totalSquares : (residualSquares <= 1e-30 ? 1 : 0)
        let meanDiameter = zip(grid, fractions).reduce(0) { $0 + $1.0 * $1.1 }
        let meanLog = zip(grid, fractions).reduce(0) { $0 + log($1.0) * $1.1 }
        let varianceLog = zip(grid, fractions).reduce(0) { $0 + pow(log($1.0) - meanLog, 2) * $1.1 }
        let peaks = extractPeaks(grid: grid, fractions: fractions, minimumPercent: options.minimumPeakIntensityPercent)
        let fittedIntercept = options.inputKind == .g1 ? amplitude : beta * amplitude * amplitude
        guard totalSquares.isFinite, signalRange.isFinite, meanDiameter.isFinite,
              meanLog.isFinite, varianceLog.isFinite, fittedIntercept.isFinite,
              peaks.allSatisfy({ $0.standardDeviationNanometers.isFinite }) else {
            throw SizeInversionError.numericalFailure
        }
        if abs(amplitude - 1) > 0.05 { warnings.append(.amplitudeDiffersFromOne) }
        let boundaryBins = max(2, Int(ceil(Double(bins) * 0.05)))
        let boundaryMass = fractions.prefix(boundaryBins).reduce(0, +) + fractions.suffix(boundaryBins).reduce(0, +)
        if boundaryMass > 0.005 {
            warnings.append(.distributionTouchesGridBoundary)
        }
        // Detect a dominant signal whose beginning or decay is poorly covered.
        let normalizedFirst = fittedG1[0] / amplitude
        let normalizedLast = fittedG1[count - 1] / amplitude
        if normalizedFirst < 0.8 || normalizedLast > 0.1 { warnings.append(.limitedLagWindow) }
        return SizeInversionResult(
            diametersNanometers: grid, intensityFractions: fractions,
            intensityDensityPerLogDiameter: fractions.map { $0 / h }, coefficients: chosen.x,
            fieldAmplitude: amplitude, fittedG1: fittedG1, fittedCorrelation: fitted,
            residuals: residuals, chosenAlpha: chosen.diagnostic.alpha, baseline: baseline,
            intercept: beta, fittedIntercept: fittedIntercept,
            arithmeticMeanDiameterNanometers: meanDiameter, geometricMeanDiameterNanometers: exp(meanLog),
            logDiameterStandardDeviation: sqrt(max(0, varianceLog)), peaks: peaks,
            unreportedPeakIntensityPercent: max(0, 100 - peaks.reduce(0) { $0 + $1.intensityPercent }),
            quality: .init(
                residualRMSE: rmse, normalizedRMSE: rmse / max(signalRange, 1e-15), rSquared: rSquared,
                weightedFieldRMSE: sqrt(chosen.diagnostic.weightedResidualSumOfSquares),
                meanSquaredStandardizedResidual: standardizedSquares / Double(count),
                effectiveDegreesOfFreedom: chosen.diagnostic.effectiveDegreesOfFreedom,
                usedSampleCount: usedCount, excludedSampleCount: count - usedCount,
                boundaryIntensityPercent: boundaryMass * 100,
                solverKKTResidual: chosen.diagnostic.kktResidual, solverIterations: chosen.diagnostic.iterations
            ), alphaDiagnostics: candidates.map(\.diagnostic).sorted { $0.alpha < $1.alpha }, warnings: warnings
        )
    }

    /// Gauss–Newton refinement on g2 − 1 itself, at the alpha already chosen.
    ///
    /// The field fit can only use the prefix of lags before the signal first nears
    /// the noise, because it takes a square root. That prefix can end before a slow,
    /// weak mode has decayed, and the mode then fits as a constant and lands on the
    /// largest sizes. Here every lag counts: `β(Kx)²` is linearized around the
    /// current x, which gives the same row weights `2β g1 / σ` the field fit used on
    /// its prefix, plus rows for the tail. Each step is a nonnegative solve with
    /// the same penalty, accepted only if it lowers the true objective.
    private static func refineOnIntensityCorrelation(
        start: [Double], kernel: [Double], signal: [Double], sigma: [Double], beta: Double,
        rowScale: Double, penalty: [Double], penaltyRows: Int, alpha: Double,
        options: SizeInversionOptions
    ) -> (x: [Double], usedRows: Int) {
        let count = signal.count
        let bins = start.count
        let alphaSquared = alpha * alpha
        var penaltyGram = [Double](repeating: 0, count: bins * bins)
        for row in 0..<penaltyRows {
            for i in 0..<bins where penalty[row * bins + i] != 0 {
                for j in 0..<bins where penalty[row * bins + j] != 0 {
                    penaltyGram[i * bins + j] += penalty[row * bins + i] * penalty[row * bins + j]
                }
            }
        }
        func field(_ x: [Double]) -> [Double] {
            (0..<count).map { row in
                var value = 0.0
                for column in 0..<bins { value += kernel[row * bins + column] * x[column] }
                return value
            }
        }
        func objective(_ x: [Double]) -> Double {
            let g1 = field(x)
            var total = 0.0
            for row in 0..<count {
                let residual = rowScale * (signal[row] - beta * g1[row] * g1[row]) / sigma[row]
                total += residual * residual
            }
            for row in 0..<penaltyRows {
                var value = 0.0
                for column in 0..<bins { value += penalty[row * bins + column] * x[column] }
                total += alphaSquared * value * value
            }
            return total
        }
        var x = start
        var current = objective(x)
        guard current.isFinite else { return (start, 0) }
        var usedRows = 0
        for _ in 0..<options.refinementIterationLimit {
            // A cancelled inversion keeps what it has; its caller discards it.
            if Task.isCancelled { break }
            var stepRows = 0
            let g1 = field(x)
            var design = [Double](repeating: 0, count: count * bins)
            var target = [Double](repeating: 0, count: count)
            for row in 0..<count {
                let factor = rowScale * 2 * beta * g1[row] / sigma[row]
                guard factor.isFinite, factor > 0 else { continue }
                stepRows += 1
                target[row] = rowScale * (signal[row] + beta * g1[row] * g1[row]) / sigma[row]
                for column in 0..<bins { design[row * bins + column] = factor * kernel[row * bins + column] }
            }
            let system = InversionLeastSquaresSystem(matrix: design, values: target, rows: count, columns: bins)
            var (hessian, rhs) = InversionNNLS.normalEquations(for: system)
            guard hessian.count == bins * bins else { break }
            for i in hessian.indices { hessian[i] += alphaSquared * penaltyGram[i] }
            var augmented = design
            var augmentedTarget = target
            if alpha > 0 {
                augmented.append(contentsOf: penalty.map { alpha * $0 })
                augmentedTarget.append(contentsOf: repeatElement(0.0, count: penaltyRows))
            }
            let solution = InversionNNLS.solve(
                hessian: hessian, rhs: rhs, count: bins, initial: x,
                relativeTolerance: options.solverRelativeTolerance,
                maxIterations: options.solverIterationLimit,
                leastSquares: InversionLeastSquaresSystem(
                    matrix: augmented, values: augmentedTarget,
                    rows: augmentedTarget.count, columns: bins
                )
            )
            guard solution.converged, solution.x.count == bins,
                  solution.x.allSatisfy({ $0.isFinite && $0 >= 0 }) else { break }
            // Backtrack along the segment from x to the step; both ends are
            // nonnegative, so every point on it is too.
            var step = 1.0
            var accepted: [Double]?
            var acceptedValue = current
            for _ in 0..<12 {
                let trial = zip(x, solution.x).map { (1 - step) * $0 + step * $1 }
                let value = objective(trial)
                if value.isFinite, value < current {
                    accepted = trial
                    acceptedValue = value
                    break
                }
                step /= 2
            }
            guard let accepted else { break }
            let improvement = (current - acceptedValue) / max(current, .leastNormalMagnitude)
            x = accepted
            current = acceptedValue
            usedRows = stepRows
            if improvement < 1e-9 { break }
        }
        return (x, usedRows)
    }

    private static func validate(
        times: [Double], values: [Double], parameters p: SizeInversionParameters,
        options o: SizeInversionOptions, standardDeviations: [Double]?
    ) throws {
        guard times.count == values.count, times.count >= 8 else { throw SizeInversionError.shape }
        guard times.allSatisfy({ $0.isFinite && $0 >= 0 }), values.allSatisfy(\.isFinite),
              zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw SizeInversionError.invalidParameter("lags must be finite, nonnegative and strictly increasing; correlations must be finite")
        }
        guard p.temperatureCelsius.isFinite, p.temperatureCelsius > -273.15,
              p.viscosityPascalSeconds.isFinite, p.viscosityPascalSeconds > 0,
              p.solventRefractiveIndex.isFinite, p.solventRefractiveIndex > 0,
              p.wavelengthNanometers.isFinite, p.wavelengthNanometers > 0,
              p.scatteringAngleDegrees.isFinite, p.scatteringAngleDegrees > 0,
              p.scatteringAngleDegrees <= 180 else {
            throw SizeInversionError.invalidParameter("invalid optical or solvent parameters")
        }
        guard (8...512).contains(o.binCount), o.minimumDiameterNanometers.isFinite,
              o.maximumDiameterNanometers.isFinite, o.minimumDiameterNanometers > 0,
              o.maximumDiameterNanometers > o.minimumDiameterNanometers else {
            throw SizeInversionError.invalidParameter("diameter grid requires 8...512 bins and finite positive ordered bounds")
        }
        if case .fixed(let value) = o.baseline, !value.isFinite {
            throw SizeInversionError.invalidParameter("baseline must be finite")
        }
        if case .estimateTail(let fraction) = o.baseline,
           !(fraction.isFinite && fraction > 0 && fraction <= 0.5) {
            throw SizeInversionError.invalidParameter("tail fraction must be in (0, 0.5]")
        }
        if let beta = o.intercept, !(beta.isFinite && beta > 0) {
            throw SizeInversionError.invalidParameter("intercept must be finite and positive")
        }
        if let alpha = o.alpha, !(alpha.isFinite && alpha >= 0) {
            throw SizeInversionError.invalidParameter("alpha must be finite and nonnegative")
        }
        if o.method == .nnls, let alpha = o.alpha, alpha != 0 {
            throw SizeInversionError.invalidParameter("plain NNLS requires alpha zero")
        }
        guard (3...101).contains(o.alphaCandidateCount), o.minimumAlphaScale.isFinite,
              o.maximumAlphaScale.isFinite, o.minimumAlphaScale > 0,
              o.maximumAlphaScale > o.minimumAlphaScale,
              o.gcvSmoothingTolerance.isFinite, o.gcvSmoothingTolerance >= 0,
              o.narrowAlphaFactor.isFinite, o.narrowAlphaFactor > 0, o.narrowAlphaFactor <= 1,
              o.minimumSignalToNoise.isFinite, o.minimumSignalToNoise >= 0,
              o.solverRelativeTolerance.isFinite, o.solverRelativeTolerance > 0,
              o.solverRelativeTolerance <= 1e-3, o.solverIterationLimit > 0,
              o.refinementIterationLimit >= 0,
              o.minimumPeakIntensityPercent.isFinite,
              (0...100).contains(o.minimumPeakIntensityPercent) else {
            throw SizeInversionError.invalidParameter("invalid inversion options")
        }
        if let sigma = o.noiseStandardDeviation, !(sigma.isFinite && sigma > 0) {
            throw SizeInversionError.invalidParameter("noise standard deviation must be finite and positive")
        }
        if let sigma = standardDeviations {
            guard sigma.count == times.count, sigma.allSatisfy({ $0.isFinite && $0 > 0 }) else {
                throw SizeInversionError.invalidParameter("standard deviations must match channels and be finite and positive")
            }
        }
    }

    private static func makeGrid(options: SizeInversionOptions) -> [Double] {
        let lo = log(options.minimumDiameterNanometers)
        let hi = log(options.maximumDiameterNanometers)
        var grid = (0..<options.binCount).map { exp(lo + (hi - lo) * Double($0) / Double(options.binCount - 1)) }
        grid[0] = options.minimumDiameterNanometers
        grid[options.binCount - 1] = options.maximumDiameterNanometers
        return grid
    }

    private static func decayRates(diameters: [Double], parameters p: SizeInversionParameters) throws -> [Double] {
        let wavelengthMeters: Double = p.wavelengthNanometers * 1e-9
        let halfAngle: Double = p.scatteringAngleDegrees * Double.pi / 360.0
        let q: Double = (4.0 * Double.pi * p.solventRefractiveIndex / wavelengthMeters) * sin(halfAngle)
        // d_h is diameter. The corresponding radius form has 6*pi, not 3*pi.
        let numerator: Double = 1.380649e-23 * (p.temperatureCelsius + 273.15) * q * q
        let denominator: Double = 3.0 * Double.pi * p.viscosityPascalSeconds
        let factor: Double = numerator / denominator
        let rates = diameters.map { factor / ($0 * 1e-9) }
        guard rates.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw SizeInversionError.invalidParameter("parameters produce non-finite or zero decay rates")
        }
        return rates
    }

    private static func estimateNoise(_ signal: [Double]) -> Double {
        let tail = Array(signal.suffix(max(8, signal.count / 5)))
        var differences: [Double] = []
        for i in 1..<(tail.count - 1) { differences.append(abs(tail[i - 1] - 2 * tail[i] + tail[i + 1])) }
        let mad = median(differences) / (0.6744897501960817 * sqrt(6))
        let signalScale = signal.map(abs).max() ?? 1
        // A noise floor avoids division by zero for noiseless/constant test inputs.
        return max(mad, max(1e-12, signalScale * 1e-8))
    }

    private static func estimateIntercept(times: [Double], signal: [Double]) throws -> Double {
        let length = min(8, times.count)
        guard signal.prefix(length).allSatisfy({ $0 > 0 }) else { throw SizeInversionError.noSignal }
        let timeScale = max(times[length - 1], 1e-30)
        let x = times.prefix(length).map { $0 / timeScale }
        let y = signal.prefix(length).map(log)
        let meanX = x.reduce(0, +) / Double(length)
        let meanY = y.reduce(0, +) / Double(length)
        var xx = 0.0
        var xy = 0.0
        for i in 0..<length {
            xx += (x[i] - meanX) * (x[i] - meanX)
            xy += (x[i] - meanX) * (y[i] - meanY)
        }
        let slope = xx > 1e-30 ? xy / xx : 0
        let beta = exp(meanY - slope * meanX)
        guard beta.isFinite, beta > 0 else { throw SizeInversionError.noSignal }
        return beta
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 0 ? sorted[middle - 1] / 2 + sorted[middle] / 2 : sorted[middle]
    }

    /// Peaks of a distribution given as percent per bin on a diameter grid, found the
    /// same way as the inversion's own peaks. Used for distributions the app makes
    /// itself, such as a replicate average. Empty when the curve has no area.
    /// The corner of an L-curve, as Malvern's technical note TN101101 ("The Protein
    /// Analysis Algorithm") describes it: plot smoothness against closeness of fit
    /// for each candidate, draw the tangent at each end of the L, and take the
    /// candidate closest to where the two tangents cross.
    ///
    /// Our reading of that description: the curve is (log residual sum of squares,
    /// log roughness) in ascending alpha; each end tangent is the line through its
    /// two end points; each axis is scaled to the span of the candidates before
    /// distances are measured, so the choice does not depend on the units. The note
    /// gives no more detail, so this is not a copy of Malvern's code. Returns nil
    /// with fewer than four usable candidates or when the tangents are parallel.
    public static func lCurveCorner(residualSumsOfSquares: [Double], roughnessSquares: [Double]) -> Int? {
        let points = zip(residualSumsOfSquares, roughnessSquares).map { (log($0.0), log($0.1)) }
        guard points.count >= 4, points.allSatisfy({ $0.0.isFinite && $0.1.isFinite }) else { return nil }
        let xs = points.map(\.0), ys = points.map(\.1)
        guard let xMin = xs.min(), let xMax = xs.max(), let yMin = ys.min(), let yMax = ys.max(),
              xMax > xMin, yMax > yMin else { return nil }
        let scaled = points.map { (($0.0 - xMin) / (xMax - xMin), ($0.1 - yMin) / (yMax - yMin)) }
        let n = scaled.count
        // Lines a + t·d through the first two and the last two points.
        let p0 = scaled[0], d0 = (scaled[1].0 - p0.0, scaled[1].1 - p0.1)
        let p1 = scaled[n - 1], d1 = (scaled[n - 2].0 - p1.0, scaled[n - 2].1 - p1.1)
        let cross = d0.0 * d1.1 - d0.1 * d1.0
        guard abs(cross) > 1e-12 else { return nil }
        let t = ((p1.0 - p0.0) * d1.1 - (p1.1 - p0.1) * d1.0) / cross
        let corner = (p0.0 + t * d0.0, p0.1 + t * d0.1)
        guard corner.0.isFinite, corner.1.isFinite else { return nil }
        return scaled.indices.min { a, b in
            let da = pow(scaled[a].0 - corner.0, 2) + pow(scaled[a].1 - corner.1, 2)
            let db = pow(scaled[b].0 - corner.0, 2) + pow(scaled[b].1 - corner.1, 2)
            return da < db
        }
    }

    public static func peaks(diametersNanometers grid: [Double], percent: [Double], minimumPercent: Double = 1) -> [SizeDistributionPeak] {
        guard grid.count == percent.count, !grid.isEmpty, grid.allSatisfy({ $0 > 0 && $0.isFinite }) else { return [] }
        let values = percent.map { $0.isFinite ? max(0, $0) : 0 }
        let total = values.reduce(0, +)
        guard total > 0 else { return [] }
        return extractPeaks(grid: grid, fractions: values.map { $0 / total }, minimumPercent: minimumPercent)
    }

    private static func extractPeaks(grid: [Double], fractions: [Double], minimumPercent: Double) -> [SizeDistributionPeak] {
        let count = grid.count
        var smooth = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let left = fractions[max(0, i - 1)]
            let right = fractions[min(count - 1, i + 1)]
            smooth[i] = (left + 2.0 * fractions[i] + right) / 4.0
        }
        let floor = 0.02 * (smooth.max() ?? 0)
        // A peak never spans two or more bins the fit left at zero: intensity on the
        // far side of an empty stretch is a separate population (often a weak tail at
        // the grid's edge) and would otherwise drag the main peak's mean and width. A
        // single empty bin stays inside a peak, since unregularized NNLS often splits
        // one population into neighboring spikes.
        var islands: [ClosedRange<Int>] = []
        var islandStart: Int?
        var lastNonzero = -1
        for i in 0..<count where fractions[i] > 0 {
            if let first = islandStart, i - lastNonzero > 2 {
                islands.append(first...lastNonzero)
                islandStart = i
            } else if islandStart == nil {
                islandStart = i
            }
            lastNonzero = i
        }
        if let first = islandStart { islands.append(first...lastNonzero) }
        var basins: [(range: ClosedRange<Int>, maximum: Int)] = []
        for island in islands {
            var maxima: [Int] = []
            for i in island {
                let aboveLeft = i == island.lowerBound || smooth[i] >= smooth[i - 1]
                let aboveRight = i == island.upperBound || smooth[i] > smooth[i + 1]
                if smooth[i] >= floor && aboveLeft && aboveRight { maxima.append(i) }
            }
            if maxima.isEmpty { maxima = [island.max(by: { fractions[$0] < fractions[$1] }) ?? island.lowerBound] }
            var index = 0
            while index + 1 < maxima.count {
                let left = maxima[index]
                let right = maxima[index + 1]
                let valley = smooth[left...right].min() ?? 0
                if right - left <= 2 || valley >= 0.5 * min(smooth[left], smooth[right]) {
                    maxima.remove(at: smooth[left] >= smooth[right] ? index + 1 : index)
                    index = max(0, index - 1)
                } else { index += 1 }
            }
            var boundaries = [island.lowerBound - 1]
            if maxima.count > 1 {
                for j in 0..<(maxima.count - 1) {
                    let left = maxima[j]
                    let right = maxima[j + 1]
                    // Equal minima use the middle of the flat valley, deterministically.
                    let value = smooth[left...right].min() ?? 0
                    let minima = (left...right).filter { smooth[$0] == value }
                    boundaries.append(minima[minima.count / 2])
                }
            }
            boundaries.append(island.upperBound)
            for j in maxima.indices where boundaries[j] + 1 <= boundaries[j + 1] {
                basins.append(((boundaries[j] + 1)...boundaries[j + 1], maxima[j]))
            }
        }
        var peaks: [SizeDistributionPeak] = []
        for basin in basins {
            let range = basin.range
            let lower = range.lowerBound
            let upper = range.upperBound
            var mass = 0.0
            var diameterSum = 0.0
            var logSum = 0.0
            for i in range {
                mass += fractions[i]
                diameterSum += fractions[i] * grid[i]
                logSum += fractions[i] * log(grid[i])
            }
            guard mass > 0, 100 * mass >= minimumPercent else { continue }
            let mean = diameterSum / mass
            let meanLog = logSum / mass
            var variance = 0.0
            var varianceLog = 0.0
            for i in range {
                let delta = grid[i] - mean
                let logDelta = log(grid[i]) - meanLog
                variance += fractions[i] * delta * delta / mass
                varianceLog += fractions[i] * logDelta * logDelta / mass
            }
            let mode = range.max(by: { fractions[$0] < fractions[$1] }) ?? basin.maximum
            peaks.append(.init(
                modeDiameterNanometers: grid[mode], meanDiameterNanometers: mean,
                standardDeviationNanometers: sqrt(max(0, variance)),
                geometricMeanDiameterNanometers: exp(meanLog), logDiameterStandardDeviation: sqrt(max(0, varianceLog)),
                intensityPercent: 100 * mass, lowerBinIndex: lower, upperBinIndex: upper
            ))
        }
        return peaks
    }
}
