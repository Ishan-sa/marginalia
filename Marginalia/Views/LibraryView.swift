import SwiftUI

/// Home screen: every project, newest first.
struct LibraryView: View {
    var store: ProjectStore
    @Binding var location: StorageLocation

    @State private var path: [UUID] = []
    @State private var showingNewProject = false
    @State private var newProjectName = ""
    @State private var renamingID: UUID?
    @State private var renameText = ""
    @State private var deletingID: UUID?
    @State private var showingSettings = false

    private var sortedProjects: [Project] {
        store.projects.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.projects.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .navigationTitle("Marginalia")
            .toolbar {
                ToolbarItem(placement: .secondaryAction) {
                    Button { showingSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                ToolbarItem(placement: .navigation) {
                    if location == .iCloud {
                        Image(systemName: "icloud")
                            .foregroundStyle(.secondary)
                            .help("Projects sync through iCloud Drive")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newProjectName = ""
                        showingNewProject = true
                    } label: {
                        Label("New Project", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(store: store, location: $location)
            }
            .navigationDestination(for: UUID.self) { id in
                if store.project(id: id) != nil {
                    ProjectView(store: store, projectID: id)
                } else {
                    ContentUnavailableView("Project not found", systemImage: "questionmark.folder")
                }
            }
            .alert("New Project", isPresented: $showingNewProject) {
                TextField("Torts — Week 3", text: $newProjectName)
                Button("Create") {
                    let project = store.createProject(named: newProjectName)
                    path.append(project.id)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("A project holds a set of documents and one workspace.")
            }
            .alert("Rename Project", isPresented: Binding(
                get: { renamingID != nil },
                set: { if !$0 { renamingID = nil } }
            )) {
                TextField("Name", text: $renameText)
                Button("Rename") {
                    if let id = renamingID { store.rename(id, to: renameText) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "Delete this project?",
                isPresented: Binding(get: { deletingID != nil }, set: { if !$0 { deletingID = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete Project", role: .destructive) {
                    if let id = deletingID { store.delete(id) }
                }
            } message: {
                Text("Its documents, highlights and workspace will be removed from this device.")
            }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 20)], spacing: 20) {
                ForEach(sortedProjects) { project in
                    Button { path.append(project.id) } label: {
                        ProjectTile(project: project)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            renameText = project.name
                            renamingID = project.id
                        } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) {
                            deletingID = project.id
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No projects yet", systemImage: "books.vertical")
        } description: {
            Text("Create a project for a class or a case, then add the PDFs you're reading.")
        } actions: {
            Button("New Project") {
                newProjectName = ""
                showingNewProject = true
            }
            .buttonStyle(.borderedProminent)
            Button("Open the Tutorial") {
                let project = store.createTutorialProject()
                path.append(project.id)
            }
        }
    }
}

private struct ProjectTile: View {
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(height: 110)
                HStack(spacing: -10) {
                    ForEach(Array(project.workspace.cards.prefix(4).enumerated()), id: \.offset) { _, card in
                        RoundedRectangle(cornerRadius: 6)
                            .fill(card.isExcerpt ? Color(uiColor: .systemBackground) : card.color.color.opacity(0.6))
                            .frame(width: 48, height: 36)
                            .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                    }
                }
                .padding(14)
            }
            Text(project.name)
                .font(.headline)
                .lineLimit(1)
            Text("\(project.documents.count) document\(project.documents.count == 1 ? "" : "s") · \(project.workspace.cards.count) card\(project.workspace.cards.count == 1 ? "" : "s")")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(project.modifiedAt, format: .relative(presentation: .named))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}
