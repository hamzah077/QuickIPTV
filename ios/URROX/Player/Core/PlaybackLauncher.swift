import SwiftUI

/// Builds play requests from library items and opens the full-screen player.
/// Resume points, the series "frontier" (furthest watched episode) and next-episode queue rules are the legacy rules.
@MainActor
enum PlaybackLauncher {
    static func movieRequest(_ vod: Vod) -> PlayRequest? {
        guard let api = AppModel.shared.api, let u = api.vodURL(vod.id, ext: vod.ext.isEmpty ? "mp4" : vod.ext) else { return nil }
        return PlayRequest(url: u, key: "movie:\(vod.id)", title: vod.name, sub: "", type: "movie", image: vod.icon,
                           start: AppModel.shared.resumePoint("movie:\(vod.id)"))
    }

    static func playMovie(_ vod: Vod) {
        guard let r = movieRequest(vod) else { return }
        let pc = PlayerController.shared
        pc.queue = nil
        pc.play(r)
        present()
    }

    /// Episode to start with: the one after the furthest *finished* episode, else the furthest one, else the first.
    static func resumeEpisode(series vod: Vod, all: [Episode]) -> (episode: Episode, isNext: Bool)? {
        guard !all.isEmpty else { return nil }
        guard let f = AppModel.shared.seriesFrontier(vod.id),
              let i = all.firstIndex(where: { "ep:\($0.id)" == f.key }) else { return (all[0], false) }
        if f.finished, i + 1 < all.count { return (all[i + 1], true) }
        return (all[i], false)
    }

    static func playEpisode(_ e: Episode, series vod: Vod, all: [Episode]) {
        let q = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: all)
        guard let i = q.index(of: "ep:\(e.id)"), let r = q.request(i) else { return }
        let pc = PlayerController.shared
        pc.queue = q
        pc.play(r)
        present()
    }

    /// Continue Watching: plays straight away (movie, or the saved episode URL while episodes load for "Next Episode").
    static func resume(_ h: HistoryItem) {
        let model = AppModel.shared, pc = PlayerController.shared
        guard let api = model.api else { return }
        let vod = vod(for: h)
        if !vod.isSeries { playMovie(vod); return }
        if !h.finished, let u = URL(string: h.url), !h.url.isEmpty {
            let r = PlayRequest(url: u, key: h.key, title: h.title, sub: h.sub, type: "episode", image: h.image,
                                seriesId: h.seriesId, season: h.season, epNum: h.epNum, start: model.resumePoint(h.key))
            pc.queue = nil
            pc.play(r)
            present()
            Task {
                guard let s = try? await api.seriesInfo(vod.id), pc.req?.key == h.key else { return }
                pc.queue = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: s.seasons.keys.sorted().flatMap { s.seasons[$0] ?? [] })
            }
            return
        }
        Task {
            guard let s = try? await api.seriesInfo(vod.id) else { AppRouter.shared.push(.vod(vod)); return }
            let all = s.seasons.keys.sorted().flatMap { s.seasons[$0] ?? [] }
            guard let pick = resumeEpisode(series: vod, all: all) else { AppRouter.shared.push(.vod(vod)); return }
            playEpisode(pick.episode, series: vod, all: all)
        }
    }

    /// Series from a hero / context menu: loads episodes, then resumes where the user is.
    static func playSeries(_ vod: Vod) {
        guard let api = AppModel.shared.api else { return }
        Task {
            guard let s = try? await api.seriesInfo(vod.id) else { AppRouter.shared.push(.vod(vod)); return }
            let all = s.seasons.keys.sorted().flatMap { s.seasons[$0] ?? [] }
            guard let pick = resumeEpisode(series: vod, all: all) else { AppRouter.shared.push(.vod(vod)); return }
            playEpisode(pick.episode, series: vod, all: all)
        }
    }

    static func play(_ vod: Vod) { vod.isSeries ? playSeries(vod) : playMovie(vod) }

    static func playChannel(_ ch: Channel, in list: [Channel]) {
        guard let api = AppModel.shared.api, let u = api.liveURL(ch.id) else { return }
        let pc = PlayerController.shared
        pc.queue = nil
        pc.channels = list
        pc.play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.displayName, sub: "", type: "live", image: ch.icon))
        present()
    }

    /// Library item for a history entry (series → series id; movie → id from "movie:<id>").
    static func vod(for h: HistoryItem) -> Vod {
        h.type == "episode"
            ? Vod(id: h.seriesId, name: h.title, icon: h.image, categoryId: "", ext: "", rating: "", isSeries: true, added: 0)
            : Vod(id: String(h.key.dropFirst(6)), name: h.title, icon: h.image, categoryId: "",
                  ext: (h.url as NSString).pathExtension, rating: "", isSeries: false, added: 0)
    }

    /// iPad detail page that plays inline (its key: "movie:<id>" / "series:<id>"), set while that page is visible.
    static var inlineContext: String?

    /// Shows the player: inline on an iPad detail page when that page started it, otherwise full screen.
    /// Trailers stop immediately either way.
    static func present() {
        MediaCoordinator.shared.stopTrailers()
        AppRouter.shared.showsProfile = false          // the player must not open underneath the profile sheet
        let pc = PlayerController.shared
        if let ctx = inlineContext, let r = pc.req, matches(r, ctx) {
            pc.inlineHost = true
            pc.fullscreen = false
        } else {
            pc.inlineHost = false
            pc.fullscreen = true
        }
    }

    static func matches(_ r: PlayRequest, _ ctx: String) -> Bool {
        r.key == ctx || (r.type == "episode" && "series:\(r.seriesId)" == ctx)
    }
}
