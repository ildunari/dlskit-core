import Foundation

public extension BatchReport {
    /// The report as a PDF: the same sections, numbers and plots as `html()`, laid
    /// out on `paper`. Each set and the method appendix start on a new page, and
    /// every page has the title and its page number at the foot. Built by
    /// `PDFWriter.swift`, so it is the same file on macOS, iOS and Linux.
    /// The PDF base fonts cover Western European text only; other characters in
    /// names are written as close ASCII or "?", so the HTML is the full copy.
    func pdf(paper: ReportOptions.Paper = .usLetter) -> Data {
        var layout = PDFReportLayout(width: paper.width, height: paper.height)
        layout.heading(title, size: 20)
        layout.paragraph("Generated \(Self.timestamp(generatedAt))" + (software.map { " by \($0)" } ?? "") + ". Review policy: \(policy.label).", size: 9, gray: 0.35)
        if let redaction { layout.paragraph(redaction.note, size: 9, gray: 0.35) }

        layout.heading("Totals", size: 14)
        layout.table(headers: ["Count", "Records"], rows: [
            ["Sets", String(totals.sets)], ["Measured records", String(totals.measured)], ["Counted", String(totals.counted)],
            ["Excluded by the reviewer", String(totals.excluded)], ["Duplicates", String(totals.duplicates)],
            ["Averages and re-analyses (not counted)", String(totals.related)],
        ], weights: [3, 1])
        layout.paragraph("Measured records leave duplicates out. Only measured records are repeats: an average or a re-analysis is listed with its set but never counted, so each measurement counts once.", size: 8, gray: 0.35)

        layout.heading("Sets", size: 14)
        if sets.isEmpty {
            layout.paragraph("The workspace has no records to review.")
        } else {
            layout.table(
                headers: ["Set", "Type", "Verdict", "Counted / measured", "Result"],
                rows: sets.map { set in
                    [set.name, set.type, set.verdict, "\(set.counted) of \(set.measured)", set.result.map { "\($0.quantity) \($0.text)" } ?? "–"]
                },
                weights: [3, 1.2, 1.2, 1.4, 2.6]
            )
            layout.paragraph("Each set's verdict and reviewed result. The verdict is the worst of the set's own checks and its counted records'.", size: 8, gray: 0.35)
        }

        for set in sets {
            layout.newPage()
            Self.section(set, into: &layout)
        }

        layout.newPage()
        layout.heading("Method and limits", size: 16)
        layout.heading("Review policy: \(policy.label)", size: 12)
        layout.table(headers: ["Check", "Threshold"], rows: Self.policyRows(policy).map { [$0.0, $0.1] }, weights: [3, 2])
        layout.paragraph("These thresholds are DLSKit's choices, not ISO 22412 or Malvern limits.", size: 8, gray: 0.35)
        layout.heading("Record checks", size: 12)
        layout.table(headers: ["Check", "Raised when", "Severity"], rows: recordCriteria.map { [$0.check, $0.rule, $0.severity] }, weights: [1.6, 3.4, 1.2])
        layout.paragraph("Each record's verdict comes from these checks. A record passes when every check that was enabled ran and none was raised; a check marked not run was not verified.", size: 8, gray: 0.35)
        layout.heading("What this report does not establish", size: 12)
        layout.list(limitations)

        return PDFDocumentWriter(title: title, producer: software ?? "DLSKit", creationDate: generatedAt)
            .data(pages: layout.finishedPages(footer: title))
    }
}

private extension BatchReport {
    static func section(_ set: SampleSet, into layout: inout PDFReportLayout) {
        layout.heading(set.name, size: 16)
        layout.paragraph("\(set.type) · Verdict: \(set.verdict)", size: 9, gray: 0.35)
        layout.paragraph(set.summary)

        if set.result != nil || set.measuredResult != nil {
            var rows: [[String]] = []
            if let result = set.result {
                rows.append(["\(result.quantity), reviewed", result.text])
                if let rsd = result.relativeStandardDeviationPercent, rsd.isFinite, result.n > 1 {
                    rows.append(["RSD", Format.number(rsd, digits: 1) + " %"])
                }
                rows.append(["Independent n", String(result.n)])
            } else {
                rows.append(["Reviewed result", "None: no record counted"])
            }
            if let measured = set.measuredResult {
                rows.append(["Before review", "\(measured.text), n = \(measured.n)"])
            }
            layout.table(headers: ["Result", "Value"], rows: rows, weights: [2, 3])
            let reviewedBasis = set.result?.basis
            let measuredBasis = set.measuredResult?.basis
            if let reviewedBasis, let measuredBasis, reviewedBasis != measuredBasis {
                layout.paragraph("Basis, reviewed: \(reviewedBasis). Basis, before review: \(measuredBasis).", size: 8, gray: 0.35)
            } else if let basis = reviewedBasis ?? measuredBasis {
                layout.paragraph("Basis: \(basis).", size: 8, gray: 0.35)
            }
        }

        for plot in set.plots ?? [] {
            layout.plot(plot)
        }

        func conditionRows(_ list: [BatchReport.Condition]) -> [[String]] {
            list.map { c in
                let unit = c.unit.isEmpty ? "" : " \(c.unit)"
                let lines = c.entries.map { e in
                    let sources = e.sources.joined(separator: ", ")
                    return e.value.map { "\($0)\(unit) (\(sources))" } ?? sources
                }
                return [c.setting, lines.joined(separator: "\n")]
            }
        }
        if !set.conditions.isEmpty {
            layout.heading("Conditions", size: 12)
            layout.table(headers: ["Setting", "Values (source)"], rows: conditionRows(set.conditions), weights: [1.4, 4])
            layout.paragraph("Each distinct value across the counted records, with where it came from in brackets. More than one value means the repeats were not measured under the same conditions.", size: 8, gray: 0.35)
        }
        if let measured = set.measuredConditions, !measured.isEmpty {
            layout.heading("Conditions before review", size: 12)
            layout.table(headers: ["Setting", "Values (source)"], rows: conditionRows(measured), weights: [1.4, 4])
            layout.paragraph("The same over every measured record, the records behind the result before review.", size: 8, gray: 0.35)
        }

        layout.heading("Findings", size: 12)
        if set.findings.isEmpty && set.notAssessed.isEmpty {
            layout.paragraph("The set-level checks found nothing.")
        } else {
            findings(set.findings, into: &layout)
            if !set.notAssessed.isEmpty {
                layout.heading("Not assessed", size: 10)
                layout.list(set.notAssessed)
            }
        }
        if !set.notes.isEmpty {
            layout.heading("Notes", size: 10)
            layout.list(set.notes)
        }

        if !set.records.isEmpty {
            layout.heading("Records", size: 12)
            layout.table(
                headers: ["Record", "File", "Measured", "Counted", "Verdict", "Values", "Results from"],
                rows: set.records.enumerated().map { index, r in
                    ["\(index + 1). \(r.name)", "\(r.file) #\(r.record)", r.measuredAt ?? "–",
                     r.counted ? "Yes" : "No: \(r.notCountedBecause ?? "not counted")", r.verdict,
                     r.values.map { "\($0.quantity) \($0.text)\($0.unit.isEmpty ? "" : " \($0.unit)")" }.joined(separator: "\n"),
                     r.resultSource]
                },
                weights: [1.6, 1.4, 1.2, 1.2, 0.9, 1.9, 1.6],
                size: 7
            )
            layout.paragraph("Every measured record of the set, counted or not. The number is the record's position on the plots.", size: 8, gray: 0.35)
            for r in set.records where !r.findings.isEmpty || !r.notAssessed.isEmpty || r.note != nil {
                layout.heading("\(r.name) (\(r.file) #\(r.record))", size: 10)
                if let note = r.note { layout.paragraph(note, size: 8, gray: 0.35) }
                findings(r.findings, into: &layout)
                if !r.notAssessed.isEmpty {
                    layout.paragraph("Not assessed:", size: 8, gray: 0.35)
                    layout.list(r.notAssessed)
                }
            }
        }

        if !set.related.isEmpty {
            layout.heading("Listed, not counted", size: 12)
            layout.table(
                headers: ["Record", "File", "Why not counted", "Results from"],
                rows: set.related.map { [$0.name, "\($0.file) #\($0.record)", $0.reason, $0.resultSource] },
                weights: [1.6, 1.4, 2.4, 1.6]
            )
            layout.paragraph("Averages and re-analyses that belong with this set. They are not separate measurements.", size: 8, gray: 0.35)
        }
    }

    static func findings(_ findings: [Finding], into layout: inout PDFReportLayout) {
        for f in findings {
            layout.finding(severity: f.severity.capitalized, title: f.title, observation: f.observation, nextCheck: f.nextCheck)
        }
    }
}

/// Flows headings, paragraphs, tables and plots down pages, starting a new page
/// when the next piece does not fit. A table repeats its header on each page.
struct PDFReportLayout {
    let width: Double
    let height: Double
    let margin = 50.0
    private var pages: [PDFCanvas] = []
    private var page: PDFCanvas
    private var y: Double

    init(width: Double, height: Double) {
        self.width = width
        self.height = height
        page = PDFCanvas(width: width, height: height)
        y = margin
    }

    private var contentWidth: Double { width - 2 * margin }
    /// Leaves room for the footer.
    private var bottom: Double { height - margin - 14 }
    private var pageIsEmpty: Bool { y <= margin + 0.1 }

    mutating func newPage() {
        guard !pageIsEmpty else { return }
        pages.append(page)
        page = PDFCanvas(width: width, height: height)
        y = margin
    }

    private mutating func ensure(_ needed: Double) {
        if y + needed > bottom { newPage() }
    }

    /// The pages, each with "title · Page n of N" at its foot.
    mutating func finishedPages(footer: String) -> [PDFCanvas] {
        if !pageIsEmpty || pages.isEmpty { pages.append(page) }
        let count = pages.count
        return pages.enumerated().map { index, page in
            var page = page
            let number = "Page \(index + 1) of \(count)"
            let numberWidth = PDFText.width(number, font: .regular, size: 8)
            let title = Self.fitted(footer, width: contentWidth - numberWidth - 16, font: .regular, size: 8)
            page.text(title, x: margin, y: height - margin + 6, size: 8, gray: 0.45)
            page.text(number, x: width - margin - numberWidth, y: height - margin + 6, size: 8, gray: 0.45)
            return page
        }
    }

    // MARK: Pieces

    mutating func heading(_ text: String, size: Double) {
        let lines = Self.wrap(text, width: contentWidth, font: .bold, size: size)
        let lineHeight = size * 1.25
        // Keep a heading with at least a few lines of what follows it.
        ensure(Double(lines.count) * lineHeight + size * 0.6 + 40)
        y += pageIsEmpty ? 0 : size * 0.6
        for line in lines {
            y += lineHeight
            page.text(line, x: margin, y: y - lineHeight * 0.25, font: .bold, size: size)
        }
        y += 4
    }

    mutating func paragraph(_ text: String, size: Double = 10, gray: Double = 0, indent: Double = 0) {
        let lineHeight = size * 1.35
        for line in Self.wrap(text, width: contentWidth - indent, font: .regular, size: size) {
            ensure(lineHeight)
            y += lineHeight
            page.text(line, x: margin + indent, y: y - lineHeight * 0.28, size: size, gray: gray)
        }
        y += 3
    }

    mutating func list(_ items: [String]) {
        for item in items {
            let lineHeight = 10 * 1.35
            let lines = Self.wrap(item, width: contentWidth - 12, font: .regular, size: 10)
            for (index, line) in lines.enumerated() {
                ensure(lineHeight)
                y += lineHeight
                if index == 0 { page.text("\u{2022}", x: margin + 2, y: y - lineHeight * 0.28, size: 10) }
                page.text(line, x: margin + 12, y: y - lineHeight * 0.28, size: 10)
            }
            y += 2
        }
        y += 2
    }

    mutating func finding(severity: String, title: String, observation: String, nextCheck: String?) {
        let inner = contentWidth - 16
        let head = Self.wrap("\(severity): \(title)", width: inner, font: .bold, size: 9)
        let body = Self.wrap(observation, width: inner, font: .regular, size: 9)
        let next = nextCheck.map { Self.wrap("Next check: \($0)", width: inner, font: .regular, size: 9) } ?? []
        let lineHeight = 9 * 1.35
        let padding = 6.0
        var styledLines: [(text: String, font: PDFText.Font, gray: Double)] = []
        styledLines.reserveCapacity(head.count + body.count + next.count)
        for line in head { styledLines.append((line, .bold, 0.0)) }
        for line in body { styledLines.append((line, .regular, 0.0)) }
        for line in next { styledLines.append((line, .regular, 0.35)) }
        let fullBoxHeight = Double(styledLines.count) * lineHeight + 2 * padding
        if fullBoxHeight + 6 <= bottom - margin {
            ensure(fullBoxHeight + 6)
        }
        var cursor = 0
        while cursor < styledLines.count {
            let remaining = styledLines.count - cursor
            let available = bottom - (y + 3) - 2 * padding
            let fitting = Int((available / lineHeight).rounded(.down))
            if fitting < 1 || (!pageIsEmpty && fitting < min(remaining, 3)) {
                newPage()
                continue
            }
            let take = min(remaining, max(1, fitting))
            let slice = styledLines[cursor..<(cursor + take)]
            let top = y + 3
            let boxHeight = Double(slice.count) * lineHeight + 2 * padding
            page.strokeRect(x: margin, y: top, width: contentWidth, height: boxHeight, lineWidth: 0.75, gray: 0.8)
            y = top + padding
            for item in slice {
                y += lineHeight
                page.text(item.text, x: margin + 8, y: y - lineHeight * 0.28, font: item.font, size: 9, gray: item.gray)
            }
            y = top + boxHeight + 6
            cursor += take
            if cursor < styledLines.count {
                newPage()
            }
        }
    }

    mutating func plot(_ plot: BatchReport.Plot) {
        let plotHeight = 190.0
        let caption = Self.wrap(plot.caption, width: contentWidth, font: .regular, size: 8)
        ensure(16 + plotHeight + Double(caption.count) * 11 + 8)
        y += 14
        page.text(plot.title, x: margin, y: y - 3, font: .bold, size: 10)
        let drawing = ReportPlotDrawing(plot, width: contentWidth, height: plotHeight)
        let ox = margin, oy = y
        func gray(_ ink: Double) -> Double { min(max(ink, 0), 1) }
        for r in drawing.fills {
            page.fillRect(x: ox + r.x, y: oy + r.y, width: r.width, height: r.height, gray: gray(r.ink))
        }
        for line in drawing.lines {
            page.polyline(line.points.map { (ox + $0.0, oy + $0.1) }, width: line.width, gray: gray(line.ink), dashed: line.dashed)
        }
        for m in drawing.marks {
            page.circle(x: ox + m.x, y: oy + m.y, radius: m.radius, filled: m.filled)
        }
        for l in drawing.labels {
            let w = PDFText.width(l.text, font: .regular, size: l.size)
            let shift = switch l.anchor { case .start: 0.0; case .middle: w / 2; case .end: w }
            if l.vertical {
                page.text(l.text, x: ox + l.x, y: oy + l.y + shift, size: l.size, gray: 0.2, vertical: true)
            } else {
                page.text(l.text, x: ox + l.x - shift, y: oy + l.y, size: l.size, gray: 0.2)
            }
        }
        y += plotHeight
        for line in caption {
            y += 11
            page.text(line, x: margin, y: y - 3, size: 8, gray: 0.35)
        }
        y += 6
    }

    /// A table with wrapped cells; the first column is bold, like a row header.
    mutating func table(headers: [String], rows: [[String]], weights: [Double], size: Double = 8) {
        let total = weights.reduce(0, +)
        let widths = weights.map { $0 / total * contentWidth }
        let padding = 4.0
        let lineHeight = size * 1.3
        func cellLines(_ row: [String], header: Bool) -> [[String]] {
            row.enumerated().map { index, text in
                let font: PDFText.Font = header || index == 0 ? .bold : .regular
                return Self.wrap(text, width: widths[min(index, widths.count - 1)] - 2 * padding, font: font, size: size)
            }
        }
        func height(_ lines: [[String]]) -> Double {
            Double(lines.map(\.count).max() ?? 1) * lineHeight + 2 * padding
        }
        func draw(_ lines: [[String]], header: Bool) {
            let h = height(lines)
            if header { page.fillRect(x: margin, y: y, width: contentWidth, height: h, gray: 0.94) }
            var x = margin
            for (index, cell) in lines.enumerated() {
                let font: PDFText.Font = header || index == 0 ? .bold : .regular
                for (n, line) in cell.enumerated() {
                    page.text(line, x: x + padding, y: y + padding + Double(n + 1) * lineHeight - lineHeight * 0.25, font: font, size: size)
                }
                x += widths[min(index, widths.count - 1)]
            }
            y += h
            page.polyline([(margin, y), (margin + contentWidth, y)], width: 0.5, gray: 0.82)
        }
        let headerLines = cellLines(headers, header: true)
        let headerHeight = height(headerLines)
        let rowLines = rows.map { cellLines($0, header: false) }
        ensure(headerHeight + (rowLines.first.map(height) ?? 0) + 2)
        y += 2
        draw(headerLines, header: true)
        for row in rowLines {
            // A row taller than a whole page (a long exclusion reason, say) goes on
            // in pieces under a repeated header instead of running off the page.
            var lines = row
            while true {
                if y + height(lines) <= bottom {
                    draw(lines, header: false)
                    break
                }
                let fitting = Int(((bottom - y - 2 * padding) / lineHeight).rounded(.down))
                if fitting < 1 || (fitting < 3 && y > margin + headerHeight + 1) {
                    newPage()
                    draw(headerLines, header: true)
                    continue
                }
                draw(lines.map { Array($0.prefix(fitting)) }, header: false)
                lines = lines.map { Array($0.dropFirst(fitting)) }
                newPage()
                draw(headerLines, header: true)
            }
        }
        y += 4
    }

    // MARK: Text

    /// Lines of at most `width` points, breaking at spaces, at newlines, and inside
    /// a word too long for a line.
    static func wrap(_ text: String, width: Double, font: PDFText.Font, size: Double) -> [String] {
        var lines: [String] = []
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = ""
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
                let candidate = line.isEmpty ? word : line + " " + word
                if PDFText.width(candidate, font: font, size: size) <= width {
                    line = candidate
                    continue
                }
                if !line.isEmpty { lines.append(line) }
                line = ""
                var rest = word
                while PDFText.width(rest, font: font, size: size) > width, rest.count > 1 {
                    var cut = rest.count - 1
                    while cut > 1, PDFText.width(String(rest.prefix(cut)), font: font, size: size) > width { cut -= 1 }
                    lines.append(String(rest.prefix(cut)))
                    rest = String(rest.dropFirst(cut))
                }
                line = rest
            }
            lines.append(line)
        }
        return lines.isEmpty ? [""] : lines
    }

    /// `text` cut to fit `width`, ending with an ellipsis when cut.
    static func fitted(_ text: String, width: Double, font: PDFText.Font, size: Double) -> String {
        guard PDFText.width(text, font: font, size: size) > width else { return text }
        var cut = text
        while !cut.isEmpty, PDFText.width(cut + "…", font: font, size: size) > width { cut.removeLast() }
        return cut + "…"
    }
}
