import SwiftUI

/// Choose where projects are stored. Switching moves every project.
struct SettingsView: View {
    var store: ProjectStore
    @Binding var location: StorageLocation
    @Environment(\.dismiss) private var dismiss

    @State private var iCloudAvailable: Bool?
    @State private var pending: StorageLocation?
    @State private var moving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(StorageLocation.allCases) { option in
                        Button {
                            if option != location { pending = option }
                        } label: {
                            HStack {
                                Label(option.title, systemImage: option == .iCloud ? "icloud" : "ipad.and.iphone")
                                Spacer()
                                if option == location { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                        .disabled(option == .iCloud && iCloudAvailable != true || moving)
                        .foregroundStyle(option == .iCloud && iCloudAvailable != true ? .secondary : .primary)
                    }
                } header: {
                    Text("Store Projects")
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .overlay {
                if moving { ProgressView("Moving projects…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) }
            }
            .task { iCloudAvailable = await StorageSettings.iCloudRoot() != nil }
            .confirmationDialog(pending == .iCloud ? "Move projects to iCloud Drive?" : "Move projects to this device?",
                                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible) {
                Button("Move \(store.projects.count) Project\(store.projects.count == 1 ? "" : "s")") {
                    if let target = pending { Task { await move(to: target) } }
                }
            } message: {
                Text(pending == .iCloud
                     ? "Your projects will sync to your other devices signed in to the same iCloud account."
                     : "Your projects will be stored only on this device and stop syncing.")
            }
            .alert("Couldn't move projects", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private var footer: String {
        switch iCloudAvailable {
        case .none: return "Checking iCloud…"
        case .some(true): return "iCloud Drive keeps projects in sync between your iPad and Mac."
        case .some(false): return "iCloud Drive isn't available. Make sure you're signed in to iCloud. (If you built Marginalia yourself, iCloud needs a paid Apple Developer account — see the README.)"
        }
    }

    private func move(to target: StorageLocation) async {
        moving = true
        defer { moving = false }
        do {
            let destination: URL
            switch target {
            case .iCloud:
                guard let cloud = await StorageSettings.iCloudRoot() else { throw CocoaError(.ubiquitousFileUnavailable) }
                destination = cloud
            case .local:
                destination = StorageSettings.localRoot
            }
            try await store.relocate(to: destination, move: StorageSettings.mover(toCloud: target == .iCloud))
            StorageSettings.location = target
            location = target
            if target == .iCloud { store.startWatchingCloud() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
