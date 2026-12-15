import SwiftUI

/// Offline library: active downloads with progress and pause / resume / cancel, completed downloads to play
/// without a connection, and storage usage.
struct DownloadsScreen: View {
    @Environment(Downloads.self) private var downloads
    @State private var used: Int64 = 0
    @State private var free: Int64 = 0
    @State private var deleting: Downloads.Item?

    var body: some View {
        let active = downloads.items.filter { $0.status != "done" }
        let done = downloads.items.filter { $0.status == "done" }
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Storage", systemImage: "internaldrive").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(ByteCountFormatter.string(fromByteCount: used, countStyle: .file)) used · \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free")
                            .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressCapsule(value: used + free > 0 ? Double(used) / Double(used + free) : 0, height: 6, track: .secondary.opacity(0.2), fill: Palette.brand)
                }
                .padding(.vertical, 4)
            }
            if !active.isEmpty {
                Section("Downloading") {
                    ForEach(active) { it in
                        DownloadRow(item: it)
                            .swipeActions { Button("Cancel", systemImage: "xmark", role: .destructive) { downloads.remove(it.key) } }
                    }
                }
            }
            if !done.isEmpty {
                Section("Downloaded") {
                    ForEach(done) { it in
                        Button { play(it) } label: { DownloadRow(item: it) }
                            .buttonStyle(.plain)
                            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { deleting = it } }
                            .contextMenu {
                                Button("Play", systemImage: "play.fill") { play(it) }
                                Button("Delete Download", systemImage: "trash", role: .destructive) { deleting = it }
                            }
                    }
                }
            }
        }
        .overlay {
            if downloads.items.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                       description: Text("Download movies and episodes from their pages to watch them offline."))
            }
        }
        .navigationTitle("Downloads")
        .task(id: downloads.items.map(\.status)) {
            let u = await Task.detached { Downloads.usedBytes() }.value
            let f = await Task.detached { Downloads.freeBytes() }.value
            used = u; free = f
        }
        .confirmationDialog("Delete Download", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { it in
            Button("Delete \(it.title)", role: .destructive) { downloads.remove(it.key) }
        }
    }

    /// Plays the local file (PlayerController picks the downloaded copy by key).
    private func play(_ it: Downloads.Item) {
        guard let u = downloads.localURL(it.key) ?? URL(string: it.url) else { return }
        let r = PlayRequest(url: u, key: it.key, title: it.title, sub: it.sub, type: it.type, image: it.image,
                            seriesId: it.seriesId, season: it.season, epNum: it.epNum, start: AppModel.shared.resumePoint(it.key))
        PlayerController.shared.queue = nil
        PlayerController.shared.play(r)
        PlaybackLauncher.present()
    }
}

private struct DownloadRow: View {
    let item: Downloads.Item
    private let downloads = Downloads.shared

    var body: some View {
        HStack(spacing: 14) {
            Artwork(url: item.image, displayWidth: 110, fallbackTitle: String(item.title.prefix(2)))
                .frame(width: 96, height: 54)
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(VodMeta.cleanTitle(item.title)).font(.body.weight(.semibold)).lineLimit(1)
                if !item.sub.isEmpty { Text(item.sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                switch item.status {
                case "running", "paused":
                    ProgressCapsule(value: item.sizeUnknown ? 0 : item.frac, height: 4, track: .secondary.opacity(0.2), fill: Palette.brand)
                    Text(item.status == "paused" ? String(localized: "Paused · \(item.progressText)") : item.progressText)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                case "failed":
                    Label("Failed — tap retry", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Palette.warning)
                    if let e = item.error { Text(e).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                default:
                    if item.total > 0 { Text(ByteCountFormatter.string(fromByteCount: item.total, countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 6)
            switch item.status {
            case "running":
                Button { downloads.pause(item.key) } label: { Image(systemName: "pause.circle.fill").font(.title2) }
                    .buttonStyle(.plain).accessibilityLabel(Text("Pause Download"))
            case "paused", "failed":
                Button { downloads.resume(item.key) } label: { Image(systemName: item.status == "failed" ? "arrow.clockwise.circle.fill" : "play.circle.fill").font(.title2) }
                    .buttonStyle(.plain).accessibilityLabel(item.status == "failed" ? Text("Retry Download") : Text("Resume Download"))
            default:
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
