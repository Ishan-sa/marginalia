import Foundation
import PDFKit

struct SearchHit: Identifiable, Hashable {
    let id = UUID()
    let documentID: UUID
    let documentTitle: String
    let pageIndex: Int
    let pageLabel: String
    let snippet: String
    let anchor: TextAnchor
}

enum SearchEngine {
    /// Finds `query` in every document of the project, in document order.
    @MainActor
    static func search(_ query: String, in session: ProjectSession, limit: Int = 400) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }

        var hits: [SearchHit] = []
        for ref in session.project.documents {
            guard let doc = session.pdfDocument(for: ref.id) else { continue }
            for selection in doc.findString(q, withOptions: [.caseInsensitive, .diacriticInsensitive]) {
                guard let anchor = TextAnchor(selection: selection, documentID: ref.id, in: doc) else { continue }
                hits.append(SearchHit(documentID: ref.id,
                                      documentTitle: ref.title,
                                      pageIndex: anchor.firstPageIndex,
                                      pageLabel: doc.pageLabel(at: anchor.firstPageIndex),
                                      snippet: snippet(around: selection),
                                      anchor: anchor))
                if hits.count >= limit { return hits }
            }
        }
        return hits
    }

    private static func snippet(around selection: PDFSelection) -> String {
        guard let context = selection.copy() as? PDFSelection else {
            return selection.string?.normalizedExcerpt ?? ""
        }
        context.extendForLineBoundaries()
        let text = (context.string ?? "").normalizedExcerpt
        return text.count > 180 ? String(text.prefix(180)) + "…" : text
    }
}
