import Foundation

/// What the person has zoomed to, in axis space. Nil on an axis means automatic: x
/// shows all data, y fits the data inside the visible x range.
public struct PlotWindow: Sendable, Hashable {
    public var x: ClosedRange<Double>?
    public var y: ClosedRange<Double>?

    public init(x: ClosedRange<Double>? = nil, y: ClosedRange<Double>? = nil) {
        self.x = x
        self.y = y
    }

    public static let automatic = PlotWindow()

    public var isAutomatic: Bool { x == nil && y == nil }
}

/// Which axes a zoom gesture changes.
public enum ZoomAxes: Sendable, Hashable {
    case x, y, both
}

/// Zoom, pan and reset as pure functions of the prepared data and the current window,
/// so every platform's gestures share one tested implementation.
public enum PlotNavigator {
    /// Fraction of the y span added above and below automatic ranges.
    public static let yPadding = 0.06
    /// Smallest x span, in axis units: a twentieth of a decade on a log axis.
    public static func minimumXSpan(_ plot: PreparedPlot) -> Double {
        if plot.model.xScale == .logarithmic { return 0.05 }
        guard let full = plot.xExtent else { return 1e-9 }
        return max((full.upperBound - full.lowerBound) * 1e-4, 1e-12)
    }

    /// The x range that shows all data.
    public static func fullX(_ plot: PreparedPlot) -> ClosedRange<Double> {
        guard let extent = plot.xExtent else { return 0...1 }
        if plot.model.xScale == .logarithmic { return extent }
        let pad = (extent.upperBound - extent.lowerBound) * 0.01
        return (extent.lowerBound - pad)...(extent.upperBound + pad)
    }

    /// The automatic y range for the data inside `xRange`.
    public static func automaticY(_ plot: PreparedPlot, xRange: ClosedRange<Double>) -> ClosedRange<Double> {
        guard var extent = plot.yExtent(inAxisX: xRange) ?? plot.yExtent else { return 0...1 }
        if plot.model.yIncludesZero, plot.model.yScale == .linear {
            extent = min(extent.lowerBound, 0)...max(extent.upperBound, 0)
        }
        var span = extent.upperBound - extent.lowerBound
        if span <= 0 { span = max(abs(extent.lowerBound) * 0.1, 1) }
        let pad = span * yPadding
        // A zero baseline sits on the axis rather than floating above it.
        let lower = plot.model.yIncludesZero && extent.lowerBound == 0 ? 0 : extent.lowerBound - pad
        let upper = plot.model.yIncludesZero && extent.upperBound == 0 ? 0 : extent.upperBound + pad
        return lower...upper
    }

    /// The viewport a window resolves to.
    public static func viewport(_ plot: PreparedPlot, window: PlotWindow) -> PlotViewport {
        let x = window.x ?? fullX(plot)
        let y = window.y ?? automaticY(plot, xRange: x)
        return PlotViewport(x: x, y: y)
    }

    /// Zooms around an axis-space anchor. A factor above 1 zooms in. A y zoom on an
    /// automatic y axis turns it manual from the current range.
    public static func zoom(_ plot: PreparedPlot, window: PlotWindow, factor: Double, around anchor: PlotPoint, axes: ZoomAxes = .x) -> PlotWindow {
        let current = viewport(plot, window: window)
        var next = window
        if axes != .y {
            next.x = PlotViewport.scale(current.x, by: factor, around: anchor.x)
        }
        if axes != .x {
            next.y = PlotViewport.scale(current.y, by: factor, around: anchor.y)
        }
        return clamped(plot, next)
    }

    /// Pans by a drag distance in view points. An automatic y axis stays automatic
    /// and follows the data, so a horizontal drag never loses the curve.
    public static func pan(_ plot: PreparedPlot, window: PlotWindow, mapping: PlotMapping, viewDX: Double, viewDY: Double) -> PlotWindow {
        let delta = mapping.panDelta(viewDX: viewDX, viewDY: viewDY)
        var next = window
        let x = mapping.viewport.x
        next.x = (x.lowerBound + delta.dx)...(x.upperBound + delta.dx)
        if let y = window.y {
            next.y = (y.lowerBound + delta.dy)...(y.upperBound + delta.dy)
        }
        return clamped(plot, next, keepSpan: true)
    }

    /// The window for a zoom box drawn in view space. A box narrower than a few
    /// points on one side zooms only the other axis and leaves that side of `window`
    /// as it was (automatic stays automatic, a manual range stays put).
    public static func zoomBox(_ plot: PreparedPlot, window: PlotWindow, mapping: PlotMapping, rect: PlotRect, minimumSide: Double = 6) -> PlotWindow? {
        guard rect.width >= minimumSide || rect.height >= minimumSide else { return nil }
        let box = mapping.viewport(for: rect)
        var next = window
        if rect.width >= minimumSide { next.x = box.x }
        if rect.height >= minimumSide { next.y = box.y }
        return clamped(plot, next)
    }

    /// Keeps the x window over the data and no narrower than the minimum span. A
    /// window that covers all data returns to automatic x. A manual y window keeps
    /// a span of at least a billionth of its value, so repeated zooming can't
    /// shrink it below what doubles resolve.
    public static func clamped(_ plot: PreparedPlot, _ window: PlotWindow, keepSpan: Bool = false) -> PlotWindow {
        var window = window
        if let y = window.y {
            let mid = (y.lowerBound + y.upperBound) / 2
            let minimum = max(abs(mid) * 1e-9, 1e-12)
            if y.upperBound - y.lowerBound < minimum {
                window.y = (mid - minimum / 2)...(mid + minimum / 2)
            }
        }
        guard var x = window.x else { return window }
        let full = fullX(plot)
        let fullSpan = full.upperBound - full.lowerBound
        var span = x.upperBound - x.lowerBound
        span = min(max(span, minimumXSpan(plot)), fullSpan)
        var lower = keepSpan ? x.lowerBound : x.lowerBound + ((x.upperBound - x.lowerBound) - span) / 2
        lower = min(max(lower, full.lowerBound), full.upperBound - span)
        x = lower...(lower + span)
        var result = window
        result.x = span >= fullSpan * 0.999 ? nil : x
        return result
    }
}

/// The value of each series nearest to a hovered or tapped x.
public struct PlotReadout: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public var id: String { seriesID }
        public var seriesID: String
        public var name: String
        public var role: SeriesRole
        public var x: Double
        public var y: Double
        /// Axis-space position of the point, for drawing its marker.
        public var axisPoint: PlotPoint
    }

    /// Axis-space x the readout was taken at.
    public var axisX: Double
    /// Data x at that position.
    public var x: Double
    public var entries: [Entry]

    public init(axisX: Double, x: Double, entries: [Entry]) {
        self.axisX = axisX
        self.x = x
        self.entries = entries
    }

    /// Reads every series at an axis-space x. Series whose nearest point is further than
    /// `maximumDistance` axis units away are left out, so a curve that ends early does
    /// not report its last value across the rest of the plot.
    public static func read(_ plot: PreparedPlot, atAxisX x: Double, maximumDistance: Double = .infinity) -> PlotReadout {
        var entries: [Entry] = []
        for series in plot.series {
            guard let index = series.nearestIndex(toAxisX: x), abs(series.axisX[index] - x) <= maximumDistance else { continue }
            entries.append(Entry(
                seriesID: series.id,
                name: series.source.name,
                role: series.source.style.role,
                x: series.dataX[index],
                y: series.dataY[index],
                axisPoint: PlotPoint(x: series.axisX[index], y: series.axisY[index])
            ))
        }
        return PlotReadout(axisX: x, x: plot.model.xScale.dataValue(x), entries: entries)
    }
}

/// Share and mean of a distribution inside a selected size range.
public struct RangeSummary: Sendable, Equatable, Identifiable {
    public var id: String { seriesID }
    public var seriesID: String
    public var name: String
    /// The selected range in data units.
    public var range: ClosedRange<Double>
    /// Percent of the series' total (sum of y) inside the range.
    public var percentOfTotal: Double
    /// The y-weighted mean x inside the range (for an intensity distribution, the
    /// intensity-weighted mean size), or nil when the range holds no weight.
    public var weightedMean: Double?

    /// Summaries for every data series. Bins count when their x lies in the range.
    public static func summaries(_ plot: PlotModel, range: ClosedRange<Double>) -> [RangeSummary] {
        plot.series.filter { $0.style.role == .data }.map { summary($0, range: range) }
    }

    public static func summary(_ series: PlotSeries, range: ClosedRange<Double>) -> RangeSummary {
        var total = 0.0, inside = 0.0, moment = 0.0
        for point in series.points where point.x.isFinite && point.y.isFinite && point.y > 0 {
            total += point.y
            if range.contains(point.x) {
                inside += point.y
                moment += point.y * point.x
            }
        }
        return RangeSummary(
            seriesID: series.id,
            name: series.name,
            range: range,
            percentOfTotal: total > 0 ? inside / total * 100 : 0,
            weightedMean: inside > 0 ? moment / inside : nil
        )
    }
}
