import Foundation
import UIKit

/// Draws a PowerPoint (.pptx) deck to PDF, one page per slide, from the
/// file's own XML: shapes where the slide puts them, theme colours, fills,
/// pictures, tables, text with its sizes, weights, colours and bullets, and
/// the master slide's background and decorations.
///
/// Text is drawn as real text, so slides can be highlighted and searched.
/// Used on the Mac, whose WebKit can't open PowerPoint files.
struct PowerPointRenderer {
    enum RenderError: Error { case notAPresentation }

    private let zip: ZipArchive
    private let theme: [String: UIColor]
    /// Points per English Metric Unit.
    private static let emu: CGFloat = 1 / 12_700

    static func pdf(from data: Data) throws -> Data {
        let zip = try ZipArchive(data: data)
        guard let presentationXML = try zip.contents(of: "ppt/presentation.xml"),
              let presentation = XMLTree.parse(presentationXML) else { throw RenderError.notAPresentation }
        let renderer = PowerPointRenderer(zip: zip)

        let size = presentation.child("sldSz").map {
            CGSize(width: CGFloat(Double($0["cx"] ?? "") ?? 9_144_000) * emu,
                   height: CGFloat(Double($0["cy"] ?? "") ?? 6_858_000) * emu)
        } ?? CGSize(width: 720, height: 540)

        let rels = OfficeRelationships.targets(for: "ppt/presentation.xml", in: zip)
        var slidePaths = presentation.child("sldIdLst")?.children("sldId")
            .compactMap { $0["r:id"].flatMap { rels[$0] } } ?? []
        if slidePaths.isEmpty {
            slidePaths = zip.paths.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        guard !slidePaths.isEmpty else { throw RenderError.notAPresentation }

        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            for path in slidePaths {
                context.beginPage()
                renderer.drawSlide(at: path, size: size, in: context.cgContext)
            }
        }
    }

    private init(zip: ZipArchive) {
        self.zip = zip
        let themePath = zip.paths.filter { $0.hasPrefix("ppt/theme/theme") && $0.hasSuffix(".xml") }.sorted().first
        theme = themePath.flatMap { try? zip.contents(of: $0) }.flatMap(XMLTree.parse).map(Self.readTheme) ?? [:]
    }

    // MARK: Slide layers

    private typealias Part = SlidePart

    private func part(_ path: String) -> Part? {
        guard let data = try? zip.contents(of: path), let root = XMLTree.parse(data) else { return nil }
        return Part(root: root, rels: OfficeRelationships.targets(for: path, in: zip))
    }

    private func linked(_ part: Part, type suffix: String) -> String? {
        // Relationship types end in "/slideLayout" or "/slideMaster"; the
        // target file names say the same thing.
        part.rels.values.first { $0.contains(suffix) }
    }

    private func drawSlide(at path: String, size: CGSize, in cg: CGContext) {
        guard let slide = part(path) else { return }
        let layout = linked(slide, type: "slideLayouts/").flatMap(part)
        let master = layout.flatMap { linked($0, type: "slideMasters/") }.flatMap(part)
        let layers = [master, layout, slide].compactMap { $0 }
        let context = SlideContext(slide: slide, layout: layout, master: master, theme: theme, zip: zip)

        // Background: the nearest layer that defines one, white otherwise.
        let background = layers.reversed().compactMap { $0.root.path("cSld", "bg") }.first
        let fill = background.flatMap { context.color(in: $0.child("bgPr") ?? $0) } ?? .white
        fill.setFill()
        cg.fill(CGRect(origin: .zero, size: size))
        if let blip = background?.first("blip"), let image = context.image(blip, in: layers.last { $0.root.path("cSld", "bg") != nil } ?? slide) {
            image.draw(in: CGRect(origin: .zero, size: size))
        }

        // Master and layout decorations (logos, rules), unless the slide
        // hides them; their placeholders are only templates.
        let showMaster = slide.root["showMasterSp"] != "0" && layout?.root["showMasterSp"] != "0"
        if showMaster {
            for layer in [master, layout].compactMap({ $0 }) {
                if let tree = layer.root.path("cSld", "spTree") {
                    drawShapes(tree, in: cg, context: context, part: layer, placeholders: false, transform: .identity)
                }
            }
        }
        if let tree = slide.root.path("cSld", "spTree") {
            drawShapes(tree, in: cg, context: context, part: slide, placeholders: true, transform: .identity)
        }
    }

    // MARK: Shapes

    private func drawShapes(_ tree: XMLTree, in cg: CGContext, context: SlideContext, part: Part,
                            placeholders: Bool, transform: CGAffineTransform) {
        for node in tree.children {
            let isPlaceholder = node.first("ph") != nil && node.child("nvSpPr")?.child("nvPr")?.child("ph") != nil
            if isPlaceholder && !placeholders { continue }
            switch node.name {
            case "sp", "cxnSp":
                drawShape(node, in: cg, context: context, transform: transform)
            case "pic":
                guard let frame = frame(of: node, context: context)?.applying(transform),
                      let blip = node.first("blip"), let image = context.image(blip, in: part) else { continue }
                image.draw(in: frame)
            case "grpSp":
                // Groups map their children's coordinate space onto their own frame.
                let xfrm = node.path("grpSpPr", "xfrm")
                guard let outer = rect(xfrm?.child("off"), xfrm?.child("ext")),
                      let inner = rect(xfrm?.child("chOff"), xfrm?.child("chExt")),
                      inner.width > 0, inner.height > 0 else {
                    drawShapes(node, in: cg, context: context, part: part, placeholders: placeholders,
                               transform: transform)
                    continue
                }
                let map = CGAffineTransform(translationX: -inner.minX, y: -inner.minY)
                    .concatenating(CGAffineTransform(scaleX: outer.width / inner.width, y: outer.height / inner.height))
                    .concatenating(CGAffineTransform(translationX: outer.minX, y: outer.minY))
                drawShapes(node, in: cg, context: context, part: part, placeholders: placeholders,
                           transform: map.concatenating(transform))
            case "graphicFrame":
                if let table = node.first("tbl"),
                   let frame = rect(node.path("xfrm", "off"), node.path("xfrm", "ext"))?.applying(transform) {
                    drawTable(table, in: frame, cg: cg, context: context)
                }
            default:
                break
            }
        }
    }

    private func drawShape(_ shape: XMLTree, in cg: CGContext, context: SlideContext, transform: CGAffineTransform) {
        guard let frame = frame(of: shape, context: context)?.applying(transform) else { return }
        let spPr = shape.child("spPr")
        let geometry = spPr?.child("prstGeom")?["prst"] ?? "rect"
        let path: UIBezierPath
        switch geometry {
        case "ellipse": path = UIBezierPath(ovalIn: frame)
        case "roundRect": path = UIBezierPath(roundedRect: frame, cornerRadius: min(frame.width, frame.height) * 0.16)
        case "line", "straightConnector1":
            path = UIBezierPath()
            let flipV = spPr?.child("xfrm")?["flipV"] == "1"
            path.move(to: CGPoint(x: frame.minX, y: flipV ? frame.maxY : frame.minY))
            path.addLine(to: CGPoint(x: frame.maxX, y: flipV ? frame.minY : frame.maxY))
        default: path = UIBezierPath(rect: frame)
        }

        if let spPr, spPr.child("noFill") == nil, let fill = context.color(in: spPr) {
            fill.setFill()
            path.fill()
        } else if spPr?.child("noFill") == nil, let styleFill = shape.path("style", "fillRef"),
                  styleFill["idx"] != "0", let color = context.color(in: styleFill) {
            color.setFill()
            path.fill()
        }
        if let line = spPr?.child("ln"), line.child("noFill") == nil, let color = context.color(in: line) {
            color.setStroke()
            path.lineWidth = line["w"].flatMap(Double.init).map { CGFloat($0) * Self.emu } ?? 0.75
            path.stroke()
        } else if geometry.contains("line") || geometry.contains("Connector"),
                  let color = shape.path("style", "lnRef").flatMap(context.color(in:)) {
            color.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        if let body = shape.child("txBody") {
            let placeholder = shape.first("ph")
            let styleColor = shape.path("style", "fontRef").flatMap { context.color(in: $0) }
            drawText(body, in: frame, placeholder: placeholder, context: context, fallbackColor: styleColor)
        }
    }

    /// Where a shape sits, inherited from the layout or master when the slide
    /// only says "this is the title".
    private func frame(of shape: XMLTree, context: SlideContext) -> CGRect? {
        let xfrm = shape.child("spPr")?.child("xfrm") ?? shape.child("xfrm")
        if let r = rect(xfrm?.child("off"), xfrm?.child("ext")) { return r }
        guard let ph = shape.first("ph"), let inherited = context.placeholder(matching: ph) else { return nil }
        let x = inherited.child("spPr")?.child("xfrm")
        return rect(x?.child("off"), x?.child("ext"))
    }

    private func rect(_ off: XMLTree?, _ ext: XMLTree?) -> CGRect? {
        guard let off, let ext,
              let x = off["x"].flatMap(Double.init), let y = off["y"].flatMap(Double.init),
              let w = ext["cx"].flatMap(Double.init), let h = ext["cy"].flatMap(Double.init) else { return nil }
        return CGRect(x: x, y: y, width: w, height: h).applying(CGAffineTransform(scaleX: Self.emu, y: Self.emu))
    }

    // MARK: Text

    private func drawText(_ body: XMLTree, in frame: CGRect, placeholder: XMLTree?, context: SlideContext,
                          fallbackColor: UIColor? = nil) {
        let bodyPr = body.child("bodyPr")
        func inset(_ key: String, _ fallback: CGFloat) -> CGFloat {
            bodyPr?[key].flatMap(Double.init).map { CGFloat($0) * Self.emu } ?? fallback
        }
        let box = frame.inset(by: UIEdgeInsets(top: inset("tIns", 3.6), left: inset("lIns", 7.2),
                                               bottom: inset("bIns", 3.6), right: inset("rIns", 7.2)))
        let fontScale = bodyPr?.child("normAutofit")?["fontScale"].flatMap(Double.init).map { CGFloat($0) / 100_000 } ?? 1
        let kind = TextKind(placeholder)
        let text = NSMutableAttributedString()

        for (index, paragraph) in body.children("p").enumerated() {
            let pPr = paragraph.child("pPr")
            let level = pPr?["lvl"].flatMap(Int.init) ?? 0
            let inherited = context.listStyle(kind: kind, placeholder: placeholder, level: level)
            let defaults = inherited.merging(body.path("lstStyle", "lvl\(level + 1)pPr"))
            var runs = NSMutableAttributedString()
            var firstFont: UIFont?

            for run in paragraph.children where ["r", "fld", "br"].contains(run.name) {
                if run.name == "br" {
                    runs.append(NSAttributedString(string: "\u{2028}"))
                    continue
                }
                let rPr = run.child("rPr")
                let style = defaults.run.merging(rPr)
                let font = style.font(scale: fontScale)
                firstFont = firstFont ?? font
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    // Ligatures ("ff" as one glyph) would break search and excerpts.
                    .ligature: 0,
                    .foregroundColor: rPr.flatMap { context.color(in: $0) } ?? defaults.color(context)
                        ?? fallbackColor ?? UIColor.black
                ]
                if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if style.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                runs.append(NSAttributedString(string: run.child("t")?.text ?? "", attributes: attributes))
            }
            if runs.length == 0 {
                // Empty paragraphs still take up a line.
                let font = defaults.run.font(scale: fontScale)
                runs = NSMutableAttributedString(string: " ", attributes: [.font: font])
                firstFont = font
            }

            let style = NSMutableParagraphStyle()
            switch pPr?["algn"] ?? defaults.alignment {
            case "ctr": style.alignment = .center
            case "r": style.alignment = .right
            case "just": style.alignment = .justified
            default: style.alignment = .left
            }
            let marL = (pPr?["marL"] ?? defaults.marginLeft).flatMap(Double.init).map { CGFloat($0) * Self.emu }
                ?? CGFloat(level) * 27
            let indent = (pPr?["indent"] ?? defaults.indent).flatMap(Double.init).map { CGFloat($0) * Self.emu } ?? 0
            style.headIndent = marL
            style.firstLineHeadIndent = max(0, marL + indent)
            style.paragraphSpacingBefore = index == 0 ? 0 : (firstFont?.pointSize ?? 18) * 0.2

            // Bullets: from the paragraph, else the inherited style.
            let noBullet = pPr?.child("buNone") != nil
            let bulletChar = pPr?.child("buChar")?["char"] ?? (noBullet ? nil : defaults.bullet)
            let autoNumber = pPr?.child("buAutoNum") != nil
            if !noBullet, let bullet = autoNumber ? "\(index + 1)." : bulletChar, !bullet.isEmpty {
                let attrs = runs.length > 0 ? runs.attributes(at: 0, effectiveRange: nil) : [:]
                runs.insert(NSAttributedString(string: bullet + "\t", attributes: attrs), at: 0)
                style.tabStops = [NSTextTab(textAlignment: .left, location: marL)]
                style.defaultTabInterval = 36
            }
            runs.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: runs.length))
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            text.append(runs)
        }

        let needed = text.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        var drawBox = box
        switch bodyPr?["anchor"] ?? kind.defaultAnchor {
        case "ctr": drawBox.origin.y += max(0, (box.height - needed) / 2)
        case "b": drawBox.origin.y += max(0, box.height - needed)
        default: break
        }
        drawBox.size.height = max(box.height, needed)
        text.draw(with: drawBox, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    private func drawTable(_ table: XMLTree, in frame: CGRect, cg: CGContext, context: SlideContext) {
        let widths = table.child("tblGrid")?.children("gridCol").compactMap { $0["w"].flatMap(Double.init) }
            .map { CGFloat($0) * Self.emu } ?? []
        guard !widths.isEmpty else { return }
        var y = frame.minY
        for row in table.children("tr") {
            let height = row["h"].flatMap(Double.init).map { CGFloat($0) * Self.emu } ?? 30
            var x = frame.minX
            var rowHeight = height
            var cells: [(CGRect, XMLTree)] = []
            for (i, cell) in row.children("tc").enumerated() where i < widths.count {
                let span = cell["gridSpan"].flatMap(Int.init) ?? 1
                let width = widths[i..<min(widths.count, i + span)].reduce(0, +)
                cells.append((CGRect(x: x, y: y, width: width, height: height), cell))
                x += width
            }
            for (rect, cell) in cells {
                if let fill = cell.child("tcPr").flatMap({ context.color(in: $0) }) {
                    fill.setFill()
                    UIRectFill(rect)
                }
                UIColor(white: 0.55, alpha: 1).setStroke()
                UIBezierPath(rect: rect).stroke()
                if let body = cell.child("txBody") {
                    drawText(body, in: rect, placeholder: nil, context: context)
                }
                rowHeight = max(rowHeight, rect.height)
            }
            y += rowHeight
        }
    }

    // MARK: Theme

    private static func readTheme(_ root: XMLTree) -> [String: UIColor] {
        guard let scheme = root.first("clrScheme") else { return [:] }
        var colors: [String: UIColor] = [:]
        for slot in scheme.children {
            if let hex = slot.child("srgbClr")?.val, let color = UIColor(hex: hex) {
                colors[slot.name] = color
            } else if let last = slot.child("sysClr")?["lastClr"], let color = UIColor(hex: last) {
                colors[slot.name] = color
            }
        }
        return colors
    }
}

// MARK: - Inheritance

/// A slide, its layout or the master, with the files it links to.
private struct SlidePart {
    let root: XMLTree
    let rels: [String: String]
}

/// What kind of text a shape holds, which decides the master text style it
/// inherits.
private enum TextKind {
    case title, body, other

    init(_ placeholder: XMLTree?) {
        guard let placeholder else { self = .other; return }
        switch placeholder["type"] ?? "body" {
        case "title", "ctrTitle": self = .title
        case "body", "subTitle", "obj": self = .body
        default: self = placeholder["type"] == nil ? .body : .other
        }
    }

    var defaultAnchor: String { self == .title ? "ctr" : "t" }
}

/// Paragraph defaults gathered from the master, layout and shape.
private struct ParagraphDefaults {
    var run = RunDefaults()
    var alignment: String?
    var marginLeft: String?
    var indent: String?
    var bullet: String?
    var colorNode: XMLTree?

    func merging(_ lvlPPr: XMLTree?) -> ParagraphDefaults {
        guard let lvlPPr else { return self }
        var r = self
        r.alignment = lvlPPr["algn"] ?? alignment
        r.marginLeft = lvlPPr["marL"] ?? marginLeft
        r.indent = lvlPPr["indent"] ?? indent
        if lvlPPr.child("buNone") != nil { r.bullet = nil }
        if let char = lvlPPr.child("buChar")?["char"] { r.bullet = char }
        if let defRPr = lvlPPr.child("defRPr") {
            r.run = run.merging(defRPr)
            if defRPr.child("solidFill") != nil { r.colorNode = defRPr }
        }
        return r
    }

    fileprivate func color(_ context: SlideContext) -> UIColor? {
        colorNode.flatMap { context.color(in: $0) }
    }
}

private struct RunDefaults {
    var size: CGFloat = 18
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var typeface: String?

    func merging(_ rPr: XMLTree?) -> RunDefaults {
        guard let rPr else { return self }
        var r = self
        if let sz = rPr["sz"].flatMap(Double.init) { r.size = CGFloat(sz) / 100 }
        if let b = rPr["b"] { r.bold = b == "1" || b == "true" }
        if let i = rPr["i"] { r.italic = i == "1" || i == "true" }
        if let u = rPr["u"] { r.underline = u != "none" }
        if let s = rPr["strike"] { r.strike = s != "noStrike" }
        if let face = rPr.child("latin")?["typeface"], !face.hasPrefix("+") { r.typeface = face }
        return r
    }

    func font(scale: CGFloat) -> UIFont {
        let size = max(4, size * scale)
        // Never the system font: it embeds as a variable font that PDFKit
        // on the Mac draws as nothing. Fonts the slide names but this device
        // lacks (Calibri, Aptos…) fall back to Helvetica Neue.
        var font = typeface.flatMap { UIFont(name: $0, size: size) }
            ?? UIFont(name: "HelveticaNeue", size: size)
            ?? UIFont.systemFont(ofSize: size)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        return font
    }
}

/// Lookups that need the slide's layers: placeholders, text styles,
/// colours and images.
private struct SlideContext {
    let slide: SlidePart
    let layout: SlidePart?
    let master: SlidePart?
    let theme: [String: UIColor]
    let zip: ZipArchive

    /// The layout's (or master's) shape for a placeholder that says where
    /// it goes: same index, or failing that the same type. Layouts often
    /// leave the position to the master, so keep looking until one has it.
    func placeholder(matching ph: XMLTree) -> XMLTree? {
        let type = ph["type"] ?? "body"
        for layer in [layout, master].compactMap({ $0 }) {
            let shapes = layer.root.all("sp").filter { $0.path("spPr", "xfrm") != nil }
            if let idx = ph["idx"], let match = shapes.first(where: { $0.first("ph")?["idx"] == idx }) {
                return match
            }
            if let match = shapes.first(where: { shape in
                let other = shape.first("ph")?["type"] ?? (shape.first("ph") == nil ? "" : "body")
                return other == type
                    || (type == "ctrTitle" && other == "title")
                    || (["subTitle", "obj"].contains(type) && other == "body")
            }) {
                return match
            }
        }
        return nil
    }

    func listStyle(kind: TextKind, placeholder: XMLTree?, level: Int) -> ParagraphDefaults {
        var defaults = ParagraphDefaults()
        let levelName = "lvl\(level + 1)pPr"
        let masterStyles = master?.root.child("txStyles")
        let styleName: String = switch kind {
        case .title: "titleStyle"
        case .body: "bodyStyle"
        case .other: "otherStyle"
        }
        defaults = defaults.merging(masterStyles?.child(styleName)?.child(levelName))
        if kind == .title { defaults.bullet = nil }
        // Placeholders on the master and layout can refine the text style.
        if let placeholder {
            for layer in [master, layout].compactMap({ $0 }) {
                let shapes = layer.root.all("sp")
                let match = shapes.first { shape in
                    guard let p = shape.first("ph") else { return false }
                    if let idx = placeholder["idx"], p["idx"] == idx { return true }
                    return (p["type"] ?? "body") == (placeholder["type"] ?? "body")
                }
                defaults = defaults.merging(match?.path("txBody", "lstStyle", levelName))
            }
        }
        return defaults
    }

    /// A colour from a fill or text property node.
    func color(in node: XMLTree) -> UIColor? {
        let fill = node.child("solidFill") ?? (node.name == "solidFill" ? node : nil)
            ?? (["fillRef", "lnRef", "fontRef"].contains(node.name) ? node : nil)
        guard let fill else { return nil }
        if let srgb = fill.child("srgbClr") { return adjusted(UIColor(hex: srgb.val ?? ""), by: srgb) }
        if let scheme = fill.child("schemeClr") {
            let name = scheme.val ?? ""
            let mapped = ["tx1": "dk1", "bg1": "lt1", "tx2": "dk2", "bg2": "lt2"][name] ?? name
            return adjusted(theme[mapped], by: scheme)
        }
        if let sys = fill.child("sysClr") { return adjusted(UIColor(hex: sys["lastClr"] ?? ""), by: sys) }
        if let preset = fill.child("prstClr") {
            let named: [String: String] = ["black": "000000", "white": "FFFFFF", "red": "FF0000",
                                           "blue": "0000FF", "green": "008000", "gray": "808080"]
            return adjusted(UIColor(hex: named[preset.val ?? ""] ?? ""), by: preset)
        }
        return nil
    }

    /// Applies tint/shade/lumMod/lumOff/alpha modifiers.
    private func adjusted(_ color: UIColor?, by node: XMLTree) -> UIColor? {
        guard var color else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
        color.getRed(&r, green: &g, blue: &bl, alpha: &a)
        func amount(_ name: String) -> CGFloat? {
            node.child(name)?.val.flatMap(Double.init).map { CGFloat($0) / 100_000 }
        }
        if let mod = amount("lumMod") {
            let off = amount("lumOff") ?? 0
            r = min(1, r * mod + off); g = min(1, g * mod + off); bl = min(1, bl * mod + off)
        }
        if let tint = amount("tint") { r += (1 - r) * (1 - tint); g += (1 - g) * (1 - tint); bl += (1 - bl) * (1 - tint) }
        if let shade = amount("shade") { r *= shade; g *= shade; bl *= shade }
        if let alpha = amount("alpha") { a = alpha }
        color = UIColor(red: r, green: g, blue: bl, alpha: a)
        return color
    }

    func image(_ blip: XMLTree, in part: SlidePart) -> UIImage? {
        guard let id = blip["embed"], let path = part.rels[id],
              let data = try? zip.contents(of: path) else { return nil }
        return UIImage(data: data)
    }
}

extension UIColor {
    convenience init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard clean.count == 6, let value = UInt32(clean, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
