import Foundation

public enum CumulantsError: Error, Equatable, Sendable {
    case notEnoughChannels(Int)
    case singularFit
    case nonPositiveDecayRate
    case invalidInput(String)
    case invalidOptions(String)
    case noPositiveSignal
    case nonConvergence
}

/// Optical and solvent conditions for a cumulants Z-average.
///
/// Angle and wavelength are not stored as mapped fields in the scaffold parser.
/// Zetasizer Nano backscatter measurements are commonly 173° at 633 nm.
public struct CumulantsSample: Sendable, Equatable {
    public var temperatureCelsius: Double
    public var viscosityPascalSeconds: Double
    public var dispersantRefractiveIndex: Double
    public var wavelengthMeters: Double
    public var scatteringAngleDegrees: Double

    public init(
        temperatureCelsius: Double,
        viscosityPascalSeconds: Double,
        dispersantRefractiveIndex: Double,
        wavelengthMeters: Double,
        scatteringAngleDegrees: Double
    ) {
        self.temperatureCelsius = temperatureCelsius
        self.viscosityPascalSeconds = viscosityPascalSeconds
        self.dispersantRefractiveIndex = dispersantRefractiveIndex
        self.wavelengthMeters = wavelengthMeters
        self.scatteringAngleDegrees = scatteringAngleDegrees
    }
}

/// Second-order cumulants summary, kept for callers of `fitCumulants`.
///
/// `ln|g1(τ)| = a + bτ + cτ²` with τ in seconds and `g2(τ) − 1 = β|g1|²`, so
/// `a = ½ ln β`, `b = −Γ` and `c = μ2 / 2`. `PdI = μ2 / Γ² = 2c / b²` (ISO 22412).
/// `intercept` is β, the amplitude of `g2 − 1` at τ = 0.
public struct CumulantsResult: Sendable, Equatable {
    public var intercept: Double
    public var gammaPerSecond: Double
    public var polydispersityIndex: Double
    public var zAverageNanometers: Double
    public var diffusionCoefficientSquareMetersPerSecond: Double
    public var fittedChannelCount: Int
    /// Coefficients of `ln|g1| = a + bτ + cτ²` with τ in seconds.
    public var a: Double
    public var b: Double
    public var c: Double

    public init(
        intercept: Double,
        gammaPerSecond: Double,
        polydispersityIndex: Double,
        zAverageNanometers: Double,
        diffusionCoefficientSquareMetersPerSecond: Double,
        fittedChannelCount: Int,
        a: Double,
        b: Double,
        c: Double
    ) {
        self.intercept = intercept
        self.gammaPerSecond = gammaPerSecond
        self.polydispersityIndex = polydispersityIndex
        self.zAverageNanometers = zAverageNanometers
        self.diffusionCoefficientSquareMetersPerSecond = diffusionCoefficientSquareMetersPerSecond
        self.fittedChannelCount = fittedChannelCount
        self.a = a
        self.b = b
        self.c = c
    }
}

public func scatteringVectorPerMeter(sample: CumulantsSample) -> Double {
    let theta = sample.scatteringAngleDegrees * .pi / 180
    return (4 * .pi * sample.dispersantRefractiveIndex / sample.wavelengthMeters) * sin(theta / 2)
}

public func hydrodynamicDiameterNanometers(gammaPerSecond: Double, sample: CumulantsSample) -> Double {
    let q = scatteringVectorPerMeter(sample: sample)
    let diffusion = gammaPerSecond / (q * q)
    let kelvin = sample.temperatureCelsius + 273.15
    let boltzmann = 1.380649e-23
    let diameterMeters = boltzmann * kelvin / (3 * .pi * sample.viscosityPascalSeconds * diffusion)
    return diameterMeters * 1e9
}

/// Second-order Z-average, PdI and intercept from `g2(τ) − 1`.
///
/// A thin wrapper over `analyzeCumulants` with its defaults (nonlinear fit, fixed
/// baseline, automatic range) and no bootstrap. The range ends where `g2 − 1`
/// falls below `cutoffFraction` of the fitted intercept. Use `analyzeCumulants`
/// for third order, weights, baselines, uncertainties and quality flags.
public func fitCumulants(
    delaySeconds: [Double],
    g2MinusOne: [Double],
    sample: CumulantsSample,
    cutoffFraction: Double = 0.1
) throws -> CumulantsResult {
    var options = CumulantsOptions()
    options.cutoffFraction = cutoffFraction
    options.bootstrapReplicates = 0
    let result = try analyzeCumulants(
        delaySeconds: delaySeconds, correlation: g2MinusOne, sample: sample, options: options
    )
    return CumulantsResult(
        intercept: result.intercept,
        gammaPerSecond: result.gammaPerSecond,
        polydispersityIndex: result.polydispersityIndex,
        zAverageNanometers: result.zAverageNanometers,
        diffusionCoefficientSquareMetersPerSecond: result.diffusionCoefficientSquareMetersPerSecond,
        fittedChannelCount: result.fittedIndices.count,
        a: 0.5 * log(result.intercept),
        b: -result.gammaPerSecond,
        c: 0.5 * result.mu2PerSecondSquared
    )
}

/// Dense Gauss–Jordan solve with partial pivoting, used by the NNLS distribution fit.
func gaussianSolve(matrix: [[Double]], right: [Double]) throws -> [Double] {
    let n = right.count
    var a = matrix.enumerated().map { index, row in row + [right[index]] }
    for column in 0..<n {
        var pivot = column
        var pivotMagnitude = abs(a[column][column])
        for row in (column + 1)..<n where abs(a[row][column]) > pivotMagnitude {
            pivot = row
            pivotMagnitude = abs(a[row][column])
        }
        if pivotMagnitude < 1e-18 { throw CumulantsError.singularFit }
        if pivot != column {
            a.swapAt(pivot, column)
        }
        let divisor = a[column][column]
        for j in column...n {
            a[column][j] /= divisor
        }
        for row in 0..<n where row != column {
            let factor = a[row][column]
            if factor == 0 { continue }
            for j in column...n {
                a[row][j] -= factor * a[column][j]
            }
        }
    }
    return a.map { $0[n] }
}

// MARK: - Weighted cumulants analysis

public enum CumulantsOrder: Int, Sendable, Equatable { case second = 2, third = 3 }
public enum CumulantsFitMethod: String, Sendable, Equatable { case logarithmic, nonlinear }
public enum CumulantsRepresentation: String, Sendable, Equatable { case g2MinusOne, rawG2 }

/// All supplied standard deviations refer to the original correlation, not ln(g1).
/// Uniform and amplitude weights are defined in the selected fitting domain.
public enum CumulantsWeighting: String, Sendable, Equatable {
    case estimatedNoise, uniform, standardDeviations, amplitudeSquared, amplitudeFourthPower
}

/// Baselines always use raw g2 units, including for g2MinusOne input.
public enum CumulantsBaseline: Sendable, Equatable {
    case fixed(Double)
    case estimateTail
    /// Jointly fit the baseline on the selected range; nonlinear fitting only.
    case fit(initial: Double)
}

public enum CumulantsBootstrapMethod: String, Sendable, Equatable { case parametric, wild }

public struct CumulantsOptions: Sendable, Equatable {
    public var order: CumulantsOrder = .second
    public var method: CumulantsFitMethod = .nonlinear
    public var representation: CumulantsRepresentation = .g2MinusOne
    public var weighting: CumulantsWeighting = .estimatedNoise
    public var baseline: CumulantsBaseline = .fixed(1)
    public var cutoffFraction: Double = 0.1
    public var skipInitialChannels: Int = 2
    public var rejectNoisyLeadingChannels: Bool = true
    public var maximumAdditionalLeadingSkips: Int = 6
    public var consecutiveBelowCutoff: Int = 3
    public var minimumChannels: Int = 8
    public var tailFraction: Double = 0.15
    public var minimumTailChannels: Int = 8
    /// Explicit, strictly increasing indices override automatic range selection.
    public var fitIndices: [Int]? = nil
    public var bootstrapReplicates: Int = 200
    public var bootstrapSeed: UInt64 = 0x444C534B6974
    public var bootstrapMethod: CumulantsBootstrapMethod = .parametric
    /// False conditions bootstrap uncertainty on the selected range.
    public var bootstrapReselectRange: Bool = false
    public var maximumIterations: Int = 200
    public var tolerance: Double = 1e-10
    public var qualityPolicy = CumulantsQualityPolicy()

    public init() {}
}

public struct CumulantsRangeSelection: Sendable, Equatable {
    public var fittedIndices: [Int]
    public var skippedLeadingIndices: [Int]
    public var cutoffIndex: Int?
    public var estimatedIntercept: Double
    public var cutoff: Double
    public var isManual: Bool
}

public struct CumulantsFitMetrics: Sendable, Equatable {
    public var residualSumOfSquares: Double
    public var rootMeanSquareError: Double
    /// RMSE in original correlation units divided by fitted beta.
    public var normalizedRootMeanSquareError: Double
    public var rSquared: Double
    /// Sum(w_i r_i²) in the fitting domain (ln(g1) or original correlation).
    public var weightedSumOfSquares: Double
    /// Only defined for weighting by supplied, absolute standard deviations.
    public var reducedChiSquare: Double?
    public var degreesOfFreedom: Int
    public var iterations: Int
    public var converged: Bool
    /// Max/min absolute R diagonal after column scaling and pivoting, not κ₂(J).
    public var jacobianConditionEstimate: Double
    public var covarianceUsesAbsoluteNoise: Bool
}

public struct CumulantsCovariance: Sendable, Equatable {
    public var parameterNames: [String]
    public var matrix: [[Double]]
    public var standardErrors: [Double]
    public var zAverageStandardError: Double
    public var polydispersityStandardError: Double
    public var diffusionStandardError: Double
    /// True when a fixed or tail-estimated baseline is held fixed in this matrix.
    public var baselineIsConditional: Bool
}

public struct CumulantsBaselineDiagnostics: Sendable, Equatable {
    public var tailMean: Double
    public var tailStandardDeviation: Double
    public var tailSlopePerSecond: Double
    public var tailDrift: Double
    public var tailCount: Int
    public var residualOffset: Double
    public var tailReached: Bool
    public var estimatedFromTail: Bool
    public var tailOverlapsFit: Bool
}

public struct CumulantsParameterInterval: Sendable, Equatable {
    public var name: String
    public var mean: Double
    public var standardError: Double
    public var lower95: Double
    public var upper95: Double
}

public struct CumulantsBootstrapResult: Sendable, Equatable {
    public var requestedReplicates: Int
    public var successfulReplicates: Int
    public var seed: UInt64
    public var method: CumulantsBootstrapMethod
    public var estimates: [CumulantsParameterInterval]
    public var rangeWasReselected: Bool
}

/// Predictions and residual arrays contain selected channels only, in fittedIndices order.
/// Residuals are observed minus fitted, in the input representation's correlation units.
public struct CumulantsAnalysisResult: Sendable, Equatable {
    public var intercept: Double
    public var gammaPerSecond: Double
    public var mu2PerSecondSquared: Double
    public var mu3PerSecondCubed: Double?
    public var polydispersityIndex: Double
    public var zAverageNanometers: Double
    public var diffusionCoefficientSquareMetersPerSecond: Double
    public var baseline: Double
    public var order: CumulantsOrder
    public var method: CumulantsFitMethod
    public var fittedIndices: [Int]
    public var fittedCorrelation: [Double]
    public var residuals: [Double]
    public var standardizedResiduals: [Double]
    public var weights: [Double]
    public var metrics: CumulantsFitMetrics
    public var covariance: CumulantsCovariance
    public var bootstrap: CumulantsBootstrapResult?
    public var rangeSelection: CumulantsRangeSelection
    public var baselineDiagnostics: CumulantsBaselineDiagnostics
    public var modelDecaysWithinFitRange: Bool
    public var qualityFlags: [CumulantsQualityFlag]
}

/// Second- or third-order cumulants, with a scaled weighted fit and explicit baseline.
///
/// `sample` uses Celsius, Pa·s, meters and degrees. `fitCumulants` above is the
/// short form for callers that only need Z-average, PdI and intercept.
public func analyzeCumulants(
    delaySeconds: [Double],
    correlation: [Double],
    sample: CumulantsSample,
    options: CumulantsOptions = .init(),
    standardDeviations: [Double]? = nil
) throws -> CumulantsAnalysisResult {
    try validateCumulantsInput(times: delaySeconds, values: correlation, sample: sample,
                               options: options, deviations: standardDeviations)
    let work = try prepareCumulants(times: delaySeconds, values: correlation,
                                   options: options, deviations: standardDeviations)
    let fit = try fitCumulantsCore(work: work, options: options)
    var result = try makeCumulantsResult(work: work, fit: fit, sample: sample, options: options)
    if options.bootstrapReplicates > 0 {
        result.bootstrap = bootstrapCumulants(work: work, fit: fit, result: result, sample: sample,
                                             options: options, deviations: standardDeviations)
    }
    result.qualityFlags = cumulantsQualityFlags(result, policy: options.qualityPolicy)
    return result
}

private struct CumulantsWork {
    var times: [Double]
    var raw: [Double]
    var baseline: Double
    var tailIndices: [Int]
    var selection: CumulantsRangeSelection
    var sigma: [Double]
    var weights: [Double]
    var timeScale: Double
}

private struct CumulantsCoreFit {
    var parameters: [Double]
    var prediction: [Double]
    var objectiveResiduals: [Double]
    var jacobian: [[Double]]
    var iterations: Int
    var converged: Bool
}

private func validateCumulantsInput(
    times: [Double], values: [Double], sample: CumulantsSample,
    options: CumulantsOptions, deviations: [Double]?
) throws {
    guard times.count == values.count else {
        throw CumulantsError.invalidInput("Lag times and correlation must have equal lengths.")
    }
    guard times.count >= 4 else { throw CumulantsError.notEnoughChannels(times.count) }
    guard times.allSatisfy({ $0.isFinite && $0 >= 0 }), values.allSatisfy(\.isFinite),
          zip(times.dropFirst(), times).allSatisfy({ $0 > $1 }) else {
        throw CumulantsError.invalidInput("Times must be finite, nonnegative and strictly increasing; correlation must be finite.")
    }
    guard sample.temperatureCelsius.isFinite, sample.temperatureCelsius > -273.15,
          sample.viscosityPascalSeconds.isFinite, sample.viscosityPascalSeconds > 0,
          sample.dispersantRefractiveIndex.isFinite, sample.dispersantRefractiveIndex > 0,
          sample.wavelengthMeters.isFinite, sample.wavelengthMeters > 0,
          sample.scatteringAngleDegrees.isFinite, sample.scatteringAngleDegrees > 0,
          sample.scatteringAngleDegrees <= 180 else {
        throw CumulantsError.invalidInput("Invalid temperature, viscosity, refractive index, wavelength or angle.")
    }
    let q = scatteringVectorPerMeter(sample: sample)
    guard q.isFinite, q > 0, (q * q).isFinite else {
        throw CumulantsError.invalidInput("Scattering vector is outside the numerical range.")
    }
    guard options.cutoffFraction.isFinite, options.cutoffFraction > 0, options.cutoffFraction < 1,
          options.skipInitialChannels >= 0, options.maximumAdditionalLeadingSkips >= 0,
          options.consecutiveBelowCutoff >= 1, options.minimumChannels >= options.order.rawValue + 2,
          options.tailFraction.isFinite, options.tailFraction > 0, options.tailFraction <= 0.5,
          options.minimumTailChannels >= 3, options.bootstrapReplicates >= 0,
          options.bootstrapReplicates != 1, options.maximumIterations > 0,
          options.tolerance.isFinite, options.tolerance > 0, options.tolerance < 0.1 else {
        throw CumulantsError.invalidOptions("Invalid range, bootstrap or solver option.")
    }
    switch options.baseline {
    case .fixed(let value), .fit(let value):
        guard value.isFinite else { throw CumulantsError.invalidOptions("Baseline must be finite.") }
    case .estimateTail: break
    }
    if case .fit = options.baseline, options.method == .logarithmic {
        throw CumulantsError.invalidOptions("A jointly fitted baseline requires nonlinear fitting.")
    }
    if let deviations {
        guard deviations.count == times.count, deviations.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw CumulantsError.invalidInput("Standard deviations must be finite, positive and match the data length.")
        }
    }
    if options.weighting == .standardDeviations, deviations == nil {
        throw CumulantsError.invalidInput("This weighting requires standardDeviations.")
    }
    if let indices = options.fitIndices {
        guard !indices.isEmpty, indices.allSatisfy({ times.indices.contains($0) }),
              zip(indices.dropFirst(), indices).allSatisfy({ $0 > $1 }) else {
            throw CumulantsError.invalidOptions("Fit indices must be in bounds, unique and strictly increasing.")
        }
    }
    let policy = options.qualityPolicy
    let positiveLimits = [policy.betaErrorMaximum, policy.maximumPDI, policy.maximumNormalizedRMSE,
                          policy.maximumReducedChiSquare, policy.baselineTolerance, policy.maxConditionEstimate,
                          policy.maximumRelativeBaselineNoise]
    guard positiveLimits.allSatisfy({ $0.isFinite && $0 > 0 }),
          policy.betaWarningRange.lowerBound.isFinite, policy.betaWarningRange.lowerBound >= 0,
          policy.betaWarningRange.upperBound.isFinite,
          policy.betaWarningRange.upperBound <= policy.betaErrorMaximum,
          policy.minimumBootstrapSuccessFraction.isFinite,
          (0...1).contains(policy.minimumBootstrapSuccessFraction) else {
        throw CumulantsError.invalidOptions("Quality thresholds must be finite, ordered and positive; bootstrap success fraction must be in [0, 1].")
    }
}

private func prepareCumulants(
    times: [Double], values: [Double], options: CumulantsOptions, deviations: [Double]?
) throws -> CumulantsWork {
    let raw = options.representation == .g2MinusOne ? values.map { $0 + 1 } : values
    guard raw.allSatisfy(\.isFinite) else { throw CumulantsError.invalidInput("Correlation overflow.") }
    let tailCount = min(times.count, max(options.minimumTailChannels,
                                        Int(ceil(Double(times.count) * options.tailFraction))))
    let tail = Array((times.count - tailCount)..<times.count)
    let baseline: Double
    switch options.baseline {
    case .fixed(let value), .fit(let value): baseline = value
    case .estimateTail: baseline = cumulantsMean(tail.map { raw[$0] })
    }
    let estimatedSigma = estimateCumulantsNoise(times: times, values: raw)
    // Explicit errors are also used for prefix rejection and parametric bootstrap.
    let sigma = deviations ?? Array(repeating: estimatedSigma, count: raw.count)
    let selection = try selectCumulantsRange(times: times, raw: raw, baseline: baseline,
                                            sigma: sigma, options: options)
    let indices = selection.fittedIndices
    var parameterCount = options.order.rawValue + 1
    if case .fit = options.baseline { parameterCount += 1 }
    guard indices.count >= max(options.minimumChannels, parameterCount + 1) else {
        throw CumulantsError.notEnoughChannels(indices.count)
    }
    guard let last = indices.last, times[last] > 0 else { throw CumulantsError.singularFit }
    let maxSignal = max(indices.map { raw[$0] - baseline }.max() ?? 0, Double.leastNormalMagnitude)
    var weights: [Double] = []
    for index in indices {
        let signal = raw[index] - baseline
        if options.method == .logarithmic, signal <= 0 {
            throw CumulantsError.invalidInput("Logarithmic fitting requires positive baseline-subtracted correlation on every fitted channel.")
        }
        let weight: Double
        switch options.weighting {
        case .uniform: weight = 1
        case .amplitudeSquared: weight = pow(max(signal / maxSignal, 1e-12), 2)
        case .amplitudeFourthPower: weight = pow(max(signal / maxSignal, 1e-12), 4)
        case .estimatedNoise, .standardDeviations:
            let deviation = options.weighting == .standardDeviations ? sigma[index] : estimatedSigma
            let numerator = options.method == .logarithmic ? 2 * signal : 1
            weight = pow(numerator / deviation, 2)
        }
        guard weight.isFinite, weight > 0 else {
            throw CumulantsError.invalidInput("Weights overflowed or underflowed; check noise and signal scales.")
        }
        weights.append(weight)
    }
    return CumulantsWork(times: times, raw: raw, baseline: baseline, tailIndices: tail,
                         selection: selection, sigma: sigma, weights: weights, timeScale: times[last])
}

private func selectCumulantsRange(
    times: [Double], raw: [Double], baseline: Double, sigma: [Double], options: CumulantsOptions
) throws -> CumulantsRangeSelection {
    if let indices = options.fitIndices {
        let amplitude = max(indices.map { raw[$0] - baseline }.max() ?? 0, 0)
        return CumulantsRangeSelection(fittedIndices: indices, skippedLeadingIndices: [],
                                      cutoffIndex: nil, estimatedIntercept: amplitude,
                                      cutoff: options.cutoffFraction * amplitude, isManual: true)
    }
    var start = options.skipInitialChannels
    guard start < times.count else { throw CumulantsError.notEnoughChannels(0) }
    if options.rejectNoisyLeadingChannels {
        let additional = min(options.maximumAdditionalLeadingSkips, times.count - start)
        let limit = min(times.count - options.minimumChannels, start + additional)
        while start < limit {
            let following = Array((start + 1)..<min(start + 7, times.count))
            let signal = raw[start] - baseline
            let predicted = extrapolatedCumulantsSignal(indices: following, at: times[start], times: times,
                                                       raw: raw, baseline: baseline)
            let tolerance = max(4 * sigma[start], 0.03 * max(predicted ?? 0, signal))
            if signal <= 0 || (predicted != nil && abs(signal - (predicted ?? signal)) > tolerance) {
                start += 1
            } else { break }
        }
    }
    let initial = Array(start..<min(start + 8, times.count))
    let firstSignal = raw[start] - baseline
    let beta = extrapolatedCumulantsSignal(indices: initial, at: 0, times: times,
                                          raw: raw, baseline: baseline) ?? firstSignal
    guard beta.isFinite, beta > 0 else { throw CumulantsError.noPositiveSignal }
    let cutoff = options.cutoffFraction * beta
    var end = times.count
    var consecutive = 0
    for index in start..<times.count {
        if raw[index] - baseline < cutoff {
            consecutive += 1
            if consecutive >= options.consecutiveBelowCutoff {
                end = index - consecutive + 1
                break
            }
        } else { consecutive = 0 }
    }
    // Also exclude a below-threshold run truncated by the end of the acquisition.
    if end == times.count, consecutive > 0 { end -= consecutive }
    // Never silently bridge a nonpositive point in logarithmic fitting.
    if options.method == .logarithmic,
       let firstInvalid = (start..<max(start, end)).first(where: { raw[$0] <= baseline }) {
        end = firstInvalid
    }
    return CumulantsRangeSelection(fittedIndices: Array(start..<max(start, end)),
                                  skippedLeadingIndices: Array(0..<start),
                                  cutoffIndex: end < times.count ? end : nil,
                                  estimatedIntercept: beta, cutoff: cutoff, isManual: false)
}

private func extrapolatedCumulantsSignal(
    indices: [Int], at time: Double, times: [Double], raw: [Double], baseline: Double
) -> Double? {
    let positive = indices.filter { raw[$0] > baseline }
    guard positive.count >= 3, let last = positive.last, times[last] > 0 else { return nil }
    let scale = times[last]
    let rows = positive.map { [1.0, times[$0] / scale] }
    let values = positive.map { log(raw[$0] - baseline) }
    guard let coefficients = try? cumulantsQR(rows: rows, values: values).solution else { return nil }
    let value = exp(coefficients[0] + coefficients[1] * time / scale)
    return value.isFinite && value > 0 ? value : nil
}

/// A local straight-line interpolation removes slope on a nonuniform delay grid.
/// MAD of its variance-normalized residuals estimates an independent channel SD.
private func estimateCumulantsNoise(times: [Double], values: [Double]) -> Double {
    var residuals: [Double] = []
    for i in 1..<(times.count - 1) {
        let fraction = (times[i] - times[i - 1]) / (times[i + 1] - times[i - 1])
        let predicted = (1 - fraction) * values[i - 1] + fraction * values[i + 1]
        let scale = sqrt(1 + fraction * fraction + (1 - fraction) * (1 - fraction))
        residuals.append((values[i] - predicted) / scale)
    }
    let center = cumulantsQuantile(residuals, fraction: 0.5)
    let mad = cumulantsQuantile(residuals.map { abs($0 - center) }, fraction: 0.5) / 0.6744897501960817
    let span = (values.max() ?? 1) - (values.min() ?? 0)
    return max(mad, max(abs(span), 1) * 1e-12)
}

private func cumulantsBasis(_ u: Double, order: CumulantsOrder) -> [Double] {
    var row = [0.5, -u, 0.5 * u * u]
    if order == .third { row.append(-u * u * u / 6) }
    return row
}

private func cumulantsModel(
    parameters: [Double], u: Double, baseline: Double,
    order: CumulantsOrder, freeBaseline: Bool
) -> (prediction: Double, jacobian: [Double])? {
    let basis = cumulantsBasis(u, order: order)
    let exponent = 2 * zip(basis, parameters).reduce(0.0) { $0 + $1.0 * $1.1 }
    guard exponent.isFinite, exponent < 700 else { return nil }
    let signal = exp(exponent)
    let fittedBaseline = freeBaseline ? parameters[parameters.count - 1] : baseline
    let value = fittedBaseline + signal
    guard value.isFinite else { return nil }
    var jacobian = basis.map { 2 * signal * $0 }
    if freeBaseline { jacobian.append(1) }
    return (value, jacobian)
}

private func fitCumulantsCore(
    work: CumulantsWork, options: CumulantsOptions, searchBaselineStarts: Bool = true
) throws -> CumulantsCoreFit {
    // A baseline error can make the logarithmic seed curve upward and send LM
    // to a spurious solution with a late rebound. Compare independent baseline
    // starts using exactly the SAME selected observations and original weights.
    if options.method == .nonlinear, case .fit = options.baseline, searchBaselineStarts {
        let tailMean = cumulantsMean(work.tailIndices.map { work.raw[$0] })
        let minimum = work.selection.fittedIndices.map { work.raw[$0] }.min() ?? work.baseline
        var starts: [Double] = []
        for value in [work.baseline, tailMean, minimum] where value.isFinite {
            if !starts.contains(where: { abs($0 - value) <= 1e-12 * max(1, abs(value)) }) {
                starts.append(value)
            }
        }
        var best: CumulantsCoreFit?
        var bestCost = Double.infinity
        var firstError: CumulantsError?
        for baseline in starts {
            var candidateWork = work
            candidateWork.baseline = baseline
            do {
                let candidate = try fitCumulantsCore(work: candidateWork, options: options, searchBaselineStarts: false)
                let cost = zip(candidate.objectiveResiduals, work.weights).reduce(0.0) {
                    $0 + $1.0 * $1.0 * $1.1
                }
                if cost < bestCost || (cost <= bestCost * (1 + 1e-12) && candidate.converged && best?.converged == false) {
                    best = candidate
                    bestCost = cost
                }
            } catch let error as CumulantsError {
                if firstError == nil { firstError = error }
            }
        }
        guard let best else { throw firstError ?? CumulantsError.nonConvergence }
        return best
    }
    let indices = work.selection.fittedIndices
    let u = indices.map { work.times[$0] / work.timeScale }
    let freeBaseline: Bool
    if case .fit = options.baseline { freeBaseline = true } else { freeBaseline = false }

    if options.method == .logarithmic {
        let jacobian = u.map { cumulantsBasis($0, order: options.order) }
        let observed = indices.map { 0.5 * log(work.raw[$0] - work.baseline) }
        let weightedRows = zip(jacobian, work.weights).map { row, weight in row.map { $0 * sqrt(weight) } }
        let weightedValues = zip(observed, work.weights).map { $0 * sqrt($1) }
        let parameters = try cumulantsQR(rows: weightedRows, values: weightedValues).solution
        guard parameters[1] > 0 else { throw CumulantsError.nonPositiveDecayRate }
        var prediction: [Double] = []
        var residuals: [Double] = []
        for i in indices.indices {
            guard let model = cumulantsModel(parameters: parameters, u: u[i], baseline: work.baseline,
                                            order: options.order, freeBaseline: false) else {
                throw CumulantsError.nonConvergence
            }
            prediction.append(model.prediction)
            let logValue = zip(jacobian[i], parameters).reduce(0.0) { $0 + $1.0 * $1.1 }
            residuals.append(observed[i] - logValue)
        }
        return CumulantsCoreFit(parameters: parameters, prediction: prediction,
                               objectiveResiduals: residuals, jacobian: jacobian,
                               iterations: 1, converged: true)
    }

    // A weighted logarithmic solution provides the nonlinear starting point.
    // Nonpositive direct-fit observations remain in the objective but cannot seed a logarithm.
    var seedRows: [[Double]] = []
    var seedValues: [Double] = []
    for i in indices.indices {
        let signal = work.raw[indices[i]] - work.baseline
        if signal > 0 {
            let weight = 2 * signal * sqrt(work.weights[i])
            seedRows.append(cumulantsBasis(u[i], order: options.order).map { $0 * weight })
            seedValues.append(0.5 * log(signal) * weight)
        }
    }
    guard !seedRows.isEmpty else { throw CumulantsError.noPositiveSignal }
    var parameters: [Double]
    if let seed = try? cumulantsQR(rows: seedRows, values: seedValues).solution, seed[1] > 0 {
        parameters = seed
    } else {
        let positive = indices.filter { work.raw[$0] > work.baseline }
        guard let first = positive.first, let last = positive.last, last > first else {
            throw CumulantsError.nonPositiveDecayRate
        }
        let initial = work.raw[first] - work.baseline
        let final = work.raw[last] - work.baseline
        let decay = log(initial / final) / (2 * (work.times[last] - work.times[first]))
        guard decay.isFinite, decay > 0 else { throw CumulantsError.nonPositiveDecayRate }
        parameters = [log(initial) + 2 * decay * work.times[first], decay * work.timeScale, 0]
        if options.order == .third { parameters.append(0) }
    }
    if freeBaseline { parameters.append(work.baseline) }

    func evaluate(_ p: [Double]) -> (cost: Double, prediction: [Double], residuals: [Double], jacobian: [[Double]])? {
        guard p.allSatisfy(\.isFinite), p[1] > 0 else { return nil }
        var prediction: [Double] = []
        var residuals: [Double] = []
        var jacobian: [[Double]] = []
        var cost = 0.0
        for i in indices.indices {
            guard let model = cumulantsModel(parameters: p, u: u[i], baseline: work.baseline,
                                            order: options.order, freeBaseline: freeBaseline) else { return nil }
            let residual = work.raw[indices[i]] - model.prediction
            cost += work.weights[i] * residual * residual
            prediction.append(model.prediction)
            residuals.append(residual)
            jacobian.append(model.jacobian)
        }
        return cost.isFinite ? (cost, prediction, residuals, jacobian) : nil
    }

    guard var current = evaluate(parameters) else { throw CumulantsError.nonConvergence }
    var damping = 1e-3
    var iterations = 0
    var converged = false
    for iteration in 1...options.maximumIterations {
        iterations = iteration
        let columns = parameters.count
        let rows = zip(current.jacobian, work.weights).map { row, weight in row.map { $0 * sqrt(weight) } }
        let values = zip(current.residuals, work.weights).map { $0 * sqrt($1) }
        var scales = Array(repeating: 0.0, count: columns)
        var gradient = Array(repeating: 0.0, count: columns)
        for i in rows.indices {
            for j in 0..<columns {
                scales[j] = hypot(scales[j], rows[i][j])
                gradient[j] += rows[i][j] * values[i]
            }
        }
        let scaledGradient = (0..<columns).map { abs(gradient[$0]) / max(scales[$0], 1e-100) }.max() ?? 0
        if scaledGradient <= options.tolerance * max(sqrt(current.cost), 1e-10) {
            converged = true
            break
        }
        var augmented = rows
        var augmentedValues = values
        for j in 0..<columns {
            var row = Array(repeating: 0.0, count: columns)
            row[j] = sqrt(damping) * max(scales[j], 1e-100)
            augmented.append(row)
            augmentedValues.append(0)
        }
        guard let step = try? cumulantsQR(rows: augmented, values: augmentedValues).solution else {
            damping *= 10
            if damping > 1e16 { break }
            continue
        }
        let candidate = zip(parameters, step).map(+)
        if let next = evaluate(candidate), next.cost < current.cost {
            let improvement = current.cost - next.cost
            parameters = candidate
            current = next
            damping = max(damping * 0.25, 1e-15)
            let relativeStep = zip(step, parameters).map { abs($0) / (1 + abs($1)) }.max() ?? 0
            if relativeStep < options.tolerance || improvement < options.tolerance * max(current.cost, 1e-24) {
                converged = true
                break
            }
        } else {
            let relativeStep = zip(step, parameters).map { abs($0) / (1 + abs($1)) }.max() ?? 0
            // At floating-point resolution no trial can improve the objective.
            if relativeStep < options.tolerance && damping < 1e6 {
                converged = true
                break
            }
            damping *= 10
            if damping > 1e16 { break }
        }
    }
    return CumulantsCoreFit(parameters: parameters, prediction: current.prediction,
                           objectiveResiduals: current.residuals, jacobian: current.jacobian,
                           iterations: iterations, converged: converged)
}

private func makeCumulantsResult(
    work: CumulantsWork, fit: CumulantsCoreFit, sample: CumulantsSample, options: CumulantsOptions
) throws -> CumulantsAnalysisResult {
    let beta = exp(fit.parameters[0])
    let gamma = fit.parameters[1] / work.timeScale
    let mu2 = fit.parameters[2] / work.timeScale / work.timeScale
    let mu3 = options.order == .third ? fit.parameters[3] / work.timeScale / work.timeScale / work.timeScale : nil
    let freeBaseline: Bool
    if case .fit = options.baseline { freeBaseline = true } else { freeBaseline = false }
    let baseline = freeBaseline ? fit.parameters[fit.parameters.count - 1] : work.baseline
    let q = scatteringVectorPerMeter(sample: sample)
    let diffusion = gamma / (q * q)
    let diameter = hydrodynamicDiameterNanometers(gammaPerSecond: gamma, sample: sample)
    let pdi = mu2 / gamma / gamma
    guard [beta, gamma, mu2, baseline, diffusion, diameter, pdi].allSatisfy(\.isFinite),
          mu3?.isFinite != false, beta > 0, gamma > 0, diffusion > 0, diameter > 0 else {
        throw CumulantsError.invalidInput("Fitted physical quantities are outside the numerical range.")
    }
    let indices = work.selection.fittedIndices
    let residuals = zip(indices, fit.prediction).map { work.raw[$0] - $1 }
    let sse = residuals.reduce(0) { $0 + $1 * $1 }
    let rmse = sqrt(sse / Double(indices.count))
    let weightedSSE = zip(fit.objectiveResiduals, work.weights).reduce(0) { $0 + $1.0 * $1.0 * $1.1 }
    let dof = indices.count - fit.parameters.count
    let observed = indices.map { work.raw[$0] }
    let mean = cumulantsMean(observed)
    let total = observed.reduce(0) { $0 + pow($1 - mean, 2) }
    let absoluteNoise = options.weighting == .standardDeviations
    let weightedJacobian = zip(fit.jacobian, work.weights).map { row, weight in row.map { $0 * sqrt(weight) } }
    let qr = try cumulantsQR(rows: weightedJacobian, values: Array(repeating: 0, count: indices.count))
    let varianceScale = absoluteNoise ? 1 : weightedSSE / Double(dof)
    var factors = [beta, 1 / work.timeScale, 1 / work.timeScale / work.timeScale]
    var names = ["intercept", "gammaPerSecond", "mu2PerSecondSquared"]
    if options.order == .third {
        names.append("mu3PerSecondCubed")
        factors.append(1 / work.timeScale / work.timeScale / work.timeScale)
    }
    names.append("baseline")
    if freeBaseline { factors.append(1) }
    var matrix = Array(repeating: Array(repeating: 0.0, count: names.count), count: names.count)
    for i in fit.parameters.indices {
        for j in fit.parameters.indices {
            matrix[i][j] = qr.inverseNormal[i][j] * varianceScale * factors[i] * factors[j]
        }
    }
    guard matrix.joined().allSatisfy(\.isFinite) else {
        throw CumulantsError.singularFit
    }
    let gammaVariance = max(matrix[1][1], 0)
    let pdiGamma = -2 * pdi / gamma
    let pdiMu2 = 1 / gamma / gamma
    let pdiVariance = pdiGamma * pdiGamma * matrix[1][1]
        + pdiMu2 * pdiMu2 * matrix[2][2] + 2 * pdiGamma * pdiMu2 * matrix[1][2]
    let covariance = CumulantsCovariance(
        parameterNames: names, matrix: matrix,
        standardErrors: matrix.indices.map { sqrt(max(matrix[$0][$0], 0)) },
        zAverageStandardError: diameter / gamma * sqrt(gammaVariance),
        polydispersityStandardError: sqrt(max(pdiVariance, 0)),
        diffusionStandardError: sqrt(gammaVariance) / (q * q), baselineIsConditional: !freeBaseline
    )
    let diagnostics = cumulantsBaselineDiagnostics(work: work, baseline: baseline, beta: beta,
                                                   gamma: gamma, options: options)
    let times = indices.map { work.times[$0] }
    // For the third-order exponent the derivative is quadratic; check its vertex too.
    var derivativeTimes: [Double] = [times.first ?? 0, times.last ?? 0]
    if let mu3, mu3 != 0 {
        let vertex = mu2 / mu3
        if let first = times.first, let last = times.last, vertex > first, vertex < last {
            derivativeTimes.append(vertex)
        }
    }
    let decays = derivativeTimes.allSatisfy { time in
        let derivative = -2 * gamma + 2 * mu2 * time - (mu3 ?? 0) * time * time
        return derivative < 0
    }
    return CumulantsAnalysisResult(
        intercept: beta, gammaPerSecond: gamma, mu2PerSecondSquared: mu2, mu3PerSecondCubed: mu3,
        polydispersityIndex: pdi, zAverageNanometers: diameter,
        diffusionCoefficientSquareMetersPerSecond: diffusion, baseline: baseline,
        order: options.order, method: options.method, fittedIndices: indices,
        fittedCorrelation: fit.prediction.map { $0 - (options.representation == .g2MinusOne ? 1 : 0) },
        residuals: residuals, standardizedResiduals: zip(indices, residuals).map { $1 / work.sigma[$0] },
        weights: work.weights,
        metrics: CumulantsFitMetrics(
            residualSumOfSquares: sse, rootMeanSquareError: rmse,
            normalizedRootMeanSquareError: rmse / beta,
            rSquared: total > 0 ? 1 - sse / total : (sse == 0 ? 1 : 0),
            weightedSumOfSquares: weightedSSE, reducedChiSquare: absoluteNoise ? weightedSSE / Double(dof) : nil,
            degreesOfFreedom: dof, iterations: fit.iterations, converged: fit.converged,
            jacobianConditionEstimate: qr.conditionEstimate, covarianceUsesAbsoluteNoise: absoluteNoise
        ),
        covariance: covariance, bootstrap: nil, rangeSelection: work.selection,
        baselineDiagnostics: diagnostics, modelDecaysWithinFitRange: decays, qualityFlags: []
    )
}

private func cumulantsBaselineDiagnostics(
    work: CumulantsWork, baseline: Double, beta: Double, gamma: Double, options: CumulantsOptions
) -> CumulantsBaselineDiagnostics {
    let tail = work.tailIndices
    let values = tail.map { work.raw[$0] }
    let times = tail.map { work.times[$0] }
    let mean = cumulantsMean(values)
    let deviation = cumulantsStandardDeviation(values)
    let tMean = cumulantsMean(times)
    let timeScale = max((times.last ?? 0) - (times.first ?? 0), Double.leastNormalMagnitude)
    let centered = times.map { ($0 - tMean) / timeScale }
    let denominator = centered.reduce(0) { $0 + $1 * $1 }
    let numerator = zip(centered, values).reduce(0) { $0 + $1.0 * ($1.1 - mean) }
    let drift = denominator > 0 ? numerator / denominator : 0
    let slope = drift / timeScale
    let tolerance = max(0.01 * beta, 3 * deviation / sqrt(Double(tail.count)))
    let overlaps = (tail.first ?? 0) <= (work.selection.fittedIndices.last ?? 0)
    let reached = !overlaps && abs(mean - baseline) <= tolerance && abs(drift) <= tolerance
        && gamma * (times.first ?? 0) >= 5 && deviation <= options.qualityPolicy.maximumRelativeBaselineNoise * beta
    let estimated: Bool
    if case .estimateTail = options.baseline { estimated = true } else { estimated = false }
    return CumulantsBaselineDiagnostics(tailMean: mean, tailStandardDeviation: deviation,
        tailSlopePerSecond: slope, tailDrift: drift, tailCount: tail.count,
        residualOffset: mean - baseline, tailReached: reached,
        estimatedFromTail: estimated, tailOverlapsFit: overlaps)
}

private func bootstrapCumulants(
    work: CumulantsWork, fit: CumulantsCoreFit, result: CumulantsAnalysisResult,
    sample: CumulantsSample, options: CumulantsOptions, deviations: [Double]?
) -> CumulantsBootstrapResult {
    var generator = CumulantsRandom(seed: options.bootstrapSeed)
    var replicateOptions = options
    replicateOptions.bootstrapReplicates = 0
    if !options.bootstrapReselectRange { replicateOptions.fitIndices = result.fittedIndices }
    if case .fit = options.baseline { replicateOptions.baseline = .fit(initial: result.baseline) }
    let indices = result.fittedIndices
    let selected = Set(indices)
    var pilot = work.raw
    var residual = Array(repeating: 0.0, count: work.raw.count)
    let correction = sqrt(Double(indices.count) / Double(result.metrics.degreesOfFreedom))
    for i in indices.indices {
        pilot[indices[i]] = fit.prediction[i]
        residual[indices[i]] = result.residuals[i] * correction
    }
    // A truncated cumulant expansion must never be extrapolated into the late tail:
    // a positive quadratic term can cause an entirely artificial rebound there.
    for index in work.tailIndices where !selected.contains(index) {
        pilot[index] = result.baseline
        residual[index] = work.raw[index] - result.baseline
    }
    // Outside fitted/tail channels use the observed curve as an empirical pilot.
    // This matters only when the caller opts into range reselection.
    for index in work.raw.indices where !selected.contains(index) && !work.tailIndices.contains(index) {
        if index > 0, index + 1 < work.raw.count {
            let fraction = (work.times[index] - work.times[index - 1]) / (work.times[index + 1] - work.times[index - 1])
            let smooth = (1 - fraction) * work.raw[index - 1] + fraction * work.raw[index + 1]
            residual[index] = work.raw[index] - smooth
        }
    }
    let estimatedFitSigma = sqrt(result.metrics.residualSumOfSquares / Double(result.metrics.degreesOfFreedom))
    var parametricSigma = deviations ?? Array(repeating: estimatedFitSigma, count: work.raw.count)
    if deviations == nil {
        for index in work.tailIndices where !selected.contains(index) {
            parametricSigma[index] = max(result.baselineDiagnostics.tailStandardDeviation, 1e-15)
        }
    }
    var names = result.covariance.parameterNames
    names += ["zAverageNanometers", "polydispersityIndex", "diffusionCoefficientSquareMetersPerSecond"]
    var samples = Array(repeating: [Double](), count: names.count)
    var successful = 0
    for _ in 0..<options.bootstrapReplicates {
        var raw = pilot
        for index in raw.indices {
            switch options.bootstrapMethod {
            case .parametric: raw[index] += parametricSigma[index] * generator.normal()
            case .wild: raw[index] += residual[index] * (generator.next() & 1 == 0 ? -1 : 1)
            }
        }
        let values = options.representation == .g2MinusOne ? raw.map { $0 - 1 } : raw
        do {
            let replicateWork = try prepareCumulants(times: work.times, values: values,
                                                     options: replicateOptions, deviations: deviations)
            let replicateFit = try fitCumulantsCore(work: replicateWork, options: replicateOptions)
            guard replicateFit.converged else { continue }
            let replicate = try makeCumulantsResult(work: replicateWork, fit: replicateFit,
                                                    sample: sample, options: replicateOptions)
            var parameters = [replicate.intercept, replicate.gammaPerSecond, replicate.mu2PerSecondSquared]
            if let mu3 = replicate.mu3PerSecondCubed { parameters.append(mu3) }
            parameters += [replicate.baseline, replicate.zAverageNanometers, replicate.polydispersityIndex,
                           replicate.diffusionCoefficientSquareMetersPerSecond]
            guard parameters.allSatisfy(\.isFinite) else { continue }
            for i in samples.indices { samples[i].append(parameters[i]) }
            successful += 1
        } catch {
            // Failed replicates are reported in the denominator; never silently zero-filled.
            continue
        }
    }
    let intervals: [CumulantsParameterInterval]
    if successful >= 2 {
        intervals = names.indices.map { i in
            CumulantsParameterInterval(name: names[i], mean: cumulantsMean(samples[i]),
                standardError: cumulantsStandardDeviation(samples[i]),
                lower95: cumulantsQuantile(samples[i], fraction: 0.025),
                upper95: cumulantsQuantile(samples[i], fraction: 0.975))
        }
    } else { intervals = [] }
    return CumulantsBootstrapResult(requestedReplicates: options.bootstrapReplicates,
        successfulReplicates: successful, seed: options.bootstrapSeed, method: options.bootstrapMethod,
        estimates: intervals, rangeWasReselected: options.bootstrapReselectRange && options.fitIndices == nil)
}

private struct CumulantsRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
    mutating func uniform() -> Double {
        (Double(next() >> 11) + 0.5) / 9_007_199_254_740_992
    }
    mutating func normal() -> Double {
        sqrt(-2 * log(uniform())) * cos(2 * .pi * uniform())
    }
}

private struct CumulantsQRResult {
    var solution: [Double]
    var inverseNormal: [[Double]]
    var conditionEstimate: Double
}

/// Column-scaled Householder QR with column pivoting. Covariance comes from R⁻¹R⁻ᵀ,
/// avoiding the precision loss of forming and inverting JᵀWJ for a polynomial fit.
private func cumulantsQR(rows: [[Double]], values: [Double]) throws -> CumulantsQRResult {
    guard let first = rows.first, !first.isEmpty, rows.count == values.count,
          rows.count >= first.count, rows.allSatisfy({ $0.count == first.count }),
          rows.joined().allSatisfy(\.isFinite), values.allSatisfy(\.isFinite) else {
        throw CumulantsError.singularFit
    }
    let m = rows.count
    let n = first.count
    var a = rows
    var b = values
    var permutation = Array(0..<n)
    var scales = Array(repeating: 0.0, count: n)
    for j in 0..<n {
        for i in 0..<m { scales[j] = hypot(scales[j], a[i][j]) }
        guard scales[j].isFinite, scales[j] > 0 else { throw CumulantsError.singularFit }
        for i in 0..<m { a[i][j] /= scales[j] }
    }
    var diagonal: [Double] = []
    for k in 0..<n {
        var pivot = k
        var pivotNorm = -1.0
        for j in k..<n {
            var norm = 0.0
            for i in k..<m { norm = hypot(norm, a[i][j]) }
            if norm > pivotNorm { pivotNorm = norm; pivot = j }
        }
        guard pivotNorm > 1e-12 else { throw CumulantsError.singularFit }
        if pivot != k {
            for i in 0..<m { a[i].swapAt(k, pivot) }
            permutation.swapAt(k, pivot)
        }
        let alpha = a[k][k] >= 0 ? -pivotNorm : pivotNorm
        var v = (k..<m).map { a[$0][k] }
        v[0] -= alpha
        let vNorm = v.reduce(0.0) { hypot($0, $1) }
        guard vNorm > 0, vNorm.isFinite else { throw CumulantsError.singularFit }
        v = v.map { $0 / vNorm }
        for j in k..<n {
            var dot = 0.0
            for i in k..<m { dot += v[i - k] * a[i][j] }
            for i in k..<m { a[i][j] -= 2 * v[i - k] * dot }
        }
        var dot = 0.0
        for i in k..<m { dot += v[i - k] * b[i] }
        for i in k..<m { b[i] -= 2 * v[i - k] * dot }
        a[k][k] = alpha
        for i in (k + 1)..<m { a[i][k] = 0 }
        diagonal.append(abs(alpha))
    }
    func backSubstitute(_ right: [Double]) -> [Double] {
        var x = Array(repeating: 0.0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var value = right[i]
            for j in (i + 1)..<n { value -= a[i][j] * x[j] }
            x[i] = value / a[i][i]
        }
        return x
    }
    let scaledSolution = backSubstitute(Array(b.prefix(n)))
    var solution = Array(repeating: 0.0, count: n)
    for i in 0..<n { solution[permutation[i]] = scaledSolution[i] / scales[permutation[i]] }
    var inverseR = Array(repeating: Array(repeating: 0.0, count: n), count: n)
    for j in 0..<n {
        var column = Array(repeating: 0.0, count: n)
        column[j] = 1
        let inverseColumn = backSubstitute(column)
        for i in 0..<n { inverseR[i][j] = inverseColumn[i] }
    }
    var inverseNormal = Array(repeating: Array(repeating: 0.0, count: n), count: n)
    for i in 0..<n {
        for j in 0..<n {
            var value = 0.0
            for k in 0..<n { value += inverseR[i][k] * inverseR[j][k] }
            inverseNormal[permutation[i]][permutation[j]] = value / scales[permutation[i]] / scales[permutation[j]]
        }
    }
    guard solution.allSatisfy(\.isFinite), inverseNormal.joined().allSatisfy(\.isFinite) else {
        throw CumulantsError.singularFit
    }
    return CumulantsQRResult(solution: solution, inverseNormal: inverseNormal,
        conditionEstimate: (diagonal.max() ?? 1) / (diagonal.min() ?? 1))
}

private func cumulantsMean(_ values: [Double]) -> Double {
    guard let first = values.first else { return 0 }
    return first + values.reduce(0) { $0 + ($1 - first) / Double(values.count) }
}

private func cumulantsStandardDeviation(_ values: [Double]) -> Double {
    guard values.count >= 2 else { return 0 }
    let mean = cumulantsMean(values)
    var norm = 0.0
    for value in values { norm = hypot(norm, value - mean) }
    return norm / sqrt(Double(values.count - 1))
}

private func cumulantsQuantile(_ values: [Double], fraction: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let position = fraction * Double(sorted.count - 1)
    let lower = Int(floor(position))
    let upper = min(lower + 1, sorted.count - 1)
    return sorted[lower] + (position - Double(lower)) * (sorted[upper] - sorted[lower])
}

