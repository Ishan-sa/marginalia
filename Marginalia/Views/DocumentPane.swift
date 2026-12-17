import SwiftUI

/// Left side: document tabs, the reader, and the bar that appears when text
/// is selected.
struct DocumentPane: View {
    var session: ProjectSession
    var onImport: () -> Void

    @State private var renamingID: UUID?
    @State private var renameText = ""
    @State private var removingID: UUID?
    @State private var showingHighlights = false
    @State private var split: SplitReader?

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            if let doc = session.activeDocument, let pdf = session.pdfDocument(for: doc.id) {
                GeometryReader { geometry in
                    let fold = activeSplit?.fold
                    VStack(spacing: 0) {
                        PDFKitView(session: session,
                                   documentID: doc.id,
                                   document: pdf,
                                   highlights: session.highlights(in: doc.id),
                                   excerpts: session.excerptMarks(in: doc.id),
                                   revealRequest: session.revealRequest,
                                   clearSelectionToken: session.clearSelectionToken,
                                   pageJump: fold?.upperJump,
                                   onPageChange: { session.readingPosition[doc.id] = $0 },
                                   onSqueeze: { squeeze in foldReader(squeeze, in: doc.id) },
                                   reportsEdge: fold == nil ? nil : .bottom,
                                   onEdgeChange: { point in fold?.edges.top = point })
                            .frame(height: fold.map { min($0.upperHeight, geometry.size.height - Self.foldHeight - 120) })
                        if let split = activeSplit, let lower = session.pdfDocument(for: split.documentID) {
                            if let fold = split.fold {
                                FoldBand(document: lower, strip: DocumentStrip(lower), edges: fold.edges,
                                         onUnfold: unfold)
                                    .frame(height: Self.foldHeight)
                            } else {
                                PageStrip(document: lower,
                                          currentPage: split.currentPage,
                                          documents: session.project.documents,
                                          selectedDocumentID: split.documentID,
                                          onPickPage: { page in
                                              self.split?.jump = PageJump(page: page)
                                              self.split?.currentPage = page
                                          },
                                          onPickDocument: { id in
                                              self.split = SplitReader(documentID: id, jump: PageJump(page: 0),
                                                                       currentPage: 0)
                                          },
                                          onClose: { withAnimation(.easeInOut(duration: 0.2)) { self.split = nil } })
                            }
                            PDFKitView(session: session,
                                       documentID: split.documentID,
                                       document: lower,
                                       highlights: session.highlights(in: split.documentID),
                                       excerpts: session.excerptMarks(in: split.documentID),
                                       revealRequest: nil,
                                       clearSelectionToken: session.clearSelectionToken,
                                       pageJump: split.jump,
                                       remembersPosition: false,
                                       onPageChange: { page in
                                           if self.split?.currentPage != page { self.split?.currentPage = page }
                                       },
                                       reportsEdge: split.fold == nil ? nil : .top,
                                       onEdgeChange: { point in split.fold?.edges.bottom = point })
                                .id(split.fold == nil ? "split" : "fold")
                                .transition(split.fold == nil ? .move(edge: .bottom) : .identity)
                        }
                    }
                }
                    .overlay(alignment: .bottom) {
                        if session.currentSelection != nil {
                            selectionBar
                                .padding(.bottom, 18)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.spring(duration: 0.25), value: session.currentSelection != nil)
            } else if session.activeDocument != nil {
                ContentUnavailableView("Can't open this document",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text("The file may have been moved or damaged."))
            } else {
                ContentUnavailableView {
                    Label("No documents yet", systemImage: "doc.text")
                } description: {
                    Text("Add the readings for this project: PDFs, Word documents, slides, notes or photos of handouts.")
                } actions: {
                    Button("Add Documents…", action: onImport)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .alert("Rename Document", isPresented: Binding(get: { renamingID != nil },
                                                       set: { if !$0 { renamingID = nil } })) {
            TextField("Title", text: $renameText)
            Button("Rename") { if let id = renamingID { session.renameDocument(id, to: renameText) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Remove this document?",
                            isPresented: Binding(get: { removingID != nil }, set: { if !$0 { removingID = nil } }),
                            titleVisibility: .visible) {
            Button("Remove Document", role: .destructive) {
                if let id = removingID { session.removeDocument(id) }
            }
        } message: {
            Text("Its highlights are removed. Excerpts on the workspace stay as plain notes.")
        }
    }

    /// The split reader, if its document still exists.
    private var activeSplit: SplitReader? {
        guard let split, session.project.document(split.documentID) != nil else { return nil }
        return split
    }

    static let foldHeight: CGFloat = 56

    /// Folds the document where it was squeezed: the passage above the top
    /// finger stays in the upper pane, the passage below the lower finger
    /// opens in the lower pane, and everything between is pressed into the
    /// fold band.
    private func foldReader(_ squeeze: Squeeze, in documentID: UUID) {
        guard split == nil else { return }
        let edges = FoldEdges(top: squeeze.top, bottom: squeeze.bottom)
        split = SplitReader(
            documentID: documentID,
            jump: PageJump(page: squeeze.bottom.page, point: squeeze.bottom, edge: .top),
            currentPage: squeeze.bottom.page,
            fold: FoldState(upperHeight: squeeze.upperHeight,
                            upperJump: PageJump(page: squeeze.top.page, point: squeeze.top, edge: .bottom),
                            edges: edges))
    }

    private func unfold() {
        withAnimation(.easeInOut(duration: 0.25)) { split = nil }
    }

    /// Splits the reader: this pane keeps its place, the lower pane opens at
    /// `page` and scrolls on its own.
    private func openSplit(at page: Int) {
        guard let doc = session.activeDocument else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            split = SplitReader(documentID: doc.id, jump: PageJump(page: page), currentPage: page)
        }
    }

    private func toggleSplit() {
        if split != nil {
            withAnimation(.easeInOut(duration: 0.2)) { split = nil }
        } else if let doc = session.activeDocument {
            let next = (session.readingPosition[doc.id] ?? 0) + 1
            let last = max((session.pdfDocument(for: doc.id)?.pageCount ?? 1) - 1, 0)
            openSplit(at: min(next, last))
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(session.project.documents) { doc in
                        let active = doc.id == session.activeDocumentID
                        Button { session.activeDocumentID = doc.id } label: {
                            Label(doc.title, systemImage: "doc.text")
                                .lineLimit(1)
                                .font(.subheadline.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(active ? Color.accentColor.opacity(0.15) : Color.clear,
                                            in: Capsule())
                                .foregroundStyle(active ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                renameText = doc.title
                                renamingID = doc.id
                            } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { removingID = doc.id } label: {
                                Label("Remove from Project", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
            if session.activeDocument != nil {
                Button(action: toggleSplit) {
                    Image(systemName: split == nil ? "rectangle.split.1x2" : "rectangle.split.1x2.fill")
                }
                .help("Split the reader (or squeeze the page with two fingers)")
                .accessibilityLabel(split == nil ? "Split reader" : "Close split reader")
            }
            if let doc = session.activeDocument {
                let count = session.highlights(in: doc.id).count
                Button { showingHighlights = true } label: {
                    Label("\(count)", systemImage: "highlighter")
                        .font(.subheadline)
                }
                .help("Highlights in this document")
                .popover(isPresented: $showingHighlights) {
                    HighlightList(session: session, documentID: doc.id) { showingHighlights = false }
                        .frame(minWidth: 320, minHeight: 360)
                }
            }
            Button(action: onImport) {
                Image(systemName: "plus")
            }
            .help("Add documents")
            .padding(.trailing, 12)
        }
        .padding(.vertical, 8)
        // A solid colour, kept out of the safe area: the translucent bar
        // material picks up the desktop's colour on the Mac and would spread
        // up under the title bar, tinting only this pane.
        .background(Color(uiColor: .secondarySystemBackground), ignoresSafeAreaEdges: [])
    }

    // MARK: Selection bar

    private var selectionBar: some View {
        FloatingBar {
            ForEach(MarkColor.allCases) { color in
                Button { session.highlightSelection(color) } label: {
                    ColorDot(color: color)
                }
                .buttonStyle(.plain)
            }
            Divider().frame(height: 24)
            Button {
                session.excerptSelection()
            } label: {
                Label("Excerpt", systemImage: "arrow.right.doc.on.clipboard")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
    }
}

/// Lists a document's highlights; tap to jump, swipe to delete.
private struct HighlightList: View {
    var session: ProjectSession
    let documentID: UUID
    var onPick: () -> Void

    var body: some View {
        let items = session.highlights(in: documentID)
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView("No highlights", systemImage: "highlighter",
                                           description: Text("Select text and tap a colour."))
                } else {
                    List {
                        ForEach(items) { item in
                            Button {
                                session.reveal(item.anchor)
                                onPick()
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    ColorDot(color: item.color, size: 12).padding(.top, 4)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.text).lineLimit(3)
                                        Text("p. \(session.pdfDocument(for: documentID)?.pageLabel(at: item.anchor.firstPageIndex) ?? "")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            for i in offsets { session.removeHighlight(items[i].id) }
                        }
                    }
                }
            }
            .navigationTitle("Highlights")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
