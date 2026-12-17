import Foundation
import Observation
import PDFKit

/// A request for the reader to scroll to and select a passage.
struct RevealRequest: Equatable {
    let id = UUID()
    let anchor: TextAnchor
}

/// A request for the workspace to bring a card into view.
struct FocusRequest: Equatable {
    let id = UUID()
    let cardID: UUID
}

/// Everything about one open project: which document is showing, the current
/// text selection, and every edit to highlights and the workspace.
@MainActor
@Observable
final class ProjectSession {
    let store: ProjectStore
    private(set) var project: Project

    var activeDocumentID: UUID? {
        didSet { if oldValue != activeDocumentID { currentSelection = nil } }
    }
    /// The text currently selected in the reader, if any.
    private(set) var currentSelection: PDFSelection?
    private(set) var selectionDocumentID: UUID?
    private(set) var revealRequest: RevealRequest?
    /// Set when the workspace should pan to a card (tapped in the reader).
    private(set) var focusRequest: FocusRequest?
    /// Bumped to ask the reader to clear its selection.
    private(set) var clearSelectionToken = 0
    /// Card that should briefly pulse (e.g. just created).
    var pulsingCardID: UUID?

    /// The workspace reports the canvas point at the middle of its visible
    /// area, so new cards land where the user is looking.
    @ObservationIgnored var workspaceVisibleCenter = CGPoint(x: 600, y: 400)
    @ObservationIgnored private var pdfCache: [UUID: PDFDocument] = [:]
    /// Last page index read in each document, so switching tabs keeps the user's place.
    @ObservationIgnored var readingPosition: [UUID: Int] = [:]

    init(store: ProjectStore, project: Project) {
        self.store = store
        self.project = project
        self.activeDocumentID = project.documents.first?.id
    }

    /// Takes a newer copy of the project that arrived from another device.
    /// Undo history is cleared since it describes the old copy.
    func applyExternalUpdate(_ updated: Project) {
        guard updated.id == project.id, updated != project else { return }
        project = updated
        pdfCache = pdfCache.filter { id, _ in updated.document(id) != nil }
        if let active = activeDocumentID, updated.document(active) == nil {
            activeDocumentID = updated.documents.first?.id
        }
        clearUndoHistory()
    }

    // MARK: Documents

    var activeDocument: DocumentRef? {
        activeDocumentID.flatMap { project.document($0) }
    }

    /// Bumped when document files arrive from another device, so readers
    /// showing "can't open" try again.
    private(set) var documentsRevision = 0

    func documentsArrived() {
        documentsRevision += 1
    }

    func pdfDocument(for id: UUID) -> PDFDocument? {
        _ = documentsRevision
        if let cached = pdfCache[id] { return cached }
        guard let ref = project.document(id) else { return nil }
        let doc = PDFDocument(url: store.fileURL(for: ref, in: project.id))
        pdfCache[id] = doc
        return doc
    }

    /// Imports documents (converting non-PDFs to PDF) and returns the error
    /// messages for any that failed.
    @discardableResult
    func importDocuments(from urls: [URL]) async -> [String] {
        var errors: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let ref: DocumentRef
                let title = url.deletingPathExtension().lastPathComponent
                if DocumentConverter.kind(of: url) == .pdf {
                    // Scanned PDFs get their text recognized so they can be
                    // highlighted and searched like any other.
                    if let searchable = await DocumentConverter.recognizingScannedPages(at: url) {
                        ref = try store.writeDocument(data: searchable, title: title, into: project.id)
                    } else {
                        ref = try store.copyDocument(from: url, into: project.id)
                    }
                } else {
                    let data = try await DocumentConverter.pdfData(for: url)
                    ref = try store.writeDocument(data: data, title: title, into: project.id)
                }
                project.documents.append(ref)
                activeDocumentID = ref.id
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        commit()
        return errors
    }

    func renameDocument(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = project.documents.firstIndex(where: { $0.id == id }) else { return }
        project.documents[i].title = trimmed
        commit()
    }

    /// Removes a document. Its excerpt cards stay on the workspace as plain
    /// notes so no thinking is lost.
    func removeDocument(_ id: UUID) {
        guard let ref = project.document(id) else { return }
        project.documents.removeAll { $0.id == id }
        project.highlights.removeAll { $0.anchor.documentID == id }
        for i in project.workspace.cards.indices where project.workspace.cards[i].anchor?.documentID == id {
            project.workspace.cards[i].anchor = nil
        }
        pdfCache[id] = nil
        store.removeDocumentFile(ref, in: project.id)
        // Older states would point at a file that no longer exists.
        clearUndoHistory()
        if activeDocumentID == id { activeDocumentID = project.documents.first?.id }
        commit()
    }

    func sourceLabel(for anchor: TextAnchor) -> String {
        let title = project.document(anchor.documentID)?.title ?? "Removed document"
        let page = pdfDocument(for: anchor.documentID)?.pageLabel(at: anchor.firstPageIndex)
            ?? "\(anchor.firstPageIndex + 1)"
        return "p. \(page) · \(title)"
    }

    // MARK: Selection and navigation

    func selectionChanged(_ selection: PDFSelection?, in documentID: UUID) {
        let text = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        currentSelection = text.isEmpty ? nil : selection
        selectionDocumentID = text.isEmpty ? nil : documentID
    }

    func clearSelection() {
        currentSelection = nil
        selectionDocumentID = nil
        clearSelectionToken += 1
    }

    func reveal(_ anchor: TextAnchor) {
        guard project.document(anchor.documentID) != nil else { return }
        activeDocumentID = anchor.documentID
        revealRequest = RevealRequest(anchor: anchor)
    }

    func revealHandled(_ id: UUID) {
        if revealRequest?.id == id { revealRequest = nil }
    }

    private func anchorForCurrentSelection() -> TextAnchor? {
        guard let selection = currentSelection, let docID = selectionDocumentID,
              let doc = pdfDocument(for: docID) else { return nil }
        return TextAnchor(selection: selection, documentID: docID, in: doc)
    }

    // MARK: Highlights

    func highlights(in documentID: UUID) -> [Highlight] {
        project.highlights.filter { $0.anchor.documentID == documentID }
    }

    func highlightSelection(_ color: MarkColor) {
        guard let anchor = anchorForCurrentSelection() else { return }
        let text = currentSelection?.string?.normalizedExcerpt ?? ""
        recordUndo()
        project.highlights.append(Highlight(anchor: anchor, color: color, text: text))
        clearSelection()
        commit()
    }

    func removeHighlight(_ id: UUID) {
        recordUndo()
        project.highlights.removeAll { $0.id == id }
        commit()
    }

    // MARK: Workspace

    var cards: [Card] { project.workspace.cards }
    var links: [CardLink] { project.workspace.links }

    func card(_ id: UUID) -> Card? { cards.first { $0.id == id } }

    /// Excerpts taken from one document, so the reader can mark text that is
    /// already on the workspace and tapping it can find the card.
    func excerptMarks(in documentID: UUID) -> [ExcerptMark] {
        cards.compactMap { card in
            guard let anchor = card.anchor, anchor.documentID == documentID else { return nil }
            return ExcerptMark(cardID: card.id, anchor: anchor)
        }
    }

    /// Asks the workspace to bring a card into view and pulse it.
    func focusCard(_ id: UUID) {
        guard card(id) != nil else { return }
        focusRequest = FocusRequest(cardID: id)
        pulsingCardID = id
    }

    /// Near the middle of what the user is looking at, nudged down until it no
    /// longer sits on top of another card.
    private func nextCardPosition() -> CGPoint {
        var point = clamped(workspaceVisibleCenter)
        for _ in 0..<12 {
            let blocked = cards.contains { abs($0.x - point.x) < 200 && abs($0.y - point.y) < 90 }
            if !blocked { break }
            point = clamped(CGPoint(x: point.x + 24, y: point.y + 110))
        }
        return point
    }

    func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 140), Workspace.size.width - 140),
                y: min(max(p.y, 60), Workspace.size.height - 60))
    }

    /// Turns the current selection into a linked card on the workspace.
    @discardableResult
    func excerptSelection(at point: CGPoint? = nil) -> Card? {
        guard let anchor = anchorForCurrentSelection(),
              let text = currentSelection?.string?.normalizedExcerpt, !text.isEmpty else { return nil }
        let position = point.map(clamped) ?? nextCardPosition()
        let card = Card(text: text, anchor: anchor, x: position.x, y: position.y, color: .blue)
        recordUndo()
        project.workspace.cards.append(card)
        pulsingCardID = card.id
        clearSelection()
        commit()
        return card
    }

    @discardableResult
    func addNote(at point: CGPoint? = nil, text: String = "") -> Card {
        let position = point.map(clamped) ?? nextCardPosition()
        let card = Card(text: text, x: position.x, y: position.y, color: .yellow)
        recordUndo()
        project.workspace.cards.append(card)
        commit()
        return card
    }

    func moveCard(_ id: UUID, to point: CGPoint) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        recordUndo()
        project.workspace.cards[i].position = clamped(point)
        // Bring the moved card to the front.
        let card = project.workspace.cards.remove(at: i)
        project.workspace.cards.append(card)
        commit()
    }

    func updateCardText(_ id: UUID, _ text: String) {
        guard let i = cards.firstIndex(where: { $0.id == id }), cards[i].text != text else { return }
        // A burst of typing in one card is one undo step.
        recordUndo(coalescing: "text-\(id)")
        project.workspace.cards[i].text = text
        commit()
    }

    func setCardColor(_ id: UUID, _ color: MarkColor) {
        guard let i = cards.firstIndex(where: { $0.id == id }), cards[i].color != color else { return }
        recordUndo()
        project.workspace.cards[i].color = color
        commit()
    }

    func deleteCard(_ id: UUID) {
        recordUndo()
        project.workspace.cards.removeAll { $0.id == id }
        project.workspace.links.removeAll { $0.from == id || $0.to == id }
        commit()
    }

    /// Connects two cards, or disconnects them if they are already connected.
    func toggleLink(_ a: UUID, _ b: UUID) {
        guard a != b else { return }
        recordUndo()
        if let existing = links.firstIndex(where: { $0.connects(a, b) }) {
            project.workspace.links.remove(at: existing)
        } else {
            project.workspace.links.append(CardLink(from: a, to: b))
        }
        commit()
    }

    func removeLinks(for id: UUID) {
        recordUndo()
        project.workspace.links.removeAll { $0.from == id || $0.to == id }
        commit()
    }

    func updateDrawing(_ data: Data) {
        guard data != project.workspace.drawing else { return }
        recordUndo()
        project.workspace.drawing = data
        commit()
    }

    // MARK: Undo

    private struct Snapshot {
        var highlights: [Highlight]
        var workspace: Workspace
    }

    @ObservationIgnored private var undoStack: [Snapshot] = []
    @ObservationIgnored private var redoStack: [Snapshot] = []
    @ObservationIgnored private var coalesceKey: String?
    @ObservationIgnored private var coalesceTime = Date.distantPast
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Bumped when the drawing is replaced from outside the ink canvas (undo,
    /// redo), so the canvas knows to reload it.
    private(set) var drawingRevision = 0

    private static let undoLimit = 200

    private var snapshot: Snapshot {
        Snapshot(highlights: project.highlights, workspace: project.workspace)
    }

    /// Saves the current state before a change. Changes sharing a
    /// `coalescing` key within a second and a half count as one step.
    private func recordUndo(coalescing key: String? = nil) {
        let now = Date()
        if let key, key == coalesceKey, now.timeIntervalSince(coalesceTime) < 1.5 {
            coalesceTime = now
            return
        }
        undoStack.append(snapshot)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
        redoStack.removeAll()
        coalesceKey = key
        coalesceTime = now
        refreshUndoFlags()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        apply(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        apply(next)
    }

    private func apply(_ state: Snapshot) {
        if state.workspace.drawing != project.workspace.drawing { drawingRevision += 1 }
        project.highlights = state.highlights
        project.workspace = state.workspace
        coalesceKey = nil
        refreshUndoFlags()
        commit()
    }

    private func clearUndoHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        coalesceKey = nil
        refreshUndoFlags()
    }

    private func refreshUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: Persistence

    private func commit() {
        store.update(project)
    }
}
