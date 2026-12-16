import SwiftUI
import Observation
import WebKit

/// Single owner of "what may make sound right now": at most one teaser, never while the main player
/// is open or the app is in the background, and only when the user enabled hero teasers.
@MainActor @Observable
final class MediaCoordinator {
    static let shared = MediaCoordinator()

    /// The one teaser allowed to play (owner token = hero / detail page).
    private(set) var activeOwner: String?
    /// A teaser is actually on screen and playing (drives the mute / captions buttons in the toolbar).
    var teaserPlaying = false
    /// Teasers start muted; the choice is remembered (legacy HeroSound behaviour, now persisted).
    var trailerMuted: Bool = UserDefaults.standard.object(forKey: "heroMuted") as? Bool ?? true {
        didSet { UserDefaults.standard.set(trailerMuted, forKey: "heroMuted") }
    }
    /// Teaser captions (legacy `heroCC`, on by default; Arabic preferred).
    var captionsOn: Bool = UserDefaults.standard.object(forKey: "heroCC") as? Bool ?? true {
        didSet { UserDefaults.standard.set(captionsOn, forKey: "heroCC") }
    }
    var appActive = true
    var heroTrailersEnabled: Bool = UserDefaults.standard.object(forKey: "heroTrailer") as? Bool ?? true {
        didSet { UserDefaults.standard.set(heroTrailersEnabled, forKey: "heroTrailer"); if !heroTrailersEnabled { stopTrailers() } }
    }

    var playerOpen: Bool { PlayerController.shared.req != nil && (PlayerController.shared.fullscreen || PiP.shared.active || PlayerController.shared.inlineHost) }

    func mayPlay(_ owner: String) -> Bool {
        heroTrailersEnabled && appActive && !playerOpen && activeOwner == owner
    }
    /// Claims the teaser slot (the previous owner's teaser stops).
    func claim(_ owner: String) { if heroTrailersEnabled { activeOwner = owner; teaserPlaying = false } }
    func release(_ owner: String) { if activeOwner == owner { activeOwner = nil; teaserPlaying = false } }
    func stopTrailers() { activeOwner = nil; teaserPlaying = false }

    // MARK: Teaser candidates (legacy trailerFor + TMDB.trailerList: official teaser → official trailer → others → server trailer)

    @ObservationIgnored private var candidates: [String: [String]] = [:]
    /// Videos YouTube refused to embed (or that failed) this session — never retried.
    @ObservationIgnored private(set) var failed: Set<String> = []

    func markFailed(_ id: String) { failed.insert(id) }

    func teaserCandidates(_ v: Vod) async -> [String] {
        let k = (v.isSeries ? "series:" : "movie:") + v.id
        if let c = candidates[k] { return c.filter { !failed.contains($0) } }
        var list = await TMDB.trailers(v, teaserFirst: true)
        if list.isEmpty, let api = AppModel.shared.api {
            // No TMDB video: the server's own trailer field, if any.
            var info: [String: Any]?
            if v.isSeries { info = (try? await api.seriesInfo(v.id))?.info } else { info = try? await api.vodInfo(v.id) }
            let raw = info.map { $0.str("youtube_trailer").isEmpty ? $0.str("trailer") : $0.str("youtube_trailer") } ?? ""
            list = await TMDB.trailerList(v, info: info, server: raw, teaserFirst: true).split(separator: ",").map(String.init).filter { !$0.isEmpty }
        }
        candidates[k] = list
        return list.filter { !failed.contains($0) }
    }

    /// Warm the web engine and YouTube's IFrame API script once, so the first teaser starts sooner (legacy HeroTrailer.prewarm).
    @ObservationIgnored private var warm: WKWebView?
    func prewarm() {
        guard warm == nil else { return }
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        w.loadHTMLString("<html><head><script src=\"https://www.youtube.com/iframe_api\"></script></head><body></body></html>",
                         baseURL: URL(string: "https://urrox.app/"))
        warm = w
    }
}
