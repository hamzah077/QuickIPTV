import SwiftUI

struct SyncScreen: View {
    @Environment(LibraryStore.self) private var store
    @State private var sync = LibrarySync.shared
    var body: some View {
        Form {
            Section {
                Toggle("Sync History and Favorites", isOn: Binding(
                    get: { sync.enabled(for: store.account?.id) },
                    set: { sync.setEnabled($0, store: store) }
                ))
                Button("Sync Now") { Task { await sync.run(store) } }
                    .disabled(sync.busy || store.mediaBusy || !sync.enabled(for: store.account?.id))
                if sync.busy { ProgressView() }
                if let message = sync.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("Synchronization")
            } footer: {
                Text("Optional cross-device sync sends history, favorites and an account-derived identifier to the existing URROX sync service. IPTV passwords, stream URLs and guide URLs are not included in the request body.")
            }
        }.navigationTitle("Synchronization")
    }
}
