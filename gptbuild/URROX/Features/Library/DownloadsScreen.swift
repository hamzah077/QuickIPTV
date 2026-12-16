import SwiftUI

struct DownloadsScreen: View {
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @State private var downloads = DownloadCenter.shared
    var body: some View {
        List {
            if downloads.activeKey != nil {
                Section("Downloading") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(downloads.activeTitle).font(.headline)
                        if let fraction = downloads.fraction { ProgressView(value: fraction) }
                        else { ProgressView() }
                        Text(ByteCountFormatter.string(fromByteCount: downloads.written, countStyle: .file)).font(.caption)
                        Button("Cancel Download", role: .destructive) { downloads.cancel() }.disabled(downloads.cancelling)
                    }
                }
            }
            Section("Downloaded") {
                let items = downloads.available(for: store.account?.id)
                if items.isEmpty { ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle") }
                ForEach(items) { item in
                    Button { playback.start(item.request(start: store.resumePoint(item.entry.key)), store: store) } label: {
                        HStack(spacing: 12) {
                            CinemaArt(source: item.entry.artwork).frame(width: 100, height: 56).clipShape(.rect(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.entry.title).font(.headline).lineLimit(2)
                                Text(item.entry.subtitle).font(.caption).foregroundStyle(.secondary)
                                Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "play.circle")
                        }
                    }.buttonStyle(.plain).disabled(store.mediaBusy)
                        .swipeActions { Button(role: .destructive) { downloads.remove(item, store: store) } label: { Label("Delete", systemImage: "trash") }.disabled(store.mediaBusy) }
                }
            }
            if let message = downloads.message { Text(message).foregroundStyle(.secondary) }
        }.navigationTitle("Downloads")
    }
}

struct OfflineAction: View {
    let request: PlayRequest
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @State private var downloads = DownloadCenter.shared
    var body: some View {
        if let item = downloads.item(key: request.key, account: store.account?.id) {
            Button { playback.start(item.request(start: store.resumePoint(request.key)), store: store) } label: {
                Label("Play Offline", systemImage: "checkmark.circle")
            }.buttonStyle(.glass).disabled(store.mediaBusy)
        } else if downloads.activeKey == request.key {
            Button { downloads.cancel() } label: { Label("Cancel Download", systemImage: "stop.circle") }
                .buttonStyle(.glass).disabled(downloads.cancelling)
        } else {
            Button { downloads.start(request, store: store) } label: { Label("Download", systemImage: "arrow.down.circle") }
                .buttonStyle(.glass).disabled(store.mediaBusy)
        }
    }
}
