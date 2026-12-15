import SwiftUI

/// Favorite channels, movies and series. Remove with the context menu or the heart button.
struct FavoritesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m

    var body: some View {
        let favIds = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
        let channels = favIds.isEmpty ? [] : model.channels.filter { favIds.contains($0.id) }
        let vods = model.favoriteVods
        let movies = vods.filter { !$0.isSeries }, series = vods.filter(\.isSeries)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if !channels.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ShelfHeader(title: "Channels").padding(.horizontal, m.margin).padding(.bottom, 6)
                        ForEach(channels) { ch in
                            ChannelRow(channel: ch, isFavorite: true) { PlaybackLauncher.playChannel(ch, in: channels) }
                                .contextMenu {
                                    Button("Remove from Favorites", systemImage: "heart.slash", role: .destructive) { model.toggleFav("live:\(ch.id)") }
                                }
                                .accessibilityAction(named: Text("Remove from Favorites")) { model.toggleFav("live:\(ch.id)") }
                        }
                    }
                }
                if !movies.isEmpty { grid("Movies", movies) }
                if !series.isEmpty { grid("Series", series) }
            }
            .padding(.vertical, 16)
        }
        .overlay {
            if channels.isEmpty && vods.isEmpty {
                ContentUnavailableView("No Favorites Yet", systemImage: "heart",
                                       description: Text("Tap + on a movie or series, or the heart on a channel, to keep it here."))
            }
        }
        .navigationTitle("Favorites")
    }

    private func grid(_ title: LocalizedStringKey, _ items: [Vod]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: title, subtitle: "\(items.count)").padding(.horizontal, m.margin)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: m.gridPosterMin, maximum: m.gridPosterMin * 1.4), spacing: m.shelfSpacing, alignment: .top)],
                      alignment: .leading, spacing: 20) {
                ForEach(items) { PosterLink(vod: $0, origin: "favorites.grid", width: m.gridPosterMin) }
            }
            .padding(.horizontal, m.margin)
        }
    }
}
