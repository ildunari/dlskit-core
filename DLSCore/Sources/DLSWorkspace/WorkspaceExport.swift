import Foundation

/// What can be exported from a selection of measurements.
public enum ExportKind: String, Sendable, Hashable, CaseIterable, Identifiable {
    /// One row per record: sample, type, temperature and stored results.
    case resultsCSV
    /// `resultsCSV` with tabs between the cells, which spreadsheets paste as rows
    /// and columns (manual p. 9-15: records drag out as TSV or CSV).
    case resultsTSV
    /// Long format: one row per record and diameter, with every weighting.
    case distributionsCSV
    /// Long format: one row per record and lag time.
    case correlogramsCSV
    /// A readable summary with quality findings and replicate statistics.
    case textReport

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .resultsCSV: "Results (CSV)"
        case .resultsTSV: "Results (TSV)"
        case .distributionsCSV: "Size Distributions (CSV)"
        case .correlogramsCSV: "Correlograms (CSV)"
        case .textReport: "Text Report"
        }
    }

    public var fileExtension: String {
        switch self {
        case .textReport: "txt"
        case .resultsTSV: "tsv"
        case .resultsCSV, .distributionsCSV, .correlogramsCSV: "csv"
        }
    }

    /// A file name for `measurements`: the sample stem when they share one.
    public func defaultFileName(for measurements: [DLSMeasurement]) -> String {
        let stems = Set(measurements.map { ReplicateGrouping.parse($0.sampleName).stem })
        let base = stems.count == 1 ? stems.first! : "DLSKit"
        let suffix: String = switch self {
        case .resultsCSV, .resultsTSV: "results"
        case .distributionsCSV: "distributions"
        case .correlogramsCSV: "correlograms"
        case .textReport: "report"
        }
        return "\(WorkspaceExport.safeFileName(base)) \(suffix).\(fileExtension)"
    }

    /// Whether any of `measurements` has data for this export.
    public func isAvailable(for measurements: [DLSMeasurement]) -> Bool {
        switch self {
        case .resultsCSV, .resultsTSV, .textReport: !measurements.isEmpty
        case .distributionsCSV: measurements.contains { $0.distribution != nil }
        case .correlogramsCSV: measurements.contains { $0.correlogram != nil }
        }
    }
}

/// Plain-text exports. CSV uses a period decimal mark and RFC 4180 quoting, and
/// guards cells that a spreadsheet would read as a formula. TSV uses the same
/// columns and guard with tabs between cells; see `cell(_:_:)` for its quoting.
public enum WorkspaceExport {
    /// What goes between the cells of a table export.
    public enum Separator: String, Sendable, CaseIterable {
        case comma = ","
        case tab = "\t"
    }

    /// `units` changes only the text report, which people read. The CSV and TSV
    /// tables keep the stored units their column names give (`z_average_nm`,
    /// `temperature_c`), because scripts and recipes read them.
    public static func data(_ kind: ExportKind, _ measurements: [DLSMeasurement], units: DisplayUnits = .standard) -> Data {
        Data(text(kind, measurements, units: units).utf8)
    }

    public static func text(_ kind: ExportKind, _ measurements: [DLSMeasurement], units: DisplayUnits = .standard) -> String {
        switch kind {
        case .resultsCSV: resultsCSV(measurements)
        case .resultsTSV: resultsTSV(measurements)
        case .distributionsCSV: distributionsCSV(measurements)
        case .correlogramsCSV: correlogramsCSV(measurements)
        case .textReport: textReport(measurements, units: units)
        }
    }

    public static func resultsCSV(_ measurements: [DLSMeasurement]) -> String {
        results(measurements, separator: .comma)
    }

    /// The results table with tabs between cells: what Copy puts on the clipboard.
    public static func resultsTSV(_ measurements: [DLSMeasurement]) -> String {
        results(measurements, separator: .tab)
    }

    /// One row per record: sample, type, temperature and stored results.
    public static func results(_ measurements: [DLSMeasurement], separator: Separator) -> String {
        let sep = separator.rawValue
        func cell(_ value: String) -> String { Self.cell(value, separator) }
        var lines = [[
            "name", "sample", "type", "origin", "file", "record", "measured_at_local", "temperature_c",
            "z_average_nm", "pdi", "intercept", "mean_count_rate_kcps",
            "peak1_nm", "peak1_percent", "peak1_width_nm",
            "zeta_potential_mv", "mobility", "conductivity_ms_cm", "quality",
        ].joined(separator: sep)]
        for m in measurements {
            let peak = m.size?.intensityPeaks.first
            lines.append([
                cell(m.displayName), cell(m.sampleName), cell(m.kind.displayName),
                cell(m.originTitle),
                cell(m.source.fileName), cell(m.source.record), cell(m.measuredAtLocal ?? ""),
                number(m.temperatureCelsius),
                number(m.size?.zAverageNanometers), number(m.size?.polydispersityIndex),
                number(m.size?.intercept), number(m.size?.meanCountRateKilocountsPerSecond),
                number(peak?.meanNanometers), number(peak?.areaPercent), number(peak?.widthNanometers),
                number(m.zeta?.zetaPotentialMillivolts), number(m.zeta?.mobility),
                number(m.zeta?.conductivityMilliSiemensPerCentimeter),
                cell(m.qualityFindings().filter { $0.severity > .note }.map(\.title).joined(separator: "; ")),
            ].joined(separator: sep))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func distributionsCSV(_ measurements: [DLSMeasurement]) -> String {
        var lines = ["name,sample,file,record,diameter_nm,intensity_percent,volume_percent,number_percent"]
        for m in measurements {
            guard let d = m.distribution else { continue }
            let prefix = [cell(m.displayName), cell(m.sampleName), cell(m.source.fileName), cell(m.source.record)]
            for i in d.diametersNanometers.indices {
                lines.append((prefix + [
                    number(d.diametersNanometers[i]),
                    number(d.intensityPercent?[safe: i]),
                    number(d.volumePercent?[safe: i]),
                    number(d.numberPercent?[safe: i]),
                ]).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func correlogramsCSV(_ measurements: [DLSMeasurement]) -> String {
        var lines = ["name,sample,file,record,lag_us,value"]
        for m in measurements {
            guard let c = m.correlogram else { continue }
            let prefix = [cell(m.displayName), cell(m.sampleName), cell(m.source.fileName), cell(m.source.record)]
            for i in 0..<min(c.lagMicroseconds.count, c.values.count) {
                lines.append((prefix + [number(c.lagMicroseconds[i]), number(c.values[i])]).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A readable summary. Values are in `units` (Settings > Units in the app); the
    /// `dlskit` command line always writes `DisplayUnits.standard`.
    public static func textReport(_ measurements: [DLSMeasurement], units: DisplayUnits = .standard) -> String {
        var out = ["DLSKit report", "\(measurements.count) record\(measurements.count == 1 ? "" : "s")", ""]
        for m in measurements {
            out.append(m.displayName)
            out.append("  \(m.kind.displayName) · \(m.source.fileName) · \(m.source.record)")
            if let comment = m.comment, !comment.isEmpty { out.append("  Comment: \(comment)") }
            if let t = m.measuredAtLocal { out.append("  Measured: \(t)") }
            for value in SummaryValue.allCases {
                if let v = value.value(in: m) {
                    out.append("  \(value.title): \(units.text(v, value))")
                }
            }
            for finding in m.qualityFindings() {
                out.append("  ! \(finding.title): \(finding.detail)")
            }
            out.append("")
        }
        // Statistics never mix in an average, or a re-analysis with the record it
        // came from: both repeat records already counted (`ReplicateSummary.countedMembers`).
        let counted = ReplicateSummary.countedMembers(measurements)
        if counted.count > 1 {
            let summary = ReplicateSummary(counted)
            out.append("Statistics over \(counted.count) \(ReplicateSummary.memberDescription(counted)) (mean ± SD, RSD, min – max)")
            for row in summary.rows {
                var line = "  \(row.value.title): \(row.meanText(in: units))"
                if let rsd = row.relativeDeviationText { line += ", \(rsd)" }
                line += ", \(row.rangeText(in: units)), n = \(row.statistics.count)"
                out.append(line)
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    /// Display precision for each value.
    public static func formatted(_ value: Double, _ kind: SummaryValue) -> String {
        switch kind {
        case .zAverage, .countRate, .zetaPotential, .temperature: Format.number(value, digits: 1)
        case .polydispersity, .intercept, .conductivity: Format.number(value, digits: 3)
        }
    }

    /// A name safe for every file system the app runs on.
    public static func safeFileName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)
        let cleaned = String(name.unicodeScalars.map { banned.contains($0) ? "-" : Character($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "DLSKit" : String(cleaned.prefix(120))
    }

    /// A text cell. CSV quotes every text cell (RFC 4180). TSV has no quoting rule
    /// that every spreadsheet shares, so tabs and line breaks become spaces and a
    /// cell is quoted only when it holds a double quote, which Excel, Numbers and
    /// LibreOffice would otherwise read as the start of a quoted cell.
    static func cell(_ value: String, _ separator: Separator = .comma) -> String {
        var value = value
        if separator == .tab {
            value = value.replacingOccurrences(of: "\r\n", with: " ")
            // Scalars, not Characters: "\r\n" is one Character and would slip past a check for "\n".
            let breaks = CharacterSet.newlines.union(CharacterSet(charactersIn: "\t"))
            value = String(String.UnicodeScalarView(value.unicodeScalars.map { breaks.contains($0) ? " " : $0 }))
        }
        // Instrument-provided names can start with = + - @, which spreadsheets run as formulas.
        let guarded = value.first.map { "=+-@\t\r".contains($0) } == true ? "'" + value : value
        if separator == .tab, !guarded.contains("\"") { return guarded }
        return "\"" + guarded.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// The shortest text that reads back as the same number. The instrument stores
    /// single-precision values, which as Doubles print as 22.47245216369629; a value
    /// that is exactly a Float prints as the Float (22.472452), with nothing lost.
    static func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        let single = Float(value)
        return Double(single) == value ? String(single) : String(value)
    }
}
