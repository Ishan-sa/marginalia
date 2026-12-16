import Foundation
import CoreGraphics

/// A run of characters on one PDF page, stored as a character range so it
/// survives zoom, rotation and re-layout.
struct PageRange: Codable, Hashable {
    var pageIndex: Int
    var location: Int
    var length: Int
}

/// Points at an exact passage of text inside one document. Excerpts and
/// highlights both use this, which is what lets a card jump back to its source.
struct TextAnchor: Codable, Hashable {
    var documentID: UUID
    var ranges: [PageRange]

    var firstPageIndex: Int { ranges.map(\.pageIndex).min() ?? 0 }
}

enum MarkColor: String, Codable, CaseIterable, Identifiable {
    case yellow, green, blue, pink, orange
    var id: String { rawValue }
}

struct Highlight: Codable, Identifiable, Hashable {
    var id = UUID()
    var anchor: TextAnchor
    var color: MarkColor
    var text: String
    var createdAt = Date()
}

/// Something on the workspace. With an anchor it is an excerpt pulled from a
/// document; without one it is a free note.
struct Card: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var anchor: TextAnchor?
    var x: Double
    var y: Double
    var width: Double = 260
    var color: MarkColor = .yellow
    var createdAt = Date()

    var isExcerpt: Bool { anchor != nil }

    var position: CGPoint {
        get { CGPoint(x: x, y: y) }
        set { x = newValue.x; y = newValue.y }
    }
}

struct CardLink: Codable, Identifiable, Hashable {
    var id = UUID()
    var from: UUID
    var to: UUID

    func connects(_ a: UUID, _ b: UUID) -> Bool {
        (from == a && to == b) || (from == b && to == a)
    }
}

struct Workspace: Codable, Hashable {
    /// Fixed canvas size, in points at 100% zoom.
    static let size = CGSize(width: 4000, height: 3000)

    var cards: [Card] = []
    var links: [CardLink] = []
    /// PencilKit drawing (`PKDrawing.dataRepresentation()`).
    var drawing: Data = Data()
}

struct DocumentRef: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    /// File name inside the project's Documents folder.
    var fileName: String
    var addedAt = Date()
}

struct Project: Codable, Identifiable, Hashable {
    var version = 1
    var id = UUID()
    var name: String
    var createdAt = Date()
    var modifiedAt = Date()
    var documents: [DocumentRef] = []
    var highlights: [Highlight] = []
    var workspace = Workspace()

    func document(_ id: UUID) -> DocumentRef? {
        documents.first { $0.id == id }
    }
}

extension String {
    /// PDF text comes with hard line breaks and hyphenation; this turns a
    /// selection into readable prose for a card.
    var normalizedExcerpt: String {
        var s = self.replacingOccurrences(of: "-\n", with: "")
        s = s.replacingOccurrences(of: "\u{00AD}", with: "")
        let parts = s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }
}
