import SwiftUI

struct DetailScreen: View {
    let vod: Vod
    @Environment(LibraryStore.self) private var store
    @State private var plot = ""
    @State private var backdrop = ""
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
                        Text(vod.name).font(.largeTitle.bold()).foregroundStyle(.white)
                        Text(vod.isSeries ? "TV Show" : "Movie").foregroundStyle(.white.opacity(0.8))
                        GlassAction(symbol: store.isFavorite(vod) ? "heart.fill" : "heart", label: "Favorite") { store.toggle(vod) }.foregroundStyle(.white)
                    }.padding(24)
                }.frame(height: 420).clipped()
                VStack(alignment: .leading, spacing: 14) {
                    if !vod.rating.isEmpty { Label(vod.rating, systemImage: "star") }
                    if loading { ProgressView() }
                    if failed { Text("Details unavailable").foregroundStyle(.secondary) }
                    if !plot.isEmpty { Text(plot).font(.body) }
                    // Playback controls intentionally land only after the isolated engine is integrated.
                    ForEach(seasons.keys.sorted(), id: \.self) { season in
                        Text("Season \(season)").font(.title2.bold())
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(seasons[season] ?? []) { episode in
                                    VStack(alignment: .leading, spacing: 8) {
                                        CinemaArt(source: episode.image.isEmpty ? vod.icon : episode.image)
                                            .frame(width: 200, height: 112).clipShape(.rect(cornerRadius: Brand.corner))
                                        Text(episode.title).font(.headline).lineLimit(2)
                                        Text(episode.duration).font(.caption).foregroundStyle(.secondary)
                                    }.frame(width: 200, alignment: .leading)
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                }.padding(.horizontal, 18)
            }.padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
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
                backdrop = (info["backdrop_path"] as? [String])?.first ?? ""
            } catch { if !Task.isCancelled { failed = true } }
            loading = false
        }
    }
}
