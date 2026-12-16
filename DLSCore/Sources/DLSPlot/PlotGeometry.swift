import Foundation

// Plain value types for plot geometry. They use Double rather than CGFloat/CGRect so the
// plotting maths builds and tests on Linux as well as on Apple platforms.
// Adapted from SpectrumKit Packages/SpectrumCore/Sources/SpectrumCore/Plotting/PlotGeometry.swift
// and PlotViewport.swift, with axis scales added for log axes.

/// A rectangle in view space. `y` grows downward, as in SwiftUI.
public struct PlotRect: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The rectangle spanned by two corners in any order, such as the start and the
    /// current point of a drag.
    public init(corner a: PlotPoint, corner b: PlotPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }

    public func contains(_ point: PlotPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}

/// The visible window in axis space (log10 of the value on a log axis).
public struct PlotViewport: Sendable, Hashable {
    public var x: ClosedRange<Double>
    public var y: ClosedRange<Double>

    /// A zero-width range (a flat trace, or one point) is widened so mapping never
    /// divides by zero.
    public init(x: ClosedRange<Double>, y: ClosedRange<Double>) {
        self.x = Self.nonDegenerate(x)
        self.y = Self.nonDegenerate(y)
    }

    public var xSpan: Double { x.upperBound - x.lowerBound }
    public var ySpan: Double { y.upperBound - y.lowerBound }

    /// Zooms around a fixed axis-space point, which stays at the same place on screen.
    /// A factor above 1 zooms in.
    public func zoomed(xFactor: Double = 1, yFactor: Double = 1, around anchor: PlotPoint) -> PlotViewport {
        PlotViewport(
            x: Self.scale(x, by: xFactor, around: anchor.x),
            y: Self.scale(y, by: yFactor, around: anchor.y)
        )
    }

    /// Moves the window by a distance in axis units.
    public func panned(dx: Double, dy: Double = 0) -> PlotViewport {
        PlotViewport(
            x: (x.lowerBound + dx)...(x.upperBound + dx),
            y: (y.lowerBound + dy)...(y.upperBound + dy)
        )
    }

    static func scale(_ range: ClosedRange<Double>, by factor: Double, around anchor: Double) -> ClosedRange<Double> {
        guard factor.isFinite, factor > 0, factor != 1 else { return range }
        let lower = anchor - (anchor - range.lowerBound) / factor
        let upper = anchor + (range.upperBound - anchor) / factor
        return lower...upper
    }

    static func nonDegenerate(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        guard !(range.upperBound - range.lowerBound > 0) else { return range }
        let half = max(abs(range.lowerBound) * 0.01, 0.5)
        return (range.lowerBound - half)...(range.upperBound + half)
    }
}

/// Converts between data values and view coordinates for one plot area.
public struct PlotMapping: Sendable, Hashable {
    public var viewport: PlotViewport
    /// The plot area in view coordinates (inside the axes).
    public var frame: PlotRect
    public var xScale: AxisScale
    public var yScale: AxisScale

    public init(viewport: PlotViewport, frame: PlotRect, xScale: AxisScale, yScale: AxisScale) {
        self.viewport = viewport
        self.frame = frame
        self.xScale = xScale
        self.yScale = yScale
    }

    /// Axis units per view point along x.
    public var xAxisUnitsPerPoint: Double { viewport.xSpan / max(frame.width, .leastNonzeroMagnitude) }
    /// Axis units per view point along y.
    public var yAxisUnitsPerPoint: Double { viewport.ySpan / max(frame.height, .leastNonzeroMagnitude) }

    /// View x of an axis-space x.
    public func viewX(axis x: Double) -> Double {
        frame.minX + (x - viewport.x.lowerBound) / viewport.xSpan * frame.width
    }

    /// View y of an axis-space y.
    public func viewY(axis y: Double) -> Double {
        frame.maxY - (y - viewport.y.lowerBound) / viewport.ySpan * frame.height
    }

    /// View x of a data value, or nil when it cannot be drawn on this axis.
    public func viewX(_ x: Double) -> Double? { xScale.axisValue(x).map { viewX(axis: $0) } }
    /// View y of a data value, or nil when it cannot be drawn on this axis.
    public func viewY(_ y: Double) -> Double? { yScale.axisValue(y).map { viewY(axis: $0) } }

    /// Axis-space x under a view x.
    public func axisX(_ viewX: Double) -> Double {
        viewport.x.lowerBound + (viewX - frame.minX) / max(frame.width, .leastNonzeroMagnitude) * viewport.xSpan
    }

    /// Axis-space y under a view y.
    public func axisY(_ viewY: Double) -> Double {
        viewport.y.lowerBound + (frame.maxY - viewY) / max(frame.height, .leastNonzeroMagnitude) * viewport.ySpan
    }

    /// Data x under a view x.
    public func dataX(_ viewX: Double) -> Double { xScale.dataValue(axisX(viewX)) }
    /// Data y under a view y.
    public func dataY(_ viewY: Double) -> Double { yScale.dataValue(axisY(viewY)) }

    /// The axis-space window covered by a rectangle drawn in view space, such as a zoom box.
    public func viewport(for rect: PlotRect) -> PlotViewport {
        guard frame.width > 0, frame.height > 0 else { return viewport }
        let x1 = axisX(rect.minX), x2 = axisX(rect.maxX)
        let y1 = axisY(rect.maxY), y2 = axisY(rect.minY)
        guard x1.isFinite, x2.isFinite, y1.isFinite, y2.isFinite else { return viewport }
        return PlotViewport(x: min(x1, x2)...max(x1, x2), y: min(y1, y2)...max(y1, y2))
    }

    /// The axis-space pan that keeps the content under a dragging finger or pointer.
    /// Dragging right moves the content right.
    public func panDelta(viewDX: Double, viewDY: Double) -> (dx: Double, dy: Double) {
        (-viewDX * xAxisUnitsPerPoint, viewDY * yAxisUnitsPerPoint)
    }
}
