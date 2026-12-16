import Foundation

// Custom export templates (Figma 28): the fields to write and their order, each
// column's header and decimals, the separator and decimal mark, and whether a
// file that already exists is appended to or replaced. The Zetasizer software
// keeps the same idea under Tools > Settings > Data export templates (manual
// p. 9-17 to 9-19). docs/export-templates.md has the format.

/// One value a template can write, one column per field. Values are written in the
/// stored units the default header names (nm, °C, mV, mS/cm), like the results
/// CSV, so a script reading the file never depends on Settings > Units.
public enum ExportField: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case name, sampleName, type, file, record, measuredAt, comment
    case temperature
    case zAverage, polydispersity, intercept, countRate, derivedCountRate
    case peak1Size, peak1Percent, peak1Width
    case peak2Size, peak2Percent, peak2Width
    case peak3Size, peak3Percent, peak3Width
    case di10, di50, di90, dv10, dv50, dv90, dn10, dn50, dn90
    case zetaPotential, zetaDeviation, mobility, conductivity
    case quality

    public var id: Self { self }

    /// The field's name in the template editor.
    public var title: String {
        switch self {
        case .name: "Record name"
        case .sampleName: "Sample name"
        case .type: "Type"
        case .file: "File"
        case .record: "Record"
        case .measuredAt: "Measured"
        case .comment: "Comment"
        case .temperature: "Temperature"
        case .zAverage: "Z-Average"
        case .polydispersity: "PdI"
        case .intercept: "Intercept"
        case .countRate: "Count rate"
        case .derivedCountRate: "Derived count rate"
        case .peak1Size: "Peak 1 size"
        case .peak1Percent: "Peak 1 % intensity"
        case .peak1Width: "Peak 1 width"
        case .peak2Size: "Peak 2 size"
        case .peak2Percent: "Peak 2 % intensity"
        case .peak2Width: "Peak 2 width"
        case .peak3Size: "Peak 3 size"
        case .peak3Percent: "Peak 3 % intensity"
        case .peak3Width: "Peak 3 width"
        case .di10: "Di(10)"
        case .di50: "Di(50)"
        case .di90: "Di(90)"
        case .dv10: "Dv(10)"
        case .dv50: "Dv(50)"
        case .dv90: "Dv(90)"
        case .dn10: "Dn(10)"
        case .dn50: "Dn(50)"
        case .dn90: "Dn(90)"
        case .zetaPotential: "Zeta potential"
        case .zetaDeviation: "Zeta deviation"
        case .mobility: "Mobility"
        case .conductivity: "Conductivity"
        case .quality: "Quality findings"
        }
    }

    /// The column header a new column starts with, naming the stored unit.
    public var defaultHeader: String {
        switch self {
        case .name: "Record"
        case .sampleName: "Sample"
        case .type: "Type"
        case .file: "File"
        case .record: "Record number"
        case .measuredAt: "Measured"
        case .comment: "Comment"
        case .temperature: "T (°C)"
        case .zAverage: "Z-Ave (d.nm)"
        case .polydispersity: "PdI"
        case .intercept: "Intercept"
        case .countRate: "Count rate (kcps)"
        case .derivedCountRate: "Derived count rate (kcps)"
        case .peak1Size: "Pk 1 (d.nm)"
        case .peak1Percent: "Pk 1 (%)"
        case .peak1Width: "Pk 1 width (d.nm)"
        case .peak2Size: "Pk 2 (d.nm)"
        case .peak2Percent: "Pk 2 (%)"
        case .peak2Width: "Pk 2 width (d.nm)"
        case .peak3Size: "Pk 3 (d.nm)"
        case .peak3Percent: "Pk 3 (%)"
        case .peak3Width: "Pk 3 width (d.nm)"
        case .di10: "Di10 (nm)"
        case .di50: "Di50 (nm)"
        case .di90: "Di90 (nm)"
        case .dv10: "Dv10 (nm)"
        case .dv50: "Dv50 (nm)"
        case .dv90: "Dv90 (nm)"
        case .dn10: "Dn10 (nm)"
        case .dn50: "Dn50 (nm)"
        case .dn90: "Dn90 (nm)"
        case .zetaPotential: "ZP (mV)"
        case .zetaDeviation: "Zeta deviation (mV)"
        case .mobility: "Mob (µmcm/Vs)"
        case .conductivity: "Cond (mS/cm)"
        case .quality: "Quality"
        }
    }

    /// Whether the field is text (nil decimals) rather than a number.
    public var isText: Bool {
        switch self {
        case .name, .sampleName, .type, .file, .record, .measuredAt, .comment, .quality: true
        default: false
        }
    }

    /// Whether the field says which record a row is, rather than a result. A
    /// template with only these fields "supports" every record; see
    /// `ExportTemplate.supports(_:)`.
    public var isIdentity: Bool {
        switch self {
        case .name, .sampleName, .type, .file, .record, .measuredAt, .comment: true
        default: false
        }
    }

    /// The decimals a new column starts with: the precision DLSKit shows the value
    /// at (`WorkspaceExport.formatted`). nil for text.
    public var defaultDecimals: Int? {
        switch self {
        case .name, .sampleName, .type, .file, .record, .measuredAt, .comment, .quality: nil
        case .polydispersity, .intercept, .mobility, .conductivity: 3
        default: 1
        }
    }

    /// The editor's groups, in menu order.
    public enum Group: String, Sendable, CaseIterable, Identifiable {
        case record, size, peaks, percentiles, zeta, quality
        public var id: Self { self }
        public var title: String {
            switch self {
            case .record: "Record"
            case .size: "Size"
            case .peaks: "Peaks"
            case .percentiles: "Percentiles"
            case .zeta: "Zeta"
            case .quality: "Quality"
            }
        }
        public var fields: [ExportField] { ExportField.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .name, .sampleName, .type, .file, .record, .measuredAt, .comment, .temperature: .record
        case .zAverage, .polydispersity, .intercept, .countRate, .derivedCountRate: .size
        case .peak1Size, .peak1Percent, .peak1Width, .peak2Size, .peak2Percent, .peak2Width,
             .peak3Size, .peak3Percent, .peak3Width: .peaks
        case .di10, .di50, .di90, .dv10, .dv50, .dv90, .dn10, .dn50, .dn90: .percentiles
        case .zetaPotential, .zetaDeviation, .mobility, .conductivity: .zeta
        case .quality: .quality
        }
    }

    /// The stored number for `m`, nil when the record has none. Percentiles are
    /// computed from the stored curve (`SizeDistribution.percentiles`).
    public func number(in m: DLSMeasurement) -> Double? {
        func peak(_ index: Int) -> SizeResults.Peak? {
            let peaks = m.size?.intensityPeaks ?? []
            return peaks.indices.contains(index) ? peaks[index] : nil
        }
        func percentile(_ weighting: DistributionWeighting, _ pick: (SizePercentiles) -> Double) -> Double? {
            m.distribution?.percentiles(weighting).map(pick)
        }
        switch self {
        case .temperature: return m.temperatureCelsius
        case .zAverage: return m.size?.zAverageNanometers
        case .polydispersity: return m.size?.polydispersityIndex
        case .intercept: return m.size?.intercept
        case .countRate: return m.size?.meanCountRateKilocountsPerSecond
        case .derivedCountRate: return m.size?.derivedCountRateKilocountsPerSecond
        case .peak1Size: return peak(0)?.meanNanometers
        case .peak1Percent: return peak(0)?.areaPercent
        case .peak1Width: return peak(0)?.widthNanometers
        case .peak2Size: return peak(1)?.meanNanometers
        case .peak2Percent: return peak(1)?.areaPercent
        case .peak2Width: return peak(1)?.widthNanometers
        case .peak3Size: return peak(2)?.meanNanometers
        case .peak3Percent: return peak(2)?.areaPercent
        case .peak3Width: return peak(2)?.widthNanometers
        case .di10: return percentile(.intensity, \.d10)
        case .di50: return percentile(.intensity, \.d50)
        case .di90: return percentile(.intensity, \.d90)
        case .dv10: return percentile(.volume, \.d10)
        case .dv50: return percentile(.volume, \.d50)
        case .dv90: return percentile(.volume, \.d90)
        case .dn10: return percentile(.number, \.d10)
        case .dn50: return percentile(.number, \.d50)
        case .dn90: return percentile(.number, \.d90)
        case .zetaPotential: return m.zeta?.zetaPotentialMillivolts
        case .zetaDeviation: return m.zeta?.zetaDeviationMillivolts
        case .mobility: return m.zeta?.mobility
        case .conductivity: return m.zeta?.conductivityMilliSiemensPerCentimeter
        case .name, .sampleName, .type, .file, .record, .measuredAt, .comment, .quality: return nil
        }
    }

    /// The text for a text field, nil for a number field.
    public func text(in m: DLSMeasurement) -> String? {
        switch self {
        case .name: m.displayName
        case .sampleName: m.sampleName
        case .type: m.kind.displayName
        case .file: m.source.fileName
        case .record: m.source.record
        case .measuredAt: m.measuredAtLocal ?? ""
        case .comment: m.comment ?? ""
        case .quality: m.qualityFindings().filter { $0.severity > .note }.map(\.title).joined(separator: "; ")
        default: nil
        }
    }
}

/// One column of a template: a field, its header, its decimals, and whether it is
/// written. A column switched off keeps its place and settings.
public struct ExportTemplateColumn: Sendable, Hashable, Codable, Identifiable {
    public var field: ExportField
    public var header: String
    /// Decimals after the mark; nil writes the number as stored (the shortest text
    /// that reads back as the same number). Ignored for text fields.
    public var decimals: Int?
    public var isIncluded: Bool

    public var id: ExportField { field }

    public init(_ field: ExportField, header: String? = nil, decimals: Int?? = nil, isIncluded: Bool = true) {
        self.field = field
        self.header = header ?? field.defaultHeader
        self.decimals = decimals ?? field.defaultDecimals
        self.isIncluded = isIncluded
    }

    /// "Text", "As stored", "0", "0.0", "0.000".
    public var formatTitle: String {
        if field.isText { return "Text" }
        return ExportTemplateColumn.formatTitle(decimals: decimals)
    }

    public static func formatTitle(decimals: Int?) -> String {
        guard let decimals else { return "As stored" }
        return decimals == 0 ? "0" : "0." + String(repeating: "0", count: decimals)
    }

    /// The decimals the editor offers.
    public static let decimalChoices: [Int?] = [nil, 0, 1, 2, 3, 4, 5, 6]
}

/// What goes between the cells.
public enum TemplateSeparator: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case tab, comma, semicolon

    public var id: Self { self }

    public var title: String {
        switch self {
        case .tab: "Tab"
        case .comma: "Comma"
        case .semicolon: "Semicolon"
        }
    }

    public var character: String {
        switch self {
        case .tab: "\t"
        case .comma: ","
        case .semicolon: ";"
        }
    }

    /// "tsv" for tabs, else "csv".
    public var fileExtension: String {
        self == .tab ? "tsv" : "csv"
    }
}

/// The character between a number's whole and decimal parts.
public enum DecimalMark: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case point, comma

    public var id: Self { self }

    public var title: String {
        switch self {
        case .point: "Point"
        case .comma: "Comma"
        }
    }
}

/// What writing to a file that already exists does.
public enum ExistingFileMode: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// Adds the rows under the ones already there, without a second header.
    case append
    /// Replaces the file.
    case overwrite

    public var id: Self { self }

    public var title: String {
        switch self {
        case .append: "Append"
        case .overwrite: "Overwrite"
        }
    }
}

public enum ExportTemplateError: Error, LocalizedError, Equatable {
    /// Appending under a header that is not this template's would mix columns.
    case headerMismatch(existing: String, expected: String)
    /// The file is there but could not be read, so appending would replace it.
    case unreadableExistingFile(name: String, detail: String)

    public var errorDescription: String? {
        switch self {
        case .headerMismatch:
            "The file's first line is not this template's header, so the rows would land under other columns. Choose another file, or set the template to Overwrite."
        case .unreadableExistingFile(let name, let detail):
            "\(name) is already there but could not be read (\(detail)), so nothing was added and the file was left as it was."
        }
    }
}

/// A saved export template (Figma 28). Writes one row per record.
public struct ExportTemplate: Sendable, Hashable, Codable, Identifiable {
    public static let currentFormatVersion = 1

    public var id: UUID
    public var name: String
    /// Every column in file order, written or not.
    public var columns: [ExportTemplateColumn]
    public var separator: TemplateSeparator
    public var decimalMark: DecimalMark
    public var existingFile: ExistingFileMode
    /// Whether the first line names the columns.
    public var includesHeader: Bool
    public var formatVersion: Int

    public init(
        id: UUID = UUID(),
        name: String,
        columns: [ExportTemplateColumn],
        separator: TemplateSeparator = .tab,
        decimalMark: DecimalMark = .point,
        existingFile: ExistingFileMode = .append,
        includesHeader: Bool = true,
        formatVersion: Int = ExportTemplate.currentFormatVersion
    ) {
        self.id = id
        self.name = name
        self.columns = columns
        self.separator = separator
        self.decimalMark = decimalMark
        self.existingFile = existingFile
        self.includesHeader = includesHeader
        self.formatVersion = formatVersion
    }

    /// The columns that are written, in order.
    public var includedColumns: [ExportTemplateColumn] { columns.filter(\.isIncluded) }

    /// Fields not yet in the template, for the editor's Add Field menu.
    public var missingFields: [ExportField] {
        let present = Set(columns.map(\.field))
        return ExportField.allCases.filter { !present.contains($0) }
    }

    /// Why the template can't be saved or used yet; empty when it can.
    public var problems: [String] {
        var problems: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("Enter a name.") }
        if includedColumns.isEmpty { problems.append("Switch on at least one field.") }
        if decimalMark == .comma, separator == .comma {
            problems.append("A comma decimal mark needs a tab or semicolon separator.")
        }
        return problems
    }

    public var fileExtension: String { separator.fileExtension }

    /// Whether `m` has a value for any written result field. A template with only
    /// identity fields (sample, file) supports every record, and so does one with
    /// Quality, where an empty cell means no findings.
    public func supports(_ m: DLSMeasurement) -> Bool {
        let results = includedColumns.map(\.field).filter { !$0.isIdentity }
        if results.isEmpty || results.contains(.quality) { return true }
        return results.contains { field in
            if let text = field.text(in: m) { return !text.isEmpty }
            return field.number(in: m) != nil
        }
    }

    // MARK: Writing

    /// The header line, without a line break.
    public var headerLine: String {
        includedColumns.map { cell($0.header) }.joined(separator: separator.character)
    }

    /// One line per record, without line breaks.
    public func rows(_ measurements: [DLSMeasurement]) -> [String] {
        measurements.map { m in
            includedColumns.map { column in
                if let text = column.field.text(in: m) { return cell(text) }
                return number(column.field.number(in: m), decimals: column.decimals)
            }
            .joined(separator: separator.character)
        }
    }

    /// The whole file: the header (when the template has one), then the rows, each
    /// line ending in a line break.
    public func table(_ measurements: [DLSMeasurement]) -> String {
        let lines = (includesHeader ? [headerLine] : []) + rows(measurements)
        return lines.map { $0 + "\n" }.joined()
    }

    /// What the file holds after writing `measurements` to it, given what it held
    /// before (nil when it does not exist). Append keeps the old lines and adds rows
    /// under them; a file that has a header must start with this template's.
    public func written(over existing: String?, _ measurements: [DLSMeasurement]) throws -> String {
        guard existingFile == .append, let existing,
              !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return table(measurements)
        }
        if includesHeader {
            let first = existing.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let trimmed = first.hasSuffix("\r") ? String(first.dropLast()) : first
            // A byte order mark from another program is not part of the header.
            let cleaned = trimmed.hasPrefix("\u{FEFF}") ? String(trimmed.dropFirst()) : trimmed
            guard cleaned == headerLine else {
                throw ExportTemplateError.headerMismatch(existing: cleaned, expected: headerLine)
            }
        }
        let base = existing.hasSuffix("\n") ? existing : existing + "\n"
        return base + rows(measurements).map { $0 + "\n" }.joined()
    }

    /// What the file at `url` holds before writing to it: nil when the template
    /// overwrites, or when there is no file yet. A file that is there but can't be
    /// read throws, because treating it as missing would replace it on Append.
    public func existingContents(at url: URL) throws -> Data? {
        guard existingFile == .append else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            if !FileManager.default.fileExists(atPath: url.path) { return nil }
            let detail = (error as NSError).localizedFailureReason ?? error.localizedDescription
            throw ExportTemplateError.unreadableExistingFile(name: url.lastPathComponent, detail: detail)
        }
    }

    /// Writes `measurements` to the file at `url`: Append adds them under what is
    /// there, Overwrite replaces it. Returns whether rows went under existing ones.
    @discardableResult
    public func write(_ measurements: [DLSMeasurement], to url: URL) throws -> Bool {
        let existing = try existingContents(at: url)
        try data(over: existing, measurements).write(to: url, options: .atomic)
        return existing.map { !String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    /// `written(over:_:)` on bytes: UTF-8 in and out.
    public func data(over existing: Data?, _ measurements: [DLSMeasurement]) throws -> Data {
        let text = existing.map { String(decoding: $0, as: UTF8.self) }
        return Data(try written(over: text, measurements).utf8)
    }

    /// A file name for `measurements`: the sample stem when they share one, then
    /// the template's name.
    public func defaultFileName(for measurements: [DLSMeasurement]) -> String {
        let stems = Set(measurements.map { ReplicateGrouping.parse($0.sampleName).stem })
        let base = stems.count == 1 ? stems.first! : "DLSKit"
        return "\(WorkspaceExport.safeFileName("\(base) \(name)")).\(fileExtension)"
    }

    /// A text cell: quoted as CSV for comma and semicolon (RFC 4180, every text
    /// cell), and as the results TSV does for tabs. Both guard formula starts.
    func cell(_ value: String) -> String {
        WorkspaceExport.cell(value, separator == .tab ? .tab : .comma)
    }

    /// A number with the template's decimals and decimal mark; empty when missing.
    func number(_ value: Double?, decimals: Int?) -> String {
        guard let value, value.isFinite else { return "" }
        var text = decimals.map { Format.number(value, digits: $0) } ?? WorkspaceExport.number(value)
        if decimalMark == .comma { text = text.replacingOccurrences(of: ".", with: ",") }
        // A comma mark under a comma separator is refused by `problems`; quote it
        // anyway so a file written regardless still reads back cell by cell.
        if text.contains(separator.character) { text = "\"\(text)\"" }
        return text
    }

    // MARK: Files

    public func encoded() throws -> Data {
        try RecipeJSON.encoder.encode(self)
    }

    /// Reads one template. One from a newer DLSKit is refused.
    public static func decode(_ data: Data) throws -> ExportTemplate {
        let template: ExportTemplate
        do {
            template = try RecipeJSON.decoder.decode(ExportTemplate.self, from: data)
        } catch {
            throw TemplateFileError.notATemplate
        }
        guard template.formatVersion <= currentFormatVersion else {
            throw TemplateFileError.newerVersion(template.formatVersion)
        }
        return template
    }

    // MARK: Starters

    /// Templates offered before any is saved. Fixed ids, so saving an edited starter
    /// replaces it in the pickers rather than listing it twice.
    public static let starters: [ExportTemplate] = [
        ExportTemplate(
            id: UUID(uuidString: "6B0E4C1A-1D5C-4E55-9C1B-5D1E0C7A0001")!,
            name: "Size summary",
            columns: [
                ExportTemplateColumn(.sampleName),
                ExportTemplateColumn(.zAverage),
                ExportTemplateColumn(.polydispersity),
                ExportTemplateColumn(.dv50),
                ExportTemplateColumn(.intercept, isIncluded: false),
            ],
            separator: .tab
        ),
        ExportTemplate(
            id: UUID(uuidString: "6B0E4C1A-1D5C-4E55-9C1B-5D1E0C7A0002")!,
            name: "Zeta summary",
            columns: [
                ExportTemplateColumn(.sampleName),
                ExportTemplateColumn(.temperature),
                ExportTemplateColumn(.zetaPotential),
                ExportTemplateColumn(.zetaDeviation),
                ExportTemplateColumn(.mobility),
                ExportTemplateColumn(.conductivity),
            ],
            separator: .tab
        ),
        ExportTemplate(
            id: UUID(uuidString: "6B0E4C1A-1D5C-4E55-9C1B-5D1E0C7A0003")!,
            name: "Percentiles",
            columns: [
                ExportTemplateColumn(.sampleName),
                ExportTemplateColumn(.record),
                ExportTemplateColumn(.di10), ExportTemplateColumn(.di50), ExportTemplateColumn(.di90),
                ExportTemplateColumn(.dv10), ExportTemplateColumn(.dv50), ExportTemplateColumn(.dv90),
                ExportTemplateColumn(.dn10), ExportTemplateColumn(.dn50), ExportTemplateColumn(.dn90),
            ],
            separator: .comma
        ),
    ]
}

public enum TemplateFileError: Error, LocalizedError, Equatable {
    case notATemplate
    case newerVersion(Int)
    case notALibrary
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notATemplate: "This is not a DLSKit template."
        case .newerVersion(let version): "This template library was saved by a newer DLSKit (format \(version)). Update DLSKit to use it."
        case .notALibrary: "This file is not a DLSKit template library."
        case .damaged(let detail): "The template library is damaged and could not be read (\(detail))."
        }
    }
}

/// Every saved export and report template: the app's `Templates.json`, kept beside
/// `Recipes.json` and written the same way. Entries this build can't read are kept
/// as they were and written back unchanged, so an older DLSKit never deletes them.
public struct TemplateLibraryFile: Sendable, Hashable {
    public static let formatName = "dlskit-templates"
    public static let currentVersion = 1

    public var exportTemplates: [ExportTemplate]
    public var reportTemplates: [ReportTemplate]
    /// Entries kept verbatim because this build can't read them.
    public var unreadableExport: [Data]
    public var unreadableReport: [Data]

    public init(
        exportTemplates: [ExportTemplate] = [],
        reportTemplates: [ReportTemplate] = [],
        unreadableExport: [Data] = [],
        unreadableReport: [Data] = []
    ) {
        self.exportTemplates = exportTemplates
        self.reportTemplates = reportTemplates
        self.unreadableExport = unreadableExport
        self.unreadableReport = unreadableReport
    }

    public var unreadableCount: Int { unreadableExport.count + unreadableReport.count }

    /// Saved export templates, then the starters not saved over.
    public var availableExportTemplates: [ExportTemplate] {
        let saved = Set(exportTemplates.map(\.id))
        return exportTemplates + ExportTemplate.starters.filter { !saved.contains($0.id) }
    }

    /// Saved report templates, then the starters not saved over.
    public var availableReportTemplates: [ReportTemplate] {
        let saved = Set(reportTemplates.map(\.id))
        return reportTemplates + ReportTemplate.starters.filter { !saved.contains($0.id) }
    }

    public func encoded() throws -> Data {
        func entries(_ data: [Data], _ unreadable: [Data]) throws -> [Any] {
            try (data + unreadable).map { try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) }
        }
        let object: [String: Any] = [
            "format": Self.formatName,
            "version": Self.currentVersion,
            "exportTemplates": try entries(exportTemplates.map { try $0.encoded() }, unreadableExport),
            "reportTemplates": try entries(reportTemplates.map { try $0.encoded() }, unreadableReport),
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public static func decode(_ data: Data) throws -> TemplateLibraryFile {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == formatName else {
            throw TemplateFileError.notALibrary
        }
        guard let version = object["version"] as? Int else {
            throw TemplateFileError.damaged("missing library version")
        }
        guard version >= 1 else {
            throw TemplateFileError.damaged("unsupported library version \(version)")
        }
        guard version <= currentVersion else {
            throw TemplateFileError.newerVersion(version)
        }
        // A list that is missing or not a list is damage, not an empty library:
        // reading it as empty would let the next save write over every entry.
        guard let exportEntries = object["exportTemplates"] as? [Any] else { throw TemplateFileError.damaged("no export template list") }
        guard let reportEntries = object["reportTemplates"] as? [Any] else { throw TemplateFileError.damaged("no report template list") }
        var file = TemplateLibraryFile()
        for entry in exportEntries {
            let entryData = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .fragmentsAllowed])
            if let template = try? ExportTemplate.decode(entryData) {
                file.exportTemplates.append(template)
            } else {
                file.unreadableExport.append(entryData)
            }
        }
        for entry in reportEntries {
            let entryData = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .fragmentsAllowed])
            if let template = try? ReportTemplate.decode(entryData) {
                file.reportTemplates.append(template)
            } else {
                file.unreadableReport.append(entryData)
            }
        }
        return file
    }

    /// Adds `template`, or replaces the saved one with its id.
    public mutating func save(_ template: ExportTemplate) {
        if let index = exportTemplates.firstIndex(where: { $0.id == template.id }) {
            exportTemplates[index] = template
        } else {
            exportTemplates.append(template)
        }
    }

    public mutating func save(_ template: ReportTemplate) {
        if let index = reportTemplates.firstIndex(where: { $0.id == template.id }) {
            reportTemplates[index] = template
        } else {
            reportTemplates.append(template)
        }
    }

    /// An export template by id, exact name, or a name that matches ignoring case,
    /// from the saved ones and the starters. Several matches are refused.
    public func exportTemplate(named query: String) throws -> ExportTemplate {
        let all = availableExportTemplates
        if let id = UUID(uuidString: query), let match = all.first(where: { $0.id == id }) { return match }
        let exact = all.filter { $0.name == query }
        if exact.count == 1 { return exact[0] }
        let loose = exact.isEmpty ? all.filter { $0.name.caseInsensitiveCompare(query) == .orderedSame } : exact
        if loose.count == 1 { return loose[0] }
        if loose.isEmpty { throw TemplateLookupError.notFound(query) }
        throw TemplateLookupError.ambiguous(query, loose.count)
    }
}

public enum TemplateLookupError: Error, LocalizedError, Equatable {
    case notFound(String)
    case ambiguous(String, Int)

    public var errorDescription: String? {
        switch self {
        case .notFound(let name): "No export template named \(name)."
        case .ambiguous(let name, let count): "\(count) export templates are named \(name). Use the template's id instead."
        }
    }
}
