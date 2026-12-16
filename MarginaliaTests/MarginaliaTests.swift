import XCTest
import PDFKit
@testable import Marginalia

@MainActor
final class MarginaliaTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() async throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarginaliaTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func samplePDF() throws -> PDFDocument {
        try XCTUnwrap(PDFDocument(data: SampleDocument.makePDF()))
    }

    // An excerpt must rebuild the exact passage it came from.
    func testAnchorRoundTripsToSameText() throws {
        let doc = try samplePDF()
        let found = doc.findString("duty of care to warn", withOptions: .caseInsensitive)
        let selection = try XCTUnwrap(found.first)
        let anchor = try XCTUnwrap(TextAnchor(selection: selection, documentID: UUID(), in: doc))
        let rebuilt = try XCTUnwrap(anchor.selection(in: doc))
        XCTAssertEqual(rebuilt.string?.normalizedExcerpt, selection.string?.normalizedExcerpt)
        XCTAssertEqual(anchor.firstPageIndex, doc.index(for: selection.pages[0]))
    }

    func testAnchorSurvivesJSONEncoding() throws {
        let doc = try samplePDF()
        let selection = try XCTUnwrap(doc.findString("open and obvious", withOptions: .caseInsensitive).first)
        let anchor = try XCTUnwrap(TextAnchor(selection: selection, documentID: UUID(), in: doc))
        let decoded = try JSONDecoder().decode(TextAnchor.self, from: JSONEncoder().encode(anchor))
        XCTAssertEqual(decoded, anchor)
        XCTAssertEqual(decoded.selection(in: doc)?.string?.lowercased(), "open and obvious")
    }

    func testProjectPersistsAcrossLaunches() throws {
        let store = ProjectStore(rootURL: tempRoot)
        var project = store.createProject(named: "Torts")
        project.workspace.cards.append(Card(text: "Duty requires foreseeability", x: 100, y: 200))
        project.workspace.links.append(CardLink(from: UUID(), to: UUID()))
        store.update(project)
        store.flushAll()

        let reopened = ProjectStore(rootURL: tempRoot)
        let loaded = try XCTUnwrap(reopened.project(id: project.id))
        XCTAssertEqual(loaded.name, "Torts")
        XCTAssertEqual(loaded.workspace.cards.map(\.text), ["Duty requires foreseeability"])
        XCTAssertEqual(loaded.workspace.links.count, 1)
    }

    func testTutorialProjectHasReadableDocument() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let project = store.createTutorialProject()
        let ref = try XCTUnwrap(project.documents.first)
        let doc = try XCTUnwrap(PDFDocument(url: store.fileURL(for: ref, in: project.id)))
        XCTAssertEqual(doc.pageCount, SampleDocument.pages.count)
    }

    func testSearchFindsAllMatchesWithJumpableAnchors() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let project = store.createTutorialProject()
        let session = ProjectSession(store: store, project: project)

        let hits = SearchEngine.search("ferry", in: session)
        XCTAssertGreaterThanOrEqual(hits.count, 2)
        let doc = try XCTUnwrap(session.pdfDocument(for: hits[0].documentID))
        for hit in hits {
            XCTAssertEqual(hit.anchor.selection(in: doc)?.string?.lowercased(), "ferry")
        }
        XCTAssertTrue(SearchEngine.search("f", in: session).isEmpty, "single letters are ignored")
    }

    func testExcerptCreatesLinkedCardAndRemovingDocumentKeepsItAsNote() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let project = store.createTutorialProject()
        let session = ProjectSession(store: store, project: project)
        let docID = try XCTUnwrap(project.documents.first?.id)
        let pdf = try XCTUnwrap(session.pdfDocument(for: docID))
        let selection = try XCTUnwrap(pdf.findString("common carrier owes its passengers",
                                                     withOptions: .caseInsensitive).first)

        session.selectionChanged(selection, in: docID)
        let card = try XCTUnwrap(session.excerptSelection())
        XCTAssertEqual(card.anchor?.documentID, docID)
        XCTAssertEqual(card.text.lowercased(), "common carrier owes its passengers")
        XCTAssertNil(session.currentSelection, "selection clears after excerpting")
        XCTAssertEqual(session.excerptAnchors(in: docID).count, 1)

        session.removeDocument(docID)
        let survivor = try XCTUnwrap(session.card(card.id))
        XCTAssertNil(survivor.anchor)
        XCTAssertEqual(survivor.text, card.text)
    }

    func testLinksToggleAndDeleteWithCards() {
        let store = ProjectStore(rootURL: tempRoot)
        let session = ProjectSession(store: store, project: store.createProject(named: "Links"))
        let a = session.addNote(text: "A")
        let b = session.addNote(text: "B")

        session.toggleLink(a.id, b.id)
        XCTAssertEqual(session.links.count, 1)
        session.toggleLink(b.id, a.id)
        XCTAssertEqual(session.links.count, 0, "tapping the same pair again disconnects")
        session.toggleLink(a.id, a.id)
        XCTAssertEqual(session.links.count, 0, "a card can't connect to itself")

        session.toggleLink(a.id, b.id)
        session.deleteCard(a.id)
        XCTAssertTrue(session.links.isEmpty)
    }

    func testHighlightFromSelection() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let project = store.createTutorialProject()
        let session = ProjectSession(store: store, project: project)
        let docID = try XCTUnwrap(project.documents.first?.id)
        let pdf = try XCTUnwrap(session.pdfDocument(for: docID))
        let selection = try XCTUnwrap(pdf.findString("summary judgment", withOptions: .caseInsensitive).first)

        session.selectionChanged(selection, in: docID)
        session.highlightSelection(.green)
        let highlights = session.highlights(in: docID)
        XCTAssertEqual(highlights.count, 1)
        XCTAssertEqual(highlights[0].color, .green)

        session.removeHighlight(highlights[0].id)
        XCTAssertTrue(session.highlights(in: docID).isEmpty)
    }

    func testNormalizedExcerptJoinsPDFLineBreaks() {
        XCTAssertEqual("a duty of\ncare that is fore-\nseeable".normalizedExcerpt,
                       "a duty of care that is foreseeable")
    }
}

@MainActor
final class UndoTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() async throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarginaliaUndo-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func makeSession() -> ProjectSession {
        let store = ProjectStore(rootURL: tempRoot)
        return ProjectSession(store: store, project: store.createProject(named: "Undo"))
    }

    func testUndoAndRedoAMove() throws {
        let session = makeSession()
        let card = session.addNote(at: CGPoint(x: 400, y: 400), text: "A")
        session.moveCard(card.id, to: CGPoint(x: 900, y: 700))
        XCTAssertEqual(session.card(card.id)?.position, CGPoint(x: 900, y: 700))

        session.undo()
        XCTAssertEqual(session.card(card.id)?.position, CGPoint(x: 400, y: 400))
        XCTAssertTrue(session.canRedo)

        session.redo()
        XCTAssertEqual(session.card(card.id)?.position, CGPoint(x: 900, y: 700))
    }

    func testUndoDeleteRestoresCardAndItsConnections() {
        let session = makeSession()
        let a = session.addNote(text: "A")
        let b = session.addNote(text: "B")
        session.toggleLink(a.id, b.id)
        session.deleteCard(a.id)
        XCTAssertNil(session.card(a.id))
        XCTAssertTrue(session.links.isEmpty)

        session.undo()
        XCTAssertNotNil(session.card(a.id))
        XCTAssertEqual(session.links.count, 1)
    }

    func testTypingBurstIsOneUndoStep() {
        let session = makeSession()
        let note = session.addNote(text: "")
        for text in ["D", "Du", "Dut", "Duty"] { session.updateCardText(note.id, text) }
        XCTAssertEqual(session.card(note.id)?.text, "Duty")

        session.undo()
        XCTAssertEqual(session.card(note.id)?.text, "", "whole word undone at once")
        session.undo()
        XCTAssertNil(session.card(note.id), "next undo removes the note")
        XCTAssertFalse(session.canUndo)
    }

    func testNewChangeClearsRedo() {
        let session = makeSession()
        let note = session.addNote(text: "A")
        session.setCardColor(note.id, .pink)
        session.undo()
        XCTAssertTrue(session.canRedo)
        session.setCardColor(note.id, .green)
        XCTAssertFalse(session.canRedo)
    }

    func testUndoDrawingBumpsRevision() {
        let session = makeSession()
        let before = session.drawingRevision
        session.updateDrawing(Data([1, 2, 3]))
        session.undo()
        XCTAssertEqual(session.project.workspace.drawing, Data())
        XCTAssertEqual(session.drawingRevision, before + 1)
    }

    func testUndoRestoresRemovedHighlight() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let project = store.createTutorialProject()
        let session = ProjectSession(store: store, project: project)
        let docID = try XCTUnwrap(project.documents.first?.id)
        let pdf = try XCTUnwrap(session.pdfDocument(for: docID))
        session.selectionChanged(try XCTUnwrap(pdf.findString("fog", withOptions: []).first), in: docID)
        session.highlightSelection(.orange)
        let id = try XCTUnwrap(session.highlights(in: docID).first?.id)
        session.removeHighlight(id)
        session.undo()
        XCTAssertEqual(session.highlights(in: docID).map(\.id), [id])
    }
}
