import Foundation

/// A sort key that keeps records without the value at the end of the table in
/// both directions, as the Zetasizer Records view does: a size record has no zeta
/// potential, and reversing the ZP column should not bring a screen of blanks to
/// the top. `RecordRows.sorted(_:using:)` holds the "both directions" part;
/// `<` on its own sorts missing values last ascending.
public struct MissingLast<Value: Comparable & Sendable>: Comparable, Sendable {
    public var value: Value?

    public init(_ value: Value?) {
        self.value = value
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        switch (lhs.value, rhs.value) {
        case let (l?, r?): l < r
        case (.some, nil): true
        default: false
        }
    }
}

/// A sort key that can be missing. `RecordRows.sorted` checks it before applying
/// the column's direction.
protocol MissingValueSortKey {
    var isMissing: Bool { get }
}

extension MissingLast: MissingValueSortKey {
    var isMissing: Bool { value == nil }
}

/// One record as a row of the records table: the values each column shows and
/// sorts by, read once when the rows are built.
public struct RecordRow: Identifiable, Sendable {
    public let measurement: DLSMeasurement
    /// Position in the workspace, the order rows fall back to when sort keys tie.
    public let position: Int

    public var id: DLSMeasurement.ID { measurement.id }

    public let sample: String
    /// The record label inside its file ("REC3", a text-export row).
    public let record: String
    public let type: String
    public let measuredAt: MissingLast<Date>
    public let temperature: MissingLast<Double>
    public let zAverage: MissingLast<Double>
    public let polydispersity: MissingLast<Double>
    public let intercept: MissingLast<Double>
    public let countRate: MissingLast<Double>
    /// The first intensity peak's mean diameter.
    public let peak1: MissingLast<Double>
    public let zetaPotential: MissingLast<Double>
    public let mobility: MissingLast<Double>
    public let conductivity: MissingLast<Double>
    /// "Measured", "Average" or "Re-analysis", the Zetasizer Result Origin column.
    public let origin: String
    /// The worst quality finding's severity, -1 for a record that passes every check.
    public let quality: Int
    /// The quality findings worth showing (warnings and problems), most serious first.
    public let qualitySummary: String
    /// A sequence record's summary of its members, for its outline row (Figma 31);
    /// nil for every other row.
    public let sequence: SequenceSummary?
    /// The rows under this one in the outline (`RecordRows.outline`); nil for a row
    /// with none, so the table draws no disclosure triangle.
    public var children: [RecordRow]?

    public init(_ m: DLSMeasurement, position: Int, sequence: SequenceSummary? = nil) {
        measurement = m
        self.position = position
        sample = m.displayName
        record = m.source.record
        type = m.kind.displayName
        measuredAt = MissingLast(m.measuredAtLocal.flatMap(MeasurementTime.date(fromLocal:)))
        // A sequence has no result of its own; it sorts by where it starts.
        temperature = MissingLast(m.temperatureCelsius ?? sequence?.startTemperature)
        zAverage = MissingLast(m.size?.zAverageNanometers ?? sequence?.firstZAverage)
        polydispersity = MissingLast(m.size?.polydispersityIndex)
        intercept = MissingLast(m.size?.intercept)
        countRate = MissingLast(m.size?.meanCountRateKilocountsPerSecond)
        peak1 = MissingLast(m.size?.intensityPeaks.first?.meanNanometers)
        zetaPotential = MissingLast(m.zeta?.zetaPotentialMillivolts)
        mobility = MissingLast(m.zeta?.mobility)
        conductivity = MissingLast(m.zeta?.conductivityMilliSiemensPerCentimeter)
        origin = m.originTitle
        let findings = m.qualityFindings()
        quality = findings.map(\.severity.rawValue).max() ?? -1
        qualitySummary = findings.filter { $0.severity > .note }.map(\.title).joined(separator: "; ")
        self.sequence = sequence
        children = nil
    }
}

public enum RecordRows {
    /// A row for each record, in workspace order.
    public static func rows(_ measurements: [DLSMeasurement]) -> [RecordRow] {
        measurements.enumerated().map { RecordRow($0.element, position: $0.offset) }
    }

    /// The outline of `measurements` (`RecordOutline`): top-level rows with their
    /// children nested under them, each level sorted by `order` on its own, so a
    /// sorted outline keeps every child under its parent. A sequence record's row
    /// carries the summary of its members. Positions are workspace order.
    public static func outline(_ measurements: [DLSMeasurement], using order: [KeyPathComparator<RecordRow>] = []) -> [RecordRow] {
        let outline = RecordOutline(measurements)
        var byID: [DLSMeasurement.ID: (measurement: DLSMeasurement, position: Int)] = [:]
        for (position, m) in measurements.enumerated() { byID[m.id] = (m, position) }
        func makeRow(_ id: DLSMeasurement.ID) -> RecordRow? {
            guard let entry = byID[id] else { return nil }
            let members = outline.sequenceMembers(of: id).compactMap { byID[$0]?.measurement }
            let summary = entry.measurement.sequenceMembers != nil ? SequenceSummary(members: members) : nil
            var row = RecordRow(entry.measurement, position: entry.position, sequence: summary)
            let children = outline.children(of: id).compactMap(makeRow)
            row.children = children.isEmpty ? nil : sorted(children, using: order)
            return row
        }
        return sorted(outline.roots.compactMap(makeRow), using: order)
    }

    /// `rows` sorted by the table's sort descriptors, first descriptor first. A
    /// missing value sorts after every present one whichever way the column is
    /// sorted, and rows that tie on every descriptor keep their workspace order.
    public static func sorted(_ rows: [RecordRow], using order: [KeyPathComparator<RecordRow>]) -> [RecordRow] {
        guard !order.isEmpty else { return rows }
        return rows.sorted { a, b in
            for comparator in order {
                if let l = a[keyPath: comparator.keyPath] as? any MissingValueSortKey,
                   let r = b[keyPath: comparator.keyPath] as? any MissingValueSortKey {
                    switch (l.isMissing, r.isMissing) {
                    case (true, true): continue
                    case (true, false): return false
                    case (false, true): return true
                    case (false, false): break
                    }
                }
                switch comparator.compare(a, b) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: continue
                }
            }
            return a.position < b.position
        }
    }
}

public extension DLSMeasurement {
    /// The Zetasizer "Result Origin": how the record came to be.
    var originTitle: String {
        origin.isAverage ? "Average" : reanalysis != nil ? "Re-analysis" : "Measured"
    }
}

/// Reading the instrument's local measurement times for sorting.
public enum MeasurementTime {
    /// The wall-clock time in `text` as a date on a fixed UTC calendar, which orders
    /// times correctly without claiming a time zone the file never stored. Reads the
    /// `.dts` reader's "2026-03-06T14:50:12" and the text exports' "06 March 2026
    /// 14:50:12" or "Friday, 6 March 2026 14:50:12". nil for anything else.
    public static func date(fromLocal text: String) -> Date? {
        let text = text.trimmingCharacters(in: .whitespaces)
        var parts = DateComponents()
        let iso = #/^(\d{4})-(\d{1,2})-(\d{1,2})[T ](\d{1,2}):(\d{2})(?::(\d{2}))?/#
        let written = #/^(?:[A-Za-z]+,\s*)?(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?/#
        if let m = text.firstMatch(of: iso) {
            parts.year = Int(m.output.1)
            parts.month = Int(m.output.2)
            parts.day = Int(m.output.3)
            parts.hour = Int(m.output.4)
            parts.minute = Int(m.output.5)
            parts.second = m.output.6.flatMap { Int($0) } ?? 0
        } else if let m = text.firstMatch(of: written), let month = month(String(m.output.2)) {
            parts.day = Int(m.output.1)
            parts.month = month
            parts.year = Int(m.output.3)
            parts.hour = Int(m.output.4)
            parts.minute = Int(m.output.5)
            parts.second = m.output.6.flatMap { Int($0) } ?? 0
        } else {
            return nil
        }
        guard let month = parts.month, (1...12).contains(month),
              let day = parts.day, (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        // Calendar rolls impossible values over (31 February becomes 3 March), so
        // the date counts only if it reads back as exactly what the text said.
        guard let date = calendar.date(from: parts) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard back.year == parts.year, back.month == parts.month, back.day == parts.day,
              back.hour == parts.hour, back.minute == parts.minute, back.second == parts.second else { return nil }
        return date
    }

    /// The time for display, in the reader's locale ("20 Apr 2023 at 10:48:46" or
    /// "Apr 20, 2023 at 10:48:46 AM"), still as the instrument's wall-clock time.
    /// Text this can't read is shown as it is. A time stored in UTC (the `.zmes`
    /// reader's "2026-02-25T08:33:17Z") is shown as UTC and labelled so.
    public static func display(_ text: String, locale: Locale = .autoupdatingCurrent) -> String {
        guard let date = date(fromLocal: text) else { return text }
        var style = Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale)
        style.timeZone = TimeZone(secondsFromGMT: 0) ?? style.timeZone
        let shown = date.formatted(style)
        return text.trimmingCharacters(in: .whitespaces).hasSuffix("Z") ? "\(shown) UTC" : shown
    }

    private static func month(_ name: String) -> Int? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard name.count >= 3 else { return nil }
        return months.firstIndex(of: String(name.prefix(3)).lowercased()).map { $0 + 1 }
    }
}
