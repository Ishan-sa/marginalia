import SwiftUI
import PDFKit

/// A one-off request to show a page, or to put an exact spot at the top or
/// bottom edge of the reader.
struct PageJump: Equatable {
    let id = UUID()
    let page: Int
    var point: DocPoint?
    var edge: VerticalEdge = .top
}

/// Wraps PDFKit's reader and keeps its highlight marks in step with the project.
struct PDFKitView: UIViewRepresentable {
    let session: ProjectSession
    let documentID: UUID
    let document: PDFDocument
    let highlights: [Highlight]
    let excerpts: [ExcerptMark]
    let revealRequest: RevealRequest?
    let clearSelectionToken: Int
    var pageJump: PageJump?
    /// Whether this reader saves and restores the reading position (the
    /// second pane of a split reader doesn't).
    var remembersPosition = true
    var onPageChange: ((Int) -> Void)?
    /// Called when the user squeezes the page vertically with two fingers and
    /// lets go with it pressed flat.
    var onSqueeze: ((Squeeze) -> Void)?
    /// Reports the spot at this edge of the reader as it scrolls (used by a
    /// folded reader to keep the fold band in step).
    var reportsEdge: VerticalEdge?
    var onEdgeChange: ((DocPoint) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> PDFView {
        let view = ReaderPDFView()
        view.onResize = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            MainActor.assumeIsolated { coordinator.resized(view) }
        }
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

        let pinch = UIPinchGestureRecognizer(target: context.coordinator,
                                             action: #selector(Coordinator.pinched(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = context.coordinator
        view.addGestureRecognizer(pinch)

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: view
        )
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.session = session
        coordinator.onPageChange = onPageChange
        coordinator.onSqueeze = onSqueeze
        coordinator.reportsEdge = reportsEdge
        coordinator.onEdgeChange = onEdgeChange

        if view.document !== document {
            // Remember where the user was in the old document before swapping.
            if remembersPosition, let oldID = coordinator.documentID, let old = view.document,
               let page = view.currentPage {
                session.readingPosition[oldID] = old.index(for: page)
            }
            coordinator.overlays.removeAll()
            view.document = document
            coordinator.marksSignature = nil
            if remembersPosition, let saved = session.readingPosition[documentID],
               let page = document.page(at: saved) {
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

        if let jump = pageJump, jump.id != coordinator.lastJumpID {
            coordinator.lastJumpID = jump.id
            DispatchQueue.main.async { coordinator.perform(jump, in: view, attempts: 6) }
        }
        coordinator.watchScrolling(view)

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
                // Flash the passage; this is not the user's selection, so the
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
        var lastJumpID: UUID?
        var suppressSelectionEvents = false
        var onPageChange: ((Int) -> Void)?
        var onSqueeze: ((Squeeze) -> Void)?
        var reportsEdge: VerticalEdge?
        var onEdgeChange: ((DocPoint) -> Void)?
        private var scrollObservation: NSKeyValueObservation?
        private var lastReportedEdge: DocPoint?
        private var squeezeOverlay: SqueezeOverlay?
        private var squeezeTop: DocPoint?
        private var squeezeBottom: DocPoint?
        private var pinchStartScale: CGFloat = 1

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

        @MainActor @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let page = view.currentPage,
                  let document = view.document else { return }
            onPageChange?(document.index(for: page))
        }

        // MARK: Squeezing

        /// A vertical two-finger squeeze folds the document: the text between
        /// the fingers presses flat, and letting go folds it away between two
        /// panes. Sideways pinches stay ordinary zooming.
        @MainActor @objc func pinched(_ gesture: UIPinchGestureRecognizer) {
            guard let view = gesture.view as? PDFView, onSqueeze != nil else { return }
            switch gesture.state {
            case .began:
                guard gesture.numberOfTouches >= 2 else { return }
                let a = gesture.location(ofTouch: 0, in: view)
                let b = gesture.location(ofTouch: 1, in: view)
                // The pinch is only recognized once the fingers have moved;
                // work back to where they first landed, which is the text
                // the user meant to fold between.
                let centre = (a.y + b.y) / 2
                let scale = max(gesture.scale, 0.2)
                let startTop = centre + (min(a.y, b.y) - centre) / scale
                let startBottom = centre + (max(a.y, b.y) - centre) / scale
                guard abs(a.y - b.y) > 1.5 * abs(a.x - b.x), startBottom - startTop > 80,
                      let top = Self.docPoint(at: startTop, in: view),
                      let bottom = Self.docPoint(at: startBottom, in: view),
                      let overlay = SqueezeOverlay(snapshotOf: view, topY: startTop, bottomY: startBottom)
                else { return }
                overlay.update(topY: min(a.y, b.y), bottomY: max(a.y, b.y))
                pinchStartScale = view.scaleFactor
                // Stop PDFKit zooming along with the squeeze.
                if let zoom = Self.scrollView(in: view)?.pinchGestureRecognizer {
                    zoom.isEnabled = false
                    zoom.isEnabled = true
                }
                squeezeTop = top
                squeezeBottom = bottom
                squeezeOverlay = overlay
                view.addSubview(overlay)
            case .changed:
                guard let overlay = squeezeOverlay, gesture.numberOfTouches >= 2 else { return }
                let a = gesture.location(ofTouch: 0, in: view).y
                let b = gesture.location(ofTouch: 1, in: view).y
                overlay.update(topY: min(a, b), bottomY: max(a, b))
                if view.scaleFactor != pinchStartScale { view.scaleFactor = pinchStartScale }
            case .ended, .cancelled, .failed:
                guard let overlay = squeezeOverlay else { return }
                squeezeOverlay = nil
                if view.scaleFactor != pinchStartScale { view.scaleFactor = pinchStartScale }
                if gesture.state == .ended, overlay.ratio < 0.6,
                   let top = squeezeTop, let bottom = squeezeBottom {
                    let height = min(max(overlay.topY, 120), view.bounds.height - 180)
                    onSqueeze?(Squeeze(top: top, bottom: bottom, upperHeight: height))
                    overlay.fadeAway()
                } else {
                    overlay.cancel()
                }
            default:
                break
            }
        }

        /// The document spot under a height in the reader.
        static func docPoint(at y: CGFloat, in view: PDFView) -> DocPoint? {
            let point = CGPoint(x: view.bounds.midX, y: y)
            guard let document = view.document, let page = view.page(for: point, nearest: true) else { return nil }
            let onPage = view.convert(point, to: page)
            let height = page.bounds(for: view.displayBox).height
            return DocPoint(page: document.index(for: page), y: min(max(onPage.y, 0), height))
        }

        static func scrollView(in view: UIView) -> UIScrollView? {
            for sub in view.subviews {
                if let scroll = sub as? UIScrollView { return scroll }
                if let found = scrollView(in: sub) { return found }
            }
            return nil
        }

        // MARK: Jumping and edges

        /// An exact jump made while the pane was still settling into its new
        /// size; it is applied again if the size changes soon after.
        private var settlingJump: (jump: PageJump, until: Date)?

        @MainActor func resized(_ view: PDFView) {
            guard let settling = settlingJump, settling.until > Date() else { settlingJump = nil; return }
            perform(settling.jump, in: view, attempts: 0)
        }

        @MainActor func perform(_ jump: PageJump, in view: PDFView, attempts: Int) {
            if jump.point != nil, settlingJump?.jump.id != jump.id {
                settlingJump = (jump, Date().addingTimeInterval(0.8))
            }
            guard let document = view.document,
                  let page = document.page(at: min(max(jump.page, 0), document.pageCount - 1)) else { return }
            guard let point = jump.point else { view.go(to: page); return }
            // A pane that was just created may not have its size yet.
            guard view.bounds.height > 40, let scroll = Self.scrollView(in: view),
                  let target = document.page(at: point.page) else {
                if attempts > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        self.perform(jump, in: view, attempts: attempts - 1)
                    }
                }
                return
            }
            view.layoutIfNeeded()
            let inView = view.convert(CGPoint(x: 0, y: point.y), from: target)
            let edgeY: CGFloat = jump.edge == .top ? 0 : view.bounds.height
            var offset = scroll.contentOffset
            offset.y += inView.y - edgeY
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            offset.y = min(max(offset.y, minY), maxY)
            scroll.setContentOffset(offset, animated: false)
            reportEdge(of: view)
        }

        @MainActor func watchScrolling(_ view: PDFView) {
            guard reportsEdge != nil, scrollObservation == nil, let scroll = Self.scrollView(in: view) else { return }
            scrollObservation = scroll.observe(\.contentOffset) { [weak self, weak view] _, _ in
                guard let view else { return }
                MainActor.assumeIsolated { self?.reportEdge(of: view) }
            }
        }

        @MainActor private func reportEdge(of view: PDFView) {
            guard let edge = reportsEdge, let onEdgeChange else { return }
            let y: CGFloat = edge == .top ? 0 : view.bounds.height
            guard let point = Self.docPoint(at: y, in: view) else { return }
            if let last = lastReportedEdge, last.page == point.page, abs(last.y - point.y) < 1 { return }
            lastReportedEdge = point
            onEdgeChange(point)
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

/// PDFView that says when its size changes, so an exact jump can be redone
/// once a pane has its final height.
final class ReaderPDFView: PDFView {
    var onResize: (() -> Void)?
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        DispatchQueue.main.async { [weak self] in self?.onResize?() }
    }
}
