import Foundation

/// One tick on an axis.
public struct AxisTick: Sendable, Hashable {
    /// Position in axis space (log10 of the value on a log axis).
    public var axisValue: Double
    /// The data value at the tick.
    public var value: Double
    /// Text for the label, or nil for an unlabelled minor tick.
    public var label: String?
    /// Major ticks get a grid line; minor ticks only a short mark on log axes.
    public var isMajor: Bool

    public init(axisValue: Double, value: Double, label: String?, isMajor: Bool) {
        self.axisValue = axisValue
        self.value = value
        self.label = label
        self.isMajor = isMajor
    }
}

public enum AxisTicks {
    /// Ticks for an axis-space range. `length` is the axis length in points, which
    /// sets how many labels fit (about one every `spacing` points).
    public static func ticks(for range: ClosedRange<Double>, scale: AxisScale, length: Double, spacing: Double = 64) -> [AxisTick] {
        let target = max(2, Int((length / spacing).rounded(.down)))
        switch scale {
        case .linear:
            // A short axis (a residual panel) still gets at least three labels when the
            // smaller step fits; rounding the step up can otherwise leave only one.
            var ticks = linear(range, targetCount: target)
            var count = target
            while ticks.count < 3, count < 6 {
                count += 1
                ticks = linear(range, targetCount: count)
            }
            return ticks
        case .logarithmic: return logarithmic(range, targetCount: target)
        }
    }

    /// Round-number ticks (1, 2 or 5 × 10ⁿ). Adapted from SpectrumKit
    /// Packages/SpectrumCore/Sources/SpectrumCore/Plotting/NiceTicks.swift.
    public static func linear(_ range: ClosedRange<Double>, targetCount: Int) -> [AxisTick] {
        let span = range.upperBound - range.lowerBound
        guard span > 0, span.isFinite, targetCount > 0 else { return [] }
        let step = niceStep(span / Double(targetCount))
        let first = (range.lowerBound / step).rounded(.up)
        let last = (range.upperBound / step).rounded(.down)
        // Past 2^52 consecutive indices are no longer distinct doubles (a window
        // zoomed to 1e-15 around 9), so `k + 1 == k` and a counting loop never ends.
        guard last >= first, last - first < 1000, abs(first) < 0x1p52, abs(last) < 0x1p52 else { return [] }
        let digits = max(0, -Int(log10(step).rounded(.down)))
        // Multiplying the integer index avoids drift such as 0.30000000000000004.
        return (0...Int(last - first)).map { i in
            let value = (first + Double(i)) * step
            return AxisTick(axisValue: value, value: value, label: formatLinear(value, fractionDigits: digits), isMajor: true)
        }
    }

    /// Ticks on a log axis. Each decade is a major tick with a label. When only a few
    /// decades are showing, 2 and 5 get labels too, and when less than a decade is
    /// showing the axis falls back to round linear values inside it.
    public static func logarithmic(_ range: ClosedRange<Double>, targetCount: Int) -> [AxisTick] {
        let span = range.upperBound - range.lowerBound
        guard span > 0, span.isFinite else { return [] }
        if span < 0.7 {
            // Under a decade: decade ticks would leave the axis bare.
            let lower = pow(10, range.lowerBound), upper = pow(10, range.upperBound)
            return subDecadeLogTicks(lower...upper, targetCount: targetCount)
        }
        let decadeTicks = decades(range, targetCount: targetCount, span: span)
        // Most of a decade with no power of ten inside it (200–900): label round values.
        if decadeTicks.filter({ $0.label != nil }).count < 2 {
            let lower = pow(10, range.lowerBound), upper = pow(10, range.upperBound)
            // A stride, not a closed range: a wide axis can start above the cap.
            for count in stride(from: max(targetCount, 3), through: max(targetCount, 8), by: 1) {
                let fallback = subDecadeLogTicks(lower...upper, targetCount: count)
                if fallback.count >= 2 { return fallback }
            }
        }
        return decadeTicks
    }

    /// Sub-decade linear ticks mapped to log axis space while preserving the linear
    /// step precision so labels stay unique even on tightly zoomed ranges.
    private static func subDecadeLogTicks(_ range: ClosedRange<Double>, targetCount: Int) -> [AxisTick] {
        let linearTicks = linear(range, targetCount: targetCount).filter { $0.value > 0 }
        guard !linearTicks.isEmpty else { return [] }
        let span = range.upperBound - range.lowerBound
        let step = niceStep(span / Double(max(targetCount, 1)))
        let stepExponent = Int(log10(step).rounded(.down))
        return linearTicks.map { tick in
            let label: String
            let mag = abs(tick.value)
            if mag >= 1e6 || mag < 1e-4 {
                let exp = Int(log10(mag).rounded(.down))
                let digits = max(0, min(8, exp - stepExponent))
                label = formatScientific(tick.value, fractionDigits: digits)
            } else {
                label = tick.label ?? formatCompact(tick.value)
            }
            return AxisTick(axisValue: log10(tick.value), value: tick.value, label: label, isMajor: true)
        }
    }

    private static func formatScientific(_ value: Double, fractionDigits: Int) -> String {
        guard value.isFinite else { return "–" }
        if value == 0 { return "0" }
        let sign = value < 0 ? "-" : ""
        let magnitude = abs(value)
        var exponent = Int(log10(magnitude).rounded(.down))
        var mantissa = magnitude / pow(10, Double(exponent))
        let places = max(0, min(8, fractionDigits))
        var head = String(format: "%.\(places)f", mantissa)
        if let rounded = Double(head), rounded >= 10 {
            exponent += 1
            mantissa = rounded / 10
            head = String(format: "%.\(places)f", mantissa)
        }
        if head.contains(".") {
            while head.hasSuffix("0") { head.removeLast() }
            if head.hasSuffix(".") { head.removeLast() }
        }
        return sign + head + "e" + String(exponent)
    }

    private static func decades(_ range: ClosedRange<Double>, targetCount: Int, span: Double) -> [AxisTick] {
        let firstDecade = Int(range.lowerBound.rounded(.down))
        let lastDecade = Int(range.upperBound.rounded(.up))
        guard lastDecade - firstDecade < 400 else { return [] }
        let decades = lastDecade - firstDecade
        // Label every decade, or every second or third when they would crowd.
        let labelEvery = max(1, Int((Double(decades) / Double(max(targetCount, 1))).rounded(.up)))
        let labelMidpoints = Double(targetCount) >= span * 3
        var ticks: [AxisTick] = []
        for decade in firstDecade...lastDecade {
            for mantissa in 1...9 {
                let axis = Double(decade) + log10(Double(mantissa))
                guard range.contains(axis) else { continue }
                let value = Double(mantissa) * pow(10, Double(decade))
                if mantissa == 1 {
                    let labelled = (decade - firstDecade) % labelEvery == 0
                    ticks.append(AxisTick(axisValue: axis, value: value, label: labelled ? formatCompact(value) : nil, isMajor: true))
                } else {
                    let labelled = labelMidpoints && (mantissa == 2 || mantissa == 5)
                    ticks.append(AxisTick(axisValue: axis, value: value, label: labelled ? formatCompact(value) : nil, isMajor: false))
                }
            }
        }
        return ticks
    }

    /// The smallest step of the form 1, 2 or 5 × 10ⁿ that is at least `rough`.
    public static func niceStep(_ rough: Double) -> Double {
        guard rough > 0, rough.isFinite else { return 1 }
        let magnitude = pow(10, log10(rough).rounded(.down))
        let fraction = rough / magnitude
        let nice: Double
        if fraction <= 1 { nice = 1 }
        else if fraction <= 2 { nice = 2 }
        else if fraction <= 5 { nice = 5 }
        else { nice = 10 }
        return nice * magnitude
    }

    static func formatLinear(_ value: Double, fractionDigits: Int) -> String {
        let clean = abs(value) < 1e-12 ? 0 : value
        if abs(clean) >= 1e6 || (clean != 0 && abs(clean) < 1e-4) {
            return formatCompact(clean)
        }
        return String(format: "%.\(min(fractionDigits, 8))f", clean)
    }

    /// Short labels for log axes: 1, 10, 100, 1k, 10k, 1M; 0.1, 0.01, 1e-4.
    public static func formatCompact(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        if value == 0 { return "0" }
        let magnitude = abs(value)
        let sign = value < 0 ? "-" : ""
        let suffixes: [(Double, String)] = [(1e9, "G"), (1e6, "M"), (1e3, "k")]
        for (index, (factor, suffix)) in suffixes.enumerated() where magnitude >= factor {
            let scaled = trimmed(magnitude / factor)
            if let rounded = Double(scaled), rounded >= 1000, index > 0 {
                return sign + trimmed(rounded / 1000) + suffixes[index - 1].1
            }
            return sign + scaled + suffix
        }
        if magnitude >= 1e-3 { return sign + trimmed(magnitude) }
        var exponent = Int(log10(magnitude).rounded(.down))
        var mantissa = magnitude / pow(10, Double(exponent))
        var head = abs(mantissa - 1) < 1e-9 ? "1" : trimmed(mantissa)
        if let rounded = Double(head), rounded >= 10 {
            exponent += 1
            mantissa = rounded / 10
            head = abs(mantissa - 1) < 1e-9 ? "1" : trimmed(mantissa)
        }
        return sign + head + "e" + String(exponent)
    }

    /// Up to three significant decimals with trailing zeros removed.
    static func trimmed(_ value: Double) -> String {
        var text = String(format: value >= 100 ? "%.0f" : value >= 10 ? "%.1f" : value >= 1 ? "%.2f" : "%.3f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }
}
