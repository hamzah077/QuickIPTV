import SwiftUI

/// Poster that opens the detail page with a zoom transition, plus a context menu (Play, Favorite, Details).
struct PosterLink: View {
    let vod: Vod
    let origin: String
    var width: CGFloat? = nil
    @Environment(\.metrics) private var m
    @Environment(\.zoomNamespace) private var ns
    @Environment(AppModel.self) private var model

    var body: some View {
        let key = (vod.isSeries ? "series:" : "movie:") + vod.id
        NavigationLink(value: Route.vod(vod, origin: origin)) {
            PosterLockup(vod: vod, width: width ?? m.posterWidth,
                         progress: vod.isSeries ? nil : progress(key))
                .zoomSource(origin + vod.id, ns)
        }
        .buttonStyle(.lift)
        .accessibilityIdentifier(vod.isSeries ? "poster.series" : "poster.movie")
        .contextMenu {
            Button("Play", systemImage: "play.fill") { PlaybackLauncher.play(vod) }
            Button(model.isFav(key) ? LocalizedStringKey("Remove from Favorites") : LocalizedStringKey("Add to Favorites"),
                   systemImage: model.isFav(key) ? "heart.slash" : "heart") { model.toggleFav(key) }
        } preview: {
            PosterLockup(vod: vod, width: 220, showsTitle: false)
                .environment(model)
        }
    }

    private func progress(_ key: String) -> Double? {
        guard let h = model.history.first(where: { $0.key == key }), h.dur > 0, h.pos > 30 else { return nil }
        return h.progressFraction
    }
}
