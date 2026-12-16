import Foundation

/// Monotone cubic Hermite interpolation (Fritsch–Carlson): smooth through sparse
/// binned data such as 70 size bins, without overshoot, so a distribution never dips
/// below zero between bins. The renderer draws with these tangents and automatic y
/// scaling evaluates the same curve, so a deep zoom never clips what is drawn.
///
/// The curve is invariant under scaling each axis, so tangents computed in axis space
/// draw the same curve in view space.
public enum MonotoneCubic {
    /// Series with more points than this are drawn as straight segments: past it the
    /// segments are shorter than a pixel or two and smoothing buys nothing.
    public static let maximumPointCount = 512

    /// The slope at each point (dy/dx), limited so every segment stays monotone.
    public static func tangents(x: [Double], y: [Double]) -> [Double] {
        let n = min(x.count, y.count)
        guard n > 1 else { return Array(repeating: 0, count: n) }
        var slopes = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = x[i + 1] - x[i]
            slopes[i] = dx == 0 ? 0 : (y[i + 1] - y[i]) / dx
        }
        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                tangents[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
            }
        }
        for i in 0..<(n - 1) where slopes[i] == 0 {
            tangents[i] = 0
            tangents[i + 1] = 0
        }
        for i in 0..<(n - 1) where slopes[i] != 0 {
            let a = tangents[i] / slopes[i], b = tangents[i + 1] / slopes[i]
            let h = a * a + b * b
            if h > 9 {
                let t = 3 / h.squareRoot()
                tangents[i] = t * a * slopes[i]
                tangents[i + 1] = t * b * slopes[i]
            }
        }
        return tangents
    }

    /// The curve's value at `t` inside segment `i` (between x[i] and x[i + 1]).
    public static func value(at t: Double, segment i: Int, x: [Double], y: [Double], tangents: [Double]) -> Double {
        let h = x[i + 1] - x[i]
        guard h > 0 else { return y[i] }
        let s = (t - x[i]) / h
        let s2 = s * s, s3 = s2 * s
        return (2 * s3 - 3 * s2 + 1) * y[i] + (s3 - 2 * s2 + s) * h * tangents[i]
            + (-2 * s3 + 3 * s2) * y[i + 1] + (s3 - s2) * h * tangents[i + 1]
    }
}
