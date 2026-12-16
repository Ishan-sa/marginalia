import SwiftUI

@main
struct MarginaliaApp: App {
    @State private var store: ProjectStore?
    @State private var location: StorageLocation = .local
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if let store {
                    LibraryView(store: store, location: $location)
                } else {
                    ProgressView()
                }
            }
            .task {
                guard store == nil else { return }
                // Finding the iCloud folder can take a moment, so the store is
                // created once we know where projects live.
                let (root, resolved) = await StorageSettings.resolvedRoot()
                let store = ProjectStore(rootURL: root)
                if resolved == .iCloud { store.startWatchingCloud() }
                location = resolved
                self.store = store
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store?.flushAll() }
        }
    }
}
