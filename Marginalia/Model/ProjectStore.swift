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
/// Plain files keep the user's work readable without the app, and the same layout
/// works inside the app's iCloud Drive folder for syncing between devices.
/// Reads and writes go through `NSFileCoordinator` so they cooperate with
/// iCloud.
@MainActor
@Observable
final class ProjectStore {
    private(set) var projects: [Project] = []
    private(set) var rootURL: URL
    /// Bumped for a project when a newer copy arrived from another device.
    private(set) var externalChanges: [UUID: Int] = [:]
    /// Bumped for a project when one of its document files finished
    /// downloading from iCloud.
    private(set) var documentArrivals: [UUID: Int] = [:]

    /// The copy of each project last read from or written to disk: the
    /// common ancestor when merging edits made on two devices.
    @ObservationIgnored private var base: [UUID: Project] = [:]
    @ObservationIgnored private var downloadedFiles: Set<String> = []

    @ObservationIgnored private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let fm = FileManager.default
    @ObservationIgnored private var cloudQuery: NSMetadataQuery?
    @ObservationIgnored private var cloudObservers: [NSObjectProtocol] = []

    init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? Self.defaultRoot()
        try? fm.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
        loadAll()
    }

    nonisolated static func defaultRoot() -> URL {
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
        let folders = (try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil)) ?? []
        projects = folders.compactMap { readManifest(at: $0.appendingPathComponent("project.json")) }
        base = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func readManifest(at url: URL) -> Project? {
        var data: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            data = try? Data(contentsOf: url)
        }
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Project.self, from: data)
    }

    /// Re-reads one project from disk after another device changed it. If
    /// this device has edits of its own since the last save, the two copies
    /// are merged so neither device's work is lost.
    func reloadFromDisk(_ projectID: UUID) {
        resolveConflicts(projectID)
        guard let fresh = readManifest(at: manifestURL(for: projectID)) else { return }
        // Our own write echoing back changes nothing.
        guard fresh != base[projectID] else { return }
        let ancestor = base[projectID]
        base[projectID] = fresh

        guard let i = projects.firstIndex(where: { $0.id == projectID }) else {
            projects.append(fresh)
            externalChanges[projectID, default: 0] += 1
            return
        }
        let local = projects[i]
        let hasLocalEdits = pendingSaves[projectID] != nil || (ancestor != nil && local != ancestor)
        let updated = hasLocalEdits ? ProjectMerge.merge(base: ancestor, local: local, remote: fresh) : fresh
        guard updated != local else { return }
        projects[i] = updated
        if hasLocalEdits { scheduleSave(projectID) }
        externalChanges[projectID, default: 0] += 1
    }

    /// When two devices saved the same project while out of touch, iCloud
    /// keeps both copies and flags a conflict. Fold every conflicting copy
    /// into the current file and mark the conflict resolved.
    private func resolveConflicts(_ projectID: UUID) {
        let url = manifestURL(for: projectID)
        guard let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !versions.isEmpty,
              var current = readManifest(at: url) else { return }
        for version in versions {
            if let other = readManifest(at: version.url) {
                current = ProjectMerge.merge(base: base[projectID], local: current, remote: other)
            }
        }
        guard (try? write(current, recordingBase: false)) != nil else { return }
        for version in versions { version.isResolved = true }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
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

    func write(_ project: Project, recordingBase: Bool = true) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        try fm.createDirectory(at: folder(for: project.id), withIntermediateDirectories: true)

        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: manifestURL(for: project.id), options: .forReplacing,
                                       error: &coordinationError) { url in
            do { try data.write(to: url, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
        if recordingBase { base[project.id] = project }
    }

    // MARK: Changing where projects live

    /// Moves every project folder under `newRoot` and switches to it.
    /// Projects already at the destination (e.g. synced from another device)
    /// are kept, and a project present in both places keeps the newer copy.
    /// `move` does the actual transfer; moving into or out of iCloud uses
    /// `FileManager.setUbiquitous`, which must run off the main thread.
    func relocate(to newRoot: URL,
                  move: @escaping @Sendable (URL, URL) throws -> Void) async throws {
        flushAll()
        stopWatchingCloud()
        try fm.createDirectory(at: newRoot, withIntermediateDirectories: true)

        for project in projects {
            let source = folder(for: project.id)
            let destination = newRoot.appendingPathComponent(project.id.uuidString, isDirectory: true)
            if fm.fileExists(atPath: destination.path) {
                let there = readManifest(at: destination.appendingPathComponent("project.json"))
                if let there, there.modifiedAt >= project.modifiedAt { continue }
                try fm.removeItem(at: destination)
            }
            try await Task.detached { try move(source, destination) }.value
        }
        rootURL = newRoot
        loadAll()
    }

    // MARK: iCloud

    /// Watches the iCloud folder: downloads files other devices added and
    /// reloads projects they changed. Only meaningful when the projects live
    /// in the app's iCloud container.
    func startWatchingCloud() {
        stopWatchingCloud()
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K BEGINSWITH %@", NSMetadataItemPathKey, rootURL.path)
        let center = NotificationCenter.default
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            cloudObservers.append(center.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cloudQueryUpdated() }
            })
        }
        cloudQuery = query
        query.start()
    }

    func stopWatchingCloud() {
        cloudQuery?.stop()
        cloudQuery = nil
        cloudObservers.forEach(NotificationCenter.default.removeObserver)
        cloudObservers.removeAll()
    }

    private func cloudQueryUpdated() {
        guard let query = cloudQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }

        var changedProjects = Set<UUID>()
        var arrivals = Set<UUID>()
        for case let item as NSMetadataItem in query.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            if status != NSMetadataUbiquitousItemDownloadingStatusCurrent {
                try? fm.startDownloadingUbiquitousItem(at: url)
                downloadedFiles.remove(url.path)
            } else if url.lastPathComponent == "project.json",
                      let id = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent) {
                changedProjects.insert(id)
            } else if url.pathExtension.lowercased() == "pdf", !downloadedFiles.contains(url.path),
                      let id = UUID(uuidString: url.deletingLastPathComponent()
                        .deletingLastPathComponent().lastPathComponent) {
                // A document another device added has finished downloading.
                downloadedFiles.insert(url.path)
                arrivals.insert(id)
            }
        }
        changedProjects.forEach(reloadFromDisk)
        for id in arrivals { documentArrivals[id, default: 0] += 1 }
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
