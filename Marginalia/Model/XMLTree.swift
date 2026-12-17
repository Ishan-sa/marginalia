import Foundation

/// A small in-memory XML tree. Office files are many little XML parts that
/// refer to one another, which is far easier to walk as a tree than as a
/// stream of parser events.
final class XMLTree {
    /// Name without its namespace prefix ("p" for "w:p").
    let name: String
    /// Attributes by full name ("w:val") and, where unambiguous, by local
    /// name ("val").
    let attributes: [String: String]
    private(set) var children: [XMLTree] = []
    fileprivate(set) var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    static func parse(_ data: Data) -> XMLTree? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { return nil }
        return builder.root
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }

    /// First direct child with this local name.
    func child(_ name: String) -> XMLTree? { children.first { $0.name == name } }

    func children(_ name: String) -> [XMLTree] { children.filter { $0.name == name } }

    /// Follows a path of direct children, e.g. `path("pPr", "jc")`.
    func path(_ names: String...) -> XMLTree? {
        var node: XMLTree? = self
        for name in names { node = node?.child(name) }
        return node
    }

    /// First descendant (depth first) with this local name.
    func first(_ name: String) -> XMLTree? {
        for c in children {
            if c.name == name { return c }
            if let found = c.first(name) { return found }
        }
        return nil
    }

    /// Every descendant with this local name.
    func all(_ name: String) -> [XMLTree] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) }
    }

    /// The "val" attribute most Office properties use.
    var val: String? { attributes["val"] }

    /// Whether an on/off property (like `<w:b/>` or `<w:b w:val="0"/>`) is on.
    var isOn: Bool {
        guard let v = val?.lowercased() else { return true }
        return !["0", "false", "off", "none"].contains(v)
    }

    fileprivate func append(_ child: XMLTree) { children.append(child) }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLTree?
        private var stack: [XMLTree] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            var attrs = attributes
            for (key, value) in attributes {
                if let colon = key.firstIndex(of: ":") {
                    let local = String(key[key.index(after: colon)...])
                    if attrs[local] == nil { attrs[local] = value }
                }
            }
            let element = XMLTree(name: Self.localName(elementName), attributes: attrs)
            stack.last?.append(element)
            if root == nil { root = element }
            stack.append(element)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?) {
            stack.removeLast()
        }

        static func localName(_ name: String) -> String {
            guard let colon = name.firstIndex(of: ":") else { return name }
            return String(name[name.index(after: colon)...])
        }
    }
}

/// Reads the relationship files (`_rels/*.rels`) that link Office parts to
/// images and layouts.
enum OfficeRelationships {
    /// Relationship id → absolute path inside the archive.
    static func targets(for partPath: String, in zip: ZipArchive) -> [String: String] {
        let folder = (partPath as NSString).deletingLastPathComponent
        let file = (partPath as NSString).lastPathComponent
        let relsPath = folder.isEmpty ? "_rels/\(file).rels" : "\(folder)/_rels/\(file).rels"
        guard let data = try? zip.contents(of: relsPath), let root = XMLTree.parse(data) else { return [:] }
        var result: [String: String] = [:]
        for rel in root.children("Relationship") {
            guard let id = rel["Id"], let target = rel["Target"], rel["TargetMode"] != "External" else { continue }
            result[id] = resolve(target, from: folder)
        }
        return result
    }

    /// Joins a relative target ("../media/image1.png") onto a folder.
    static func resolve(_ target: String, from folder: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = folder.split(separator: "/").map(String.init)
        for piece in target.split(separator: "/") {
            if piece == ".." { _ = parts.popLast() } else if piece != "." { parts.append(String(piece)) }
        }
        return parts.joined(separator: "/")
    }

    static func mimeType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "bmp": "image/bmp"
        case "tif", "tiff": "image/tiff"
        default: "application/octet-stream"
        }
    }
}
