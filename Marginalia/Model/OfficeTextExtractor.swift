import Foundation
import UIKit

/// Reads the text of .docx and .pptx files directly from their XML, keeping
/// headings, bold, italics and bullet points. Used on the Mac (where WebKit
/// can't display Office files) and as a fallback on iPad.
enum OfficeTextExtractor {
    enum ExtractError: Error { case unsupported, empty }

    static func attributedText(for url: URL) throws -> NSAttributedString {
        let data = try Data(contentsOf: url)
        switch url.pathExtension.lowercased() {
        case "docx": return try word(data)
        case "pptx": return try slides(data)
        default: throw ExtractError.unsupported
        }
    }

    // MARK: Word

    static func word(_ data: Data) throws -> NSAttributedString {
        let zip = try ZipArchive(data: data)
        guard let xml = try zip.contents(of: "word/document.xml") else { throw ExtractError.empty }
        let reader = OfficeXMLReader(paragraphTag: "p", textTag: "t", runTag: "r", word: true)
        let text = reader.read(xml)
        guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ExtractError.empty }
        return text
    }

    // MARK: PowerPoint

    static func slides(_ data: Data) throws -> NSAttributedString {
        let zip = try ZipArchive(data: data)
        let slidePaths = zip.paths
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { slideNumber($0) < slideNumber($1) }
        let result = NSMutableAttributedString()
        for (i, path) in slidePaths.enumerated() {
            guard let xml = try zip.contents(of: path) else { continue }
            result.append(NSAttributedString(string: "Slide \(i + 1)\n", attributes: OfficeXMLReader.headingAttributes(level: 2)))
            result.append(OfficeXMLReader(paragraphTag: "p", textTag: "t", runTag: "r", word: false).read(xml))
            result.append(NSAttributedString(string: "\n", attributes: OfficeXMLReader.bodyAttributes()))
        }
        guard !result.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ExtractError.empty }
        return result
    }

    private static func slideNumber(_ path: String) -> Int {
        Int(path.dropFirst("ppt/slides/slide".count).dropLast(".xml".count)) ?? 0
    }
}

/// Walks WordprocessingML or DrawingML and builds styled text.
private final class OfficeXMLReader: NSObject, XMLParserDelegate {
    private let paragraphTag: String
    private let textTag: String
    private let runTag: String
    private let isWord: Bool

    private let output = NSMutableAttributedString()
    private var paragraph = NSMutableAttributedString()
    private var headingLevel = 0
    private var isListItem = false
    private var inText = false
    private var bold = false
    private var italic = false

    init(paragraphTag: String, textTag: String, runTag: String, word: Bool) {
        self.paragraphTag = paragraphTag
        self.textTag = textTag
        self.runTag = runTag
        self.isWord = word
    }

    func read(_ xml: Data) -> NSAttributedString {
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        parser.parse()
        return output
    }

    private func value(_ attributes: [String: String]) -> String? {
        attributes["w:val"] ?? attributes["val"]
    }

    private func isOn(_ attributes: [String: String]) -> Bool {
        guard let v = value(attributes) ?? attributes["b"] ?? attributes["i"] else { return true }
        return !["0", "false", "off"].contains(v.lowercased())
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case paragraphTag:
            paragraph = NSMutableAttributedString()
            headingLevel = 0
            isListItem = false
        case runTag:
            bold = false
            italic = false
        case "pStyle" where isWord:
            let style = (value(attributes) ?? "").lowercased()
            if style == "title" { headingLevel = 1 }
            else if style.hasPrefix("heading"), let n = Int(style.dropFirst("heading".count)) { headingLevel = min(n + 1, 4) }
        case "numPr" where isWord, "buChar", "buAutoNum":
            isListItem = true
        case "b" where isWord:
            bold = isOn(attributes)
        case "i" where isWord:
            italic = isOn(attributes)
        case "rPr" where !isWord:
            // DrawingML puts bold/italic as attributes on the run properties.
            bold = attributes["b"] == "1"
            italic = attributes["i"] == "1"
        case textTag:
            inText = true
        case "tab":
            paragraph.append(NSAttributedString(string: "\t", attributes: runAttributes()))
        case "br":
            paragraph.append(NSAttributedString(string: "\n", attributes: runAttributes()))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inText else { return }
        paragraph.append(NSAttributedString(string: string, attributes: runAttributes()))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == textTag { inText = false }
        guard name == paragraphTag else { return }
        let text = paragraph.string.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if isListItem {
            paragraph.insert(NSAttributedString(string: "•  ", attributes: Self.bodyAttributes()), at: 0)
        }
        if headingLevel > 0 {
            paragraph.setAttributes(Self.headingAttributes(level: headingLevel),
                                    range: NSRange(location: 0, length: paragraph.length))
        }
        paragraph.append(NSAttributedString(string: "\n", attributes: Self.bodyAttributes()))
        output.append(paragraph)
    }

    private func runAttributes() -> [NSAttributedString.Key: Any] {
        var attributes = Self.bodyAttributes()
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let base = attributes[.font] as? UIFont,
           let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
            attributes[.font] = UIFont(descriptor: descriptor, size: base.pointSize)
        }
        return attributes
    }

    static func bodyAttributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 8
        return [.font: UIFont(name: "Georgia", size: 12) ?? .systemFont(ofSize: 12),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraph]
    }

    static func headingAttributes(level: Int) -> [NSAttributedString.Key: Any] {
        let size: CGFloat = [20, 16, 14, 13][min(max(level, 1), 4) - 1]
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacingBefore = 10
        paragraph.paragraphSpacing = 6
        return [.font: UIFont(name: "Georgia-Bold", size: size) ?? .boldSystemFont(ofSize: size),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraph]
    }
}
