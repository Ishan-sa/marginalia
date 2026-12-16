import SwiftUI
import PDFKit

/// Wraps PDFKit's reader and keeps its highlight marks in step with the project.
struct PDFKitView: UIViewRepresentable {
    let session: ProjectSession
    let documentID: UUID
    let document: PDFDocument
    let highlights: [Highlight]
    let excerptAnchors: [TextAnchor]
    let revealRequest: RevealRequest?
    let clearSelectionToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        view.backgroundColor = .secondarySystemBackground
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.selectionChanged(_:)),
            name: .PDFViewSelectionChanged,
            object: view
        )
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.session = session

        if view.document !== document {
            // Remember where she was in the old document before swapping.
            if let oldID = coordinator.documentID, let old = view.document,
               let page = view.currentPage {
                session.readingPosition[oldID] = old.index(for: page)
            }
            view.document = document
            coordinator.marksSignature = nil
            if let saved = session.readingPosition[documentID], let page = document.page(at: saved) {
                view.go(to: page)
            }
        }
        coordinator.documentID = documentID

        let signature = MarksSignature(highlights: highlights, excerpts: excerptAnchors)
        if coordinator.marksSignature != signature {
            coordinator.marksSignature = signature
            Self.applyMarks(to: document, highlights: highlights, excerpts: excerptAnchors)
        }

        if coordinator.lastClearToken != clearSelectionToken {
            coordinator.lastClearToken = clearSelectionToken
            view.clearSelection()
        }

        if let request = revealRequest,
           request.anchor.documentID == documentID,
           request.id != coordinator.lastRevealID {
            coordinator.lastRevealID = request.id
            // Let PDFKit finish laying out a freshly swapped document first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard let selection = request.anchor.selection(in: document) else { return }
                Self.scroll(view, toShow: selection)
                // Flash the passage; this is not her selection, so the
                // highlight/excerpt bar stays hidden.
                coordinator.suppressSelectionEvents = true
                view.setCurrentSelection(selection, animate: true)
                session.revealHandled(request.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    if view.currentSelection?.string == selection.string { view.clearSelection() }
                    coordinator.suppressSelectionEvents = false
                }
            }
        }
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    /// Puts the passage near the top of the reader with some breathing room
    /// above it, rather than flush against the tab bar.
    private static func scroll(_ view: PDFView, toShow selection: PDFSelection) {
        guard let page = selection.pages.first else { view.go(to: selection); return }
        let bounds = selection.bounds(for: page)
        let pageHeight = page.bounds(for: view.displayBox).height
        let top = min(bounds.maxY + 90, pageHeight)
        view.go(to: PDFDestination(page: page, at: CGPoint(x: 0, y: top)))
    }

    // MARK: Marks

    private static let markPrefix = "marginalia"

    private static func applyMarks(to document: PDFDocument, highlights: [Highlight], excerpts: [TextAnchor]) {
        // Remove the marks we drew last time; leave the PDF's own annotations alone.
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for annotation in page.annotations where annotation.userName?.hasPrefix(markPrefix) == true {
                page.removeAnnotation(annotation)
            }
        }
        for highlight in highlights {
            addMarks(for: highlight.anchor, in: document, type: .highlight,
                     color: highlight.color.uiColor.withAlphaComponent(0.45))
        }
        for anchor in excerpts {
            addMarks(for: anchor, in: document, type: .underline,
                     color: MarkColor.blue.uiColor)
        }
    }

    private static func addMarks(for anchor: TextAnchor, in document: PDFDocument,
                                 type: PDFAnnotationSubtype, color: UIColor) {
        guard let selection = anchor.selection(in: document) else { return }
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 0, bounds.height > 0 else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
                annotation.color = color
                annotation.userName = "\(markPrefix).\(type.rawValue)"
                page.addAnnotation(annotation)
            }
        }
    }

    struct MarksSignature: Equatable {
        let highlights: [Highlight]
        let excerpts: [TextAnchor]
    }

    // MARK: Coordinator

    final class Coordinator: NSObject {
        var session: ProjectSession
        var documentID: UUID?
        var marksSignature: MarksSignature?
        var lastRevealID: UUID?
        var lastClearToken = 0
        var suppressSelectionEvents = false

        init(session: ProjectSession) {
            self.session = session
        }

        @MainActor @objc func selectionChanged(_ note: Notification) {
            guard !suppressSelectionEvents,
                  let view = note.object as? PDFView, let documentID else { return }
            session.selectionChanged(view.currentSelection, in: documentID)
        }
    }
}
