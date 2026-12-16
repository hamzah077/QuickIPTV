import Foundation

/// Persist metadata and playback position only, never the credential-bearing stream URL.
struct ResumeEntry: Codable, Identifiable, Hashable {
    let key: String
    let title: String
    let subtitle: String
    let type: String
    let artwork: String
    let seriesID: String
    let season: Int
    let episode: Int
    let format: String
    let position: Double
    let duration: Double
    let updated: Date
    var id: String { key }
    var finished: Bool { duration > 60 && position >= duration - 60 }
    var progress: Double { duration > 0 ? max(0, min(1, position / duration)) : 0 }

    init(request: PlayRequest, position: Double, duration: Double) {
        key = request.key; title = request.title; subtitle = request.sub
        type = request.type; artwork = request.image; seriesID = request.seriesId
        season = request.season; episode = request.epNum
        format = request.url.pathExtension.isEmpty ? "mp4" : request.url.pathExtension
        self.position = position
        self.duration = duration.isFinite ? max(0, duration) : 0
        updated = Date()
    }

    init(legacy: HistoryItem, formatHint: String? = nil) {
        key = legacy.key; title = legacy.title; subtitle = legacy.sub; type = legacy.type
        artwork = legacy.image; seriesID = legacy.seriesId; season = legacy.season; episode = legacy.epNum
        let candidate = (formatHint ?? URL(string: legacy.url)?.pathExtension ?? "").lowercased()
        format = ["mp4", "mkv", "mov", "m4v", "avi", "webm", "ts"].contains(candidate) ? candidate : "mp4"
        position = legacy.pos.isFinite ? max(0, legacy.pos) : 0
        duration = legacy.dur.isFinite ? max(0, legacy.dur) : 0
        updated = legacy.ts
    }

    var legacy: HistoryItem {
        // Keep the cross-platform schema without embedding account credentials.
        // The original URL is reconstructed from content ID on this build.
        HistoryItem(key: key, type: type, title: title, sub: subtitle, image: artwork,
                    url: "", seriesId: seriesID, pos: position, dur: duration, ts: updated,
                    season: season, epNum: episode)
    }

    func request(using api: Xtream) -> PlayRequest? {
        guard let id = key.split(separator: ":", maxSplits: 1).last.map(String.init) else { return nil }
        let url: URL?
        if type == "episode" { url = api.episodeURL(id, ext: format) }
        else if type == "movie" { url = api.vodURL(id, ext: format) }
        else { return nil }
        guard let url else { return nil }
        return PlayRequest(url: url, key: key, title: title, sub: subtitle, type: type, image: artwork,
                           seriesId: seriesID, season: season, epNum: episode, start: finished ? 0 : position)
    }
}

extension LibraryStore {
    func movieRequest(_ vod: Vod) -> PlayRequest? {
        guard !vod.isSeries, let url = api?.vodURL(vod.id, ext: vod.ext) else { return nil }
        let key = "movie:" + vod.id
        return PlayRequest(url: url, key: key, title: vod.name, sub: "", type: "movie",
                           image: vod.icon, start: resumePoint(key))
    }
    func episodeRequest(_ episode: Episode, series: Vod) -> PlayRequest? {
        guard let url = api?.episodeURL(episode.id, ext: episode.ext) else { return nil }
        let key = "ep:" + episode.id
        return PlayRequest(url: url, key: key, title: series.name, sub: episode.title, type: "episode",
                           image: episode.image.isEmpty ? series.icon : episode.image, seriesId: series.id,
                           season: episode.season, epNum: episode.num, start: resumePoint(key))
    }
    func liveRequest(_ channel: Channel) -> PlayRequest? {
        guard let url = api?.liveURL(channel.id) else { return nil }
        return PlayRequest(url: url, key: "live:" + channel.id, title: channel.name, sub: "", type: "live", image: channel.icon)
    }
}
