import Foundation

/// Reduces a trace to at most four points per pixel column before drawing.
///
/// Adapted from SpectrumKit Packages/SpectrumCore/Sources/SpectrumCore/Plotting/MinMaxDecimator.swift,
/// working on axis-space arrays so it serves log axes too. For each column it keeps the
/// first, lowest, highest and last point (the "M4" scheme) in their original order. A
/// line through those points covers the same pixels as a line through every point, so
/// spikes never disappear, and a 100 000-point trace draws as fast as a short one.
public enum MinMaxDecimator {
    /// Indices of the points to draw for the visible axis-space `xRange`, spread over
    /// `columns` pixel columns. One point outside each edge is kept so lines run to the
    /// edge. Few points come back unchanged.
    public static func indices(axisX x: [Double], axisY y: [Double], ascending: Bool, xRange: ClosedRange<Double>, columns: Int) -> [Int] {
        let count = min(x.count, y.count)
        guard count > 0 else { return [] }
        let visible = ascending ? visibleRange(x, count: count, xRange: xRange) : 0..<count
        guard !visible.isEmpty else { return [] }
        let span = xRange.upperBound - xRange.lowerBound
        if !ascending || columns <= 0 || span <= 0 || visible.count <= columns * 4 {
            return Array(visible)
        }
        var result: [Int] = []
        result.reserveCapacity(columns * 4 + 8)
        let scale = Double(columns) / span
        var bucket = Int.min
        var first = 0, last = 0, low = 0, high = 0

        func flush() {
            // Sorted with a five-compare network, since this runs per column per frame.
            var a = first, b = low, c = high, d = last
            if a > b { swap(&a, &b) }
            if c > d { swap(&c, &d) }
            if a > c { swap(&a, &c) }
            if b > d { swap(&b, &d) }
            if b > c { swap(&b, &c) }
            result.append(a)
            if b != a { result.append(b) }
            if c != b { result.append(c) }
            if d != c { result.append(d) }
        }

        for i in visible {
            let raw = ((x[i] - xRange.lowerBound) * scale).rounded(.down)
            let column = Int(min(max(raw, -1), Double(columns)))
            if column != bucket {
                if bucket != Int.min { flush() }
                bucket = column
                first = i; last = i; low = i; high = i
            } else {
                last = i
                if y[i] < y[low] { low = i }
                if y[i] > y[high] { high = i }
            }
        }
        flush()
        return result
    }

    static func visibleRange(_ x: [Double], count: Int, xRange: ClosedRange<Double>) -> Range<Int> {
        let start = firstIndex(x, count: count) { $0 >= xRange.lowerBound }
        let end = firstIndex(x, count: count) { $0 > xRange.upperBound }
        return max(start - 1, 0)..<min(end + 1, count)
    }

    private static func firstIndex(_ x: [Double], count: Int, where predicate: (Double) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if predicate(x[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
