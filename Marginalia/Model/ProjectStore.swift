import Foundation
import Observation
import PDFKit

enum StoreError: LocalizedError {
    case notAPDF(String)
    case missingProject

    var errorDescription: String? {
        switch self {
        case .notAPDF(let name): "“\(name)” isn't a PDF that Marginalia can open."
        case .missingProject: "That project no longer exists."
        }
    }
}

/// Owns every project on disk.
///
/// Layout (visible in the Files app under "On My iPad › Marginalia"):
///
///     Projects/<project-id>/project.json
///     Projects/<project-id>/Documents/<doc-id>.pdf
///
/// Plain files keep her work readable without the app and make iCloud Drive
/// sync a matter of moving the folder later.
@MainActor
@Observable
final class ProjectStore {
    private(set) var projects: [Project] = []
    let rootURL: URL

    @ObservationIgnored private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let fm = FileManager.default

    init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? Self.defaultRoot()
        try? fm.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
        loadAll()
    }

    static func defaultRoot() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Projects", isDirectory: true)
    }

    // MARK: Paths

    func folder(for projectID: UUID) -> URL {
        rootURL.appendingPathComponent(projectID.uuidString, isDirectory: true)
    }

    func documentsFolder(for projectID: UUID) -> URL {
        folder(for: projectID).appendingPathComponent("Documents", isDirectory: true)
    }

    func fileURL(for document: DocumentRef, in projectID: UUID) -> URL {
        documentsFolder(for: projectID).appendingPathComponent(document.fileName)
    }

    private func manifestURL(for projectID: UUID) -> URL {
        folder(for: projectID).appendingPathComponent("project.json")
    }

    // MARK: Loading

    func loadAll() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil)) ?? []
        projects = folders.compactMap { folder in
            let url = folder.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(Project.self, from: data)
        }
    }

    func project(id: UUID) -> Project? {
        projects.first { $0.id == id }
    }

    // MARK: Changes

    @discardableResult
    func createProject(named name: String) -> Project {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = Project(name: trimmed.isEmpty ? "Untitled Project" : trimmed)
        try? fm.createDirectory(at: documentsFolder(for: project.id), withIntermediateDirectories: true)
        projects.append(project)
        try? write(project)
        return project
    }

    /// Records a change and saves it shortly after, so rapid edits (dragging a
    /// card, drawing) don't hit the disk on every frame.
    func update(_ project: Project) {
        var p = project
        p.modifiedAt = Date()
        if let i = projects.firstIndex(where: { $0.id == p.id }) {
            projects[i] = p
        } else {
            projects.append(p)
        }
        scheduleSave(p.id)
    }

    func rename(_ projectID: UUID, to name: String) {
        guard var p = project(id: projectID) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        p.name = trimmed
        update(p)
    }

    func delete(_ projectID: UUID) {
        pendingSaves[projectID]?.cancel()
        pendingSaves[projectID] = nil
        projects.removeAll { $0.id == projectID }
        try? fm.removeItem(at: folder(for: projectID))
    }

    /// Copies a PDF into the project and returns its new reference. The caller
    /// adds the reference to its copy of the project.
    func copyDocument(from url: URL, into projectID: UUID) throws -> DocumentRef {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let ref = DocumentRef(title: url.deletingPathExtension().lastPathComponent,
                              fileName: "\(UUID().uuidString).pdf")
        let folder = documentsFolder(for: projectID)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(ref.fileName)
        try fm.copyItem(at: url, to: destination)

        guard PDFDocument(url: destination) != nil else {
            try? fm.removeItem(at: destination)
            throw StoreError.notAPDF(url.lastPathComponent)
        }
        return ref
    }

    func writeDocument(data: Data, title: String, into projectID: UUID) throws -> DocumentRef {
        let ref = DocumentRef(title: title, fileName: "\(UUID().uuidString).pdf")
        let folder = documentsFolder(for: projectID)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(ref.fileName), options: .atomic)
        return ref
    }

    func removeDocumentFile(_ document: DocumentRef, in projectID: UUID) {
        try? fm.removeItem(at: fileURL(for: document, in: projectID))
    }

    // MARK: Saving

    private func scheduleSave(_ id: UUID) {
        pendingSaves[id]?.cancel()
        pendingSaves[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, let p = self.project(id: id) else { return }
            try? self.write(p)
            self.pendingSaves[id] = nil
        }
    }

    /// Writes everything that is waiting to be saved. Called when the app goes
    /// to the background.
    func flushAll() {
        for (id, task) in pendingSaves {
            task.cancel()
            if let p = project(id: id) { try? write(p) }
        }
        pendingSaves.removeAll()
    }

    func write(_ project: Project) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        try fm.createDirectory(at: folder(for: project.id), withIntermediateDirectories: true)
        try data.write(to: manifestURL(for: project.id), options: .atomic)
    }

    // MARK: Tutorial

    /// A ready-made project with a how-to document and a sample case, so the
    /// app is never an empty screen on first launch.
    @discardableResult
    func createTutorialProject() -> Project {
        var project = createProject(named: "Getting Started")
        if let ref = try? writeDocument(data: SampleDocument.makePDF(),
                                        title: "Harlow v. Brightwater Ferry Co.",
                                        into: project.id) {
            project.documents.append(ref)
        }
        project.workspace.cards.append(
            Card(text: "Double-tap anywhere on the workspace to add a note like this one.",
                 x: 380, y: 260, color: .yellow)
        )
        update(project)
        try? write(project)
        return project
    }
}
