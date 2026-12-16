import Foundation

/// What a trend plots along x (Figma 12, Trend).
public enum TrendAxis: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    /// The measured temperature of each record.
    case temperature
    /// Minutes from the earliest measurement time among the records.
    case time
    /// Position in the order given: 1, 2, 3…
    case order

    public var id: Self { self }

    public var title: String {
        switch self {
        case .temperature: "Temperature"
        case .time: "Time"
        case .order: "Record"
        }
    }

    /// The axis label, with its unit.
    public var label: String {
        switch self {
        case .temperature: "Temperature (°C)"
        case .time: "Time (min)"
        case .order: "Record"
        }
    }

    public var unit: String {
        switch self {
        case .temperature: "°C"
        case .time: "min"
        case .order: ""
        }
    }
}

/// The stored result a trend plots along y.
public enum TrendQuantity: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case zAverage
    case polydispersity
    case meanCountRate
    case derivedCountRate
    case zetaPotential

    public var id: Self { self }

    public var title: String {
        switch self {
        case .zAverage: "Z-Average"
        case .polydispersity: "PdI"
        case .meanCountRate: "Count Rate"
        case .derivedCountRate: "Derived Count Rate"
        case .zetaPotential: "Zeta Potential"
        }
    }

    public var label: String {
        switch self {
        case .zAverage: "Z-Average (d.nm)"
        case .polydispersity: "PdI"
        case .meanCountRate: "Count rate (kcps)"
        case .derivedCountRate: "Derived count rate (kcps)"
        case .zetaPotential: "Zeta potential (mV)"
        }
    }

    public var unit: String {
        switch self {
        case .zAverage: "nm"
        case .polydispersity: ""
        case .meanCountRate, .derivedCountRate: "kcps"
        case .zetaPotential: "mV"
        }
    }

    public func value(_ measurement: DLSMeasurement) -> Double? {
        switch self {
        case .zAverage: measurement.size?.zAverageNanometers
        case .polydispersity: measurement.size?.polydispersityIndex
        case .meanCountRate: measurement.size?.meanCountRateKilocountsPerSecond
        case .derivedCountRate: measurement.size?.derivedCountRateKilocountsPerSecond
        case .zetaPotential: measurement.zeta?.zetaPotentialMillivolts
        }
    }
}

/// One record's place on a trend.
public struct TrendPoint: Sendable, Hashable, Identifiable {
    public var id: DLSMeasurement.ID
    public var x: Double
    public var y: Double

    public init(id: DLSMeasurement.ID, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum Trend {
    /// The records' points for `x` and `y`, sorted by x (ties keep the given order).
    /// A record without a finite value on either axis is left out. Vendor averages
    /// are left out too: they repeat their source records.
    public static func points(_ measurements: [DLSMeasurement], x: TrendAxis, y: TrendQuantity) -> [TrendPoint] {
        let eligible: [(index: Int, measurement: DLSMeasurement, value: Double)] = measurements.enumerated().compactMap { index, measurement in
            guard !measurement.origin.isAverage, let value = y.value(measurement), value.isFinite else { return nil }
            return (index, measurement, value)
        }
        let start = eligible.compactMap { $0.measurement.measuredAtLocal.flatMap(MeasurementTime.date(fromLocal:)) }.min()
        let points = eligible.compactMap { item -> TrendPoint? in
            let position: Double?
            switch x {
            case .temperature:
                position = item.measurement.temperatureCelsius
            case .time:
                position = start.flatMap { start in
                    item.measurement.measuredAtLocal.flatMap(MeasurementTime.date(fromLocal:)).map { $0.timeIntervalSince(start) / 60 }
                }
            case .order:
                position = Double(item.index + 1)
            }
            guard let position, position.isFinite else { return nil }
            return TrendPoint(id: item.measurement.id, x: position, y: item.value)
        }
        return points.enumerated().sorted { a, b in
            a.element.x == b.element.x ? a.offset < b.offset : a.element.x < b.element.x
        }.map(\.element)
    }
}

/// Where a trend first rises clearly above its starting level: the aggregation
/// onset of a temperature ramp (Figma 12, "Baseline + 3 SD").
///
/// The baseline is the first `baselineCount` points along x. The threshold is
/// their mean plus `standardDeviations` sample SDs. The onset is the first point
/// past the baseline above the threshold that the next `confirmingPoints − 1`
/// points stay above too, so one noisy reading does not count. Its x is
/// interpolated linearly to where the line from the point before crosses the
/// threshold. Only rises are found; a falling trend (such as a collapse in count
/// rate) has no onset here.
public struct TrendOnset: Sendable, Hashable {
    public static let defaultBaselineCount = 5
    public static let defaultStandardDeviations = 3.0
    public static let defaultConfirmingPoints = 2

    public var x: Double
    public var baselineMean: Double
    public var baselineStandardDeviation: Double
    public var baselineCount: Int
    public var threshold: Double

    public enum Failure: Error, Sendable, Hashable {
        /// Fewer points than the baseline and confirmation need.
        case tooFewPoints(needed: Int)
        /// No point past the baseline stays above the threshold.
        case noRise
    }

    public static func find(
        in points: [TrendPoint],
        baselineCount: Int = defaultBaselineCount,
        standardDeviations: Double = defaultStandardDeviations,
        confirmingPoints: Int = defaultConfirmingPoints
    ) -> Result<TrendOnset, Failure> {
        // Ties keep the given order, so tied records straddling the baseline's
        // edge always split the same way.
        let ordered = points.enumerated()
            .sorted { $0.element.x != $1.element.x ? $0.element.x < $1.element.x : $0.offset < $1.offset }
            .map(\.element)
        let baselineCount = max(baselineCount, 2)
        let confirmingPoints = max(confirmingPoints, 1)
        let needed = baselineCount + confirmingPoints
        guard ordered.count >= needed else { return .failure(.tooFewPoints(needed: needed)) }

        let baseline = ordered.prefix(baselineCount).map(\.y)
        let mean = baseline.reduce(0, +) / Double(baseline.count)
        let variance = baseline.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(baseline.count - 1)
        let sd = variance.squareRoot()
        let threshold = mean + standardDeviations * sd

        for index in baselineCount...(ordered.count - confirmingPoints) {
            let run = ordered[index..<(index + confirmingPoints)]
            guard run.allSatisfy({ $0.y > threshold }) else { continue }
            let point = ordered[index]
            let previous = ordered[index - 1]
            var x = point.x
            // A flat baseline puts the last baseline point exactly on the
            // threshold, so the crossing starts there.
            if previous.y <= threshold, point.y > previous.y {
                let t = (threshold - previous.y) / (point.y - previous.y)
                x = previous.x + t * (point.x - previous.x)
            }
            return .success(TrendOnset(x: x, baselineMean: mean, baselineStandardDeviation: sd,
                                       baselineCount: baselineCount, threshold: threshold))
        }
        return .failure(.noRise)
    }
}
