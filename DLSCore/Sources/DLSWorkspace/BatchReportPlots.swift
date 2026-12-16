internal import DLSPlot
import Foundation

// The plots of a batch report: each record's result against the reviewed mean,
// and the curves behind the results (correlograms, size or zeta distributions).
// `BatchReport.Plot` is plain data, carried by the JSON; `ReportPlotDrawing` lays
// one out as lines, marks and labels that the HTML (SVG) and the PDF both draw,
// so the two never disagree. docs/batch-report.md.

public extension BatchReport {
    /// One plot of a set. Records are numbered by their row in the set's Records
    /// table, so a plot never needs a name and redaction has nothing to replace.
    struct Plot: Sendable, Hashable, Codable {
        /// "result", "correlograms", "intensity" or "zeta-distribution".
        public var id: String
        public var title: String
        public var caption: String
        public var x: Axis
        public var y: Axis
        public var series: [Series]
        /// The reviewed mean ± SD across the plot, on the result plot.
        public var band: Band?

        public struct Axis: Sendable, Hashable, Codable {
            public var label: String
            public var logarithmic: Bool
            public var lower: Double
            public var upper: Double
            /// Category labels at 1, 2, 3, … instead of numeric ticks (the result plot).
            public var categories: [String]?
        }

        public struct Series: Sendable, Hashable, Codable {
            /// The record's row in the Records table, from 1.
            public var record: Int
            public var counted: Bool
            /// "line" draws a curve through the points; "points" draws one mark per point.
            public var style: String
            public var x: [Double]
            public var y: [Double]
        }

        public struct Band: Sendable, Hashable, Codable {
            public var mean: Double
            public var lower: Double
            public var upper: Double
            public var label: String
        }
    }
}

extension BatchReport {
    /// The plots of one set, built from the set's records in table order.
    /// Duplicates add nothing a plot would show, so they are left out of the curves.
    static func plots(for set: SampleSet, group: BatchReviewGroup, workspace: Workspace) -> [Plot] {
        var plots: [Plot] = []
        if let plot = resultPlot(set) { plots.append(plot) }
        // Numbered by the row in the Records table.
        let rowNumbers = Dictionary(set.records.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { first, _ in first })
        let rows: [(number: Int, counted: Bool, measurement: DLSMeasurement)] = group.members.compactMap { member in
            if case .duplicate = member.inclusion { return nil }
            guard let m = workspace[id: member.id], let number = rowNumbers[m.id.uuidString] else { return nil }
            return (number, member.inclusion.isCounted, m)
        }
        switch group.kind {
        case .size:
            if let plot = correlogramPlot(rows) { plots.append(plot) }
            if let plot = intensityPlot(rows) { plots.append(plot) }
        case .zeta:
            if let plot = zetaDistributionPlot(rows) { plots.append(plot) }
        case .other:
            break
        }
        return plots
    }

    /// Each record's main value (Z-average or zeta potential), counted or not, with
    /// the reviewed mean ± SD.
    static func resultPlot(_ set: SampleSet) -> Plot? {
        guard let statistic = set.result ?? set.measuredResult else { return nil }
        var points: [(Int, Bool, Double)] = []
        for (index, record) in set.records.enumerated() {
            guard let value = record.values.first(where: { $0.quantity == statistic.quantity })?.value, value.isFinite else { continue }
            points.append((index + 1, record.counted, value))
        }
        guard !points.isEmpty else { return nil }
        var band: Plot.Band?
        if let result = set.result, result.mean.isFinite {
            let sd = result.standardDeviation.flatMap { $0.isFinite ? $0 : nil } ?? 0
            band = Plot.Band(mean: result.mean, lower: result.mean - sd, upper: result.mean + sd,
                             label: sd > 0 ? "Reviewed mean ± SD" : "Reviewed value")
        }
        var values = points.map(\.2)
        if let band { values += [band.lower, band.upper] }
        let range = paddedRange(values.min()!, values.max()!)
        let unit = statistic.unit.isEmpty ? "" : " (\(statistic.unit))"
        let counted = points.filter(\.1)
        let others = points.filter { !$0.1 }
        var series: [Plot.Series] = []
        if !counted.isEmpty {
            series.append(Plot.Series(record: 0, counted: true, style: "points", x: counted.map { Double($0.0) }, y: counted.map(\.2)))
        }
        if !others.isEmpty {
            series.append(Plot.Series(record: 0, counted: false, style: "points", x: others.map { Double($0.0) }, y: others.map(\.2)))
        }
        return Plot(
            id: "result", title: "\(statistic.quantity) per record",
            caption: "Each measured record's stored value at its row in the Records table. Filled marks are counted, open marks are not. "
                + (band.map { $0.label == "Reviewed value" ? "The line is the reviewed value." : "The line and shaded band are the reviewed mean ± SD." } ?? "No record is counted, so there is no reviewed mean."),
            x: Plot.Axis(label: "Record", logarithmic: false, lower: 0.5, upper: Double(set.records.count) + 0.5,
                         categories: set.records.indices.map { String($0 + 1) }),
            y: Plot.Axis(label: statistic.quantity + unit, logarithmic: false, lower: range.lowerBound, upper: range.upperBound),
            series: series, band: band
        )
    }

    static func correlogramPlot(_ rows: [(number: Int, counted: Bool, measurement: DLSMeasurement)]) -> Plot? {
        var series: [Plot.Series] = []
        for row in rows {
            guard let c = row.measurement.correlogram, c.isValidated else { continue }
            let pairs = zip(c.lagMicroseconds, c.values).filter { $0.0 > 0 && $0.0.isFinite && $0.1.isFinite }
            guard pairs.count >= 2 else { continue }
            let kept = thinned(pairs)
            series.append(Plot.Series(record: row.number, counted: row.counted, style: "line", x: kept.map(\.0), y: kept.map(\.1)))
        }
        guard !series.isEmpty else { return nil }
        let xs = series.flatMap(\.x), ys = series.flatMap(\.y)
        let y = paddedRange(min(0, ys.min()!), ys.max()!)
        return Plot(
            id: "correlograms", title: "Correlograms",
            caption: "The stored intensity autocorrelation of each measured record. Solid curves are counted records, dashed curves are not. The number above each curve is its row in the Records table.",
            x: Plot.Axis(label: "Lag time (µs)", logarithmic: true, lower: xs.min()!, upper: xs.max()!),
            y: Plot.Axis(label: "g2 − 1", logarithmic: false, lower: y.lowerBound, upper: y.upperBound),
            series: series
        )
    }

    static func intensityPlot(_ rows: [(number: Int, counted: Bool, measurement: DLSMeasurement)]) -> Plot? {
        var series: [Plot.Series] = []
        for row in rows {
            guard let d = row.measurement.distribution, let intensity = d.intensityPercent else { continue }
            let pairs = zip(d.diametersNanometers, intensity).filter { $0.0 > 0 && $0.0.isFinite && $0.1.isFinite }
            guard pairs.count >= 2 else { continue }
            let kept = thinned(pairs)
            series.append(Plot.Series(record: row.number, counted: row.counted, style: "line", x: kept.map(\.0), y: kept.map(\.1)))
        }
        guard !series.isEmpty else { return nil }
        let xs = series.flatMap(\.x), ys = series.flatMap(\.y)
        return Plot(
            id: "intensity", title: "Intensity size distributions",
            caption: "The stored intensity-weighted distribution of each measured record. Solid curves are counted records, dashed curves are not. The number above each curve is its row in the Records table.",
            x: Plot.Axis(label: "Size (d.nm)", logarithmic: true, lower: xs.min()!, upper: xs.max()!),
            y: Plot.Axis(label: "Intensity (%)", logarithmic: false, lower: 0, upper: paddedRange(0, ys.max()!).upperBound),
            series: series
        )
    }

    static func zetaDistributionPlot(_ rows: [(number: Int, counted: Bool, measurement: DLSMeasurement)]) -> Plot? {
        var series: [Plot.Series] = []
        var units: Set<String> = []
        for row in rows {
            guard let d = row.measurement.zeta?.distribution else { continue }
            let pairs = zip(d.zetaPotentialsMillivolts, d.intensities).filter { $0.0.isFinite && $0.1.isFinite }
            guard pairs.count >= 2 else { continue }
            units.insert(d.intensityUnit ?? "")
            let kept = thinned(pairs)
            series.append(Plot.Series(record: row.number, counted: row.counted, style: "line", x: kept.map(\.0), y: kept.map(\.1)))
        }
        guard !series.isEmpty else { return nil }
        let xs = series.flatMap(\.x), ys = series.flatMap(\.y)
        let x = paddedRange(xs.min()!, xs.max()!, fraction: 0)
        // Records whose files give different units (or none) are not on one scale.
        let unit = units.count == 1 ? units.first!.isEmpty ? " (relative)" : " (\(units.first!))" : " (units differ)"
        return Plot(
            id: "zeta-distribution", title: "Zeta potential distributions",
            caption: "The stored zeta potential distribution of each measured record. Solid curves are counted records, dashed curves are not. The number above each curve is its row in the Records table."
                + (units.count > 1 ? " The files give the intensity in different units, so heights do not compare between records." : ""),
            x: Plot.Axis(label: "Zeta potential (mV)", logarithmic: false, lower: x.lowerBound, upper: x.upperBound),
            y: Plot.Axis(label: "Intensity" + unit, logarithmic: false, lower: min(0, ys.min()!), upper: paddedRange(0, ys.max()!).upperBound),
            series: series
        )
    }

    /// Every point of a short curve; an even selection of a long one, so a page of
    /// many records stays small. Keeps the first and last points.
    static func thinned(_ pairs: [(Double, Double)], limit: Int = 240) -> [(Double, Double)] {
        guard pairs.count > limit else { return pairs }
        let step = Double(pairs.count - 1) / Double(limit - 1)
        return (0..<limit).map { pairs[Int((Double($0) * step).rounded())] }
    }

    /// A range around `low...high` with a margin, never empty.
    static func paddedRange(_ low: Double, _ high: Double, fraction: Double = 0.08) -> ClosedRange<Double> {
        if high > low {
            let pad = (high - low) * fraction
            return (low - pad)...(high + pad)
        }
        let pad = abs(low) > 0 ? abs(low) * 0.05 : 1
        return (low - pad)...(high + pad)
    }
}

// MARK: Drawing

/// A plot laid out in a box: grid, axes, tick labels, curves and marks, in
/// points with y growing downwards. Grayscale only, so a print loses nothing;
/// `ink` is 0 for the text colour and rises towards the background.
struct ReportPlotDrawing {
    enum Anchor { case start, middle, end }

    struct Line {
        var points: [(Double, Double)]
        var width: Double
        var ink: Double
        var dashed: Bool
    }

    struct Mark {
        var x: Double
        var y: Double
        var radius: Double
        var filled: Bool
    }

    struct Label {
        var x: Double
        var y: Double
        var text: String
        var size: Double
        var anchor: Anchor
        /// Rotated a quarter turn anticlockwise (the y axis title).
        var vertical: Bool = false
    }

    struct Rect {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var ink: Double
    }

    var width: Double
    var height: Double
    var fills: [Rect] = []
    var lines: [Line] = []
    var marks: [Mark] = []
    var labels: [Label] = []

    /// `textScale` enlarges labels and the margins they need: the HTML draws in a
    /// smaller box that a phone shrinks less, with larger text.
    init(_ plot: BatchReport.Plot, width: Double, height: Double, textScale k: Double = 1) {
        self.width = width
        self.height = height
        let left = 50.0 * k + 8, right = 12.0, top = 10.0, bottom = 34.0 * k + 6
        let frame = (x: left, y: top, w: max(10, width - left - right), h: max(10, height - top - bottom))

        func axisValue(_ v: Double, _ axis: BatchReport.Plot.Axis) -> Double? {
            guard axis.logarithmic else { return v }
            return v > 0 ? log10(v) : nil
        }
        func range(_ axis: BatchReport.Plot.Axis) -> ClosedRange<Double> {
            let lo = axisValue(axis.lower, axis) ?? 0, hi = axisValue(axis.upper, axis) ?? 1
            return hi > lo ? lo...hi : (lo - 0.5)...(lo + 0.5)
        }
        let xr = range(plot.x), yr = range(plot.y)
        func px(_ a: Double) -> Double { frame.x + (a - xr.lowerBound) / (xr.upperBound - xr.lowerBound) * frame.w }
        func py(_ a: Double) -> Double { frame.y + frame.h - (a - yr.lowerBound) / (yr.upperBound - yr.lowerBound) * frame.h }

        // Band behind everything.
        if let band = plot.band {
            let top = py(min(max(band.upper, yr.lowerBound), yr.upperBound))
            let bottom = py(min(max(band.lower, yr.lowerBound), yr.upperBound))
            if bottom - top > 0.5 {
                fills.append(Rect(x: frame.x, y: top, width: frame.w, height: bottom - top, ink: 0.92))
            }
        }

        // Grid and tick labels.
        let yTicks = AxisTicks.ticks(for: yr, scale: .linear, length: frame.h, spacing: 36 * k).filter(\.isMajor)
        for tick in yTicks where yr.contains(tick.axisValue) {
            let y = py(tick.axisValue)
            lines.append(Line(points: [(frame.x, y), (frame.x + frame.w, y)], width: 0.5, ink: 0.85, dashed: false))
            if let label = tick.label { labels.append(Label(x: frame.x - 5, y: y + 3 * k, text: label, size: 8 * k, anchor: .end)) }
        }
        if let categories = plot.x.categories {
            // Label every category when they fit, else every few.
            let every = max(1, Int((Double(categories.count) * 18 * k / frame.w).rounded(.up)))
            for (index, text) in categories.enumerated() where index % every == 0 {
                labels.append(Label(x: px(Double(index + 1)), y: frame.y + frame.h + 12 * k, text: text, size: 8 * k, anchor: .middle))
            }
        } else {
            let scale: AxisScale = plot.x.logarithmic ? .logarithmic : .linear
            for tick in AxisTicks.ticks(for: xr, scale: scale, length: frame.w, spacing: 56 * k) where xr.contains(tick.axisValue) {
                let x = px(tick.axisValue)
                if tick.isMajor {
                    lines.append(Line(points: [(x, frame.y), (x, frame.y + frame.h)], width: 0.5, ink: 0.85, dashed: false))
                } else {
                    lines.append(Line(points: [(x, frame.y + frame.h), (x, frame.y + frame.h - 3)], width: 0.5, ink: 0.5, dashed: false))
                }
                if let label = tick.label { labels.append(Label(x: x, y: frame.y + frame.h + 12 * k, text: label, size: 8 * k, anchor: .middle)) }
            }
        }
        // Frame.
        let corners = [(frame.x, frame.y), (frame.x + frame.w, frame.y), (frame.x + frame.w, frame.y + frame.h), (frame.x, frame.y + frame.h), (frame.x, frame.y)]
        lines.append(Line(points: corners, width: 0.75, ink: 0.4, dashed: false))
        labels.append(Label(x: frame.x + frame.w / 2, y: height - 6, text: plot.x.label, size: 9 * k, anchor: .middle))
        labels.append(Label(x: 12 * k, y: frame.y + frame.h / 2, text: plot.y.label, size: 9 * k, anchor: .middle, vertical: true))

        if let band = plot.band, yr.contains(band.mean) {
            let y = py(band.mean)
            lines.append(Line(points: [(frame.x, y), (frame.x + frame.w, y)], width: 1, ink: 0.3, dashed: false))
        }

        var recordLabels: [(Double, Double, Int)] = []
        // Not counted first, so counted curves sit on top.
        for series in plot.series.sorted(by: { !$0.counted && $1.counted }) {
            var points: [(Double, Double)] = []
            for (x, y) in zip(series.x, series.y) {
                guard let ax = axisValue(x, plot.x), let ay = axisValue(y, plot.y) else { continue }
                points.append((px(ax), py(min(max(ay, yr.lowerBound), yr.upperBound))))
            }
            if series.style == "points" {
                marks += points.map { Mark(x: $0.0, y: $0.1, radius: 3.2, filled: series.counted) }
            } else if points.count >= 2 {
                lines.append(Line(points: points, width: series.counted ? 1.1 : 0.9, ink: series.counted ? 0 : 0.45, dashed: !series.counted))
                if series.record > 0, let peak = points.min(by: { $0.1 < $1.1 }) {
                    recordLabels.append((peak.0, peak.1, series.record))
                }
            }
        }
        // Each curve's row number from the Records table, just above its highest
        // point, moved up past labels already placed so the numbers stay readable.
        var placed: [(Double, Double)] = []
        let size = 7 * k, gap = 8 * k
        for (x, peakY, number) in recordLabels.sorted(by: { $0.2 < $1.2 }) {
            var y = max(frame.y + size, peakY - 3)
            while placed.contains(where: { abs($0.0 - x) < gap * 1.5 && abs($0.1 - y) < gap }), y - gap >= frame.y + size {
                y -= gap
            }
            placed.append((x, y))
            labels.append(Label(x: x, y: y, text: String(number), size: size, anchor: .middle))
        }
    }

    /// The plot as inline SVG for the HTML page. It draws in `currentColor`, so it
    /// follows the page's light or dark appearance and prints in grayscale.
    func svg(title: String) -> String {
        func n(_ v: Double) -> String { String(format: "%.1f", v) }
        func opacity(_ ink: Double) -> String { String(format: "%.2f", max(0.08, 1 - ink)) }
        var s = "<svg class=\"plot\" viewBox=\"0 0 \(n(width)) \(n(height))\" role=\"img\" aria-label=\"\(HTMLWriter.escape(title))\">"
        for r in fills {
            s += "<rect x=\"\(n(r.x))\" y=\"\(n(r.y))\" width=\"\(n(r.width))\" height=\"\(n(r.height))\" fill=\"currentColor\" fill-opacity=\"\(opacity(r.ink))\"/>"
        }
        for line in lines {
            let d = line.points.map { "\(n($0.0)),\(n($0.1))" }.joined(separator: " ")
            s += "<polyline points=\"\(d)\" fill=\"none\" stroke=\"currentColor\" stroke-opacity=\"\(opacity(line.ink))\" stroke-width=\"\(n(line.width))\""
            s += line.dashed ? " stroke-dasharray=\"4 3\"/>" : "/>"
        }
        for m in marks {
            s += "<circle cx=\"\(n(m.x))\" cy=\"\(n(m.y))\" r=\"\(n(m.radius))\" stroke=\"currentColor\" stroke-width=\"1\" fill=\"\(m.filled ? "currentColor" : "none")\"/>"
        }
        for l in labels {
            let anchor = switch l.anchor { case .start: "start"; case .middle: "middle"; case .end: "end" }
            let transform = l.vertical ? " transform=\"rotate(-90 \(n(l.x)) \(n(l.y)))\"" : ""
            s += "<text x=\"\(n(l.x))\" y=\"\(n(l.y))\" font-size=\"\(n(l.size))\" text-anchor=\"\(anchor)\" fill=\"currentColor\"\(transform)>\(HTMLWriter.escape(l.text))</text>"
        }
        return s + "</svg>"
    }
}
