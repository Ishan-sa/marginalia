import SwiftUI
import PDFKit

/// Wraps PDFKit's reader and keeps its highlight marks in step with the project.
struct PDFKitView: UIViewRepresentable {
    let session: ProjectSession
    let documentID: UUID
    let document: PDFDocument
    let highlights: [Highlight]
    let excerpts: [ExcerptMark]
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
        view.pageOverlayViewProvider = context.coordinator
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.selectionChanged(_:)),
            name: .PDFViewSelectionChanged,
            object: view
        )
        // Tapping excerpted (underlined) text jumps to its card. The tap runs
        // alongside PDFKit's own gestures so selection still works.
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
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
            coordinator.overlays.removeAll()
            view.document = document
            coordinator.marksSignature = nil
            if let saved = session.readingPosition[documentID], let page = document.page(at: saved) {
                view.go(to: page)
            }
        }
        coordinator.documentID = documentID

        let signature = MarksSignature(highlights: highlights, excerpts: excerpts)
        if coordinator.marksSignature != signature {
            coordinator.marksSignature = signature
            coordinator.layout = PDFMarks.layout(in: document, highlights: highlights, excerpts: excerpts)
            coordinator.refreshOverlays()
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

    struct MarksSignature: Equatable {
        let highlights: [Highlight]
        let excerpts: [ExcerptMark]
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, PDFPageOverlayViewProvider {
        var session: ProjectSession
        var documentID: UUID?
        var marksSignature: MarksSignature?
        var layout: PDFMarks.Layout = [:]
        /// Overlay views PDFKit currently has on screen, by page index.
        var overlays: [Int: MarkOverlayView] = [:]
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

        @MainActor @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? PDFView else { return }
            let point = gesture.location(in: view)
            guard let page = view.page(for: point, nearest: false), let document = view.document,
                  let marks = layout[document.index(for: page)],
                  let cardID = PDFMarks.excerptCardID(at: view.convert(point, to: page), in: marks)
            else { return }
            session.focusCard(cardID)
        }

        func refreshOverlays() {
            for (index, overlay) in overlays { overlay.marks = layout[index] ?? [] }
        }

        // MARK: PDFPageOverlayViewProvider

        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
            guard let index = view.document?.index(for: page) else { return nil }
            let overlay = overlays[index] ?? MarkOverlayView(page: page)
            overlay.marks = layout[index] ?? []
            overlays[index] = overlay
            return overlay
        }

        func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
            guard let index = pdfView.document?.index(for: page),
                  overlays[index] === overlayView else { return }
            overlays[index] = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
