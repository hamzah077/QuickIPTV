import SwiftUI

// 0.5s: one film fills the top of the screen — key art, its title logo, a white Play button. Everything else waits below.

/// TMDB art for a hero/detail item (backdrop, transparent title logo, high-res poster).
struct HeroArt: Equatable {
    var backdrop: String?
    var logo: String?
    var poster: String?

    @MainActor static func cached(_ v: Vod) -> HeroArt {
        HeroArt(backdrop: TMDB.cachedBackdrop(v).nonEmpty, logo: TMDB.cachedLogo(v).nonEmpty, poster: TMDB.cachedPoster(v).nonEmpty)
    }
    static func load(_ v: Vod) async -> HeroArt {
        async let b = TMDB.backdrop(v)
        async let l = TMDB.logo(v)
        async let p = TMDB.poster(v)
        return await HeroArt(backdrop: b.nonEmpty, logo: l.nonEmpty, poster: p.nonEmpty)
    }
}

/// Cinematic, paged featured-content hero: auto-rotates (paused while touched, playing a trailer, or under
/// Reduce Motion), and after ~2.5 s on a page plays a muted YouTube teaser over the art.
struct HeroCarousel: View {
    let items: [Vod]
    let height: CGFloat
    var stretch: CGFloat = 0

    @Environment(\.metrics) private var m
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: String?
    @State private var interacting = false
    @State private var visible = false
    @State private var art: [String: HeroArt] = [:]
    @State private var trailerID: String?
    @State private var trailerPlaying = false
    private let media = MediaCoordinator.shared
    @State private var owner = "hero." + UUID().uuidString

    private var index: Int { items.firstIndex { $0.id == current } ?? 0 }
    private var portrait: Bool { m.width < m.height && !m.isWide }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { v in
                        HeroPage(vod: v,
                                 art: art[v.id] ?? HeroArt.cached(v),
                                 height: height + stretch,
                                 portrait: portrait,
                                 trailerID: v.id == current && media.mayPlay(owner) ? trailerID : nil,
                                 trailerPlaying: v.id == current && trailerPlaying,
                                 onTrailerPlaying: { withAnimation(.easeInOut(duration: 0.8)) { trailerPlaying = true } },
                                 onTrailerEnd: { endTrailer(advance: true) })
                            .containerRelativeFrame(.horizontal)
                            .id(v.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
            .onScrollPhaseChange { _, p in interacting = p != .idle }

            if items.count > 1 {
                PageDots(count: items.count, index: index)
                    .padding(.bottom, 12)
            }
        }
        .frame(height: height + stretch)
        .offset(y: -stretch)
        .padding(.bottom, -stretch)
        .overlay(alignment: .topTrailing) {
            if trailerPlaying {
                GlassIconButton(systemImage: media.trailerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                label: media.trailerMuted ? "Unmute" : "Mute") { media.trailerMuted.toggle() }
                    .padding(.trailing, m.margin)
                    .safeAreaPadding(.top, 52)
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: go(index + 1)
            case .decrement: go(index - 1)
            @unknown default: break
            }
        }
        .onAppear { visible = true; if current == nil { current = items.first?.id } }
        .onDisappear { visible = false; endTrailer(advance: false) }
        .onChange(of: items.map(\.id)) { _, ids in if current == nil || !ids.contains(current!) { current = ids.first } }
        .task(id: "\(current ?? "")|\(visible)|\(phase == .active)|\(media.heroTrailersEnabled)") { await settle() }
        .onChange(of: media.playerOpen) { _, open in if open { endTrailer(advance: false) } }
    }

    private func go(_ i: Int) {
        guard !items.isEmpty else { return }
        let n = (i + items.count) % items.count
        withAnimation(reduceMotion ? nil : Motion.hero) { current = items[n].id }
    }

    private func endTrailer(advance: Bool) {
        media.release(owner)
        withAnimation(.easeInOut(duration: 0.5)) { trailerPlaying = false }
        trailerID = nil
        if advance, !interacting, !reduceMotion { go(index + 1) }
    }

    /// Load art for this page and its neighbours, then after 2.5 s try a teaser; otherwise rotate after a pause.
    private func settle() async {
        endTrailer(advance: false)
        guard visible, phase == .active, !items.isEmpty else { return }
        let i = index
        for j in [i, i + 1, i - 1] where items.indices.contains(j) {
            let v = items[j]
            if art[v.id] == nil || art[v.id]?.backdrop == nil {
                let a = await HeroArt.load(v)
                guard !Task.isCancelled else { return }
                art[v.id] = a
            }
        }
        try? await Task.sleep(for: .seconds(2.5))
        guard !Task.isCancelled else { return }
        if media.heroTrailersEnabled, !media.playerOpen, let v = items[safe: i],
           let id = await TMDB.trailers(v, teaserFirst: true).first, !Task.isCancelled {
            media.claim(owner)
            trailerID = id
            return                                   // rotation resumes when the trailer ends
        }
        guard !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(6))
        guard !Task.isCancelled, !interacting else { return }
        go(i + 1)
    }
}

private struct HeroPage: View {
    let vod: Vod
    let art: HeroArt
    let height: CGFloat
    let portrait: Bool
    let trailerID: String?
    let trailerPlaying: Bool
    var onTrailerPlaying: () -> Void
    var onTrailerEnd: () -> Void

    @Environment(\.metrics) private var m
    @Environment(\.zoomNamespace) private var ns
    @Environment(AppModel.self) private var model
    private let media = MediaCoordinator.shared

    private var favKey: String { (vod.isSeries ? "series:" : "movie:") + vod.id }
    private var artURL: String {
        portrait ? (art.poster ?? art.backdrop ?? vod.icon) : (art.backdrop ?? art.poster ?? vod.icon)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: Route.vod(vod, origin: "hero")) {
                Artwork(url: artURL, displayWidth: m.width)
                    .frame(width: m.width, height: height)
                    .overlay {
                        if let trailerID {
                            ZStack {
                                Color.black.opacity(trailerPlaying ? 0.55 : 0)
                                YouTubeTrailerView(videoID: trailerID, muted: media.trailerMuted,
                                                   onPlaying: onTrailerPlaying, onEnded: onTrailerEnd, onError: onTrailerEnd)
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                    .frame(width: m.width)
                                    .offset(y: portrait ? -height * 0.12 : 0)
                            }
                            .opacity(trailerPlaying ? 1 : 0)
                            .allowsHitTesting(false)
                        }
                    }
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .zoomSource("hero" + vod.id, ns)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Details: \(VodMeta.cleanTitle(vod.name))"))

            LinearGradient(colors: [.clear, .black.opacity(0.25), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .frame(height: height * 0.5)
                .padding(.bottom, height * 0.08)
                .allowsHitTesting(false)

            info
                .padding(.horizontal, m.margin)
                .padding(.bottom, 40)
                .frame(maxWidth: m.isWide ? 560 : .infinity, alignment: .leading)
                .environment(\.colorScheme, .dark)
        }
        .frame(width: m.width, height: height)
        .clipped()
    }

    private var info: some View {
        VStack(alignment: m.isWide ? .leading : .center, spacing: 14) {
            Group {
                if let logo = art.logo {
                    Artwork(url: logo, displayWidth: m.width * 0.7, contentMode: .fit, showsPlaceholder: false)
                        .frame(maxWidth: m.isWide ? 380 : m.width * 0.72, maxHeight: m.isWide ? 130 : 96)
                        .accessibilityLabel(Text(VodMeta.cleanTitle(vod.name)))
                } else {
                    Text(VodMeta.cleanTitle(vod.name))
                        .font(TypeScale.heroTitle)
                        .lineLimit(2).minimumScaleFactor(0.6)
                        .multilineTextAlignment(m.isWide ? .leading : .center)
                        .onArtwork()
                }
            }
            .frame(maxWidth: .infinity, alignment: m.isWide ? .leading : .center)

            Text(metaLine)
                .font(TypeScale.meta)
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: m.isWide ? .leading : .center)

            HStack(spacing: 12) {
                PrimaryPlayButton(title: playTitle) { PlaybackLauncher.play(vod) }
                    .accessibilityIdentifier("hero.play")
                    .frame(maxWidth: m.isWide ? 220 : 240)
                GlassIconButton(systemImage: model.isFav(favKey) ? "checkmark" : "plus",
                                label: model.isFav(favKey) ? "Remove from Favorites" : "Add to Favorites",
                                size: 50) { model.toggleFav(favKey) }
                    .sensoryFeedback(.success, trigger: model.isFav(favKey))
            }
            .frame(maxWidth: .infinity, alignment: m.isWide ? .leading : .center)
        }
    }

    private var playTitle: String {
        if vod.isSeries { return model.seriesFrontier(vod.id) == nil ? String(localized: "Play") : String(localized: "Resume") }
        return model.resumePoint("movie:\(vod.id)") > 0 ? String(localized: "Resume") : String(localized: "Play")
    }
    private var metaLine: String {
        [vod.isSeries ? String(localized: "TV Show") : String(localized: "Movie"),
         vod.genre?.components(separatedBy: CharacterSet(charactersIn: ",/")).first?.trimmed,
         VodMeta.year(vod.name),
         VodMeta.rating(vod).map { "★ \($0)" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct PageDots: View {
    let count: Int
    let index: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(.white.opacity(i == index ? 0.95 : 0.4))
                    .frame(width: i == index ? 18 : 6, height: 6)
            }
        }
        .animation(Motion.snappy, value: index)
        .accessibilityHidden(true)
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? { (self?.isEmpty ?? true) ? nil : self }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
