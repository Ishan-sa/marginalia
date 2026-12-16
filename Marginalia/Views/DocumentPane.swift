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

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            if let doc = session.activeDocument, let pdf = session.pdfDocument(for: doc.id) {
                PDFKitView(session: session,
                           documentID: doc.id,
                           document: pdf,
                           highlights: session.highlights(in: doc.id),
                           excerpts: session.excerptMarks(in: doc.id),
                           revealRequest: session.revealRequest,
                           clearSelectionToken: session.clearSelectionToken)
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
        .background(.bar)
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
