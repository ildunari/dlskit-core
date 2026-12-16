import Foundation

// A small PDF writer with no platform graphics library, so the batch report's PDF
// is made the same way by the app and by `dlskit report` on Linux. Pages are
// vector drawing and text in the PDF base fonts Helvetica and Helvetica-Bold,
// which every PDF reader has, so nothing is embedded. Those fonts cover Windows
// code page 1252 only: other characters are written as close ASCII
// (`PDFText.encode`). Streams are not compressed (Foundation on Linux has no
// deflate), which keeps the file readable as text.

/// Text in the PDF base fonts: encoding to WinAnsi bytes and measuring widths.
enum PDFText {
    enum Font: String {
        case regular = "F1"
        case bold = "F2"
    }

    /// Code page 1252 bytes for `text`. Characters outside it become close ASCII
    /// ("≤" as "<=", "⁻⁸" as "^-8", "Γ" as "Gamma"), anything else "?".
    static func encode(_ text: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(text.unicodeScalars.count)
        var inSuperscript = false
        for scalar in text.unicodeScalars {
            if let plain = superscripts[scalar] {
                if !inSuperscript { out.append(UInt8(ascii: "^")) }
                inSuperscript = true
                out.append(UInt8(ascii: plain))
                continue
            }
            inSuperscript = false
            let v = scalar.value
            if v == 0x09 || v == 0x0A || v == 0x0D {
                out.append(0x20)
            } else if (0x20...0x7E).contains(v) || (0xA0...0xFF).contains(v) {
                out.append(UInt8(v))
            } else if let byte = windows1252[scalar] {
                out.append(byte)
            } else if let ascii = substitutes[scalar] {
                for sub in ascii.unicodeScalars {
                    out.append(sub.value <= 0x7E ? UInt8(sub.value) : UInt8(ascii: "?"))
                }
            } else if scalar.properties.generalCategory == .nonspacingMark || v == 0xFE0F || v == 0x200D {
                // Combining accents and emoji joiners add nothing on their own.
                continue
            } else {
                out.append(UInt8(ascii: "?"))
            }
        }
        return out
    }

    /// Width in points of encoded text at `size`.
    static func width(_ bytes: [UInt8], font: Font, size: Double) -> Double {
        let table = font == .bold ? boldWidths : regularWidths
        var units = 0
        for byte in bytes {
            let index = Int(byte) - 32
            units += index >= 0 && index < table.count ? table[index] : 556
        }
        return Double(units) * size / 1000
    }

    static func width(_ text: String, font: Font, size: Double) -> Double {
        width(encode(text), font: font, size: size)
    }

    /// A PDF string literal: parentheses and backslashes escaped, bytes past
    /// ASCII written in octal.
    static func literal(_ bytes: [UInt8]) -> String {
        var s = "("
        for byte in bytes {
            switch byte {
            case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "\\"):
                s += "\\" + String(UnicodeScalar(byte))
            case 0x20...0x7E:
                s += String(UnicodeScalar(byte))
            default:
                s += "\\" + String(byte, radix: 8).leftPadded(to: 3)
            }
        }
        return s + ")"
    }

    private static let superscripts: [Unicode.Scalar: Unicode.Scalar] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-", "⁺": "+",
    ]

    private static let windows1252: [Unicode.Scalar: UInt8] = [
        "€": 0x80, "‚": 0x82, "ƒ": 0x83, "„": 0x84, "…": 0x85, "†": 0x86, "‡": 0x87, "ˆ": 0x88, "‰": 0x89,
        "Š": 0x8A, "‹": 0x8B, "Œ": 0x8C, "Ž": 0x8E, "‘": 0x91, "’": 0x92, "“": 0x93, "”": 0x94, "•": 0x95,
        "–": 0x96, "—": 0x97, "˜": 0x98, "™": 0x99, "š": 0x9A, "›": 0x9B, "œ": 0x9C, "ž": 0x9E, "Ÿ": 0x9F,
        // Greek mu and math dot operators map directly to their single-byte WinAnsi glyphs.
        "μ": 0xB5, "⋅": 0xB7, "∙": 0xB7,
    ]

    private static let substitutes: [Unicode.Scalar: String] = [
        "≤": "<=", "≥": ">=", "≈": "~", "≠": "!=", "−": "-", "‐": "-", "‑": "-", "→": "->", "←": "<-",
        "∞": "inf", "√": "sqrt", "✓": "yes", "✗": "no",
        "⚠": "!", "\u{2009}": " ", "\u{202F}": " ", "\u{2007}": " ", "\u{2002}": " ", "\u{2003}": " ",
        "Γ": "Gamma", "Δ": "Delta", "Θ": "Theta", "Λ": "Lambda", "Σ": "Sigma", "Ω": "Omega",
        "α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "ε": "epsilon", "ζ": "zeta", "η": "eta",
        "θ": "theta", "κ": "kappa", "λ": "lambda", "ν": "nu", "π": "pi", "ρ": "rho",
        "σ": "sigma", "τ": "tau", "φ": "phi", "χ": "chi", "ψ": "psi", "ω": "omega",
    ]

    // Helvetica and Helvetica-Bold advance widths (1/1000 em) for bytes 32–255,
    // from the Adobe font metrics, in WinAnsi order.
    private static let regularWidths: [Int] = [
        278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278,
        556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556,
        1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778,
        667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556,
        333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556,
        556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584, 350,
        556, 350, 222, 556, 333, 1000, 556, 556, 333, 1000, 667, 333, 1000, 350, 611, 350,
        350, 222, 222, 333, 333, 350, 556, 1000, 333, 1000, 500, 333, 944, 350, 500, 667,
        278, 333, 556, 556, 556, 556, 260, 556, 333, 737, 370, 556, 584, 333, 737, 333,
        400, 584, 333, 333, 333, 556, 537, 278, 333, 333, 365, 556, 834, 834, 834, 611,
        667, 667, 667, 667, 667, 667, 1000, 722, 667, 667, 667, 667, 278, 278, 278, 278,
        722, 722, 778, 778, 778, 778, 778, 584, 778, 722, 722, 722, 722, 667, 667, 611,
        556, 556, 556, 556, 556, 556, 889, 500, 556, 556, 556, 556, 278, 278, 278, 278,
        556, 556, 556, 556, 556, 556, 556, 584, 611, 556, 556, 556, 556, 500, 556, 500,
    ]

    private static let boldWidths: [Int] = [
        278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, 278,
        556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 333, 333, 584, 584, 584, 611,
        975, 722, 722, 722, 722, 667, 611, 778, 722, 278, 556, 722, 611, 833, 722, 778,
        667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 333, 278, 333, 584, 556,
        333, 556, 611, 556, 611, 556, 333, 611, 611, 278, 278, 556, 278, 889, 611, 611,
        611, 611, 389, 556, 333, 611, 556, 778, 556, 556, 500, 389, 280, 389, 584, 350,
        556, 350, 278, 556, 500, 1000, 556, 556, 333, 1000, 667, 333, 1000, 350, 611, 350,
        350, 278, 278, 500, 500, 350, 556, 1000, 333, 1000, 556, 333, 944, 350, 500, 667,
        278, 333, 556, 556, 556, 556, 280, 556, 333, 737, 370, 556, 584, 333, 737, 333,
        400, 584, 333, 333, 333, 611, 556, 278, 333, 333, 365, 556, 834, 834, 834, 611,
        722, 722, 722, 722, 722, 722, 1000, 722, 667, 667, 667, 667, 278, 278, 278, 278,
        722, 722, 778, 778, 778, 778, 778, 584, 778, 722, 722, 722, 722, 667, 667, 611,
        556, 556, 556, 556, 556, 556, 889, 556, 556, 556, 556, 556, 278, 278, 278, 278,
        611, 611, 611, 611, 611, 611, 611, 584, 611, 611, 611, 611, 611, 556, 611, 556,
    ]
}

private extension String {
    func leftPadded(to length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}

/// Drawing on one page, in points from the top-left corner. Gray levels run from
/// 0 (black) to 1 (white).
struct PDFCanvas {
    let width: Double
    let height: Double
    private(set) var operations = ""

    init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    private func n(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(format: "%.2f", r)
    }

    mutating func text(_ text: String, x: Double, y: Double, font: PDFText.Font = .regular, size: Double, gray: Double = 0, vertical: Bool = false) {
        let bytes = PDFText.encode(text)
        guard !bytes.isEmpty else { return }
        let matrix = vertical ? "0 1 -1 0 \(n(x)) \(n(height - y))" : "1 0 0 1 \(n(x)) \(n(height - y))"
        operations += "BT /\(font.rawValue) \(n(size)) Tf \(n(gray)) g \(matrix) Tm \(PDFText.literal(bytes)) Tj ET\n"
    }

    mutating func polyline(_ points: [(Double, Double)], width lineWidth: Double, gray: Double = 0, dashed: Bool = false) {
        guard let first = points.first, points.count >= 2 else { return }
        operations += "\(n(lineWidth)) w \(n(gray)) G " + (dashed ? "[3 2] 0 d " : "[] 0 d ")
        operations += "\(n(first.0)) \(n(height - first.1)) m"
        for p in points.dropFirst() { operations += " \(n(p.0)) \(n(height - p.1)) l" }
        operations += " S\n"
    }

    mutating func fillRect(x: Double, y: Double, width w: Double, height h: Double, gray: Double) {
        operations += "\(n(gray)) g \(n(x)) \(n(height - y - h)) \(n(w)) \(n(h)) re f\n"
    }

    mutating func strokeRect(x: Double, y: Double, width w: Double, height h: Double, lineWidth: Double, gray: Double) {
        operations += "\(n(lineWidth)) w \(n(gray)) G [] 0 d \(n(x)) \(n(height - y - h)) \(n(w)) \(n(h)) re S\n"
    }

    mutating func circle(x: Double, y: Double, radius r: Double, filled: Bool, gray: Double = 0) {
        let k = 0.5523 * r, cy = height - y
        operations += "1 w \(n(gray)) G \(n(gray)) g [] 0 d "
        operations += "\(n(x + r)) \(n(cy)) m "
        operations += "\(n(x + r)) \(n(cy + k)) \(n(x + k)) \(n(cy + r)) \(n(x)) \(n(cy + r)) c "
        operations += "\(n(x - k)) \(n(cy + r)) \(n(x - r)) \(n(cy + k)) \(n(x - r)) \(n(cy)) c "
        operations += "\(n(x - r)) \(n(cy - k)) \(n(x - k)) \(n(cy - r)) \(n(x)) \(n(cy - r)) c "
        operations += "\(n(x + k)) \(n(cy - r)) \(n(x + r)) \(n(cy - k)) \(n(x + r)) \(n(cy)) c "
        operations += filled ? "b\n" : "s\n"
    }
}

/// Pages in, one PDF file out.
struct PDFDocumentWriter {
    var title: String
    var producer: String
    var creationDate: Date

    func data(pages: [PDFCanvas]) -> Data {
        var out = Data("%PDF-1.4\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
        var offsets: [Int] = []
        func object(_ body: Data) {
            offsets.append(out.count)
            out += Data("\(offsets.count) 0 obj\n".utf8) + body + Data("\nendobj\n".utf8)
        }
        func object(_ body: String) { object(Data(body.utf8)) }

        // 1 catalog, 2 page tree, 3 and 4 fonts, 5 info, then a page and its contents per page.
        let pageIDs = pages.indices.map { 6 + $0 * 2 }
        let size = pages.first.map { "0 0 \(Int($0.width.rounded())) \(Int($0.height.rounded()))" } ?? "0 0 612 792"
        object("<< /Type /Catalog /Pages 2 0 R >>")
        object("<< /Type /Pages /Kids [\(pageIDs.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(pages.count) /MediaBox [\(size)] >>")
        object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
        object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>")
        object("<< /Title \(PDFText.literal(PDFText.encode(title))) /Producer \(PDFText.literal(PDFText.encode(producer))) /CreationDate (\(Self.date(creationDate))) >>")
        for (index, page) in pages.enumerated() {
            object("<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents \(pageIDs[index] + 1) 0 R >>")
            let stream = Data(page.operations.utf8)
            object(Data("<< /Length \(stream.count) >>\nstream\n".utf8) + stream + Data("endstream".utf8))
        }
        let xref = out.count
        var table = "xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { table += String(offset).leftPadded(to: 10) + " 00000 n \n" }
        table += "trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R /Info 5 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        out += Data(table.utf8)
        return out
    }

    /// `D:YYYYMMDDHHmmSSZ` in UTC.
    static func date(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "D:%04d%02d%02d%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}
