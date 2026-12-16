import Foundation

/// A series converted to axis space once, so drawing, hover readouts and zooming do
/// not take logarithms of every point on every frame. Points that cannot be drawn on
/// the axes (zero or negative on a log axis, NaN) are dropped here.
public struct PreparedSeries: Sendable, Equatable, Identifiable {
    public var id: String { source.id }
    public let source: PlotSeries
    /// Axis-space x of each drawable point.
    public let axisX: [Double]
    /// Axis-space y of each drawable point.
    public let axisY: [Double]
    /// Data-space x and y of the same points, for readouts.
    public let dataX: [Double]
    public let dataY: [Double]
    /// Whether axisX is sorted ascending, which allows binary search.
    public let isAscending: Bool
    /// Monotone cubic tangents (axis space) when this series is drawn as a smooth curve:
    /// a sorted, sparse data line. Nil means straight segments.
    public let smoothTangents: [Double]?

    public init(_ series: PlotSeries, xScale: AxisScale, yScale: AxisScale) {
        var ax: [Double] = [], ay: [Double] = [], dx: [Double] = [], dy: [Double] = []
        ax.reserveCapacity(series.points.count)
        ay.reserveCapacity(series.points.count)
        dx.reserveCapacity(series.points.count)
        dy.reserveCapacity(series.points.count)
        var ascending = true
        for point in series.points {
            guard let x = xScale.axisValue(point.x), let y = yScale.axisValue(point.y) else { continue }
            if let last = ax.last, x < last { ascending = false }
            ax.append(x); ay.append(y); dx.append(point.x); dy.append(point.y)
        }
        source = series
        axisX = ax
        axisY = ay
        dataX = dx
        dataY = dy
        isAscending = ascending
        let smooth = series.style.mark == .line && series.style.role == .data && ascending && !series.style.straightSegments
            && ax.count > 2 && ax.count <= MonotoneCubic.maximumPointCount
        smoothTangents = smooth ? MonotoneCubic.tangents(x: ax, y: ay) : nil
    }

    public var isEmpty: Bool { axisX.isEmpty }

    /// Index of the point nearest to an axis-space x.
    public func nearestIndex(toAxisX x: Double) -> Int? {
        guard !axisX.isEmpty else { return nil }
        if isAscending {
            var low = 0, high = axisX.count
            while low < high {
                let mid = (low + high) / 2
                if axisX[mid] < x { low = mid + 1 } else { high = mid }
            }
            if low == 0 { return 0 }
            if low == axisX.count { return axisX.count - 1 }
            return abs(axisX[low] - x) < abs(axisX[low - 1] - x) ? low : low - 1
        }
        var best = 0
        for i in axisX.indices where abs(axisX[i] - x) < abs(axisX[best] - x) { best = i }
        return best
    }
}

/// A whole plot model in axis space, plus its data extent.
public struct PreparedPlot: Sendable, Equatable {
    public let model: PlotModel
    public let series: [PreparedSeries]
    /// Axis-space extent of every drawable point, or nil when nothing can be drawn.
    public let xExtent: ClosedRange<Double>?
    public let yExtent: ClosedRange<Double>?

    /// `sharedXExtent` makes this plot's full x range another's, so a residual panel
    /// under a correlogram lines up with it even where the fit covers fewer lags.
    public init(_ model: PlotModel, sharedXExtent: ClosedRange<Double>? = nil) {
        self.model = model
        series = model.series.map { PreparedSeries($0, xScale: model.xScale, yScale: model.yScale) }
        xExtent = sharedXExtent ?? Self.xExtent(of: series)
        yExtent = Self.extent(series.flatMap(\.axisY))
    }

    public static let empty = PreparedPlot(PlotModel(title: "", xLabel: "", yLabel: "", xScale: .linear, yScale: .linear, series: []))

    public var isEmpty: Bool { xExtent == nil }

    /// The palette slot for each series: data series count up from 0 in order; fits
    /// and references take their explicit index or none (primary color).
    public var colorSlots: [String: Int?] {
        var next = 0
        var slots: [String: Int?] = [:]
        for item in model.series {
            if let index = item.style.colorIndex {
                slots[item.id] = index
            } else if item.style.role == .data {
                slots[item.id] = next
                next += 1
            } else {
                slots[item.id] = .some(nil)
            }
        }
        return slots
    }

    /// Axis-space y extent of the points whose x lies in `xRange`.
    public func yExtent(inAxisX xRange: ClosedRange<Double>) -> ClosedRange<Double>? {
        var low = Double.infinity, high = -Double.infinity
        func include(_ y: Double) {
            low = min(low, y)
            high = max(high, y)
        }
        for item in series {
            guard item.isAscending else {
                for i in item.axisX.indices where xRange.contains(item.axisX[i]) { include(item.axisY[i]) }
                continue
            }
            // Sorted series (nearly all) search for the visible run instead of scanning.
            let inside = Self.insideRange(item.axisX, xRange)
            for i in inside { include(item.axisY[i]) }
            // Marks reach past the samples inside the window. A line crosses each edge
            // between the samples either side; a bar spans midpoint to midpoint, so the
            // bar beside an edge shows when its half reaches into the window. This matters
            // most when zoomed between two bins, where no sample lies inside at all.
            let x = item.axisX, y = item.axisY
            let mark = item.source.style.mark
            guard mark != .points else { continue }
            if mark == .bars, x.count > 1 {
                let firstHalf = (x[1] - x[0]) / 2
                if xRange.upperBound > x[0] - firstHalf && xRange.lowerBound < x[0] {
                    include(y[0])
                }
                let lastIndex = x.count - 1
                let lastHalf = (x[lastIndex] - x[lastIndex - 1]) / 2
                if xRange.lowerBound < x[lastIndex] + lastHalf && xRange.upperBound > x[lastIndex] {
                    include(y[lastIndex])
                }
            }
            for edge in [xRange.lowerBound, xRange.upperBound] {
                let right = Self.insideRange(x, edge...Double.infinity).lowerBound
                guard right > 0, right < x.count, x[right] > x[right - 1] else { continue }
                if mark == .bars {
                    // Same edges as the renderer's bars.
                    let middle = (x[right - 1] + x[right]) / 2
                    if xRange.lowerBound < middle { include(y[right - 1]) }
                    if xRange.upperBound > middle { include(y[right]) }
                } else if let tangents = item.smoothTangents {
                    // Monotone segments: the drawn curve's extremes in the window are its
                    // values at the edges and at the samples inside.
                    include(MonotoneCubic.value(at: edge, segment: right - 1, x: x, y: y, tangents: tangents))
                } else {
                    let t = (edge - x[right - 1]) / (x[right] - x[right - 1])
                    include(y[right - 1] + t * (y[right] - y[right - 1]))
                }
            }
        }
        return low <= high ? low...high : nil
    }

    static func insideRange(_ x: [Double], _ range: ClosedRange<Double>) -> Range<Int> {
        func first(_ predicate: (Double) -> Bool) -> Int {
            var low = 0, high = x.count
            while low < high {
                let mid = (low + high) / 2
                if predicate(x[mid]) { high = mid } else { low = mid + 1 }
            }
            return low
        }
        let start = first { $0 >= range.lowerBound }
        return start..<max(start, first { $0 > range.upperBound })
    }

    /// The x extent of every point, widened for bar series to their outer bin edges:
    /// `drawBars` spans half the neighbouring spacing beyond the first and last centre.
    static func xExtent(of series: [PreparedSeries]) -> ClosedRange<Double>? {
        guard var extent = extent(series.flatMap(\.axisX)) else { return nil }
        for item in series where item.source.style.mark == .bars && item.isAscending && item.axisX.count > 1 {
            let x = item.axisX, n = x.count
            extent = min(extent.lowerBound, x[0] - (x[1] - x[0]) / 2)...max(extent.upperBound, x[n - 1] + (x[n - 1] - x[n - 2]) / 2)
        }
        return extent
    }

    static func extent(_ values: [Double]) -> ClosedRange<Double>? {
        guard let low = values.min(), let high = values.max() else { return nil }
        return low...high
    }
}
