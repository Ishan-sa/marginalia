import XCTest
import PDFKit
import PencilKit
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
        XCTAssertEqual(session.excerptMarks(in: docID).map(\.cardID), [card.id])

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

@MainActor
final class ExcerptMarkTests: XCTestCase {
    func testTappingUnderlinedTextFindsItsCard() throws {
        let doc = try XCTUnwrap(PDFDocument(data: SampleDocument.makePDF()))
        let selection = try XCTUnwrap(doc.findString("open and obvious doctrine", withOptions: []).first)
        let anchor = try XCTUnwrap(TextAnchor(selection: selection, documentID: UUID(), in: doc))
        let cardID = UUID()
        let layout = PDFMarks.layout(in: doc, highlights: [], excerpts: [ExcerptMark(cardID: cardID, anchor: anchor)])

        let page = try XCTUnwrap(selection.pages.first)
        let marks = try XCTUnwrap(layout[doc.index(for: page)])
        let bounds = selection.bounds(for: page)
        XCTAssertEqual(PDFMarks.excerptCardID(at: CGPoint(x: bounds.midX, y: bounds.midY), in: marks), cardID)
        XCTAssertNil(PDFMarks.excerptCardID(at: CGPoint(x: bounds.midX, y: bounds.maxY + 60), in: marks),
                     "text outside the excerpt isn't a hit")
    }

    func testMarksLeaveTheDocumentUnchanged() throws {
        let doc = try XCTUnwrap(PDFDocument(data: SampleDocument.makePDF()))
        let selection = try XCTUnwrap(doc.findString("Welcome", withOptions: []).first)
        let anchor = try XCTUnwrap(TextAnchor(selection: selection, documentID: UUID(), in: doc))
        let layout = PDFMarks.layout(in: doc,
                                     highlights: [Highlight(anchor: anchor, color: .green, text: "Welcome")],
                                     excerpts: [])
        XCTAssertEqual(layout[0]?.map(\.kind), [.highlight(.green)])
        for i in 0..<doc.pageCount {
            XCTAssertTrue(doc.page(at: i)?.annotations.isEmpty ?? false, "no annotations written into the PDF")
        }
    }

    func testFocusCardRequestsWorkspacePan() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(rootURL: root)
        let session = ProjectSession(store: store, project: store.createProject(named: "Focus"))
        let note = session.addNote(text: "Holding")
        session.focusCard(note.id)
        XCTAssertEqual(session.focusRequest?.cardID, note.id)
        XCTAssertEqual(session.pulsingCardID, note.id)

        session.focusCard(UUID())
        XCTAssertEqual(session.focusRequest?.cardID, note.id, "unknown cards are ignored")
    }
}

@MainActor
final class ExportTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() async throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarginaliaExport-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testClustersGroupConnectedCardsInReadingOrder() {
        let top = Card(text: "Issue", x: 500, y: 100)
        let left = Card(text: "Holding", x: 200, y: 400)
        let right = Card(text: "Dissent", x: 800, y: 410)
        let alone = Card(text: "Exam tip", x: 300, y: 900)
        let links = [CardLink(from: top.id, to: right.id)]

        let groups = OutlineExporter.clusters(cards: [alone, right, left, top], links: links)
        XCTAssertEqual(groups.map { $0.map(\.text) }, [["Issue", "Dissent"], ["Holding"], ["Exam tip"]])
    }

    func testClustersKeepRowsLeftToRight() {
        let a = Card(text: "A", x: 600, y: 300)
        let b = Card(text: "B", x: 100, y: 330)
        let groups = OutlineExporter.clusters(cards: [a, b], links: [CardLink(from: a.id, to: b.id)])
        XCTAssertEqual(groups.first?.map(\.text), ["B", "A"])
    }

    func testOutlineCitesExcerptsAndListsHighlights() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let project = store.createTutorialProject()
        let session = ProjectSession(store: store, project: project)
        let docID = try XCTUnwrap(project.documents.first?.id)
        let pdf = try XCTUnwrap(session.pdfDocument(for: docID))

        session.selectionChanged(try XCTUnwrap(pdf.findString("open and obvious doctrine", withOptions: []).first), in: docID)
        session.excerptSelection()
        // On page 2 this phrase breaks across lines, so the first exact match is the
        // disposition on page 4.
        session.selectionChanged(try XCTUnwrap(pdf.findString("summary judgment", withOptions: []).first), in: docID)
        session.highlightSelection(.pink)

        let md = OutlineExporter.markdown(for: session)
        XCTAssertTrue(md.hasPrefix("# Getting Started\n"))
        XCTAssertTrue(md.contains("> “open and obvious doctrine”\n> — *Harlow v. Brightwater Ferry Co.*, p. 3"), md)
        XCTAssertTrue(md.contains("- Double-tap anywhere on the workspace"), "notes become bullets")
        XCTAssertTrue(md.contains("## Highlights\n\n### Harlow v. Brightwater Ferry Co.\n\n- p. 4 (pink): summary judgment"), md)
        XCTAssertFalse(md.contains("\n\n\n"), "no doubled blank lines")
        XCTAssertTrue(md.contains("## Sources\n\n- Harlow v. Brightwater Ferry Co."))
    }

    func testWorkspacePDFIsOnePageCoveringTheCards() throws {
        let store = ProjectStore(rootURL: tempRoot)
        let session = ProjectSession(store: store, project: store.createProject(named: "Export"))
        XCTAssertNil(WorkspaceExporter.pdf(for: session), "nothing to export from an empty workspace")

        session.addNote(at: CGPoint(x: 300, y: 300), text: "Duty")
        session.addNote(at: CGPoint(x: 1200, y: 900), text: "Breach")
        let data = try XCTUnwrap(WorkspaceExporter.pdf(for: session))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(doc.pageCount, 1)
        let size = try XCTUnwrap(doc.page(at: 0)?.bounds(for: .mediaBox).size)
        XCTAssertGreaterThan(size.width, 1100, "spans both cards")
        XCTAssertLessThan(size.width, 1500, "cropped to the content, not the whole canvas")
        XCTAssertTrue(doc.string?.contains("Breach") ?? false, "card text stays selectable in the PDF")
    }
}

@MainActor
final class ConversionTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let parts = name.split(separator: ".")
        return try XCTUnwrap(Bundle(for: ConversionTests.self)
            .url(forResource: String(parts[0]), withExtension: String(parts[1])), "missing fixture \(name)")
    }

    private func convertedText(_ name: String) async throws -> String {
        let data = try await DocumentConverter.pdfData(for: try fixture(name))
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        return (pdf.string ?? "").normalizedExcerpt
    }

    func testKindsByExtension() {
        func k(_ name: String) -> DocumentConverter.Kind? {
            DocumentConverter.kind(of: URL(fileURLWithPath: "/x/" + name))
        }
        XCTAssertEqual(k("a.pdf"), .pdf)
        XCTAssertEqual(k("a.DOCX"), .office)
        XCTAssertEqual(k("slides.pptx"), .office)
        XCTAssertEqual(k("notes.md"), .plainText)
        XCTAssertEqual(k("memo.rtf"), .richText)
        XCTAssertEqual(k("page.html"), .html)
        XCTAssertEqual(k("scan.jpeg"), .image)
        XCTAssertNil(k("archive.zip"))
    }

    func testMarkdownBecomesSearchableText() async throws {
        let text = try await convertedText("outline.md")
        XCTAssertTrue(text.contains("Proximate cause limits liability"), text)
    }

    func testRichTextConverts() async throws {
        let text = try await convertedText("memo.rtf")
        XCTAssertTrue(text.contains("reasonable person standard"), text)
    }

    func testWordDocumentConverts() async throws {
        let text = try await convertedText("memo.docx")
        XCTAssertTrue(text.contains("Res ipsa loquitur"), text)
    }

    func testPowerPointSlidesConvertInOrder() async throws {
        let text = try await convertedText("lecture.pptx")
        let first = try XCTUnwrap(text.range(of: "Elements of negligence"))
        let second = try XCTUnwrap(text.range(of: "Contributory negligence"))
        let tenth = try XCTUnwrap(text.range(of: "Practice hypotheticals"))
        XCTAssertTrue(first.lowerBound < second.lowerBound && second.lowerBound < tenth.lowerBound,
                      "slide 10 comes after slide 2, not after slide 1")
    }

    func testWordKeepsTablesImagesAndLists() async throws {
        let data = try await DocumentConverter.wordPDF(try fixture("brief.docx"))
        try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("brief-render.pdf"))
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let text = try XCTUnwrap(pdf.string)
        for expected in ["Brief: Harlow v. Brightwater", "Torts II", "Centered holding statement",
                         "The gangway was not secured.", "Breach", "Disputed", "End of brief."] {
            XCTAssertTrue(text.contains(expected), "missing \(expected)")
        }
        XCTAssertTrue(text.contains("1.") && text.contains("2."), "numbered list keeps its numbers")
        XCTAssertFalse(text.contains("\u{FB00}") || text.contains("\u{FB01}"), "no ligatures to trip up search")
        XCTAssertTrue(text.contains("•"), "bullets keep their markers")
    }

    func testWordHTMLHasTheDocumentsStructure() throws {
        let html = try WordHTMLConverter.convert(Data(contentsOf: try fixture("brief.docx"))).html
        XCTAssertTrue(html.contains("<table"))
        XCTAssertTrue(html.contains("<img src=\"data:image/png;base64,"))
        XCTAssertTrue(html.contains("text-align:center"))
        XCTAssertTrue(html.contains("text-decoration:underline"))
        XCTAssertTrue(html.contains("font-size:18pt;color:#C00000"))
        XCTAssertTrue(html.contains("<h1"), "the title becomes a heading")
    }

    func testPowerPointSlidesKeepTheirLayout() throws {
        let data = try PowerPointRenderer.pdf(from: Data(contentsOf: try fixture("lecture-deck.pptx")))
        try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("deck-render.pdf"))
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(pdf.pageCount, 2, "one page per slide")
        let size = try XCTUnwrap(pdf.page(at: 0)?.bounds(for: .mediaBox).size)
        XCTAssertEqual(size.width, 720, accuracy: 0.5, "4:3 slide, 10 inches wide")
        XCTAssertEqual(size.height, 540, accuracy: 0.5)
        let first = try XCTUnwrap(pdf.page(at: 0)?.string)
        XCTAssertTrue(first.contains("Negligence: the four elements"))
        XCTAssertTrue(first.contains("Owed to foreseeable plaintiffs"))
        let second = try XCTUnwrap(pdf.page(at: 1)?.string).normalizedExcerpt
        XCTAssertTrue(second.contains("Damages by year"), "title comes from the layout's placeholder")
        XCTAssertTrue(second.contains("Awards rose sharply in year three"))
        // The system font embeds as a variable font PDFKit on the Mac can't draw.
        let fonts = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(fonts.contains("/BaseFont /AAAAAB+.SF"), "slides don't embed the system font")
        // The text box sits right of the picture, as on the slide.
        let page = try XCTUnwrap(pdf.page(at: 1))
        let box = try XCTUnwrap(pdf.findString("Awards rose", withOptions: []).first).bounds(for: page)
        XCTAssertGreaterThan(box.minX, 6.3 * 72 - 2)
    }

    func testWordTextExtractorReadsParagraphs() throws {
        let text = try OfficeTextExtractor.attributedText(for: try fixture("memo.docx")).string
        XCTAssertTrue(text.contains("Memo on negligence\n"))
        XCTAssertTrue(text.contains("Res ipsa loquitur lets the jury infer negligence"))
    }

    func testZipReaderRejectsNonZipData() {
        XCTAssertThrowsError(try ZipArchive(data: Data("not a zip file at all, just text".utf8)))
    }

    func testImageBecomesOnePage() async throws {
        let data = try await DocumentConverter.pdfData(for: try fixture("handout.png"))
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(pdf.pageCount, 1)
        let size = try XCTUnwrap(pdf.page(at: 0)?.bounds(for: .mediaBox).size)
        XCTAssertEqual(size.width, 612, accuracy: 0.5)
        XCTAssertEqual(size.height, 459, accuracy: 0.5, "keeps the 4:3 shape")
    }

    func testUnsupportedFileGivesAClearError() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bundle.zip")
        try Data([0x50, 0x4b]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            _ = try await DocumentConverter.pdfData(for: url)
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("bundle.zip"))
        }
    }

    func testImportingAWordFileAddsAPDFDocument() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(rootURL: root)
        let session = ProjectSession(store: store, project: store.createProject(named: "Import"))

        let errors = await session.importDocuments(from: [try fixture("memo.docx"), try fixture("outline.md")])
        XCTAssertEqual(errors, [])
        XCTAssertEqual(session.project.documents.map(\.title), ["memo", "outline"])
        XCTAssertTrue(session.project.documents.allSatisfy { $0.fileName.hasSuffix(".pdf") })
        XCTAssertFalse(SearchEngine.search("Res ipsa", in: session).isEmpty, "converted text is searchable")
    }
}

@MainActor
final class PaginationTests: XCTestCase {
    func testTrailingBlankPagesAreTrimmed() throws {
        let data = UIGraphicsPDFRenderer(bounds: DocumentConverter.paper).pdfData { context in
            context.beginPage()
            ("Holding" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            context.beginPage()
            context.beginPage()
        }
        XCTAssertEqual(PDFDocument(data: data)?.pageCount, 3)
        let trimmed = try XCTUnwrap(PDFDocument(data: DocumentConverter.trimmingTrailingBlankPages(data)))
        XCTAssertEqual(trimmed.pageCount, 1)
        XCTAssertTrue(trimmed.string?.contains("Holding") ?? false)
    }
}

@MainActor
final class SyncTests: XCTestCase {
    private var base: URL!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("MarginaliaSync-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: base)
    }

    private let plainMove: @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }

    func testRelocateMovesEveryProject() async throws {
        let local = base.appendingPathComponent("Local"), cloud = base.appendingPathComponent("Cloud")
        let store = ProjectStore(rootURL: local)
        let tutorial = store.createTutorialProject()
        store.createProject(named: "Contracts")

        try await store.relocate(to: cloud, move: plainMove)

        XCTAssertEqual(store.rootURL, cloud)
        XCTAssertEqual(Set(store.projects.map(\.name)), ["Getting Started", "Contracts"])
        let doc = try XCTUnwrap(store.project(id: tutorial.id)?.documents.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: doc, in: tutorial.id).path),
                      "PDFs move with their project")
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: local.path)).isEmpty)
    }

    func testRelocateKeepsProjectsAlreadyAtTheDestination() async throws {
        let local = base.appendingPathComponent("Local"), cloud = base.appendingPathComponent("Cloud")
        let otherDevice = ProjectStore(rootURL: cloud)
        otherDevice.createProject(named: "From the Mac")

        let store = ProjectStore(rootURL: local)
        store.createProject(named: "From the iPad")
        try await store.relocate(to: cloud, move: plainMove)

        XCTAssertEqual(Set(store.projects.map(\.name)), ["From the Mac", "From the iPad"])
    }

    func testChangesFromAnotherDeviceAreReloaded() throws {
        let root = base.appendingPathComponent("Shared")
        let ipad = ProjectStore(rootURL: root)
        let project = ipad.createProject(named: "Torts")
        let session = ProjectSession(store: ipad, project: project)
        session.addNote(text: "Local note")
        ipad.flushAll()

        // The Mac opens the same folder and adds a card.
        let mac = ProjectStore(rootURL: root)
        var onMac = try XCTUnwrap(mac.project(id: project.id))
        onMac.workspace.cards.append(Card(text: "Written on the Mac", x: 600, y: 600))
        mac.update(onMac)
        mac.flushAll()

        ipad.reloadFromDisk(project.id)
        XCTAssertEqual(ipad.externalChanges[project.id], 1)
        let fresh = try XCTUnwrap(ipad.project(id: project.id))
        session.applyExternalUpdate(fresh)
        XCTAssertEqual(session.cards.map(\.text), ["Local note", "Written on the Mac"])
        XCTAssertFalse(session.canUndo, "history of the old copy is dropped")

        ipad.reloadFromDisk(project.id)
        XCTAssertEqual(ipad.externalChanges[project.id], 1, "re-reading an unchanged file isn't a change")
    }

    func testReloadWaitsForPendingLocalSave() throws {
        let root = base.appendingPathComponent("Pending")
        let store = ProjectStore(rootURL: root)
        var project = store.createProject(named: "Draft")
        project.workspace.cards.append(Card(text: "Unsaved", x: 1, y: 1))
        store.update(project)  // save is scheduled, not written yet

        store.reloadFromDisk(project.id)
        XCTAssertEqual(store.project(id: project.id)?.workspace.cards.count, 1, "unsaved edit isn't overwritten")
        XCTAssertNil(store.externalChanges[project.id])
    }

    // MARK: Two devices editing at once

    /// An iPad and a Mac sharing one synced folder, both with the project
    /// open.
    private func twoDevices(_ name: String) throws -> (ipad: ProjectStore, mac: ProjectStore, id: UUID) {
        let root = base.appendingPathComponent(name)
        let ipad = ProjectStore(rootURL: root)
        var project = ipad.createProject(named: "Torts")
        project.workspace.cards = [Card(text: "Duty", x: 100, y: 100), Card(text: "Breach", x: 400, y: 100)]
        ipad.update(project)
        ipad.flushAll()
        return (ipad, ProjectStore(rootURL: root), project.id)
    }

    func testEditsMadeOnBothDevicesAtOnceAreBothKept() throws {
        let (ipad, mac, id) = try twoDevices("Both")

        // The Mac adds a note and saves.
        var onMac = try XCTUnwrap(mac.project(id: id))
        onMac.workspace.cards.append(Card(text: "From the Mac", x: 700, y: 300))
        mac.update(onMac)
        mac.flushAll()

        // Meanwhile the iPad moves a card; its save hasn't gone out yet.
        var onIPad = try XCTUnwrap(ipad.project(id: id))
        onIPad.workspace.cards[0].x = 900
        ipad.update(onIPad)

        ipad.reloadFromDisk(id)
        let merged = try XCTUnwrap(ipad.project(id: id))
        XCTAssertEqual(Set(merged.workspace.cards.map(\.text)), ["Duty", "Breach", "From the Mac"])
        XCTAssertEqual(merged.workspace.cards.first { $0.text == "Duty" }?.x, 900, "the iPad's move survives")

        // The iPad saves the merge; the Mac picks it up.
        ipad.flushAll()
        mac.reloadFromDisk(id)
        let onMacNow = try XCTUnwrap(mac.project(id: id))
        XCTAssertEqual(Set(onMacNow.workspace.cards.map(\.text)), ["Duty", "Breach", "From the Mac"])
        XCTAssertEqual(onMacNow.workspace.cards.first { $0.text == "Duty" }?.x, 900)
    }

    func testDeletionOnOneDeviceReachesTheOther() throws {
        let (ipad, mac, id) = try twoDevices("Delete")
        var onMac = try XCTUnwrap(mac.project(id: id))
        onMac.workspace.cards.removeAll { $0.text == "Breach" }
        mac.update(onMac)
        mac.flushAll()

        // The iPad is also editing, a different card.
        var onIPad = try XCTUnwrap(ipad.project(id: id))
        onIPad.workspace.cards[0].text = "Duty of care"
        ipad.update(onIPad)

        ipad.reloadFromDisk(id)
        XCTAssertEqual(ipad.project(id: id)?.workspace.cards.map(\.text), ["Duty of care"])
    }

    func testCardEditedOnOneDeviceAndDeletedOnTheOtherIsKept() throws {
        let (ipad, mac, id) = try twoDevices("EditDelete")
        var onMac = try XCTUnwrap(mac.project(id: id))
        onMac.workspace.cards.removeAll { $0.text == "Breach" }
        mac.update(onMac)
        mac.flushAll()

        var onIPad = try XCTUnwrap(ipad.project(id: id))
        onIPad.workspace.cards[1].text = "Breach: standard of care"
        ipad.update(onIPad)

        ipad.reloadFromDisk(id)
        XCTAssertEqual(ipad.project(id: id)?.workspace.cards.map(\.text), ["Duty", "Breach: standard of care"],
                       "the edit isn't thrown away")
    }

    func testRenameOnOneDeviceAndHighlightsOnTheOtherMerge() throws {
        let (ipad, mac, id) = try twoDevices("Rename")
        var onMac = try XCTUnwrap(mac.project(id: id))
        onMac.name = "Torts II"
        mac.update(onMac)
        mac.flushAll()

        var onIPad = try XCTUnwrap(ipad.project(id: id))
        let anchor = TextAnchor(documentID: UUID(), ranges: [PageRange(pageIndex: 0, location: 0, length: 4)])
        onIPad.highlights.append(Highlight(anchor: anchor, color: .green, text: "Duty"))
        ipad.update(onIPad)

        ipad.reloadFromDisk(id)
        let merged = try XCTUnwrap(ipad.project(id: id))
        XCTAssertEqual(merged.name, "Torts II")
        XCTAssertEqual(merged.highlights.map(\.text), ["Duty"])
    }

    func testLinksToADeletedCardAreDropped() {
        let a = Card(text: "A", x: 0, y: 0), b = Card(text: "B", x: 0, y: 0)
        var base = Project(name: "P")
        base.workspace.cards = [a, b]
        var local = base
        local.workspace.links = [CardLink(from: a.id, to: b.id)]
        var remote = base
        remote.workspace.cards = [a]
        let merged = ProjectMerge.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged.workspace.cards.map(\.text), ["A"])
        XCTAssertTrue(merged.workspace.links.isEmpty)
    }

    func testInkFromBothDevicesIsCombined() {
        func stroke(at x: CGFloat) -> PKStroke {
            let points = (0..<5).map { i in
                PKStrokePoint(location: CGPoint(x: x + CGFloat(i) * 10, y: 50), timeOffset: Double(i) * 0.01,
                              size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        let base = PKDrawing(strokes: [stroke(at: 0)])
        let local = PKDrawing(strokes: [stroke(at: 0), stroke(at: 200)])
        let remote = PKDrawing(strokes: [stroke(at: 0), stroke(at: 400)])
        let merged = try? PKDrawing(data: ProjectMerge.mergeDrawing(base: base.dataRepresentation(),
                                                                   local: local.dataRepresentation(),
                                                                   remote: remote.dataRepresentation()))
        XCTAssertEqual(merged?.strokes.count, 3)
    }

    func testStorageDefaultsToLocal() async {
        UserDefaults.standard.removeObject(forKey: "storageLocation")
        XCTAssertEqual(StorageSettings.location, .local)
        let (root, location) = await StorageSettings.resolvedRoot()
        XCTAssertEqual(location, .local)
        XCTAssertEqual(root, StorageSettings.localRoot)
    }
}

// MARK: - Text recognition

@MainActor
final class TextRecognitionTests: XCTestCase {
    /// A "photo" of printed text: black words on white, no text layer.
    private func photo(_ lines: [String]) -> UIImage {
        let size = CGSize(width: 1600, height: 220 * CGFloat(lines.count) + 200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 100, y: 100 + CGFloat(i) * 220), withAttributes: [
                    .font: UIFont(name: "Georgia", size: 72)!, .foregroundColor: UIColor.black
                ])
            }
        }
    }

    func testPhotoOfTextBecomesSearchable() async throws {
        let data = await DocumentConverter.searchablePDF(from: [photo(["The duty of care", "is owed to passengers"])])
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("duty of care"), "words keep their spaces: \(text)")
        XCTAssertFalse(pdf.findString("owed to passengers", withOptions: .caseInsensitive).isEmpty)
    }

    func testSelectionSitsOverTheWord() async throws {
        let data = await DocumentConverter.searchablePDF(from: [photo(["Negligence"])])
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let hit = try XCTUnwrap(pdf.findString("Negligence", withOptions: []).first)
        let box = hit.bounds(for: page)
        // The word was drawn at x = 100 px of a 1600 px wide photo, on a
        // 612 pt wide page.
        XCTAssertEqual(box.minX, 100 * 612 / 1600, accuracy: 8)
        let pageHeight = page.bounds(for: .mediaBox).height
        XCTAssertGreaterThan(box.minY, pageHeight * 0.3, "near the top of the page")
    }

    func testScannedPDFGetsATextLayerAndTypedPDFIsLeftAlone() async throws {
        // A scan: a PDF page that is only a picture.
        let image = photo(["Res ipsa loquitur"])
        let scan = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 200)).pdfData { c in
            c.beginPage()
            image.draw(in: CGRect(x: 0, y: 0, width: 612, height: 200))
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let scanURL = folder.appendingPathComponent("scan.pdf")
        try scan.write(to: scanURL)

        let recognized = await DocumentConverter.recognizingScannedPages(at: scanURL)
        let fixed = try XCTUnwrap(recognized)
        XCTAssertTrue(try XCTUnwrap(PDFDocument(data: fixed)?.string).contains("ipsa loquitur"))

        let typedURL = folder.appendingPathComponent("typed.pdf")
        try SampleDocument.makePDF().write(to: typedURL)
        let untouched = await DocumentConverter.recognizingScannedPages(at: typedURL)
        XCTAssertNil(untouched)
    }
}

// MARK: - Folding

@MainActor
final class FoldTests: XCTestCase {
    private func strip() throws -> DocumentStrip {
        DocumentStrip(try XCTUnwrap(PDFDocument(data: SampleDocument.makePDF())))
    }

    func testOffsetsRunTopToBottomAcrossPages() throws {
        let strip = try strip()
        let height = strip.pageHeights[0]
        XCTAssertEqual(strip.offset(of: DocPoint(page: 0, y: height)), 0, "top of the first page")
        XCTAssertEqual(strip.offset(of: DocPoint(page: 1, y: height)), height, "top of the second page")
        XCTAssertEqual(strip.offset(of: DocPoint(page: 1, y: 0)), height * 2, "bottom of the second page")
    }

    func testSlicesCoverWhatIsHiddenBetweenTheFingers() throws {
        let strip = try strip()
        let h = strip.pageHeights[0]
        let slices = strip.slices(from: DocPoint(page: 0, y: 300), to: DocPoint(page: 2, y: 500))
        XCTAssertEqual(slices.map(\.page), [0, 1, 2])
        XCTAssertEqual(slices[0].from, 300)
        XCTAssertEqual(slices[0].to, 0)
        XCTAssertEqual(slices[1].from, h)
        XCTAssertEqual(slices[2].from, h)
        XCTAssertEqual(slices[2].to, 500)
    }

    func testOverlappingPanesHideNothing() throws {
        let strip = try strip()
        XCTAssertTrue(strip.slices(from: DocPoint(page: 2, y: 100), to: DocPoint(page: 1, y: 100)).isEmpty)
    }
}
