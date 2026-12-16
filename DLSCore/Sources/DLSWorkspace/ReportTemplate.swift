import Foundation

// Printable PDF reports laid out from blocks (Figma 27, Report designer): header,
// metadata, graph, tables and footer, in the order the user sets. This file holds
// the template and turns it into resolved content (`ReportDocument`); the app draws
// that content as pages and writes the PDF. docs/export-templates.md has the model.

/// The paper a report is laid out on, portrait.
public enum ReportPageSize: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case a4
    case letter

    public var id: Self { self }

    public var title: String {
        switch self {
        case .a4: "A4"
        case .letter: "US Letter"
        }
    }

    /// Width and height in PDF points (1/72 inch), portrait.
    public var points: (width: Double, height: Double) {
        switch self {
        case .a4: (ReportLayout.points(millimeters: 210), ReportLayout.points(millimeters: 297))
        case .letter: (612, 792)
        }
    }
}

/// Which records one report covers.
public enum ReportScope: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// A report per record, each starting on a new page.
    case eachRecord
    /// One report over all the records, with overlaid graphs and a table row each.
    case allRecords

    public var id: Self { self }

    public var title: String {
        switch self {
        case .eachRecord: "One report per record"
        case .allRecords: "One report for all records"
        }
    }
}

/// What a block shows.
public enum ReportBlockKind: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case header, metadata, graph, results, peakTable, statistics, quality, comment, footer

    public var id: Self { self }

    public var title: String {
        switch self {
        case .header: "Header"
        case .metadata: "Metadata"
        case .graph: "Graph"
        case .results: "Results"
        case .peakTable: "Peak table"
        case .statistics: "Statistics"
        case .quality: "Quality findings"
        case .comment: "Comment"
        case .footer: "Footer"
        }
    }

    /// The text pattern a new header or footer starts with.
    public var defaultText: String {
        switch self {
        case .header: "{sample} · Size report"
        case .footer: "{file} · {record} · Printed {date} · DLSKit"
        default: ""
        }
    }

    /// Whether the block has a text pattern.
    public var hasText: Bool { self == .header || self == .footer }
}

/// What a graph block draws.
public enum ReportGraphKind: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case intensity, volume, number, correlogram, zeta

    public var id: Self { self }

    public var title: String {
        switch self {
        case .intensity: "Intensity distribution"
        case .volume: "Volume distribution"
        case .number: "Number distribution"
        case .correlogram: "Correlogram"
        case .zeta: "Zeta distribution"
        }
    }

    /// The size weighting, for the three distributions.
    public var weighting: DistributionWeighting? {
        switch self {
        case .intensity: .intensity
        case .volume: .volume
        case .number: .number
        case .correlogram, .zeta: nil
        }
    }

    /// Whether `m` stores what this graph draws. Volume and number are the curves
    /// the file stores; a Mie conversion the app has cached is not used, so a
    /// report reads the same wherever it is made.
    public func hasData(_ m: DLSMeasurement) -> Bool {
        switch self {
        case .intensity, .volume, .number:
            guard let weighting, let values = m.distribution?.values(weighting) else { return false }
            return !values.isEmpty && values.count == m.distribution?.diametersNanometers.count
        case .correlogram:
            return !(m.correlogram?.values.isEmpty ?? true)
        case .zeta:
            return !(m.zeta?.distribution?.zetaPotentialsMillivolts.isEmpty ?? true)
        }
    }
}

/// One block of a report template.
public struct ReportTemplateBlock: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var kind: ReportBlockKind
    public var isIncluded: Bool
    /// The header's title or the footer's line, with `NamePattern` tokens.
    public var text: String
    /// What a graph block draws.
    public var graph: ReportGraphKind
    /// A graph block's height on the page.
    public var heightMillimeters: Double
    /// Which peaks a peak table lists.
    public var weighting: DistributionWeighting

    public static let heightRange: ClosedRange<Double> = 40...160

    public init(
        id: UUID = UUID(),
        _ kind: ReportBlockKind,
        isIncluded: Bool = true,
        text: String? = nil,
        graph: ReportGraphKind = .intensity,
        heightMillimeters: Double = 70,
        weighting: DistributionWeighting = .intensity
    ) {
        self.id = id
        self.kind = kind
        self.isIncluded = isIncluded
        self.text = text ?? kind.defaultText
        self.graph = graph
        self.heightMillimeters = heightMillimeters
        self.weighting = weighting
    }

    /// The block list's second line: "Intensity distribution · 70 mm".
    public var summary: String {
        switch kind {
        case .graph: "\(graph.title) · \(Int(heightMillimeters.rounded())) mm"
        case .peakTable: "\(weighting.displayName) peaks"
        case .header, .footer: text
        default: ""
        }
    }
}

/// A saved report template.
public struct ReportTemplate: Sendable, Hashable, Codable, Identifiable {
    public static let currentFormatVersion = 1

    public var id: UUID
    public var name: String
    public var pageSize: ReportPageSize
    public var scope: ReportScope
    /// In page order. The footer prints at the bottom of every page wherever it sits.
    public var blocks: [ReportTemplateBlock]
    public var formatVersion: Int

    public init(
        id: UUID = UUID(),
        name: String,
        pageSize: ReportPageSize = .a4,
        scope: ReportScope = .eachRecord,
        blocks: [ReportTemplateBlock],
        formatVersion: Int = ReportTemplate.currentFormatVersion
    ) {
        self.id = id
        self.name = name
        self.pageSize = pageSize
        self.scope = scope
        self.blocks = blocks
        self.formatVersion = formatVersion
    }

    /// "A4 portrait".
    public var pageTitle: String { "\(pageSize.title) portrait" }

    public var includedBlocks: [ReportTemplateBlock] { blocks.filter(\.isIncluded) }

    /// Why the template can't be saved or used yet; empty when it can.
    public var problems: [String] {
        var problems: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("Enter a name.") }
        if includedBlocks.allSatisfy({ $0.kind == .footer }) { problems.append("Switch on at least one block besides the footer.") }
        return problems
    }

    /// Whether the template has something to show for `m`: a graph, peak table or
    /// results block with data for it. A template with none of those (only a
    /// header, metadata and the like) supports every record.
    public func supports(_ m: DLSMeasurement) -> Bool {
        var needsData = false
        for block in includedBlocks {
            switch block.kind {
            case .graph:
                needsData = true
                if block.graph.hasData(m) { return true }
            case .peakTable:
                needsData = true
                if !(m.size?.peaks(block.weighting).isEmpty ?? true) { return true }
            case .results:
                needsData = true
                if SummaryValue.allCases.contains(where: { $0.value(in: m) != nil }) { return true }
            default:
                break
            }
        }
        return !needsData
    }

    /// A PDF file name for `measurements`: the sample stem when they share one,
    /// then the template's name.
    public func defaultFileName(for measurements: [DLSMeasurement]) -> String {
        let stems = Set(measurements.map { ReplicateGrouping.parse($0.sampleName).stem })
        let base = stems.count == 1 ? stems.first! : "DLSKit"
        return "\(WorkspaceExport.safeFileName("\(base) \(name)")).pdf"
    }

    /// Why `supports` is false, in a few words.
    public var unsupportedReason: String {
        let graphs = includedBlocks.filter { $0.kind == .graph }.map(\.graph)
        if graphs.contains(.zeta) { return "No zeta data" }
        if graphs.isEmpty { return "No results" }
        return "No size data"
    }

    public func encoded() throws -> Data {
        try RecipeJSON.encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ReportTemplate {
        let template: ReportTemplate
        do {
            template = try RecipeJSON.decoder.decode(ReportTemplate.self, from: data)
        } catch {
            throw TemplateFileError.notATemplate
        }
        guard template.formatVersion >= 1 else {
            throw TemplateFileError.damaged("unsupported template version \(template.formatVersion)")
        }
        guard template.formatVersion <= currentFormatVersion else {
            throw TemplateFileError.newerVersion(template.formatVersion)
        }
        return template
    }

    // MARK: Starters

    public static let starters: [ReportTemplate] = [
        ReportTemplate(
            id: UUID(uuidString: "6B0E4C1A-1D5C-4E55-9C1B-5D1E0C7A0101")!,
            name: "Size summary",
            blocks: [
                ReportTemplateBlock(.header),
                ReportTemplateBlock(.metadata),
                ReportTemplateBlock(.graph),
                ReportTemplateBlock(.peakTable),
                ReportTemplateBlock(.results),
                ReportTemplateBlock(.quality, isIncluded: false),
                ReportTemplateBlock(.footer),
            ]
        ),
        ReportTemplate(
            id: UUID(uuidString: "6B0E4C1A-1D5C-4E55-9C1B-5D1E0C7A0102")!,
            name: "Zeta summary",
            blocks: [
                ReportTemplateBlock(.header, text: "{sample} · Zeta report"),
                ReportTemplateBlock(.metadata),
                ReportTemplateBlock(.graph, graph: .zeta),
                ReportTemplateBlock(.results),
                ReportTemplateBlock(.quality),
                ReportTemplateBlock(.footer),
            ]
        ),
        ReportTemplate(
            id: UUID(uuidString: "6B0E4C1A-1D5C-4E55-9C1B-5D1E0C7A0103")!,
            name: "Repeats summary",
            scope: .allRecords,
            blocks: [
                ReportTemplateBlock(.header, text: "{sample} · Repeats"),
                ReportTemplateBlock(.metadata),
                ReportTemplateBlock(.graph, heightMillimeters: 80),
                ReportTemplateBlock(.results),
                ReportTemplateBlock(.statistics),
                ReportTemplateBlock(.quality),
                ReportTemplateBlock(.footer, text: "{sample} · Printed {date} · DLSKit"),
            ]
        ),
    ]

    /// A block of `kind` as the designer's Add Block menu makes it.
    public static func newBlock(_ kind: ReportBlockKind) -> ReportTemplateBlock {
        ReportTemplateBlock(kind)
    }
}

// MARK: Resolved content

/// A label and value line in a metadata block.
public struct ReportField: Sendable, Hashable {
    public var label: String
    public var value: String

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

/// A graph to draw: the records with data, and those without, named.
public struct ReportGraph: Sendable, Hashable {
    public var kind: ReportGraphKind
    public var recordIDs: [DLSMeasurement.ID]
    public var heightMillimeters: Double
    /// One line under the graph when some records lack its data.
    public var caption: String?
}

/// One block resolved for some records. Its id is the block's, so the designer
/// can outline the selected block on the page.
public enum ReportItem: Sendable, Hashable, Identifiable {
    case heading(id: UUID, title: String, subtitle: String)
    case fields(id: UUID, rows: [ReportField])
    case graph(id: UUID, graph: ReportGraph)
    case table(id: UUID, title: String?, columns: [String], rows: [[String]])
    case lines(id: UUID, title: String?, lines: [String])
    /// Why a block has nothing to show for these records.
    case note(id: UUID, text: String)

    public var id: UUID {
        switch self {
        case .heading(let id, _, _), .fields(let id, _), .graph(let id, _), .table(let id, _, _, _),
             .lines(let id, _, _), .note(let id, _):
            id
        }
    }
}

/// One report: the records it covers, its blocks in order, and the footer line
/// printed on each of its pages before "Page 1 of 2".
public struct ReportPart: Sendable, Hashable, Identifiable {
    public var id: String
    public var recordIDs: [DLSMeasurement.ID]
    public var items: [ReportItem]
    public var footer: String?
}

/// A template applied to records: one part per record or one for all, in order.
/// Each part starts on a new page.
public struct ReportDocument: Sendable, Hashable {
    public var pageSize: ReportPageSize
    public var parts: [ReportPart]

    /// Lays `template` out for `measurements`, in the order given. Values are in
    /// `units`, as people read them (Settings > Units), and `date` fills `{date}`.
    public init(
        template: ReportTemplate,
        measurements: [DLSMeasurement],
        units: DisplayUnits = .standard,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) {
        pageSize = template.pageSize
        let groups: [[DLSMeasurement]] = switch template.scope {
        case .eachRecord: measurements.map { [$0] }
        case .allRecords: measurements.isEmpty ? [] : [measurements]
        }
        let builder = ReportBuilder(units: units, date: date, timeZone: timeZone)
        let footers = template.includedBlocks.filter { $0.kind == .footer }
        parts = groups.map { records in
            // Every Footer block prints, in order, on the one footer line.
            let lines = footers.map { NamePattern.resolve($0.text, records: records, date: date, timeZone: timeZone) }
            return ReportPart(
                id: records.map(\.id.uuidString).joined(separator: ","),
                recordIDs: records.map(\.id),
                items: template.includedBlocks.filter { $0.kind != .footer }.map { builder.item($0, records) },
                footer: footers.isEmpty ? nil : lines.filter { !$0.isEmpty }.joined(separator: " · ")
            )
        }
    }

    /// The footer's page count: "Page 1 of 2".
    public static func pageLabel(page: Int, of count: Int) -> String {
        "Page \(page) of \(count)"
    }

    /// A footer line with its page count.
    public static func footerLine(_ footer: String, page: Int, of count: Int) -> String {
        footer.isEmpty ? pageLabel(page: page, of: count) : "\(footer) · \(pageLabel(page: page, of: count))"
    }
}

/// Page geometry in PDF points, shared by the preview and the PDF.
public struct ReportLayout: Sendable, Hashable {
    public var pageSize: ReportPageSize
    public var marginMillimeters: Double = 16
    /// The band at the foot of each page that the footer prints in.
    public var footerPoints: Double = 28

    public init(pageSize: ReportPageSize) {
        self.pageSize = pageSize
    }

    public static func points(millimeters: Double) -> Double {
        millimeters * 72 / 25.4
    }

    public var margin: Double { Self.points(millimeters: marginMillimeters) }
    public var contentWidth: Double { pageSize.points.width - 2 * margin }
    /// The height the flowing blocks get on each page.
    public var contentHeight: Double { pageSize.points.height - 2 * margin - footerPoints }

    /// Pages for blocks `height` points tall: at least one.
    public func pageCount(contentHeight height: Double) -> Int {
        guard height.isFinite, height > contentHeight else { return 1 }
        // A sliver under a point is rounding in the measured height, not a page.
        return Int(((height - 0.5) / contentHeight).rounded(.up))
    }

    /// How far page `index` (from 0) shifts the blocks up.
    public func offset(page index: Int) -> Double {
        Double(index) * contentHeight
    }
}

// MARK: Name patterns

/// Tokens that file names and report titles fill in from the records:
/// `{file}_{record}_{date}` becomes `PLGA_batch3_REC3_2026-10-18`.
public enum NamePattern {
    public static let tokens: [(token: String, meaning: String)] = [
        ("{file}", "file name without its extension"),
        ("{record}", "record in the file"),
        ("{sample}", "sample name"),
        ("{name}", "record name"),
        ("{type}", "Size or Zeta"),
        ("{date}", "today, as 2026-10-18"),
    ]

    /// `pattern` with every token replaced. Over several records a token takes the
    /// value they share; otherwise {sample} takes their shared repeat stem, and the
    /// rest say how many differ ("3 files").
    public static func resolve(_ pattern: String, records: [DLSMeasurement], date: Date, timeZone: TimeZone = .current) -> String {
        func shared(_ values: [String], plural: String) -> String {
            var seen: [String] = []
            for value in values where !seen.contains(value) { seen.append(value) }
            if seen.count <= 1 { return seen.first ?? "" }
            return "\(seen.count) \(plural)"
        }
        let samples: String = {
            let names = Set(records.map(\.sampleName))
            if names.count == 1 { return names.first! }
            // "PLGA-3 · run 1" parses to the stem "PLGA-3 ·"; the joiner goes.
            let joiners = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·-_,"))
            let stems = Set(records.map { ReplicateGrouping.parse($0.sampleName).stem.trimmingCharacters(in: joiners) })
            return stems.count == 1 ? stems.first! : shared(records.map(\.sampleName), plural: "samples")
        }()
        let values: [String: String] = [
            "{file}": shared(records.map { stem(of: $0.source.fileName) }, plural: "files"),
            "{record}": shared(records.map(\.source.record), plural: "records"),
            "{sample}": samples,
            "{name}": shared(records.map(\.displayName), plural: "records"),
            "{type}": shared(records.map(\.kind.displayName), plural: "types"),
            "{date}": dateText(date, timeZone: timeZone),
        ]
        var result = ""
        result.reserveCapacity(pattern.count)
        var index = pattern.startIndex
        while index < pattern.endIndex {
            if pattern[index] == "{",
               let close = pattern[index...].firstIndex(of: "}") {
                let end = pattern.index(after: close)
                let candidate = String(pattern[index..<end])
                if let replacement = values[candidate] {
                    result.append(replacement)
                    index = end
                    continue
                }
            }
            result.append(pattern[index])
            index = pattern.index(after: index)
        }
        return result
    }

    /// A file name: the resolved pattern made safe, with `fileExtension`.
    public static func fileName(_ pattern: String, records: [DLSMeasurement], date: Date, fileExtension: String, timeZone: TimeZone = .current) -> String {
        let resolved = resolve(pattern, records: records, date: date, timeZone: timeZone)
        return "\(WorkspaceExport.safeFileName(resolved)).\(fileExtension)"
    }

    /// "water" for "water.dts".
    public static func stem(of fileName: String) -> String {
        guard let dot = fileName.lastIndex(of: "."), dot != fileName.startIndex else { return fileName }
        return String(fileName[..<dot])
    }

    /// 2026-10-18, the same in every locale.
    public static func dateText(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

// MARK: Building

/// Resolves one block for some records.
struct ReportBuilder {
    var units: DisplayUnits
    var date: Date
    var timeZone: TimeZone

    func item(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        switch block.kind {
        case .header: heading(block, records)
        case .metadata: metadata(block, records)
        case .graph: graph(block, records)
        case .results: results(block, records)
        case .peakTable: peaks(block, records)
        case .statistics: statistics(block, records)
        case .quality: quality(block, records)
        case .comment: comments(block, records)
        case .footer: .note(id: block.id, text: "")
        }
    }

    private func heading(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        let title = NamePattern.resolve(block.text, records: records, date: date, timeZone: timeZone)
        var parts: [String] = []
        if records.count == 1, let m = records.first {
            parts = [m.kind.displayName, m.source.fileName, m.source.record]
            if let measured = m.measuredAtLocal, !measured.isEmpty { parts.append("measured \(measured)") }
        } else {
            parts.append("\(records.count) records")
            let files = Self.distinct(records.map(\.source.fileName))
            parts.append(files.count <= 2 ? files.joined(separator: ", ") : "\(files.count) files")
        }
        return .heading(id: block.id, title: title, subtitle: parts.joined(separator: " · "))
    }

    private func metadata(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        func row(_ label: String, _ values: [String?]) -> ReportField? {
            let present = Self.distinct(values.compactMap { $0 }.filter { !$0.isEmpty })
            switch present.count {
            case 0: return nil
            case 1...3: return ReportField(label, present.joined(separator: ", "))
            default: return ReportField(label, "\(present.count) values")
            }
        }
        func number(_ value: Double?, digits: Int, unit: String = "") -> String? {
            value.map { unit.isEmpty ? Format.number($0, digits: digits) : "\(Format.number($0, digits: digits)) \(unit)" }
        }
        let rows: [ReportField?] = [
            row("Sample", records.map(\.sampleName)),
            records.count == 1 ? row("Record", records.map(\.displayName)) : nil,
            row("File", records.map(\.source.fileName)),
            row("Type", records.map(\.kind.displayName)),
            row("Measured", records.map(\.measuredAtLocal)),
            row("Temperature", records.map { $0.temperatureCelsius.map { units.text($0, .temperature) } }),
            row("Dispersant", records.map(\.sampleProperties.dispersantName)),
            row("Viscosity", records.map { number($0.sampleProperties.viscosityMillipascalSeconds, digits: 4, unit: "mPa·s") }),
            row("Dispersant RI", records.map { number($0.sampleProperties.dispersantRefractiveIndex, digits: 3) }),
            row("Material", records.map(\.sampleProperties.materialName)),
            row("Material RI", records.map { number($0.sampleProperties.materialRefractiveIndex, digits: 3) }),
            row("Wavelength", records.map { number($0.sampleProperties.wavelengthNanometers, digits: 1, unit: "nm") }),
            row("Angle", records.map { number($0.sampleProperties.scatteringAngleDegrees, digits: 1, unit: "°") }),
            row("Cell", records.map { $0.instrument?.cellType }),
            row("SOP", records.map { $0.instrument?.sopName }),
            row("Instrument serial", records.map { $0.instrument?.instrumentSerial }),
            row("Software", records.map { $0.instrument?.softwareVersion }),
        ]
        let present = rows.compactMap { $0 }
        return present.isEmpty ? .note(id: block.id, text: "No metadata.") : .fields(id: block.id, rows: present)
    }

    private func graph(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        let kind = block.graph
        var with = records.filter { kind.hasData($0) }
        let without = records.filter { !kind.hasData($0) }
        guard !with.isEmpty else {
            let what = kind.title.prefix(1).lowercased() + kind.title.dropFirst()
            return .note(id: block.id, text: records.count == 1 ? "No \(what) in this record." : "No \(what) in these records.")
        }
        var caption: String?
        if !without.isEmpty {
            caption = "No \(kind.title.lowercased()) for \(without.map(\.displayName).joined(separator: ", "))."
        }
        // The zeta plot draws one record; one report per record draws each.
        if kind == .zeta, with.count > 1 {
            caption = [caption, "Shows \(with[0].displayName) only; one report per record draws each zeta distribution."]
                .compactMap { $0 }.joined(separator: " ")
            with = [with[0]]
        }
        return .graph(id: block.id, graph: ReportGraph(kind: kind, recordIDs: with.map(\.id), heightMillimeters: block.heightMillimeters, caption: caption))
    }

    private func results(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        let values = SummaryValue.allCases.filter { value in records.contains { value.value(in: $0) != nil } }
        guard !values.isEmpty else { return .note(id: block.id, text: "No results.") }
        if records.count == 1, let m = records.first {
            let rows = values.compactMap { value in value.value(in: m).map { ReportField(value.title, units.text($0, value)) } }
            return .fields(id: block.id, rows: rows)
        }
        let columns = ["Record"] + values.map { value in
            let unit = units.unit(value)
            return unit.isEmpty ? value.title : "\(value.title) (\(unit))"
        }
        let rows = records.map { m in
            [m.displayName] + values.map { value in value.value(in: m).map { units.number($0, value) } ?? "–" }
        }
        return .table(id: block.id, title: "Results", columns: columns, rows: rows)
    }

    private func peaks(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        let weighting = block.weighting
        let size = units.size
        var columns = ["Peak", "Size (\(size.symbol))", "% \(weighting.displayName)", "Width (\(size.symbol))"]
        if records.count > 1 { columns.insert("Record", at: 0) }
        var rows: [[String]] = []
        for m in records {
            for (index, peak) in (m.size?.peaks(weighting) ?? []).prefix(3).enumerated() {
                var row = [
                    "\(index + 1)",
                    units.number(peak.meanNanometers, as: size),
                    peak.areaPercent.map { Format.number($0, digits: 1) } ?? "–",
                    peak.widthNanometers.map { units.spread($0, as: size) } ?? "–",
                ]
                if records.count > 1 { row.insert(m.displayName, at: 0) }
                rows.append(row)
            }
        }
        guard !rows.isEmpty else {
            return .note(id: block.id, text: "No \(weighting.rawValue) peaks in \(records.count == 1 ? "this record" : "these records").")
        }
        return .table(id: block.id, title: "\(weighting.displayName) peaks", columns: columns, rows: rows)
    }

    private func statistics(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        // The text report's rule: averages and re-analyses of counted records are left out.
        let counted = ReplicateSummary.countedMembers(records)
        guard counted.count > 1 else {
            return .note(id: block.id, text: "Statistics need two or more repeats in one report.")
        }
        let summary = ReplicateSummary(counted)
        let rows = summary.rows.map { row in
            [row.value.title, row.meanText(in: units), row.relativeDeviationText ?? "–", row.rangeText(in: units), "\(row.statistics.count)"]
        }
        return .table(
            id: block.id,
            title: "Statistics over \(counted.count) \(ReplicateSummary.memberDescription(counted))",
            columns: ["Value", "Mean ± SD", "RSD", "Min – max", "n"],
            rows: rows
        )
    }

    private func quality(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        var lines: [String] = []
        for m in records {
            for finding in m.qualityFindings() {
                let line = "\(finding.title): \(finding.detail)"
                lines.append(records.count == 1 ? line : "\(m.displayName) · \(line)")
            }
        }
        return .lines(id: block.id, title: "Quality", lines: lines.isEmpty ? ["No quality findings."] : lines)
    }

    private func comments(_ block: ReportTemplateBlock, _ records: [DLSMeasurement]) -> ReportItem {
        let lines = records.compactMap { m -> String? in
            guard let comment = m.comment, !comment.isEmpty else { return nil }
            return records.count == 1 ? comment : "\(m.displayName): \(comment)"
        }
        return lines.isEmpty ? .note(id: block.id, text: "No comment.") : .lines(id: block.id, title: "Comment", lines: lines)
    }

    static func distinct(_ values: [String]) -> [String] {
        var seen: [String] = []
        for value in values where !seen.contains(value) { seen.append(value) }
        return seen
    }
}
