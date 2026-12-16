import SwiftUI

struct DetailScreen: View {
    let vod: Vod
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @State private var plot = ""
    @State private var backdrop = ""
    @State private var logo = ""
    @State private var cast: [TMDBPerson] = []
    @State private var teaserKeys: [String] = []
    @State private var seasons: [Int: [Episode]] = [:]
    @State private var failed = false
    @State private var loading = true
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ZStack(alignment: .bottomLeading) {
                    CinemaArt(source: backdrop.isEmpty ? vod.icon : backdrop)
                    LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 10) {
                        if !logo.isEmpty { CinemaArt(source: logo, mode: .fit).frame(maxWidth: 320).frame(height: 105) }
                        else { Text(vod.name).font(.largeTitle.bold()).foregroundStyle(.white) }
                        Text(vod.isSeries ? "TV Show" : "Movie").foregroundStyle(.white.opacity(0.8))
                        GlassAction(symbol: store.isFavorite(vod) ? "heart.fill" : "heart", label: "Favorite") { store.toggle(vod) }.foregroundStyle(.white)
                    }.padding(24)
                }.frame(height: 420).clipped()
                VStack(alignment: .leading, spacing: 14) {
                    if !vod.rating.isEmpty { Label(vod.rating, systemImage: "star") }
                    if loading { ProgressView() }
                    if failed { Text("Details unavailable").foregroundStyle(.secondary) }
                    if !plot.isEmpty { Text(plot).font(.body) }
                    if !vod.isSeries {
                        Button {
                            if let r = store.movieRequest(vod) { playback.start(r, store: store) }
                        } label: {
                            Label(store.resumePoint("movie:" + vod.id) > 0 ? "Resume" : "Play", systemImage: "play.fill")
                                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }.buttonStyle(.glassProminent).accessibilityIdentifier("detail.play")
                    } else if let episode = seasons.keys.sorted().compactMap({ seasons[$0]?.first }).first {
                        Button {
                            if let r = store.episodeRequest(episode, series: vod) { playback.start(r, store: store) }
                        } label: { Label("Play First Episode", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 6) }
                            .buttonStyle(.glassProminent).accessibilityIdentifier("detail.play")
                    }
                    if let request = store.movieRequest(vod) { OfflineAction(request: request) }
                    if let message = DownloadCenter.shared.message { Text(message).font(.caption).foregroundStyle(.secondary) }
                    if let key = teaserKeys.first, let url = URL(string: "https://www.youtube.com/watch?v=" + key) {
                        Link(destination: url) { Label("Watch Teaser", systemImage: "film") }.buttonStyle(.glass)
                    }
                    ForEach(seasons.keys.sorted(), id: \.self) { season in
                        Text("Season \(season)").font(.title2.bold())
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(seasons[season] ?? []) { episode in
                                    Button { if let r = store.episodeRequest(episode, series: vod) { playback.start(r, store: store) } } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        CinemaArt(source: episode.image.isEmpty ? vod.icon : episode.image)
                                            .frame(width: 200, height: 112).clipShape(.rect(cornerRadius: Brand.corner))
                                        Text(episode.title).font(.headline).lineLimit(2)
                                        Text(episode.duration).font(.caption).foregroundStyle(.secondary)
                                    }.frame(width: 200, alignment: .leading)
                                    }.buttonStyle(.plain)
                                    .contextMenu {
                                        if let request = store.episodeRequest(episode, series: vod) { OfflineAction(request: request) }
                                    }
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                    if !cast.isEmpty {
                        Text("Cast & Crew").font(.title2.bold())
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(Array(cast.enumerated()), id: \.offset) { _, person in
                                    VStack(spacing: 6) {
                                        CinemaArt(source: person.photo).frame(width: 82, height: 82).clipShape(.circle)
                                        Text(person.name).font(.caption.weight(.medium)).lineLimit(2)
                                        Text(person.role).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                    }.frame(width: 100)
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                }.padding(.horizontal, 18)
            }.padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("detail.screen")
        .task(id: LibraryStore.key(vod) + ":art") {
            if let image = await TMDB.backdrop(vod), !Task.isCancelled { backdrop = image }
            if let title = await TMDB.logo(vod), !Task.isCancelled { logo = title }
            if !Task.isCancelled { teaserKeys = await TMDB.trailers(vod, teaserFirst: true) }
            if !Task.isCancelled { cast = await TMDB.credits(vod) }
        }
        .task(id: LibraryStore.key(vod)) {
            guard let api = store.api else { loading = false; return }
            do {
                let info: [String: Any]
                if vod.isSeries {
                    let result = try await api.seriesInfo(vod.id)
                    info = result.info
                    seasons = result.seasons
                } else { info = try await api.vodInfo(vod.id) }
                guard !Task.isCancelled else { return }
                plot = info.str("plot")
                if backdrop.isEmpty, let image = (info["backdrop_path"] as? [String])?.first { backdrop = image }
            } catch { if !Task.isCancelled { failed = true } }
            loading = false
        }
    }
}
