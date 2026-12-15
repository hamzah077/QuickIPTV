import SwiftUI
import Observation

/// Everything a movie / series page shows — only data the server or TMDB really provides.
@MainActor @Observable
final class DetailModel {
    let vod: Vod
    private(set) var art: HeroArt
    private(set) var plot = ""
    private(set) var extra = DetailsExtra()
    private(set) var year = ""
    private(set) var genres = ""
    private(set) var runtime = ""
    private(set) var rating = ""
    private(set) var seasons: [Int: [Episode]] = [:]
    var season = 1 { didSet { if season != oldValue { Task { await loadSeasonArt() } } } }
    private(set) var episodeArt: [Int: TMDBEpisode] = [:]
    private(set) var cast: [TMDBPerson] = []
    private(set) var collectionName = ""
    private(set) var collection: [Vod] = []
    private(set) var related: [Vod] = []
    private(set) var trailers: [String] = []
    private(set) var loading = true
    private(set) var failed = false

    init(vod: Vod) {
        self.vod = vod
        self.art = HeroArt.cached(vod)
        self.rating = VodMeta.rating(vod) ?? ""
        self.year = VodMeta.year(vod.name) ?? ""
        self.genres = vod.genre ?? ""
    }

    var key: String { (vod.isSeries ? "series:" : "movie:") + vod.id }
    var title: String { VodMeta.cleanTitle(vod.name) }
    var allEpisodes: [Episode] { seasons.keys.sorted().flatMap { seasons[$0] ?? [] } }
    var seasonNumbers: [Int] { seasons.keys.sorted() }
    var episodesInSeason: [Episode] { seasons[season] ?? [] }

    @ObservationIgnored private var loadedOnce = false

    /// Loads once per page (coming back from a pushed screen doesn't refetch); `force` retries after a failure.
    func load(_ model: AppModel, force: Bool = false) async {
        if loadedOnce && !force && !failed { return }
        loadedOnce = true
        guard let api = model.api else { loading = false; failed = true; return }
        async let artTask = HeroArt.load(vod)
        async let overview = TMDB.overview(vod)
        var info: [String: Any] = [:]
        if vod.isSeries {
            if let res = try? await api.seriesInfo(vod.id) {
                info = res.info
                seasons = res.seasons
                season = PlaybackLauncher.resumeEpisode(series: vod, all: allEpisodes)?.episode.season ?? res.seasons.keys.sorted().first ?? 1
            }
        } else {
            info = (try? await api.vodInfo(vod.id)) ?? [:]
        }
        failed = info.isEmpty && seasons.isEmpty
        apply(info)
        if let t = await overview { plot = t }                 // plot in the app language (TMDB) wins
        art = await artTask
        loading = false
        prewarm()

        // Secondary sections load after the page is usable.
        async let credits = TMDB.credits(vod)
        async let trailerList = TMDB.trailerList(vod, info: info,
                                                 server: info.str("youtube_trailer").isEmpty ? info.str("trailer") : info.str("youtube_trailer"))
        async let col = TMDB.collection(vod)
        if vod.isSeries { await loadSeasonArt() }
        cast = await credits
        trailers = await trailerList.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        if let c = await col {
            let movies = model.movies
            let selfId = vod.id
            let found = await Task.detached(priority: .utility) {
                c.parts.compactMap { TMDB.match($0.title, year: $0.year, in: movies) }.filter { $0.id != selfId }
            }.value
            collectionName = c.name
            collection = found
        }
        let pool = vod.isSeries ? model.seriesList : model.movies
        let cat = vod.categoryId, selfId = vod.id
        related = await Task.detached(priority: .utility) {
            Array(pool.lazy.filter { $0.categoryId == cat && $0.id != selfId }.prefix(20))
        }.value
    }

    private func apply(_ info: [String: Any]) {
        guard !info.isEmpty else { return }
        extra = DetailsExtra(info)
        let p = info.str("plot").isEmpty ? info.str("description") : info.str("plot")
        if !p.isEmpty { plot = p }
        let rel = vod.isSeries ? info.str("releaseDate") : info.str("releasedate")
        if rel.count >= 4 { year = String(rel.prefix(4)) }
        let g = info.str("genre").components(separatedBy: CharacterSet(charactersIn: ",/"))
            .map { $0.trimmed }.filter { !$0.isEmpty }.prefix(2).joined(separator: " · ")
        if !g.isEmpty { genres = g }
        if let r = Double(info.str("rating")), r > 0 { rating = String(format: "%.1f", r > 10 ? r / 10 : r) }
        runtime = Self.runtime(info.str("duration"))
    }

    private func loadSeasonArt() async {
        guard vod.isSeries else { return }
        let s = season
        let a = await TMDB.season(vod, s)
        if s == season { episodeArt = a }
    }

    /// Fast start: warm the parallel-range stream for what Play would start.
    private func prewarm() {
        if vod.isSeries {
            let all = allEpisodes
            let q = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: all)
            if let e = PlaybackLauncher.resumeEpisode(series: vod, all: all)?.episode,
               let i = q.index(of: "ep:\(e.id)"), let r = q.request(i) {
                ParallelStream.prewarm(r.url)
            }
        } else if let r = PlaybackLauncher.movieRequest(vod) {
            ParallelStream.prewarm(r.url)
        }
    }

    /// "01:52:00" → "1h 52m".
    static func runtime(_ d: String) -> String {
        let p = d.split(separator: ":").compactMap { Int($0) }
        guard p.count >= 2 else { return "" }
        let h = p.count == 3 ? p[0] : 0, m = p.count == 3 ? p[1] : p[0]
        guard h > 0 || m > 0 else { return "" }
        return Duration.seconds(h * 3600 + m * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
