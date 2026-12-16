import SwiftUI

// Continue Watching inside the player (reference recording, 14.6–14.9 s): tapping the chip moves the picture and
// transport up in one continuous ~0.3 s spring while a list of real history rises underneath. Same VideoSurface,
// same player instance — nothing restarts. Not a sheet, not a push, not a mini-player.

/// Geometry of the expanded state, as fractions of the full screen height (measured from the reference, portrait).
enum PlayerCWLayout {
    /// Centre of the 16:9 picture while the list is open (closed: 0.5).
    static let videoCenter: CGFloat = 0.27
    /// Top of the chip row while the list is open.
    static let chipsTop: CGFloat = 0.44
    /// Landscape shelf height (fraction of the screen height).
    static let shelfHeight: CGFloat = 0.36
}

/// Items for the tray: real Continue Watching history, the title that is playing excluded.
@MainActor
func playerContinueWatchingItems() -> [HistoryItem] {
    let current = PlayerController.shared.req?.key
    let currentSeries = PlayerController.shared.req?.seriesId ?? ""
    return AppModel.shared.continueWatching.filter { h in
        h.key != current && (currentSeries.isEmpty || h.seriesId != currentSeries)
    }
    .prefix(30).map { $0 }
}

/// Portrait / iPad-portrait list.
struct ContinueWatchingList: View {
    var onPick: (HistoryItem) -> Void
    var onDetails: (HistoryItem) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = playerContinueWatchingItems()
        Group {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "play.square.stack").font(.title2)
                    Text("Nothing else to continue").font(.subheadline.weight(.semibold))
                    Text("Titles you start appear here.").font(.footnote).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { h in
                            ContinueRow(item: h, onPick: { onPick(h) }, onDetails: { onDetails(h) },
                                        onRemove: { withAnimation(.smooth(duration: 0.3)) { model.removeHistory(h) } })
                            Divider().overlay(.white.opacity(0.12)).padding(.leading, 148)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("player.cw.list")
            }
        }
        .foregroundStyle(.white)
    }
}

private struct ContinueRow: View {
    let item: HistoryItem
    var onPick: () -> Void
    var onDetails: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPick) {
                HStack(spacing: 14) {
                    Artwork(url: item.image, displayWidth: 124)
                        .frame(width: 124, height: 70)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .bottom) {
                            if item.progressFraction > 0 {
                                ProgressCapsule(value: item.progressFraction, height: 3)
                                    .padding(.horizontal, 8).padding(.bottom, 6)
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(VodMeta.cleanTitle(item.title)).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text(subtitle).font(.footnote).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(VodMeta.cleanTitle(item.title)), \(subtitle)"))
            .accessibilityHint(Text("Plays in this player"))

            Menu {
                Button("Play", systemImage: "play.fill", action: onPick)
                Button("Go to Details", systemImage: "info.circle", action: onDetails)
                Button("Remove from Continue Watching", systemImage: "xmark.circle", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .accessibilityLabel(Text("More"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// "Next · S1, E2" / "Continue · S2, E1 · 19m left"
    private var subtitle: String {
        let prefix = item.type == "episode" && item.finished ? String(localized: "Next") : String(localized: "Continue")
        return prefix + " · " + item.progressLine
    }
}

/// Landscape: one horizontal shelf of large landscape thumbnails above the chips.
struct ContinueWatchingShelf: View {
    var height: CGFloat
    var onPick: (HistoryItem) -> Void
    var body: some View {
        let items = playerContinueWatchingItems()
        let thumbH = max(80, height - 56)
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                if items.isEmpty {
                    Text("Nothing else to continue").font(.subheadline.weight(.semibold)).frame(height: thumbH)
                }
                ForEach(items) { h in
                    Button { onPick(h) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Artwork(url: h.image, displayWidth: thumbH * 16 / 9)
                                .frame(width: thumbH * 16 / 9, height: thumbH)
                                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                                .overlay(alignment: .bottom) {
                                    ProgressCapsule(value: h.progressFraction, height: 3).padding(.horizontal, 10).padding(.bottom, 8)
                                }
                            Text(VodMeta.cleanTitle(h.title)).font(.footnote.weight(.semibold)).lineLimit(1)
                            Text(h.progressLine).font(.caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                        .frame(width: thumbH * 16 / 9, alignment: .leading)
                    }
                    .buttonStyle(.lift)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .frame(height: height)
        .foregroundStyle(.white)
        .accessibilityIdentifier("player.cw.shelf")
    }
}
