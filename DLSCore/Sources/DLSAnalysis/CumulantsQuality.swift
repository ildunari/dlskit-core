import Foundation

/// Configurable quality limits for a cumulants re-analysis.
///
/// These defaults implement DLSKit's requested reporting policy. They are
/// informed by Malvern guidance, but are not universal ISO acceptance limits or
/// a reproduction of Malvern's proprietary Fit Error or In Range statistics.
/// `intercept` means the excess intensity-correlation amplitude beta, not sqrt(beta).
public struct CumulantsQualityPolicy: Sendable, Equatable {
    public var betaWarningRange: ClosedRange<Double>
    public var betaErrorMaximum: Double
    public var maximumPDI: Double
    /// RMSE in the supplied correlation units, divided by the fitted beta.
    public var maximumNormalizedRMSE: Double
    /// Used only when an absolute noise standard deviation was supplied.
    public var maximumReducedChiSquare: Double
    /// Absolute tolerance in normalized raw-g2 units; the expected baseline is 1.
    public var baselineTolerance: Double
    /// Maximum late-tail standard deviation divided by the fitted beta.
    /// This is a DLSKit policy, not a published ISO or Malvern threshold.
    public var maximumRelativeBaselineNoise: Double
    public var maxConditionEstimate: Double
    public var minimumBootstrapSuccessFraction: Double

    public init(
        betaWarningRange: ClosedRange<Double> = 0.85...1.0,
        betaErrorMaximum: Double = 1,
        maximumPDI: Double = 0.7,
        maximumNormalizedRMSE: Double = 0.02,
        maximumReducedChiSquare: Double = 3,
        baselineTolerance: Double = 0.01,
        maximumRelativeBaselineNoise: Double = 0.02,
        maxConditionEstimate: Double = 1e8,
        minimumBootstrapSuccessFraction: Double = 0.8
    ) {
        self.betaWarningRange = betaWarningRange
        self.betaErrorMaximum = betaErrorMaximum
        self.maximumPDI = maximumPDI
        self.maximumNormalizedRMSE = maximumNormalizedRMSE
        self.maximumReducedChiSquare = maximumReducedChiSquare
        self.baselineTolerance = baselineTolerance
        self.maximumRelativeBaselineNoise = maximumRelativeBaselineNoise
        self.maxConditionEstimate = maxConditionEstimate
        self.minimumBootstrapSuccessFraction = minimumBootstrapSuccessFraction
    }
}

public enum CumulantsQualitySeverity: String, Sendable, Equatable {
    case warning
    case error
}

public enum CumulantsQualityCode: String, Sendable, Equatable {
    case interceptOutOfRange
    case interceptAboveOne
    case highPDI
    case negativePDI
    case poorFit
    case baselineOffset
    case baselineNotEstablished
    case baselineDrift
    case baselineNoise
    case illConditionedFit
    case bootstrapUnstable
    /// The fitted model fails to strictly decay throughout the selected delay interval.
    /// No inference is made by extrapolating beyond that interval.
    case nonDecayingModel
}

public struct CumulantsQualityFlag: Sendable, Equatable {
    public var code: CumulantsQualityCode
    public var severity: CumulantsQualitySeverity
    public var message: String

    public init(
        code: CumulantsQualityCode,
        severity: CumulantsQualitySeverity,
        message: String
    ) {
        self.code = code
        self.severity = severity
        self.message = message
    }
}

/// Evaluates a fit without changing its estimates, covariance, or bootstrap.
///
/// Returned flags have deterministic ordering. Each code appears at most once.
/// No photon-count, acquisition, or proprietary vendor statistics are inferred
/// from a correlogram alone. An empty array means only that these checks passed.
public func cumulantsQualityFlags(
    _ result: CumulantsAnalysisResult,
    policy: CumulantsQualityPolicy = .init()
) -> [CumulantsQualityFlag] {
    var flags: [CumulantsQualityFlag] = []
    func append(_ code: CumulantsQualityCode, _ severity: CumulantsQualitySeverity, _ message: String) {
        flags.append(CumulantsQualityFlag(code: code, severity: severity, message: message))
    }

    if !result.intercept.isFinite || result.intercept <= 0 {
        append(.interceptOutOfRange, .error, "The fitted intensity-correlation intercept is not finite and positive.")
    } else if result.intercept > policy.betaErrorMaximum {
        append(.interceptAboveOne, .error, "The fitted intensity-correlation intercept exceeds the configured maximum (\(policy.betaErrorMaximum)). Check the baseline and measurement stability.")
    } else if !policy.betaWarningRange.contains(result.intercept) {
        append(.interceptOutOfRange, .warning, "The fitted intensity-correlation intercept is outside the configured warning range (\(policy.betaWarningRange.lowerBound) to \(policy.betaWarningRange.upperBound)).")
    }

    if !result.polydispersityIndex.isFinite {
        append(.highPDI, .error, "The fitted polydispersity index is not finite.")
    } else if result.polydispersityIndex < -1e-10 {
        append(.negativePDI, .warning, "The fitted second cumulant is negative. Noise or an inadequate fit range can cause this; the value has not been clipped to zero.")
    } else if result.polydispersityIndex > policy.maximumPDI {
        append(.highPDI, .warning, "The polydispersity index exceeds \(policy.maximumPDI). A cumulants mean may be an inadequate description of this distribution.")
    }

    let metrics = result.metrics
    var fitReasons: [String] = []
    if !metrics.converged {
        fitReasons.append("the optimizer did not converge")
    }
    if !metrics.normalizedRootMeanSquareError.isFinite {
        fitReasons.append("the normalized residual error is not finite")
    } else if metrics.normalizedRootMeanSquareError > policy.maximumNormalizedRMSE {
        fitReasons.append("RMSE divided by the intercept exceeds \(policy.maximumNormalizedRMSE)")
    }
    if let reducedChiSquare = metrics.reducedChiSquare {
        if !reducedChiSquare.isFinite {
            fitReasons.append("the reduced chi-square is not finite")
        } else if reducedChiSquare > policy.maximumReducedChiSquare {
            fitReasons.append("reduced chi-square exceeds \(policy.maximumReducedChiSquare)")
        }
    }
    if !fitReasons.isEmpty {
        append(.poorFit, metrics.converged ? .warning : .error, "Poor cumulants fit: " + fitReasons.joined(separator: "; ") + ".")
    }

    let baseline = result.baselineDiagnostics
    let count = max(1, baseline.tailCount)
    let tailStandardError = baseline.tailStandardDeviation / sqrt(Double(count))
    let comparisonTolerance = max(policy.baselineTolerance, 3 * tailStandardError)
    var baselineReasons: [String] = []
    if !result.baseline.isFinite {
        baselineReasons.append("the assigned or fitted baseline is not finite")
    } else if abs(result.baseline - 1) > policy.baselineTolerance {
        baselineReasons.append("the raw-g2 baseline differs from 1 by more than \(policy.baselineTolerance)")
    }
    if baseline.tailCount >= 2 && !baseline.tailOverlapsFit,
       baseline.residualOffset.isFinite,
       abs(baseline.residualOffset) > comparisonTolerance {
        baselineReasons.append("the post-fit tail disagrees with the assigned or fitted baseline")
    }
    if !baselineReasons.isEmpty {
        append(.baselineOffset, result.baseline.isFinite ? .warning : .error, "Baseline problem: " + baselineReasons.joined(separator: "; ") + ".")
    }
    if !baseline.tailReached || baseline.tailOverlapsFit || baseline.tailCount < 2 {
        append(.baselineNotEstablished, .warning, "A stable baseline has not been established from independent channels after the fit range. Baseline-dependent estimates may be biased.")
    }
    if baseline.tailCount >= 2 && baseline.tailDrift.isFinite,
       abs(baseline.tailDrift) > comparisonTolerance {
        append(.baselineDrift, .warning, "The late correlation channels show a drift larger than the configured baseline tolerance and three estimated tail standard errors.")
    }
    if !baseline.tailStandardDeviation.isFinite || baseline.tailStandardDeviation < 0 {
        append(.baselineNoise, .error, "The late-tail noise estimate is not finite and nonnegative.")
    } else if baseline.tailCount >= 2, result.intercept.isFinite, result.intercept > 0,
              baseline.tailStandardDeviation / result.intercept > policy.maximumRelativeBaselineNoise {
        append(.baselineNoise, .warning, "The late-tail standard deviation divided by the fitted intercept exceeds \(policy.maximumRelativeBaselineNoise). The late correlation channels are too noisy to establish a reliable baseline under this policy.")
    }

    if !metrics.jacobianConditionEstimate.isFinite {
        append(.illConditionedFit, .error, "The fitted Jacobian has no finite conditioning estimate; covariance uncertainties may not be reliable.")
    } else if metrics.jacobianConditionEstimate > policy.maxConditionEstimate {
        append(.illConditionedFit, .warning, "The scaled Jacobian conditioning estimate exceeds \(policy.maxConditionEstimate). Fitted parameters are poorly identified.")
    }

    if let bootstrap = result.bootstrap, bootstrap.requestedReplicates > 0 {
        let fraction = Double(bootstrap.successfulReplicates) / Double(bootstrap.requestedReplicates)
        if bootstrap.successfulReplicates < 2 || fraction < policy.minimumBootstrapSuccessFraction {
            append(.bootstrapUnstable, .warning, "Only \(bootstrap.successfulReplicates) of \(bootstrap.requestedReplicates) bootstrap fits succeeded. Report the failure rate with the bootstrap uncertainties.")
        }
    }
    if !result.modelDecaysWithinFitRange {
        append(.nonDecayingModel, .warning, "The fitted cumulant expansion does not strictly decay throughout the selected fit interval. Reduce or review the fit range before interpreting the cumulants.")
    }
    return flags
}
