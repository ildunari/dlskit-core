import Foundation

/// What goes into a PDF report (iOS Figma 17, and the Mac Export sheet): the
/// layout, the paper and the sections.
public struct ReportOptions: Sendable, Codable, Equatable {
    public enum Template: String, Sendable, Codable, CaseIterable, Identifiable {
        /// All records together: one overlay plot and one results table.
        case summary
        /// Each record on its own page, with its own plots and numbers.
        case perRecord

        public var id: Self { self }

        public var title: String {
            switch self {
            case .summary: "Lab summary"
            case .perRecord: "One page per record"
            }
        }
    }

    public enum Paper: String, Sendable, Codable, CaseIterable, Identifiable {
        case usLetter, a4

        public var id: Self { self }

        public var title: String {
            switch self {
            case .usLetter: "US Letter"
            case .a4: "A4"
            }
        }

        /// The page size in PDF points (1/72 inch).
        public var width: Double { self == .usLetter ? 612 : 595 }
        public var height: Double { self == .usLetter ? 792 : 842 }
    }

    public enum Section: String, Sendable, Codable, CaseIterable, Identifiable {
        case sizeDistribution, correlogram, resultsTable, qualityFlags, sampleSettings

        public var id: Self { self }

        public var title: String {
            switch self {
            case .sizeDistribution: "Size distribution"
            case .correlogram: "Correlogram"
            case .resultsTable: "Results table"
            case .qualityFlags: "Quality flags"
            case .sampleSettings: "Sample settings"
            }
        }
    }

    public var template: Template
    public var paper: Paper
    public var sections: Set<Section>

    public init(template: Template = .summary, paper: Paper = .defaultForLocale, sections: Set<Section> = [.sizeDistribution, .resultsTable, .qualityFlags]) {
        self.template = template
        self.paper = paper
        self.sections = sections
    }
}

public extension ReportOptions.Paper {
    /// US Letter in the United States, Canada and a few others; A4 elsewhere.
    static var defaultForLocale: Self {
        let letterRegions: Set<String> = ["US", "CA", "MX", "PH", "CL", "CO", "VE", "GT", "PR"]
        return letterRegions.contains(Locale.current.region?.identifier ?? "US") ? .usLetter : .a4
    }
}

/// One part of a report page. Tables carry the slice of rows that fits the page,
/// so a long table continues on the next one.
public enum ReportBlock: Sendable, Equatable {
    /// The report title, the subtitle and the date. First page only.
    case title
    /// One record's name and its key numbers (per-record template).
    case recordHeader(DLSMeasurement.ID)
    case sizeDistribution([DLSMeasurement.ID])
    case correlogram([DLSMeasurement.ID])
    /// Rows `rows` of the results table over `records`, with the column header.
    case resultsTable(records: [DLSMeasurement.ID], rows: Range<Int>)
    /// Findings `findings` of one record, or the "none" line (nil) when no record
    /// has findings. A long list continues on the next page.
    case qualityFlags(DLSMeasurement.ID?, findings: Range<Int>)
    case sampleSettings(records: [DLSMeasurement.ID], rows: Range<Int>)
}

public struct ReportPage: Sendable, Equatable {
    public var blocks: [ReportBlock]
}

/// Splits a report into pages. Every block has a fixed height, and the views that
/// draw the pages use the same heights (`ReportPlan.Metrics`), so what the plan
/// puts on a page is what fits there.
public enum ReportPlan {
    public enum Metrics {
        public static let margin: Double = 48
        /// Space for the page number at the bottom.
        public static let footer: Double = 24
        /// Gap between blocks.
        public static let gap: Double = 16
        public static let title: Double = 56
        public static let recordHeader: Double = 64
        public static let plot: Double = 230
        public static let sectionHeading: Double = 22
        public static let tableHeader: Double = 20
        public static let tableRow: Double = 18
        /// The record name line above a record's findings.
        public static let flagsHeading: Double = 20
        /// One finding: its title and up to two lines of detail.
        public static let finding: Double = 40

        public static func contentHeight(_ paper: ReportOptions.Paper) -> Double {
            paper.height - 2 * margin - footer
        }

        public static func contentWidth(_ paper: ReportOptions.Paper) -> Double {
            paper.width - 2 * margin
        }
    }

    /// The pages for `records` in their given order. `findings` gives each record's
    /// quality finding count (the views list them); records missing from it count
    /// as having none.
    public static func pages(_ records: [DLSMeasurement], options: ReportOptions, findings: [DLSMeasurement.ID: Int] = [:]) -> [ReportPage] {
        guard !records.isEmpty else { return [] }
        var packer = Packer(height: Metrics.contentHeight(options.paper))
        let sections = options.sections
        let ids = records.map(\.id)

        switch options.template {
        case .summary:
            packer.place(.title, height: Metrics.title)
            if sections.contains(.sizeDistribution) {
                packer.place(.sizeDistribution(ids), height: Metrics.sectionHeading + Metrics.plot)
            }
            if sections.contains(.correlogram) {
                packer.place(.correlogram(ids), height: Metrics.sectionHeading + Metrics.plot)
            }
            if sections.contains(.resultsTable) {
                packer.table(count: ids.count) { .resultsTable(records: ids, rows: $0) }
            }
            if sections.contains(.qualityFlags) {
                flags(ids, findings: findings, into: &packer)
            }
            if sections.contains(.sampleSettings) {
                packer.table(count: ids.count) { .sampleSettings(records: ids, rows: $0) }
            }
        case .perRecord:
            for (index, id) in ids.enumerated() {
                if index > 0 { packer.breakPage() } else { packer.place(.title, height: Metrics.title) }
                packer.place(.recordHeader(id), height: Metrics.recordHeader)
                if sections.contains(.sizeDistribution) {
                    packer.place(.sizeDistribution([id]), height: Metrics.sectionHeading + Metrics.plot)
                }
                if sections.contains(.correlogram) {
                    packer.place(.correlogram([id]), height: Metrics.sectionHeading + Metrics.plot)
                }
                if sections.contains(.resultsTable) {
                    packer.table(count: 1) { .resultsTable(records: [id], rows: $0) }
                }
                if sections.contains(.qualityFlags) {
                    flags([id], findings: findings, into: &packer)
                }
                if sections.contains(.sampleSettings) {
                    packer.table(count: 1) { .sampleSettings(records: [id], rows: $0) }
                }
            }
        }
        return packer.finish()
    }

    /// One block per record that has findings, split where the page ends, or a
    /// single "none" block. The first block carries the section heading; every
    /// block repeats the record name.
    private static func flags(_ ids: [DLSMeasurement.ID], findings: [DLSMeasurement.ID: Int], into packer: inout Packer) {
        let flagged = ids.filter { (findings[$0] ?? 0) > 0 }
        if flagged.isEmpty {
            packer.place(.qualityFlags(nil, findings: 0..<0), height: Metrics.sectionHeading + Metrics.tableRow)
            return
        }
        for (index, id) in flagged.enumerated() {
            packer.rows(count: findings[id] ?? 0, rowHeight: Metrics.finding, minimum: 2) { start in
                (index == 0 && start == 0 ? Metrics.sectionHeading : 0) + Metrics.flagsHeading
            } block: { .qualityFlags(id, findings: $0) }
        }
    }

    /// Fills pages top to bottom. A block that does not fit starts a new page; a
    /// block taller than a whole page still gets a page of its own.
    private struct Packer {
        let height: Double
        var pages: [ReportPage] = []
        var current: [ReportBlock] = []
        var used: Double = 0

        init(height: Double) {
            self.height = height
        }

        private var remaining: Double {
            height - used - (current.isEmpty ? 0 : Metrics.gap)
        }

        mutating func place(_ block: ReportBlock, height blockHeight: Double) {
            if !current.isEmpty, blockHeight > remaining {
                breakPage()
            }
            used += (current.isEmpty ? 0 : Metrics.gap) + blockHeight
            current.append(block)
        }

        /// A table of `count` rows, split where the page ends. Each slice repeats
        /// the heading and the column header.
        mutating func table(count: Int, block: (Range<Int>) -> ReportBlock) {
            rows(count: count, rowHeight: Metrics.tableRow, minimum: 3,
                 fixed: { _ in Metrics.sectionHeading + Metrics.tableHeader }, block: block)
        }

        /// `count` rows of `rowHeight`, split where the page ends. `fixed` gives the
        /// height above the rows of the slice starting at a row (headings). A slice
        /// that would hold fewer than `minimum` rows starts a new page instead.
        mutating func rows(count: Int, rowHeight: Double, minimum: Int, fixed: (Int) -> Double, block: (Range<Int>) -> ReportBlock) {
            var start = 0
            while start < count {
                let top = fixed(start)
                var fitting = Int(((remaining - top) / rowHeight).rounded(.down))
                if fitting < min(minimum, count - start), !current.isEmpty {
                    breakPage()
                    fitting = Int(((remaining - top) / rowHeight).rounded(.down))
                }
                let end = min(count, start + max(1, fitting))
                place(block(start..<end), height: top + Double(end - start) * rowHeight)
                start = end
            }
        }

        mutating func breakPage() {
            guard !current.isEmpty else { return }
            pages.append(ReportPage(blocks: current))
            current = []
            used = 0
        }

        mutating func finish() -> [ReportPage] {
            breakPage()
            return pages
        }
    }
}
