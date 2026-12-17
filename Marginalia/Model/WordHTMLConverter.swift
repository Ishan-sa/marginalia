import Foundation

/// Turns a Word (.docx) file into HTML that keeps its look: headings, fonts,
/// sizes, colours, alignment, numbered and bulleted lists, tables, images
/// and page breaks, laid out on the document's own page size and margins.
///
/// Used on the Mac, whose WebKit can't open Word files itself. The HTML is
/// then printed to PDF like any web page.
struct WordHTMLConverter {
    struct Output {
        let html: String
        /// Page size and margins from the document, in points.
        let pageSize: CGSize
        let margins: (top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat)
    }

    enum ConvertError: Error { case notAWordFile }

    private let zip: ZipArchive
    private let relationships: [String: String]
    private let styles: [String: Style]
    private let defaultRun: RunStyle
    private let numberFormats: [String: [Int: String]]  // numId → level → format
    private var counters: [String: [Int: Int]] = [:]     // numId → level → count

    static func convert(_ data: Data) throws -> Output {
        let zip = try ZipArchive(data: data)
        guard let documentXML = try zip.contents(of: "word/document.xml"),
              let document = XMLTree.parse(documentXML),
              let body = document.child("body") else { throw ConvertError.notAWordFile }
        var converter = WordHTMLConverter(zip: zip)
        return converter.render(body)
    }

    private init(zip: ZipArchive) {
        self.zip = zip
        relationships = OfficeRelationships.targets(for: "word/document.xml", in: zip)
        let stylesRoot = (try? zip.contents(of: "word/styles.xml")).flatMap { $0 }.flatMap(XMLTree.parse)
        styles = Self.readStyles(stylesRoot)
        defaultRun = RunStyle(stylesRoot?.path("docDefaults", "rPrDefault", "rPr"))
        let numbering = (try? zip.contents(of: "word/numbering.xml")).flatMap { $0 }.flatMap(XMLTree.parse)
        numberFormats = Self.readNumbering(numbering)
    }

    // MARK: Styles

    /// The parts of a run's formatting Marginalia keeps.
    struct RunStyle {
        var bold: Bool?
        var italic: Bool?
        var underline: Bool?
        var strike: Bool?
        var size: CGFloat?          // points
        var color: String?          // hex
        var highlight: String?      // CSS colour
        var font: String?
        var smallCaps: Bool?
        var caps: Bool?
        var vertical: String?       // superscript / subscript

        init(_ rPr: XMLTree?) {
            guard let rPr else { return }
            if let b = rPr.child("b") { bold = b.isOn }
            if let i = rPr.child("i") { italic = i.isOn }
            if let u = rPr.child("u") { underline = u.isOn }
            if let s = rPr.child("strike") { strike = s.isOn }
            if let sz = rPr.child("sz")?.val, let half = Double(sz) { size = CGFloat(half) / 2 }
            if let c = rPr.child("color")?.val, c.lowercased() != "auto" { color = c }
            if let h = rPr.child("highlight")?.val { highlight = Self.highlightColors[h.lowercased()] }
            if let fill = rPr.child("shd")?["fill"], fill.lowercased() != "auto", fill.uppercased() != "FFFFFF" {
                highlight = "#" + fill
            }
            if let f = rPr.child("rFonts"), let name = f["ascii"] ?? f["hAnsi"] { font = name }
            if let sc = rPr.child("smallCaps") { smallCaps = sc.isOn }
            if let caps = rPr.child("caps") { self.caps = caps.isOn }
            if let v = rPr.child("vertAlign")?.val, v != "baseline" { vertical = v }
        }

        /// `other` wins wherever it says something.
        func merged(with other: RunStyle) -> RunStyle {
            var r = self
            r.bold = other.bold ?? bold
            r.italic = other.italic ?? italic
            r.underline = other.underline ?? underline
            r.strike = other.strike ?? strike
            r.size = other.size ?? size
            r.color = other.color ?? color
            r.highlight = other.highlight ?? highlight
            r.font = other.font ?? font
            r.smallCaps = other.smallCaps ?? smallCaps
            r.caps = other.caps ?? caps
            r.vertical = other.vertical ?? vertical
            return r
        }

        var css: String {
            var parts: [String] = []
            if let bold { parts.append("font-weight:\(bold ? "bold" : "normal")") }
            if let italic { parts.append("font-style:\(italic ? "italic" : "normal")") }
            var decorations: [String] = []
            if underline == true { decorations.append("underline") }
            if strike == true { decorations.append("line-through") }
            if !decorations.isEmpty { parts.append("text-decoration:\(decorations.joined(separator: " "))") }
            if let size { parts.append("font-size:\(cssNumber(size))pt") }
            if let color { parts.append("color:#\(color)") }
            if let highlight { parts.append("background-color:\(highlight)") }
            if let font { parts.append("font-family:\(WordHTMLConverter.fontStack(font))") }
            if smallCaps == true { parts.append("font-variant:small-caps") }
            if caps == true { parts.append("text-transform:uppercase") }
            if let vertical {
                parts.append("vertical-align:\(vertical == "superscript" ? "super" : "sub");font-size:smaller")
            }
            return parts.joined(separator: ";")
        }

        static let highlightColors: [String: String] = [
            "yellow": "#FFFF00", "green": "#00FF00", "cyan": "#00FFFF", "magenta": "#FF00FF",
            "blue": "#0000FF", "red": "#FF0000", "darkblue": "#000080", "darkcyan": "#008080",
            "darkgreen": "#008000", "darkmagenta": "#800080", "darkred": "#800000",
            "darkyellow": "#808000", "darkgray": "#808080", "lightgray": "#C0C0C0", "black": "#000000"
        ]
    }

    struct Style {
        var name: String
        var basedOn: String?
        var paragraph: XMLTree?
        var run: RunStyle
        var headingLevel: Int?
    }

    private static func readStyles(_ root: XMLTree?) -> [String: Style] {
        var result: [String: Style] = [:]
        for s in root?.children("style") ?? [] {
            guard let id = s["styleId"] else { continue }
            let name = s.child("name")?.val ?? id
            let lower = name.lowercased()
            var level: Int?
            if lower == "title" { level = 1 }
            else if lower.hasPrefix("heading "), let n = Int(lower.dropFirst("heading ".count)) { level = min(n + 1, 6) }
            else if let outline = s.path("pPr", "outlineLvl")?.val, let n = Int(outline) { level = min(n + 2, 6) }
            result[id] = Style(name: name, basedOn: s.child("basedOn")?.val,
                               paragraph: s.child("pPr"), run: RunStyle(s.child("rPr")), headingLevel: level)
        }
        return result
    }

    /// A style's run formatting with everything it inherits.
    private func runStyle(ofStyle id: String?, depth: Int = 0) -> RunStyle {
        guard let id, let style = styles[id], depth < 10 else { return RunStyle(nil) }
        return runStyle(ofStyle: style.basedOn, depth: depth + 1).merged(with: style.run)
    }

    private func paragraphProperty(_ name: String, style id: String?, depth: Int = 0) -> XMLTree? {
        guard let id, let style = styles[id], depth < 10 else { return nil }
        return style.paragraph?.child(name) ?? paragraphProperty(name, style: style.basedOn, depth: depth + 1)
    }

    private func headingLevel(_ id: String?, depth: Int = 0) -> Int? {
        guard let id, let style = styles[id], depth < 10 else { return nil }
        return style.headingLevel ?? headingLevel(style.basedOn, depth: depth + 1)
    }

    // MARK: Numbering

    private static func readNumbering(_ root: XMLTree?) -> [String: [Int: String]] {
        guard let root else { return [:] }
        var abstract: [String: [Int: String]] = [:]
        for a in root.children("abstractNum") {
            guard let id = a["abstractNumId"] else { continue }
            var levels: [Int: String] = [:]
            for lvl in a.children("lvl") {
                guard let ilvl = lvl["ilvl"].flatMap(Int.init) else { continue }
                levels[ilvl] = lvl.child("numFmt")?.val ?? "bullet"
            }
            abstract[id] = levels
        }
        var result: [String: [Int: String]] = [:]
        for num in root.children("num") {
            guard let id = num["numId"], let abstractID = num.child("abstractNumId")?.val else { continue }
            result[id] = abstract[abstractID]
        }
        return result
    }

    /// The marker for the next item of a list ("•", "3.", "b.", "iv.").
    private mutating func listMarker(numID: String, level: Int) -> String {
        var levels = counters[numID] ?? [:]
        let count = (levels[level] ?? 0) + 1
        levels[level] = count
        // Starting a level restarts every deeper one.
        for deeper in levels.keys where deeper > level { levels[deeper] = 0 }
        counters[numID] = levels

        let format = numberFormats[numID]?[level] ?? "bullet"
        switch format {
        case "decimal", "decimalZero": return "\(count)."
        case "lowerLetter": return "\(Self.letters(count))."
        case "upperLetter": return "\(Self.letters(count).uppercased())."
        case "lowerRoman": return "\(Self.roman(count).lowercased())."
        case "upperRoman": return "\(Self.roman(count))."
        case "none": return ""
        default: return ["•", "◦", "▪"][level % 3]
        }
    }

    private static func letters(_ n: Int) -> String {
        var n = n, s = ""
        while n > 0 { n -= 1; s = String(UnicodeScalar(97 + n % 26)!) + s; n /= 26 }
        return s
    }

    private static func roman(_ n: Int) -> String {
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var n = n, s = ""
        for (value, symbol) in table { while n >= value { s += symbol; n -= value } }
        return s
    }

    // MARK: Rendering

    private mutating func render(_ body: XMLTree) -> Output {
        var html = ""
        for block in body.children { html += renderBlock(block) }

        // Page size and margins are in twentieths of a point.
        let section = body.child("sectPr")
        func twips(_ value: String?, _ fallback: CGFloat) -> CGFloat {
            value.flatMap(Double.init).map { CGFloat($0) / 20 } ?? fallback
        }
        let size = CGSize(width: twips(section?.child("pgSz")?["w"], 612),
                          height: twips(section?.child("pgSz")?["h"], 792))
        let margin = section?.child("pgMar")
        let margins = (top: twips(margin?["top"], 72), left: twips(margin?["left"], 72),
                       bottom: twips(margin?["bottom"], 72), right: twips(margin?["right"], 72))

        let base = defaultRun.merged(with: runStyle(ofStyle: "Normal"))
        let font = Self.fontStack(base.font ?? "Calibri")
        let fontSize = cssNumber(base.size ?? 11)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        body { margin: 0; font-family: \(font); font-size: \(fontSize)pt; line-height: 1.2; color: #000;
               -webkit-print-color-adjust: exact; font-variant-ligatures: none; }
        p { margin: 0 0 6pt 0; min-height: 1em; }
        h1, h2, h3, h4, h5, h6 { margin: 12pt 0 6pt 0; font-weight: bold; page-break-after: avoid; }
        h1 { font-size: 22pt; } h2 { font-size: 16pt; } h3 { font-size: 13pt; }
        h4, h5, h6 { font-size: 12pt; }
        table { border-collapse: collapse; margin: 4pt 0 8pt 0; }
        td, th { border: 0.75pt solid #000; padding: 3pt 5pt; vertical-align: top; }
        td p { margin: 0; }
        img { max-width: 100%; }
        .li { display: flex; }
        .marker { flex: none; width: 18pt; }
        .pagebreak { page-break-after: always; height: 0; }
        </style></head><body>
        \(html)
        </body></html>
        """
        return Output(html: page, pageSize: size, margins: margins)
    }

    private mutating func renderBlock(_ node: XMLTree) -> String {
        switch node.name {
        case "p": return renderParagraph(node)
        case "tbl": return renderTable(node)
        case "sdt": return node.child("sdtContent").map { $0.children.map { renderBlock($0) }.joined() } ?? ""
        default: return ""
        }
    }

    private mutating func renderParagraph(_ p: XMLTree) -> String {
        let pPr = p.child("pPr")
        let styleID = pPr?.child("pStyle")?.val
        let paragraphRun = runStyle(ofStyle: styleID)
        var inline = ""
        var pageBreakAfter = false
        for child in p.children {
            switch child.name {
            case "r":
                let (html, breaks) = renderRun(child, base: paragraphRun)
                inline += html
                pageBreakAfter = pageBreakAfter || breaks
            case "hyperlink", "ins", "smartTag", "fldSimple":
                for r in child.all("r") {
                    let (html, breaks) = renderRun(r, base: paragraphRun)
                    inline += html
                    pageBreakAfter = pageBreakAfter || breaks
                }
            default:
                break
            }
        }

        var css: [String] = []
        let jc = (pPr?.child("jc") ?? paragraphProperty("jc", style: styleID))?.val
        switch jc {
        case "center": css.append("text-align:center")
        case "right", "end": css.append("text-align:right")
        case "both", "distribute": css.append("text-align:justify")
        default: break
        }
        if let ind = pPr?.child("ind") ?? paragraphProperty("ind", style: styleID) {
            if let left = (ind["left"] ?? ind["start"]).flatMap(Double.init), left != 0 {
                css.append("margin-left:\(cssNumber(CGFloat(left) / 20))pt")
            }
            if let first = ind["firstLine"].flatMap(Double.init), first != 0 {
                css.append("text-indent:\(cssNumber(CGFloat(first) / 20))pt")
            } else if let hanging = ind["hanging"].flatMap(Double.init), hanging != 0 {
                css.append("text-indent:-\(cssNumber(CGFloat(hanging) / 20))pt")
            }
        }
        if let spacing = pPr?.child("spacing") ?? paragraphProperty("spacing", style: styleID) {
            if let before = spacing["before"].flatMap(Double.init) {
                css.append("margin-top:\(cssNumber(CGFloat(before) / 20))pt")
            }
            if let after = spacing["after"].flatMap(Double.init) {
                css.append("margin-bottom:\(cssNumber(CGFloat(after) / 20))pt")
            }
            if let line = spacing["line"].flatMap(Double.init), spacing["lineRule"] ?? "auto" == "auto" {
                css.append("line-height:\(cssNumber(CGFloat(line) / 240 * 1.15))")
            }
        }
        if pPr?.child("pageBreakBefore")?.isOn == true { css.append("page-break-before:always") }
        let style = css.isEmpty ? "" : " style=\"\(css.joined(separator: ";"))\""
        let content = inline.isEmpty ? "&nbsp;" : inline
        let breakHTML = pageBreakAfter ? "<div class=\"pagebreak\"></div>" : ""

        if let numPr = pPr?.child("numPr") ?? paragraphProperty("numPr", style: styleID),
           let numID = numPr.child("numId")?.val, numID != "0" {
            let level = numPr.child("ilvl")?.val.flatMap(Int.init) ?? 0
            let marker = listMarker(numID: numID, level: level)
            let indent = "margin-left:\(cssNumber(CGFloat(level + 1) * 18))pt"
            return "<div class=\"li\" style=\"\(indent)\"><span class=\"marker\">\(marker)</span>"
                + "<p\(style)>\(content)</p></div>" + breakHTML
        }
        if let level = headingLevel(styleID) {
            return "<h\(level)\(style)>\(content)</h\(level)>" + breakHTML
        }
        return "<p\(style)>\(content)</p>" + breakHTML
    }

    /// A run's HTML, and whether it ends with a page break.
    private func renderRun(_ r: XMLTree, base: RunStyle) -> (String, Bool) {
        let ownStyle = RunStyle(r.child("rPr"))
        let charStyle = runStyle(ofStyle: r.path("rPr", "rStyle")?.val)
        let style = base.merged(with: charStyle).merged(with: ownStyle)
        var text = ""
        var pageBreak = false
        for child in r.children {
            switch child.name {
            case "t": text += Self.escape(child.text)
            case "tab": text += "&emsp;&emsp;"
            case "br", "cr":
                if child["type"] == "page" { pageBreak = true } else { text += "<br>" }
            case "noBreakHyphen": text += "&#8209;"
            case "sym":
                if let code = child["char"], let value = UInt32(code, radix: 16), let scalar = UnicodeScalar(value) {
                    text += Self.escape(String(Character(scalar)))
                }
            case "drawing", "pict", "object": text += renderImage(child)
            default: break
            }
        }
        guard !text.isEmpty else { return ("", pageBreak) }
        let css = style.css
        return (css.isEmpty ? text : "<span style=\"\(css)\">\(text)</span>", pageBreak)
    }

    private func renderImage(_ node: XMLTree) -> String {
        guard let id = node.first("blip")?["embed"] ?? node.first("imagedata")?["id"],
              let path = relationships[id],
              let data = try? zip.contents(of: path) else { return "" }
        var size = ""
        if let extent = node.first("extent"),
           let cx = extent["cx"].flatMap(Double.init), let cy = extent["cy"].flatMap(Double.init) {
            // English Metric Units: 12,700 per point.
            size = " style=\"width:\(cssNumber(CGFloat(cx) / 12_700))pt;height:\(cssNumber(CGFloat(cy) / 12_700))pt\""
        }
        return "<img src=\"data:\(OfficeRelationships.mimeType(for: path));base64,\(data.base64EncodedString())\"\(size)>"
    }

    private mutating func renderTable(_ table: XMLTree) -> String {
        let noBorders = table.path("tblPr", "tblBorders").map { borders in
            borders.children.allSatisfy { ["nil", "none"].contains($0.val ?? "") }
        } ?? false
        var html = "<table\(noBorders ? " class=\"plain\" style=\"border:none\"" : "")>"
        // Column widths, in twentieths of a point.
        let widths = table.child("tblGrid")?.children("gridCol").compactMap { $0["w"].flatMap(Double.init) } ?? []
        if !widths.isEmpty {
            html += "<colgroup>" + widths.map { "<col style=\"width:\(cssNumber(CGFloat($0) / 20))pt\">" }.joined()
                + "</colgroup>"
        }
        for row in table.children("tr") {
            html += "<tr>"
            for cell in row.children("tc") {
                let tcPr = cell.child("tcPr")
                let span = tcPr?.child("gridSpan")?.val.flatMap(Int.init) ?? 1
                var css: [String] = []
                if noBorders { css.append("border:none") }
                if let fill = tcPr?.child("shd")?["fill"], fill.lowercased() != "auto" {
                    css.append("background-color:#\(fill)")
                }
                // A vertically merged continuation cell shows as empty.
                let isContinuation = tcPr?.child("vMerge").map { $0.val == nil || $0.val == "continue" } ?? false
                if isContinuation { css.append("border-top:none") }
                let content = isContinuation ? "" : cell.children.map { renderBlock($0) }.joined()
                let spanAttr = span > 1 ? " colspan=\"\(span)\"" : ""
                let styleAttr = css.isEmpty ? "" : " style=\"\(css.joined(separator: ";"))\""
                html += "<td\(spanAttr)\(styleAttr)>\(content)</td>"
            }
            html += "</tr>"
        }
        return html + "</table>"
    }

    // MARK: Text

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// The document's font, with look-alikes that ship on Apple devices.
    static func fontStack(_ name: String) -> String {
        let fallbacks: [String: String] = [
            "calibri": "'Helvetica Neue', Helvetica, sans-serif",
            "aptos": "'Helvetica Neue', Helvetica, sans-serif",
            "arial": "Arial, Helvetica, sans-serif",
            "cambria": "Georgia, 'Times New Roman', serif",
            "times new roman": "'Times New Roman', Times, serif",
            "garamond": "Garamond, 'Times New Roman', serif",
            "book antiqua": "Palatino, Georgia, serif",
            "century schoolbook": "'Century Schoolbook', Georgia, serif",
            "courier new": "'Courier New', Courier, monospace"
        ]
        let quoted = "'\(name.replacingOccurrences(of: "'", with: ""))'"
        let fallback = fallbacks[name.lowercased()] ?? "Georgia, serif"
        return "\(quoted), \(fallback)"
    }
}

/// Short number text for CSS ("12" rather than "12.0").
func cssNumber(_ value: CGFloat) -> String {
    let rounded = (value * 100).rounded() / 100
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.2f", Double(rounded))
}
