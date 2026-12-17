import SwiftUI
import UniformTypeIdentifiers

enum PaneLayout: String, CaseIterable, Identifiable {
    case document, split, workspace
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .document: "doc.text"
        case .split: "rectangle.split.2x1"
        case .workspace: "rectangle.on.rectangle.angled"
        }
    }

    var title: String {
        switch self {
        case .document: "Document Only"
        case .split: "Side by Side"
        case .workspace: "Workspace Only"
        }
    }
}

/// An open project: reader on the left, workspace on the right.
struct ProjectView: View {
    @State private var session: ProjectSession
    @State private var layout: PaneLayout = .split
    @State private var split: CGFloat = 0.5
    @State private var splitAtDragStart: CGFloat?
    @State private var showingImporter = false
    @State private var showingSearch = false
    @State private var importErrors: [String] = []
    @State private var importing = false
    @State private var exported: ExportedFile?
    @State private var exportError: String?

    init(store: ProjectStore, projectID: UUID) {
        let project = store.project(id: projectID) ?? Project(name: "Missing")
        _session = State(initialValue: ProjectSession(store: store, project: project))
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if layout != .workspace {
                    DocumentPane(session: session, onImport: { showingImporter = true })
                        .frame(width: layout == .split ? geo.size.width * split : geo.size.width)
                }
                if layout == .split {
                    splitHandle(totalWidth: geo.size.width)
                }
                if layout != .document {
                    WorkspaceView(session: session)
                }
            }
        }
        .navigationTitle(session.project.name)
        .navigationBarTitleDisplayMode(.inline)
        // Title beside the back button rather than centred over the divider
        // between the panes, on one solid bar across both.
        .toolbarRole(.editor)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showingSearch = true } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .keyboardShortcut("f", modifiers: .command)
                .popover(isPresented: $showingSearch) {
                    SearchPanel(session: session) { showingSearch = false }
                        .frame(minWidth: 380, minHeight: 480)
                }

                Menu {
                    Picker("Layout", selection: $layout.animation(.easeInOut(duration: 0.2))) {
                        ForEach(PaneLayout.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                } label: {
                    Label("Layout", systemImage: layout.symbol)
                }

                Menu {
                    Button { export(.outline) } label: {
                        Label("Outline (Markdown)", systemImage: "list.bullet.rectangle")
                    }
                    Button { export(.workspacePDF) } label: {
                        Label("Workspace (PDF)", systemImage: "doc.richtext")
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }

                Button { showingImporter = true } label: {
                    Label("Add Documents", systemImage: "doc.badge.plus")
                }
            }
        }
        .sheet(item: $exported) { file in
            ShareSheet(items: [file.url])
        }
        .alert("Couldn't export", isPresented: Binding(get: { exportError != nil },
                                                      set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .onChange(of: session.store.documentArrivals[session.project.id]) { _, _ in
            session.documentsArrived()
        }
        .onChange(of: session.store.externalChanges[session.project.id]) { _, _ in
            // Another device changed this project.
            if let updated = session.store.project(id: session.project.id) {
                session.applyExternalUpdate(updated)
            }
        }
        .onChange(of: session.focusRequest) { _, request in
            // The card can't be shown if the workspace is hidden.
            if request != nil, layout == .document {
                withAnimation(.easeInOut(duration: 0.2)) { layout = .split }
            }
        }
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: DocumentConverter.importableTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importing = true
                Task {
                    importErrors = await session.importDocuments(from: urls)
                    importing = false
                }
            case .failure(let error):
                importErrors = [error.localizedDescription]
            }
        }
        .overlay {
            if importing {
                ProgressView("Adding documents…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .alert("Some files couldn't be added",
               isPresented: Binding(get: { !importErrors.isEmpty }, set: { if !$0 { importErrors = [] } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importErrors.joined(separator: "\n"))
        }
    }

    private enum ExportKind { case outline, workspacePDF }

    private func export(_ kind: ExportKind) {
        let base = session.project.name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url: URL
            switch kind {
            case .outline:
                url = folder.appendingPathComponent("\(base) – Outline.md")
                try OutlineExporter.markdown(for: session).write(to: url, atomically: true, encoding: .utf8)
            case .workspacePDF:
                guard let data = WorkspaceExporter.pdf(for: session) else {
                    exportError = "The workspace is empty."
                    return
                }
                url = folder.appendingPathComponent("\(base) – Workspace.pdf")
                try data.write(to: url, options: .atomic)
            }
            exported = ExportedFile(url: url)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func splitHandle(totalWidth: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color(uiColor: .separator)).frame(width: 1)
            Capsule()
                .fill(Color(uiColor: .tertiaryLabel))
                .frame(width: 5, height: 44)
        }
        .frame(width: 14)
        .frame(maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let start = splitAtDragStart ?? split
                    if splitAtDragStart == nil { splitAtDragStart = split }
                    split = (start + value.translation.width / totalWidth).clamped(to: 0.25...0.75)
                }
                .onEnded { _ in splitAtDragStart = nil }
        )
        .accessibilityLabel("Resize panes")
    }
}
