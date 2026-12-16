import Foundation

enum StorageLocation: String, CaseIterable, Identifiable {
    case local
    case iCloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: "On This Device"
        case .iCloud: "iCloud Drive"
        }
    }
}

/// Where projects live, and how to get there.
///
/// iCloud needs the app to be signed with the iCloud entitlement, which in
/// turn needs a paid Apple Developer account (see README). Without it the
/// iCloud container is unavailable and the app stays on local storage.
enum StorageSettings {
    static let containerIdentifier = "iCloud.com.ishansachdeva.marginalia"
    private static let key = "storageLocation"

    static var location: StorageLocation {
        get { StorageLocation(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .local }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    static var localRoot: URL { ProjectStore.defaultRoot() }

    /// The Projects folder inside the app's iCloud Drive folder, or nil if
    /// iCloud isn't available (signed out, or built without the entitlement).
    /// Looking up the container can block, so it runs off the main thread.
    static func iCloudRoot() async -> URL? {
        await Task.detached(priority: .userInitiated) {
            FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier)?
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Projects", isDirectory: true)
        }.value
    }

    /// The folder to open at launch: iCloud if chosen and available, else local.
    static func resolvedRoot() async -> (URL, StorageLocation) {
        if location == .iCloud, let cloud = await iCloudRoot() { return (cloud, .iCloud) }
        return (localRoot, .local)
    }

    /// Moves a project folder between local storage and iCloud.
    static func mover(toCloud: Bool) -> @Sendable (URL, URL) throws -> Void {
        { source, destination in
            try FileManager.default.setUbiquitous(toCloud, itemAt: source, destinationURL: destination)
        }
    }
}
