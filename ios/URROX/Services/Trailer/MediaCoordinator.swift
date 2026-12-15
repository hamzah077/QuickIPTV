import SwiftUI
import Observation

/// Single owner of "what may make sound right now": at most one trailer, never while the main player
/// is open or the app is in the background, and only when the user enabled hero trailers.
@MainActor @Observable
final class MediaCoordinator {
    static let shared = MediaCoordinator()

    /// The one trailer allowed to play (owner token = hero page / detail page id).
    private(set) var activeOwner: String?
    /// Hero/detail trailers start muted; the mute button applies to every trailer until relaunch.
    var trailerMuted = true
    var appActive = true
    var heroTrailersEnabled: Bool = UserDefaults.standard.object(forKey: "heroTrailer") as? Bool ?? true {
        didSet { UserDefaults.standard.set(heroTrailersEnabled, forKey: "heroTrailer"); if !heroTrailersEnabled { activeOwner = nil } }
    }

    var playerOpen: Bool { PlayerController.shared.req != nil && (PlayerController.shared.fullscreen || PiP.shared.active) }

    func mayPlay(_ owner: String) -> Bool {
        heroTrailersEnabled && appActive && !playerOpen && activeOwner == owner
    }
    /// Claims the trailer slot (previous owner's trailer stops).
    func claim(_ owner: String) { if heroTrailersEnabled { activeOwner = owner } }
    func release(_ owner: String) { if activeOwner == owner { activeOwner = nil } }
    func stopTrailers() { activeOwner = nil }
}
