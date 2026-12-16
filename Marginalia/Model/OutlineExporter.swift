import Foundation
import PDFKit

/// Turns a project into a Markdown outline: the workspace in reading order
/// (connected cards grouped together), then every highlight by document.
/// Excerpts carry a citation back to their document and page.
@MainActor
enum OutlineExporter {
    static func markdown(for session: ProjectSession) -> String {
        let project = session.project
        var out: [String] = ["# \(project.name)", ""]

        let groups = clusters(cards: project.workspace.cards, links: project.workspace.links)
        if !groups.isEmpty {
            out.append("## Workspace")
            out.append("")
            for (i, group) in groups.enumerated() {
                if group.count > 1 {
                    out.append("### Group \(i + 1)")
                    out.append("")
                }
                for card in group { out.append(contentsOf: lines(for: card, session: session)) }
                out.append("")
            }
        }

        let highlightedDocs = project.documents.filter { doc in
            project.highlights.contains { $0.anchor.documentID == doc.id }
        }
        if !highlightedDocs.isEmpty {
            out.append("## Highlights")
            out.append("")
            for doc in highlightedDocs {
                out.append("### \(doc.title)")
                out.append("")
                let pdf = session.pdfDocument(for: doc.id)
                let items = project.highlights
                    .filter { $0.anchor.documentID == doc.id }
                    .sorted { order($0.anchor) < order($1.anchor) }
                for item in items {
                    let page = pdf?.pageLabel(at: item.anchor.firstPageIndex) ?? "\(item.anchor.firstPageIndex + 1)"
                    out.append("- p. \(page) (\(item.color.name.lowercased())): \(item.text)")
                }
                out.append("")
            }
        }

        if !project.documents.isEmpty {
            out.append("## Sources")
            out.append("")
            for doc in project.documents { out.append("- \(doc.title)") }
            out.append("")
        }

        // Collapse runs of blank lines left between blocks.
        var tidy: [String] = []
        for line in out where !(line.isEmpty && (tidy.last?.isEmpty ?? true)) { tidy.append(line) }
        while tidy.last == "" { tidy.removeLast() }
        return tidy.joined(separator: "\n") + "\n"
    }

    private static func lines(for card: Card, session: ProjectSession) -> [String] {
        let text = card.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let anchor = card.anchor {
            let title = session.project.document(anchor.documentID)?.title ?? "Removed document"
            let page = session.pdfDocument(for: anchor.documentID)?.pageLabel(at: anchor.firstPageIndex)
                ?? "\(anchor.firstPageIndex + 1)"
            return ["> “\(text)”", "> — *\(title)*, p. \(page)", ""]
        }
        guard !text.isEmpty else { return [] }
        // Keep multi-line notes inside one bullet.
        let noteLines = text.components(separatedBy: .newlines)
        return ["- " + noteLines[0]] + noteLines.dropFirst().map { "  " + $0 }
    }

    private static func order(_ anchor: TextAnchor) -> PageOrder {
        guard let first = anchor.ranges.first else { return PageOrder(page: 0, location: 0) }
        return PageOrder(page: first.pageIndex, location: first.location)
    }

    private struct PageOrder: Comparable {
        let page: Int
        let location: Int
        static func < (a: PageOrder, b: PageOrder) -> Bool {
            (a.page, a.location) < (b.page, b.location)
        }
    }

    /// Cards joined by connections form a group. Groups are ordered by their
    /// top-most card; cards within a group read top to bottom, then left to
    /// right (cards less than 60pt apart vertically count as one row).
    static func clusters(cards: [Card], links: [CardLink]) -> [[Card]] {
        var parent = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.id) })
        func root(_ id: UUID) -> UUID {
            var id = id
            while let p = parent[id], p != id { id = p }
            return id
        }
        for link in links where parent[link.from] != nil && parent[link.to] != nil {
            parent[root(link.from)] = root(link.to)
        }

        func readingOrder(_ a: Card, _ b: Card) -> Bool {
            if abs(a.y - b.y) < 60 { return a.x < b.x }
            return a.y < b.y
        }
        let grouped = Dictionary(grouping: cards) { root($0.id) }
            .values
            .map { $0.sorted(by: readingOrder) }
        return grouped.sorted { readingOrder($0[0], $1[0]) }
    }
}
