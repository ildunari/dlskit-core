import Foundation

// Plots work in "axis space": the data value itself on a linear axis, log10 of it on a
// logarithmic one. Zoom, pan, ticks and decimation all run in axis space, so a log axis
// zooms by the same fraction of a decade wherever it is, and the same straight-line
// maths serves both kinds of axis.

extension AxisScale {
    /// The axis-space position of a data value, or nil when the value cannot be drawn
    /// on this axis (zero, a negative value or NaN on a log axis; NaN or infinity anywhere).
    public func axisValue(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        switch self {
        case .linear:
            return value
        case .logarithmic:
            guard value > 0 else { return nil }
            return log10(value)
        }
    }

    /// The data value at an axis-space position.
    public func dataValue(_ axis: Double) -> Double {
        switch self {
        case .linear: return axis
        case .logarithmic: return pow(10, axis)
        }
    }

    /// The axis-space range of a data range, or nil when either end cannot be drawn.
    public func axisRange(_ range: ClosedRange<Double>) -> ClosedRange<Double>? {
        guard let lower = axisValue(range.lowerBound), let upper = axisValue(range.upperBound) else { return nil }
        return min(lower, upper)...max(lower, upper)
    }

    /// The data range of an axis-space range.
    public func dataRange(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        dataValue(range.lowerBound)...dataValue(range.upperBound)
    }
}
