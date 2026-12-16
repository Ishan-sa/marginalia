import SwiftUI

@main
struct MarginaliaApp: App {
    @State private var store = ProjectStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView(store: store)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.flushAll() }
        }
    }
}
