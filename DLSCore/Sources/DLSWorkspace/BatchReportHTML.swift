import Foundation

public extension BatchReport {
    /// The report as one self-contained HTML page: inline styles and inline SVG
    /// plots, no scripts, fonts or image files, so it opens offline and prints the
    /// same anywhere. Every number is
    /// the `text` the JSON carries, so the page and the JSON never disagree.
    /// Verdicts and severities are written out as words, so a grayscale print
    /// loses nothing; each set starts on a new printed page.
    func html() -> String {
        var h = HTMLWriter()
        h.raw("<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n")
        h.raw("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n")
        h.raw("<meta name=\"generator\" content=\"\(HTMLWriter.escape(software ?? "DLSKit"))\">\n")
        h.element("title", title)
        h.raw("<style>\(Self.style)</style>\n</head>\n<body>\n<main>\n")

        // Summary page.
        h.raw("<header>\n")
        h.element("h1", title)
        h.element("p", "Generated \(Self.timestamp(generatedAt))" + (software.map { " by \($0)" } ?? "") + ". Review policy: \(policy.label).", class: "meta")
        if let redaction { h.element("p", redaction.note, class: "meta") }
        h.raw("</header>\n")

        h.raw("<section aria-labelledby=\"totals\">\n")
        h.element("h2", "Totals", id: "totals")
        h.raw("<dl class=\"totals\">\n")
        for (label, value) in [
            ("Sets", totals.sets), ("Measured records", totals.measured), ("Counted", totals.counted),
            ("Excluded by the reviewer", totals.excluded), ("Duplicates", totals.duplicates),
            ("Averages and re-analyses (not counted)", totals.related),
        ] {
            h.raw("<div>")
            h.element("dt", label)
            h.element("dd", String(value))
            h.raw("</div>\n")
        }
        h.raw("</dl>\n")
        h.element("p", "Measured records leave duplicates out. Only measured records are repeats: an average or a re-analysis is listed with its set but never counted, so each measurement counts once.", class: "caption")
        h.raw("</section>\n")

        h.raw("<section aria-labelledby=\"overview\">\n")
        h.element("h2", "Sets", id: "overview")
        if sets.isEmpty {
            h.element("p", "The workspace has no records to review.")
        } else {
            h.table(
                caption: "Each set's verdict and reviewed result. The verdict is the worst of the set's own checks and its counted records'.",
                headers: ["Set", "Type", "Verdict", "Counted / measured", "Result"],
                rows: sets.enumerated().map { index, set in
                    [.link(set.name, "#set-\(index + 1)"), .text(set.type), .text(set.verdict),
                     .text("\(set.counted) of \(set.measured)"), .text(set.result.map { "\($0.quantity) \($0.text)" } ?? "–")]
                }
            )
        }
        h.raw("</section>\n")

        for (index, set) in sets.enumerated() {
            Self.section(set, anchor: "set-\(index + 1)", into: &h)
        }

        // Appendix.
        h.raw("<section class=\"set\" aria-labelledby=\"appendix\">\n")
        h.element("h2", "Method and limits", id: "appendix")
        h.element("h3", "Review policy: \(policy.label)")
        h.table(
            caption: "These thresholds are DLSKit's choices, not ISO 22412 or Malvern limits.",
            headers: ["Check", "Threshold"],
            rows: Self.policyRows(policy).map { [.text($0.0), .text($0.1)] }
        )
        h.element("h3", "Record checks")
        h.table(
            caption: "Each record's verdict comes from these checks. A record passes when every check that was enabled ran and none was raised; a check marked not run was not verified.",
            headers: ["Check", "Raised when", "Severity"],
            rows: recordCriteria.map { [.text($0.check), .text($0.rule), .text($0.severity)] }
        )
        h.element("h3", "What this report does not establish")
        h.list(limitations)
        h.raw("</section>\n")

        h.raw("</main>\n</body>\n</html>\n")
        return h.output
    }
}

extension BatchReport {
    static func section(_ set: SampleSet, anchor: String, into h: inout HTMLWriter) {
        h.raw("<section class=\"set\" aria-labelledby=\"\(anchor)\">\n")
        h.element("h2", set.name, id: anchor)
        h.element("p", "\(set.type) · Verdict: \(set.verdict)", class: "meta")
        h.element("p", set.summary, class: "summary")

        if set.result != nil || set.measuredResult != nil {
            h.raw("<dl class=\"result\">\n")
            if let result = set.result {
                h.raw("<div>")
                h.element("dt", "\(result.quantity), reviewed")
                h.element("dd", result.text)
                h.raw("</div>\n")
                if let rsd = result.relativeStandardDeviationPercent, rsd.isFinite, result.n > 1 {
                    h.raw("<div>")
                    h.element("dt", "RSD")
                    h.element("dd", Format.number(rsd, digits: 1) + " %")
                    h.raw("</div>\n")
                }
                h.raw("<div>")
                h.element("dt", "Independent n")
                h.element("dd", String(result.n))
                h.raw("</div>\n")
            } else {
                // Every measured record was left out: keep the original result so
                // the exclusions can be audited.
                h.raw("<div>")
                h.element("dt", "Reviewed result")
                h.element("dd", "None: no record counted")
                h.raw("</div>\n")
            }
            if let measured = set.measuredResult {
                h.raw("<div>")
                h.element("dt", "Before review")
                h.element("dd", "\(measured.text), n = \(measured.n)")
                h.raw("</div>\n")
            }
            h.raw("</dl>\n")
            // Each shown statistic gets its own basis: an excluded record can leave
            // a single reviewed value beside a before-review mean ± SD.
            let reviewedBasis = set.result?.basis
            let measuredBasis = set.measuredResult?.basis
            if let reviewedBasis, let measuredBasis, reviewedBasis != measuredBasis {
                h.element("p", "Basis, reviewed: \(reviewedBasis). Basis, before review: \(measuredBasis).", class: "caption")
            } else if let basis = reviewedBasis ?? measuredBasis {
                h.element("p", "Basis: \(basis).", class: "caption")
            }
        }

        if let plots = set.plots, !plots.isEmpty {
            h.element("h3", "Plots")
            for plot in plots {
                h.raw("<figure>\n")
                h.element("h4", plot.title)
                h.raw(ReportPlotDrawing(plot, width: 480, height: 260, textScale: 1.35).svg(title: plot.title) + "\n")
                h.element("figcaption", plot.caption)
                h.raw("</figure>\n")
            }
        }

        func conditionRows(_ list: [BatchReport.Condition]) -> [[HTMLWriter.Cell]] {
            list.map { c in
                let unit = c.unit.isEmpty ? "" : " \(c.unit)"
                let lines = c.entries.map { e in
                    let sources = e.sources.joined(separator: ", ")
                    return e.value.map { "\($0)\(unit) (\(sources))" } ?? sources
                }
                return [.text(c.setting), .text(lines.joined(separator: "\n"))]
            }
        }
        if !set.conditions.isEmpty {
            h.element("h3", "Conditions")
            h.table(
                caption: "Each distinct value across the counted records, with where it came from in brackets. More than one value means the repeats were not measured under the same conditions.",
                headers: ["Setting", "Values (source)"],
                rows: conditionRows(set.conditions)
            )
        }
        if let measured = set.measuredConditions, !measured.isEmpty {
            h.element("h3", "Conditions before review")
            h.table(
                caption: "The same over every measured record, the records behind the result before review.",
                headers: ["Setting", "Values (source)"],
                rows: conditionRows(measured)
            )
        }

        h.element("h3", "Findings")
        if set.findings.isEmpty && set.notAssessed.isEmpty {
            h.element("p", "The set-level checks found nothing.")
        } else {
            findings(set.findings, into: &h)
            if !set.notAssessed.isEmpty {
                h.element("h4", "Not assessed")
                h.list(set.notAssessed)
            }
        }
        if !set.notes.isEmpty {
            h.element("h4", "Notes")
            h.list(set.notes)
        }

        if !set.records.isEmpty {
            h.element("h3", "Records")
            h.table(
                caption: "Every measured record of the set, counted or not. The number is the record's position on the plots.",
                headers: ["Record", "File", "Measured", "Counted", "Verdict", "Values", "Results from"],
                rows: set.records.enumerated().map { index, r in
                    [.text("\(index + 1). \(r.name)"), .text("\(r.file) #\(r.record)"), .text(r.measuredAt ?? "–"),
                     .text(r.counted ? "Yes" : "No: \(r.notCountedBecause ?? "not counted")"), .text(r.verdict),
                     .text(r.values.map { "\($0.quantity) \($0.text)\($0.unit.isEmpty ? "" : " \($0.unit)")" }.joined(separator: "; ")),
                     .text(r.resultSource)]
                }
            )
            for r in set.records where !r.findings.isEmpty || !r.notAssessed.isEmpty || r.note != nil {
                h.element("h4", "\(r.name) (\(r.file) #\(r.record))")
                if let note = r.note { h.element("p", note, class: "caption") }
                findings(r.findings, into: &h)
                if !r.notAssessed.isEmpty {
                    h.element("p", "Not assessed:", class: "label")
                    h.list(r.notAssessed)
                }
            }
        }

        if !set.related.isEmpty {
            h.element("h3", "Listed, not counted")
            h.table(
                caption: "Averages and re-analyses that belong with this set. They are not separate measurements.",
                headers: ["Record", "File", "Why not counted", "Results from"],
                rows: set.related.map { [.text($0.name), .text("\($0.file) #\($0.record)"), .text($0.reason), .text($0.resultSource)] }
            )
        }
        h.raw("</section>\n")
    }

    static func findings(_ findings: [Finding], into h: inout HTMLWriter) {
        guard !findings.isEmpty else { return }
        h.raw("<ul class=\"findings\">\n")
        for f in findings {
            h.raw("<li>")
            h.raw("<p><span class=\"severity\">\(HTMLWriter.escape(f.severity.capitalized))</span> ")
            h.raw("<strong>\(HTMLWriter.escape(f.title))</strong></p>")
            h.element("p", f.observation)
            if let next = f.nextCheck { h.element("p", "Next check: \(next)", class: "next") }
            h.raw("</li>\n")
        }
        h.raw("</ul>\n")
    }

    static func policyRows(_ p: BatchReviewPolicy) -> [(String, String)] {
        var rows: [(String, String)] = [
            ("Temperature difference", "> \(Format.number(p.temperatureToleranceCelsius, digits: 1)) °C"),
            ("Viscosity, refractive index, dielectric constant; ionic strength and particle radius for Henry models", "> \(Format.number(p.relativePropertyTolerance * 100, digits: 1)) % relative"),
            ("Wavelength / angle", "> \(Format.number(p.wavelengthToleranceNanometers, digits: 1)) nm / > \(Format.number(p.angleToleranceDegrees, digits: 1))°"),
            ("Z-average RSD", "> \(Format.number(p.zAverageRSDWarningPercent, digits: 1)) %"),
            ("PdI SD", "> \(Format.number(p.polydispersitySDWarning, digits: 2))"),
            ("Zeta SD", "> \(Format.number(p.zetaSDWarningMillivolts, digits: 1)) mV"),
            ("Outlier modified z-score", "> \(Format.number(p.outlierModifiedZ, digits: 1)), with ≥ \(p.minimumRepeatsForOutlierScreen) counted repeats"),
            ("Outlier robust SD floor", "\(Format.number(p.outlierMinimumScalePercent, digits: 1)) % of median Z-average; \(Format.number(p.outlierMinimumScaleMillivolts, digits: 1)) mV for zeta"),
            ("Few repeats note", "< \(p.minimumRepeats) counted"),
        ]
        rows.append(("Correlogram fit checks", p.runsCorrelogramChecks ? "On" : "Off"))
        return rows
    }

    static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static let style = """
    :root{color-scheme:light dark;--page:#fff;--text:#18181b;--muted:#52525b;--line:#e4e4e7;--panel:#fafafa;--accent:#2f55e4}
    @media (prefers-color-scheme:dark){:root{--page:#09090b;--text:#fafafa;--muted:#a1a1aa;--line:#27272a;--panel:#18181b;--accent:#7c9bff}}
    *{box-sizing:border-box}
    body{margin:0;background:var(--page);color:var(--text);font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif}
    main{max-width:960px;margin:0 auto;padding:24px 16px 48px}
    h1,h2,h3,h4,p,li{overflow-wrap:anywhere}
    h1{font-size:26px;line-height:1.2;margin:0 0 8px}
    h2{font-size:20px;margin:32px 0 8px}
    h3{font-size:16px;margin:24px 0 8px}
    h4{font-size:15px;margin:16px 0 4px}
    p{margin:4px 0}
    a{color:var(--accent)}
    .meta,.caption,.label{color:var(--muted);font-size:13px}
    .summary{font-size:15px;margin:8px 0 12px}
    dl{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;margin:12px 0}
    dl div{border:1px solid var(--line);border-radius:12px;padding:10px 12px;background:var(--panel)}
    dt{color:var(--muted);font-size:12px}
    dd{margin:2px 0 0;font-size:17px;font-weight:600;font-variant-numeric:tabular-nums}
    .scroll{overflow-x:auto;border:1px solid var(--line);border-radius:12px;margin:8px 0}
    table{border-collapse:collapse;width:100%;min-width:560px;font-size:13px;font-variant-numeric:tabular-nums}
    caption{caption-side:bottom;text-align:left;color:var(--muted);font-size:12px;padding:8px 12px}
    th,td{text-align:left;vertical-align:top;padding:8px 12px;border-bottom:1px solid var(--line);overflow-wrap:anywhere;white-space:pre-line}
    tbody th{min-width:140px}
    thead th{background:var(--panel);font-weight:600}
    tbody tr:last-child td,tbody tr:last-child th{border-bottom:0}
    figure{margin:12px 0;border:1px solid var(--line);border-radius:12px;padding:10px 12px}
    figure h4{margin:0 0 4px}
    figcaption{color:var(--muted);font-size:12px;margin-top:4px}
    svg.plot{display:block;width:100%;height:auto;color:var(--text);font-family:inherit}
    ul{padding-left:20px;margin:4px 0}
    ul.findings{list-style:none;padding:0}
    ul.findings li{border:1px solid var(--line);border-radius:12px;padding:10px 12px;margin:8px 0}
    .severity{display:inline-block;border:1px solid var(--text);border-radius:6px;padding:0 6px;font-size:12px;font-weight:600;margin-right:4px}
    .next{color:var(--muted)}
    @media print{
      :root{color-scheme:light;--page:#fff;--text:#18181b;--muted:#52525b;--line:#e4e4e7;--panel:#fafafa;--accent:#2f55e4}
      main{max-width:none;padding:0}
      section.set{break-before:page}
      .scroll{overflow:visible}
      a{color:inherit;text-decoration:none}
      ul.findings li,dl div,tr,figure{break-inside:avoid}
    }
    """
}

/// Builds HTML text with every piece of data escaped.
struct HTMLWriter {
    enum Cell {
        case text(String)
        case link(String, String)
    }

    private(set) var output = ""

    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(c)
            }
        }
        return out
    }

    mutating func raw(_ text: String) { output += text }

    mutating func element(_ tag: String, _ text: String, id: String? = nil, class className: String? = nil) {
        var open = tag
        if let id { open += " id=\"\(Self.escape(id))\"" }
        if let className { open += " class=\"\(className)\"" }
        output += "<\(open)>\(Self.escape(text))</\(tag)>\n"
    }

    mutating func list(_ items: [String]) {
        guard !items.isEmpty else { return }
        output += "<ul>\n"
        for item in items { element("li", item) }
        output += "</ul>\n"
    }

    /// The first column is each row's header, so a screen reader reads a cell with
    /// both its column and its row.
    mutating func table(caption: String, headers: [String], rows: [[Cell]]) {
        output += "<div class=\"scroll\"><table>\n"
        element("caption", caption)
        output += "<thead><tr>"
        for header in headers { output += "<th scope=\"col\">\(Self.escape(header))</th>" }
        output += "</tr></thead>\n<tbody>\n"
        for row in rows {
            output += "<tr>"
            for (index, cell) in row.enumerated() {
                let tag = index == 0 ? "th scope=\"row\"" : "td"
                let close = index == 0 ? "th" : "td"
                switch cell {
                case .text(let text): output += "<\(tag)>\(Self.escape(text))</\(close)>"
                case .link(let text, let href): output += "<\(tag)><a href=\"\(Self.escape(href))\">\(Self.escape(text))</a></\(close)>"
                }
            }
            output += "</tr>\n"
        }
        output += "</tbody>\n</table></div>\n"
    }
}
