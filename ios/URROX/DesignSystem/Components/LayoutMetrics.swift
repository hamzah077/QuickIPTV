import SwiftUI

/// Sizes that adapt to the *available width* of the window (iPhone, iPad, Split View, Stage Manager),
/// not to the device idiom. Injected once at the root and read by lockups and shelves.
struct LayoutMetrics: Equatable, Sendable {
    var width: CGFloat
    var height: CGFloat

    /// Wide enough for the iPad-style layout (sidebar, larger hero, more columns).
    var isWide: Bool { width >= 700 }
    var margin: CGFloat { width < 500 ? 20 : (width < 1000 ? 32 : 48) }
    var shelfSpacing: CGFloat { width < 500 ? 12 : 18 }

    /// Poster width: ~3.6 posters per screen on iPhone (Apple TV ratio), more on iPad.
    var posterWidth: CGFloat {
        if width < 500 { return (width * 0.262).rounded() }
        let usable = width - margin * 2
        let count = max(5, (usable / 170).rounded())
        return ((usable - shelfSpacing * (count - 1) - 60) / count).rounded()
    }
    /// 16:9 cards (Continue Watching, episodes): ~1.6 per screen on iPhone.
    var wideWidth: CGFloat {
        if width < 500 { return (width * 0.625).rounded() }
        let usable = width - margin * 2
        let count = max(2, (usable / 360).rounded())
        return ((usable - shelfSpacing * (count - 1) - 80) / count).rounded()
    }
    /// Live channel cards.
    var channelWidth: CGFloat { width < 500 ? (width * 0.40).rounded() : min(240, (width - margin * 2) / 5) }
    /// Hero height: tall poster-like on iPhone portrait, cinematic 16:9-ish on wide windows.
    var heroHeight: CGFloat {
        // Wide windows (iPad): a true 16:9 cinematic hero, so a YouTube teaser fills it at its native size.
        if isWide { return min((width * 9 / 16).rounded(), height * 0.8) }
        if width > height { return height * 0.9 }          // iPhone landscape
        return min(width * 1.32, height * 0.70)
    }
    /// The hero is exactly 16:9 → a teaser can fill it edge to edge without cropping or letterboxing.
    var heroFitsTeaser: Bool { isWide && abs(width / max(heroHeight, 1) - 16.0 / 9.0) < 0.06 }

    /// Grid column minimum for full-category grids.
    var gridPosterMin: CGFloat { width < 500 ? 104 : 150 }

    static let fallback = LayoutMetrics(width: 393, height: 852)
}

extension EnvironmentValues {
    @Entry var metrics: LayoutMetrics = .fallback
}

extension View {
    /// Measures the window once at the root and publishes LayoutMetrics to the whole tree.
    func providesLayoutMetrics() -> some View { modifier(MetricsProvider()) }
}

private struct MetricsProvider: ViewModifier {
    @State private var metrics = LayoutMetrics.fallback
    func body(content: Content) -> some View {
        content
            .environment(\.metrics, metrics)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                let m = LayoutMetrics(width: size.width.rounded(), height: size.height.rounded())
                if m != metrics { metrics = m }
            }
    }
}
