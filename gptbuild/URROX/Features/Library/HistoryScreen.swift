import SwiftUI

struct HistoryScreen: View {
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    var body: some View {
        List {
            if store.history.isEmpty { ContentUnavailableView("No History", systemImage: "clock") }
            ForEach(store.history) { item in
                Button {
                    if let api = store.api, let request = item.request(using: api) { playback.start(request, store: store) }
                } label: {
                    HStack(spacing: 12) {
                        CinemaArt(source: item.artwork).frame(width: 116, height: 65).clipShape(.rect(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).font(.headline).lineLimit(2)
                            Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                            ProgressView(value: item.progress).tint(Brand.accent)
                        }
                    }
                }.buttonStyle(.plain)
                    .swipeActions { Button(role: .destructive) { store.removeHistory(item) } label: { Label("Remove", systemImage: "trash") } }
            }
        }.navigationTitle("History")
    }
}
