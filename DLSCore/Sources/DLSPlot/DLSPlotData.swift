import Foundation

// Inputs for the DLS plots. The plots only need arrays; where the numbers come from
// (a .dts record, a text export, our own cumulants or NNLS, a Mie conversion) is behind
// the protocols below, so the real analysis code can replace the synthetic stand-ins
// without touching the views.

/// A measured intensity autocorrelation function, baseline subtracted.
public struct CorrelogramSeries: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Lag (delay) times in microseconds.
    public var lagMicroseconds: [Double]
    /// `g2(τ) − 1` at each lag.
    public var g2MinusOne: [Double]

    public init(id: String, name: String, lagMicroseconds: [Double], g2MinusOne: [Double]) {
        self.id = id
        self.name = name
        self.lagMicroseconds = lagMicroseconds
        self.g2MinusOne = g2MinusOne
    }
}

/// A back-calculated `g2 − 1` curve from a fit (cumulants, NNLS, CONTIN).
public struct CorrelogramFit: Sendable, Equatable, Identifiable {
    public var id: String
    /// Which correlogram this fit belongs to.
    public var correlogramID: String
    /// The method, shown in the legend: "Cumulants fit", "NNLS back-calc.".
    public var method: String
    public var lagMicroseconds: [Double]
    public var g2MinusOne: [Double]

    public init(id: String, correlogramID: String, method: String, lagMicroseconds: [Double], g2MinusOne: [Double]) {
        self.id = id
        self.correlogramID = correlogramID
        self.method = method
        self.lagMicroseconds = lagMicroseconds
        self.g2MinusOne = g2MinusOne
    }

    /// The fitted value at a lag, interpolated linearly in log lag. Nil outside the
    /// fitted lags.
    public func value(atLagMicroseconds lag: Double) -> Double? {
        let count = min(lagMicroseconds.count, g2MinusOne.count)
        guard count > 0, lag > 0 else { return nil }
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if lagMicroseconds[mid] < lag { low = mid + 1 } else { high = mid }
        }
        if low < count, lagMicroseconds[low] == lag { return g2MinusOne[low] }
        guard low > 0, low < count, lagMicroseconds[low - 1] > 0 else { return nil }
        let a = log10(lagMicroseconds[low - 1]), b = log10(lagMicroseconds[low])
        let t = (log10(lag) - a) / (b - a)
        return g2MinusOne[low - 1] + t * (g2MinusOne[low] - g2MinusOne[low - 1])
    }
}

/// Produces a fitted curve for a correlogram. The real cumulants and NNLS fits
/// conform to this; previews use `ClosureCorrelogramFitter`.
public protocol CorrelogramFitting: Sendable {
    /// Shown in the legend, such as "Cumulants fit".
    var method: String { get }
    func fit(_ correlogram: CorrelogramSeries) throws -> CorrelogramFit
}

/// A fitter backed by a closure from lag (µs) to `g2 − 1`, for previews and tests.
public struct ClosureCorrelogramFitter: CorrelogramFitting {
    public var method: String
    public var curve: @Sendable (CorrelogramSeries, Double) -> Double

    public init(method: String, curve: @escaping @Sendable (CorrelogramSeries, Double) -> Double) {
        self.method = method
        self.curve = curve
    }

    public func fit(_ correlogram: CorrelogramSeries) throws -> CorrelogramFit {
        CorrelogramFit(
            id: correlogram.id + "/" + method,
            correlogramID: correlogram.id,
            method: method,
            lagMicroseconds: correlogram.lagMicroseconds,
            g2MinusOne: correlogram.lagMicroseconds.map { curve(correlogram, $0) }
        )
    }
}

/// How a size distribution is weighted.
public enum SizeWeighting: String, Sendable, CaseIterable, Identifiable {
    case intensity, volume, number

    public var id: String { rawValue }
    /// Axis title: "Intensity (%)".
    public var axisTitle: String {
        switch self {
        case .intensity: return "Intensity (%)"
        case .volume: return "Volume (%)"
        case .number: return "Number (%)"
        }
    }
    /// One-letter label for the I / V / N switch.
    public var letter: String {
        switch self {
        case .intensity: return "I"
        case .volume: return "V"
        case .number: return "N"
        }
    }
}

/// A particle size distribution on diameter bins. Volume and number are optional:
/// they need a Mie (or Rayleigh) conversion with optical inputs the record may lack.
public struct DistributionSeries: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var diametersNanometers: [Double]
    public var intensityPercent: [Double]
    public var volumePercent: [Double]?
    public var numberPercent: [Double]?
    /// Drawn dashed, as the Average record is in the Compare overlay.
    public var isAverage: Bool

    public init(
        id: String,
        name: String,
        diametersNanometers: [Double],
        intensityPercent: [Double],
        volumePercent: [Double]? = nil,
        numberPercent: [Double]? = nil,
        isAverage: Bool = false
    ) {
        self.id = id
        self.name = name
        self.diametersNanometers = diametersNanometers
        self.intensityPercent = intensityPercent
        self.volumePercent = volumePercent
        self.numberPercent = numberPercent
        self.isAverage = isAverage
    }

    public func percents(_ weighting: SizeWeighting) -> [Double]? {
        switch weighting {
        case .intensity: return intensityPercent
        case .volume: return volumePercent
        case .number: return numberPercent
        }
    }
}

/// Converts an intensity distribution to volume or number weighting.
/// `MieDistributionConverter` is the general conversion; `RayleighDistributionConverter`
/// is its small-particle limit.
public protocol SizeDistributionConverting: Sendable {
    func convert(_ distribution: DistributionSeries, to weighting: SizeWeighting) throws -> [Double]
}

/// Rayleigh-limit conversion (volume ∝ intensity / d³, number ∝ intensity / d⁶),
/// renormalized to 100 %. Only valid for particles much smaller than the wavelength
/// (below about λ/10); use `MieDistributionConverter` otherwise.
public struct RayleighDistributionConverter: SizeDistributionConverting {
    public init() {}

    public func convert(_ distribution: DistributionSeries, to weighting: SizeWeighting) throws -> [Double] {
        let power: Double
        switch weighting {
        case .intensity: return distribution.intensityPercent
        case .volume: power = 3
        case .number: power = 6
        }
        let raw = zip(distribution.diametersNanometers, distribution.intensityPercent).map { d, i in d > 0 ? i / pow(d, power) : 0 }
        let total = raw.reduce(0, +)
        guard total > 0 else { return raw.map { _ in 0 } }
        return raw.map { $0 / total * 100 }
    }
}

extension PlotBuilder {
    /// `g2 − 1` against log lag time for one or more correlograms, with any fits drawn
    /// over them. One correlogram: dots in the first palette color, the first fit in the
    /// primary color and later fits in the next palette colors. Several: each
    /// correlogram and its fits share a palette color.
    public static func correlograms(_ correlograms: [CorrelogramSeries], fits: [CorrelogramFit] = []) -> PlotModel {
        var series: [PlotSeries] = []
        let single = correlograms.count == 1
        for (index, correlogram) in correlograms.enumerated() {
            series.append(PlotSeries(
                id: correlogram.id,
                name: single ? "Measured" : correlogram.name,
                points: pairs(correlogram.lagMicroseconds, correlogram.g2MinusOne),
                style: SeriesStyle(mark: .points, role: .data, colorIndex: index)
            ))
        }
        for correlogram in correlograms {
            let owned = fits.filter { $0.correlogramID == correlogram.id }
            let colorIndex = correlograms.firstIndex(of: correlogram) ?? 0
            for (fitIndex, fit) in owned.enumerated() {
                let color: Int? = single ? (fitIndex == 0 ? nil : fitIndex) : colorIndex
                series.append(PlotSeries(
                    id: fit.id,
                    name: single ? fit.method : "\(correlogram.name) · \(fit.method)",
                    points: pairs(fit.lagMicroseconds, fit.g2MinusOne),
                    style: SeriesStyle(mark: .line, role: .fit, dashed: !single && fitIndex > 0, colorIndex: color)
                ))
            }
        }
        return PlotModel(
            title: "Correlogram",
            xLabel: "Lag time τ (µs)",
            yLabel: "g2 − 1",
            xScale: .logarithmic,
            yScale: .linear,
            series: series,
            yIncludesZero: true
        )
    }

    /// Measured minus fitted `g2 − 1` for every fit of each correlogram, on the same
    /// lag axis, with a dashed zero line. Colors follow `correlograms(_:fits:)`: one
    /// correlogram gives each fit's residual that fit's color (primary for the first); several share
    /// their correlogram's color. Nil when no correlogram has a fit.
    public static func correlogramResiduals(_ correlograms: [CorrelogramSeries], fits: [CorrelogramFit]) -> PlotModel? {
        var series: [PlotSeries] = []
        var lags: [Double] = []
        let single = correlograms.count == 1
        for (index, correlogram) in correlograms.enumerated() {
            let owned = fits.filter { $0.correlogramID == correlogram.id }
            for (fitIndex, fit) in owned.enumerated() {
                var points: [PlotPoint] = []
                for (lag, measured) in zip(correlogram.lagMicroseconds, correlogram.g2MinusOne) {
                    guard let fitted = fit.value(atLagMicroseconds: lag) else { continue }
                    points.append(PlotPoint(x: lag, y: measured - fitted))
                    lags.append(lag)
                }
                let name: String
                switch (single, owned.count == 1) {
                case (true, true): name = "Residual"
                case (true, false): name = fit.method
                case (false, true): name = correlogram.name
                case (false, false): name = "\(correlogram.name) · \(fit.method)"
                }
                series.append(PlotSeries(
                    id: fitIndex == 0 ? correlogram.id + "/residual" : fit.id + "/residual",
                    name: name,
                    points: points,
                    style: SeriesStyle(mark: .points, role: .data, colorIndex: single ? (fitIndex == 0 ? nil : fitIndex) : index)
                ))
            }
        }
        guard !series.isEmpty, let first = lags.filter({ $0 > 0 }).min(), let last = lags.max() else { return nil }
        series.insert(PlotSeries(
            id: "residual-zero",
            name: "Zero",
            points: [PlotPoint(x: first, y: 0), PlotPoint(x: last, y: 0)],
            style: SeriesStyle(mark: .line, role: .reference, dashed: true)
        ), at: 0)
        return PlotModel(
            title: "Residuals",
            xLabel: "Lag time τ (µs)",
            yLabel: "Residual",
            xScale: .logarithmic,
            yScale: .linear,
            series: series,
            yIncludesZero: true
        )
    }

    /// Size distributions against log diameter. Distributions that have no values for
    /// the weighting are left out; `missing` in the result names them so the view can
    /// say why.
    public static func sizeDistributions(
        _ distributions: [DistributionSeries],
        weighting: SizeWeighting,
        mark: SeriesMark = .line
    ) -> (model: PlotModel, missing: [String]) {
        var series: [PlotSeries] = []
        var missing: [String] = []
        for (index, distribution) in distributions.enumerated() {
            guard let values = distribution.percents(weighting), !values.isEmpty else {
                missing.append(distribution.name)
                continue
            }
            series.append(PlotSeries(
                id: distribution.id,
                name: distribution.name,
                points: pairs(distribution.diametersNanometers, values),
                style: SeriesStyle(mark: mark, role: .data, dashed: distribution.isAverage, colorIndex: index)
            ))
        }
        let model = PlotModel(
            title: weighting.axisTitle,
            xLabel: "Size (d.nm)",
            yLabel: weighting.axisTitle,
            xScale: .logarithmic,
            yScale: .linear,
            series: series,
            yIncludesZero: true
        )
        return (model, missing)
    }

    /// One record's distribution in several weightings on one percent axis, with
    /// labelled size markers such as D10, D50 and D90 (Figma DLS Kit iPadOS 06).
    /// With several weightings each keeps its own color whatever the order: intensity
    /// blue, volume orange, number green and dashed, and each series is named after
    /// its weighting. With one, the series is named and drawn as the record. Weightings the record lacks are
    /// left out and listed in `missing`.
    public static func sizeDistribution(
        _ distribution: DistributionSeries,
        weightings: [SizeWeighting],
        markers: [PlotMarker] = [],
        mark: SeriesMark = .line,
        xScale: AxisScale = .logarithmic
    ) -> (model: PlotModel, missing: [SizeWeighting]) {
        var series: [PlotSeries] = []
        var missing: [SizeWeighting] = []
        for weighting in weightings {
            guard let values = distribution.percents(weighting), !values.isEmpty else {
                missing.append(weighting)
                continue
            }
            series.append(PlotSeries(
                id: distribution.id + "/" + weighting.rawValue,
                name: weightings.count == 1 ? distribution.name : weighting.rawValue.capitalized,
                points: pairs(distribution.diametersNanometers, values),
                // One weighting draws as the record does everywhere else.
                style: weightings.count == 1
                    ? SeriesStyle(mark: mark, role: .data, dashed: distribution.isAverage, colorIndex: 0)
                    : SeriesStyle(
                        mark: mark,
                        role: .data,
                        dashed: weighting == .number,
                        colorIndex: SizeWeighting.allCases.firstIndex(of: weighting)
                    )
            ))
        }
        let title = weightings.count == 1 ? weightings[0].axisTitle : "Share (%)"
        let model = PlotModel(
            title: title,
            xLabel: "Size (d.nm)",
            yLabel: title,
            xScale: xScale,
            yScale: .linear,
            series: series,
            yIncludesZero: true,
            markers: markers
        )
        return (model, missing)
    }

    static func pairs(_ x: [Double], _ y: [Double]) -> [PlotPoint] {
        let count = min(x.count, y.count)
        return (0..<count).map { PlotPoint(x: x[$0], y: y[$0]) }
    }
}
