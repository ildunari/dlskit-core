import Foundation

/// Stored-number checks from the size and zeta quality reports.
///
/// Fit-error and in-range rules need the correlogram and are not evaluated here.
/// Count rate has a documented low floor (≥ 10 kcps above a dispersant blank in
/// the manual). Without a blank, values under `minimumCountRateKCPS` are flagged
/// and a high ceiling is applied only when the caller sets one.
public struct QualityInput: Sendable, Equatable {
    public var zAverageNanometers: Double?
    public var polydispersityIndex: Double?
    public var intercept: Double?
    public var countRateKilocountsPerSecond: Double?
    public var displayRangeNanometers: ClosedRange<Double>?
    public var conductivityMilliSiemensPerCentimeter: Double?
    public var minimumCountRateKilocountsPerSecond: Double
    public var maximumCountRateKilocountsPerSecond: Double?

    public init(
        zAverageNanometers: Double? = nil,
        polydispersityIndex: Double? = nil,
        intercept: Double? = nil,
        countRateKilocountsPerSecond: Double? = nil,
        displayRangeNanometers: ClosedRange<Double>? = nil,
        conductivityMilliSiemensPerCentimeter: Double? = nil,
        minimumCountRateKilocountsPerSecond: Double = 10,
        maximumCountRateKilocountsPerSecond: Double? = nil
    ) {
        self.zAverageNanometers = zAverageNanometers
        self.polydispersityIndex = polydispersityIndex
        self.intercept = intercept
        self.countRateKilocountsPerSecond = countRateKilocountsPerSecond
        self.displayRangeNanometers = displayRangeNanometers
        self.conductivityMilliSiemensPerCentimeter = conductivityMilliSiemensPerCentimeter
        self.minimumCountRateKilocountsPerSecond = minimumCountRateKilocountsPerSecond
        self.maximumCountRateKilocountsPerSecond = maximumCountRateKilocountsPerSecond
    }
}

public enum QualityFlag: Sendable, Equatable {
    /// Intercept outside 0.85...1.0. The manual calls this the g1 amplitude at τ = 0.
    case interceptOutOfRange(Double)
    /// PdI above 0.5: the distribution is more trustworthy than the Z-average alone.
    case polydispersityHigh(Double)
    /// PdI above 0.7.
    case polydispersityVeryHigh(Double)
    case countRateLow(Double)
    case countRateHigh(Double)
    case zAverageOutsideDisplayRange(Double)
    /// Conductivity above 10 mS/cm. The zeta manual suggests the Monomodal model.
    case conductivityHighForZeta(Double)
}

public func qualityFlags(_ input: QualityInput) -> [QualityFlag] {
    var flags: [QualityFlag] = []
    if let intercept = input.intercept, !intercept.isFinite || intercept < 0.85 || intercept > 1.0 {
        flags.append(.interceptOutOfRange(intercept))
    }
    if let pdi = input.polydispersityIndex {
        if !pdi.isFinite || pdi > 0.7 {
            flags.append(.polydispersityVeryHigh(pdi))
        } else if pdi > 0.5 {
            flags.append(.polydispersityHigh(pdi))
        }
    }
    if let countRate = input.countRateKilocountsPerSecond {
        if !countRate.isFinite {
            if countRate == .infinity, input.maximumCountRateKilocountsPerSecond != nil {
                flags.append(.countRateHigh(countRate))
            } else {
                flags.append(.countRateLow(countRate))
            }
        } else {
            if countRate < input.minimumCountRateKilocountsPerSecond {
                flags.append(.countRateLow(countRate))
            }
            if let maximum = input.maximumCountRateKilocountsPerSecond, countRate > maximum {
                flags.append(.countRateHigh(countRate))
            }
        }
    }
    if let zAverage = input.zAverageNanometers, let range = input.displayRangeNanometers,
       !zAverage.isFinite || !range.contains(zAverage)
    {
        flags.append(.zAverageOutsideDisplayRange(zAverage))
    }
    if let conductivity = input.conductivityMilliSiemensPerCentimeter, !conductivity.isFinite || conductivity > 10 {
        flags.append(.conductivityHighForZeta(conductivity))
    }
    return flags
}
