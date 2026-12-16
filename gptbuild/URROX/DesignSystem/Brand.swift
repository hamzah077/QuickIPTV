import SwiftUI

enum Brand {
    static let accent = Color(hue: 352.0 / 360, saturation: 0.84, brightness: 0.96)
    static let corner: CGFloat = 12
    static let motion = Animation.smooth(duration: 0.32)
}

struct CinemaArt: View {
    let source: String
    var mode: ContentMode = .fill
    var body: some View {
        GeometryReader { g in
            CachedImage(url: source, size: g.size, contentMode: mode, placeholder: mode == .fill)
                .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct PosterTile: View {
    let vod: Vod
    var width: CGFloat = 120
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CinemaArt(source: TMDB.cachedPoster(vod) ?? vod.icon)
                .frame(width: width, height: width * 1.5)
                .clipShape(.rect(cornerRadius: Brand.corner))
            Text(vod.name).font(.caption.weight(.medium)).lineLimit(2)
                .frame(width: width, alignment: .leading)
        }
    }
}

struct GlassAction: View {
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
