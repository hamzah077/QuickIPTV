import SwiftUI

/// Type scale. Everything is built on system text styles so Dynamic Type works everywhere.
enum TypeScale {
    /// Shelf / section titles ("Continue Watching").
    static let shelfTitle = Font.title3.weight(.bold)
    /// Large hero title fallback when no TMDB logo exists.
    static let heroTitle = Font.system(.largeTitle, design: .default).weight(.heavy)
    /// Detail page title fallback.
    static let detailTitle = Font.title.weight(.bold)
    /// Poster title under artwork.
    static let lockupTitle = Font.footnote.weight(.medium)
    /// Poster meta (year · genre).
    static let lockupMeta = Font.caption2
    /// Metadata rows (2024 · Drama · 1h 52m).
    static let meta = Font.subheadline.weight(.medium)
    /// Small capsule badges (LIVE, 4K, HD).
    static let badge = Font.caption2.weight(.bold)
}

extension View {
    /// Readable white text over artwork in both appearances.
    func onArtwork() -> some View { foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 6, y: 1) }
}
