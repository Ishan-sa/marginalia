import PDFKit
import UIKit

/// A passage that has been pulled onto the workspace, and the card it became.
struct ExcerptMark: Hashable {
    let cardID: UUID
    let anchor: TextAnchor
}

/// One line-sized rectangle to draw on a page, in PDF page space
/// (origin bottom-left).
struct MarkRect: Equatable {
    enum Kind: Equatable {
        case highlight(MarkColor)
        case excerpt(cardID: UUID)
    }

    let rect: CGRect
    let kind: Kind
}

/// Works out where Marginalia's highlights and excerpt underlines fall on
/// each page, and which excerpt sits under a tap.
///
/// Marks are drawn on an overlay above each page (see `MarkOverlayView`)
/// rather than added to the PDF as annotations: the document is never
/// changed, and PDFKit doesn't offer its own edit menu for them.
enum PDFMarks {
    typealias Layout = [Int: [MarkRect]]

    static func layout(in document: PDFDocument, highlights: [Highlight], excerpts: [ExcerptMark]) -> Layout {
        var result: Layout = [:]
        func add(_ anchor: TextAnchor, _ kind: MarkRect.Kind) {
            guard let selection = anchor.selection(in: document) else { return }
            for line in selection.selectionsByLine() {
                for page in line.pages {
                    let bounds = line.bounds(for: page)
                    guard bounds.width > 0, bounds.height > 0 else { continue }
                    result[document.index(for: page), default: []].append(MarkRect(rect: bounds, kind: kind))
                }
            }
        }
        for highlight in highlights { add(highlight.anchor, .highlight(highlight.color)) }
        for excerpt in excerpts { add(excerpt.anchor, .excerpt(cardID: excerpt.cardID)) }
        return result
    }

    /// The card whose excerpt sits under `point` (in page space).
    static func excerptCardID(at point: CGPoint, in marks: [MarkRect]) -> UUID? {
        for mark in marks {
            guard case .excerpt(let cardID) = mark.kind else { continue }
            // Line rectangles hug the text; allow a little slack for a finger.
            if mark.rect.insetBy(dx: -2, dy: -4).contains(point) { return cardID }
        }
        return nil
    }
}

/// Transparent view PDFKit places over a page; draws that page's marks.
final class MarkOverlayView: UIView {
    let page: PDFPage
    var marks: [MarkRect] = [] {
        didSet { if marks != oldValue { setNeedsDisplay() } }
    }

    init(page: PDFPage) {
        self.page = page
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), !marks.isEmpty else { return }
        let pageBounds = page.bounds(for: .cropBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else { return }
        let sx = bounds.width / pageBounds.width
        let sy = bounds.height / pageBounds.height

        for mark in marks {
            // PDF space has its origin at the bottom-left; views at the top-left.
            let r = CGRect(x: (mark.rect.minX - pageBounds.minX) * sx,
                           y: (pageBounds.maxY - mark.rect.maxY) * sy,
                           width: mark.rect.width * sx,
                           height: mark.rect.height * sy)
            switch mark.kind {
            case .highlight(let color):
                context.setFillColor(color.uiColor.withAlphaComponent(0.38).cgColor)
                context.fill(r)
            case .excerpt:
                context.setFillColor(MarkColor.blue.uiColor.cgColor)
                context.fill(CGRect(x: r.minX, y: r.maxY - max(1.5, 1.2 * sy), width: r.width,
                                    height: max(1.5, 1.2 * sy)))
            }
        }
    }
}
