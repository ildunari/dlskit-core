import Foundation

public enum AxisScale: String, Sendable, Equatable {
    case linear
    case logarithmic
}

public struct PlotPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// How a series is drawn.
public enum SeriesMark: String, Sendable, Equatable, CaseIterable {
    /// A continuous line through the points.
    case line
    /// Separate dots, used for measured correlogram channels.
    case points
    /// Bars between neighbouring bin edges (a histogram), used for size distributions.
    case bars
}

/// What a series means, which sets its default color and layer.
public enum SeriesRole: String, Sendable, Equatable {
    /// Measured or stored data. Takes the next palette color.
    case data
    /// A fitted or back-calculated curve. Drawn above the data.
    case fit
    /// A reference such as a zero line or a limit. Drawn below the data.
    case reference
}

/// Drawing options for one series. The renderer chooses actual colors, so these stay
/// free of any UI framework.
public struct SeriesStyle: Sendable, Equatable {
    public var mark: SeriesMark
    public var role: SeriesRole
    public var dashed: Bool
    /// Index into the renderer's palette. Nil uses the series' position among data
    /// series, or the primary text color for a fit or reference.
    public var colorIndex: Int?
    /// Draws a data line as straight segments between its points instead of the
    /// monotone curve sparse data lines get, where the reading between points is
    /// itself linear (a titration's zero crossing).
    public var straightSegments: Bool

    public init(mark: SeriesMark = .line, role: SeriesRole = .data, dashed: Bool = false, colorIndex: Int? = nil,
                straightSegments: Bool = false) {
        self.mark = mark
        self.role = role
        self.dashed = dashed
        self.colorIndex = colorIndex
        self.straightSegments = straightSegments
    }
}

public struct PlotSeries: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var points: [PlotPoint]
    public var style: SeriesStyle

    public init(id: String, name: String, points: [PlotPoint], style: SeriesStyle = SeriesStyle()) {
        self.id = id
        self.name = name
        self.points = points
        self.style = style
    }
}

/// Data for a chart. Rendering stays in the app; this type is pure Swift so it builds
/// on Linux and can be shared later with SpectrumKit.
public struct PlotModel: Sendable, Equatable {
    public var title: String
    public var xLabel: String
    public var yLabel: String
    public var xScale: AxisScale
    public var yScale: AxisScale
    public var series: [PlotSeries]
    /// When true, the automatic y range always reaches down (or up) to zero, as
    /// correlograms and distributions are read from a zero baseline.
    public var yIncludesZero: Bool
    /// Labelled vertical lines across the plot, such as D10, D50 and D90. They are
    /// not data: they don't move the automatic range and aren't in the legend.
    public var markers: [PlotMarker]
    /// Shaded x ranges behind the data, such as the ±30 mV stability guide on a zeta
    /// distribution. Like markers, they don't move the automatic range.
    public var bands: [PlotBand]

    public init(
        title: String,
        xLabel: String,
        yLabel: String,
        xScale: AxisScale,
        yScale: AxisScale,
        series: [PlotSeries],
        yIncludesZero: Bool = false,
        markers: [PlotMarker] = [],
        bands: [PlotBand] = []
    ) {
        self.title = title
        self.xLabel = xLabel
        self.yLabel = yLabel
        self.xScale = xScale
        self.yScale = yScale
        self.series = series
        self.yIncludesZero = yIncludesZero
        self.markers = markers
        self.bands = bands
    }
}

public extension PlotModel {
    /// The same plot with every x value multiplied by `factor` and `xLabel` in place
    /// of its own: a size axis in µm rather than the stored nm (Settings > Units).
    /// Markers and bands move with the data. Their labels are kept as they are, so
    /// the caller writes them in the new unit. `factor` must be positive, or a log
    /// axis would lose its points.
    func scalingX(by factor: Double, xLabel: String) -> PlotModel {
        var model = self
        model.xLabel = xLabel
        guard factor != 1 else { return model }
        model.series = series.map { series in
            var series = series
            series.points = series.points.map { PlotPoint(x: $0.x * factor, y: $0.y) }
            return series
        }
        model.markers = markers.map { marker in
            var marker = marker
            marker.x *= factor
            return marker
        }
        model.bands = bands.map { band in
            PlotBand(id: band.id, lower: band.lower * factor, upper: band.upper * factor, label: band.label, tone: band.tone)
        }
        return model
    }
}

/// A dashed vertical line at one x value with a short label at its top, such as
/// "D50 151.8" on a size distribution.
public struct PlotMarker: Sendable, Equatable, Identifiable {
    public var id: String
    public var x: Double
    public var label: String

    public init(id: String, x: Double, label: String) {
        self.id = id
        self.x = x
        self.label = label
    }
}

/// A shaded x range behind the data with a short label in its lower corner, such as
/// "|ZP| < 30 mV · limited stability".
public struct PlotBand: Sendable, Equatable, Identifiable {
    public enum Tone: String, Sendable, Equatable {
        /// A range to read with care: drawn in the warning color.
        case caution
        /// A plain region.
        case neutral
    }

    public var id: String
    public var lower: Double
    public var upper: Double
    public var label: String?
    public var tone: Tone

    public init(id: String, lower: Double, upper: Double, label: String? = nil, tone: Tone = .neutral) {
        self.id = id
        self.lower = min(lower, upper)
        self.upper = max(lower, upper)
        self.label = label
        self.tone = tone
    }
}

public enum PlotBuilder {
    /// Correlogram of `g2(τ) − 1` against delay, with a logarithmic time axis.
    public static func correlogram(
        name: String,
        delaySeconds: [Double],
        g2MinusOne: [Double]
    ) -> PlotModel {
        let count = min(delaySeconds.count, g2MinusOne.count)
        let points = (0..<count).map { PlotPoint(x: delaySeconds[$0], y: g2MinusOne[$0]) }
        return PlotModel(
            title: "Correlogram",
            xLabel: "Delay (s)",
            yLabel: "g2 − 1",
            xScale: .logarithmic,
            yScale: .linear,
            series: [PlotSeries(id: name, name: name, points: points)]
        )
    }

    /// Intensity, volume, or number distribution against diameter, logarithmic x.
    public static func distribution(
        name: String,
        diametersNanometers: [Double],
        percents: [Double],
        yLabel: String
    ) -> PlotModel {
        let count = min(diametersNanometers.count, percents.count)
        let points = (0..<count).map { PlotPoint(x: diametersNanometers[$0], y: percents[$0]) }
        return PlotModel(
            title: yLabel,
            xLabel: "Diameter (nm)",
            yLabel: yLabel,
            xScale: .logarithmic,
            yScale: .linear,
            series: [PlotSeries(id: name, name: name, points: points)]
        )
    }
}
