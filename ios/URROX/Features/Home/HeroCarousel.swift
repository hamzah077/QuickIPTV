import SwiftUI

// 0.5s: one title fills the top of the screen — key art slowly drifting closer, its logo, a white Play button.
// Restores the legacy URROX cinematic hero (ParallaxPoster + HeroShade/PadSideShade/TitleBlur + teaser flow) in the new
// architecture. Teasers use YouTube's IFrame API only where the hero is a true 16:9 frame (iPad), so the video fills it
// at its native size — no cropping, no hidden YouTube UI. On iPhone the artwork + Ken Burns carries the hero.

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

/// Paged featured-content hero. Timing from the legacy app (measured in its code):
/// settle 0.3 s → load teaser candidates → reveal only once YouTube reports "playing" (0.6 s fade) → on end/failure
/// fade back to the art (0.4–0.5 s) and advance; without a teaser, rotate every 7 s. Ken Burns: ×1.1 over 9 s.
struct HeroCarousel: View {
    let items: [Vod]
    let height: CGFloat

    @Environment(\.metrics) private var m
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: String?
    @State private var interacting = false
    @State private var visible = false
    @State private var scrolledAway = false
    @State private var art: [String: HeroArt] = [:]
    @State private var teaser: String?          // video on screen for `current`
    @State private var teaserFor: String?       // which item it belongs to (stale callbacks are ignored)
    @State private var teaserPlaying = false
    @State private var owner = "hero." + UUID().uuidString
    private let media = MediaCoordinator.shared

    private var index: Int { items.firstIndex { $0.id == current } ?? 0 }
    private var portrait: Bool { m.width < m.height && !m.isWide }
    /// Teasers only where this hero is a true 16:9 frame: the video then fills it at native size (no crop, no bars).
    private var fitsTeaser: Bool { m.isWide && abs(m.width / max(height, 1) - 16.0 / 9.0) < 0.06 }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { v in
                        let isCurrent = v.id == current
                        HeroPage(vod: v,
                                 art: art[v.id] ?? HeroArt.cached(v),
                                 height: height,
                                 portrait: portrait,
                                 isCurrent: isCurrent,
                                 teaserID: isCurrent && teaserFor == v.id && media.mayPlay(owner) && !scrolledAway ? teaser : nil,
                                 teaserPlaying: isCurrent && teaserPlaying,
                                 onTeaserPlaying: { id in
                                     guard id == teaser, teaserFor == current else { return }
                                     withAnimation(reduceMotion ? nil : .smooth(duration: 0.6)) { teaserPlaying = true }
                                     media.teaserPlaying = true
                                 },
                                 onTeaserEnd: { id in if id == teaser { endTeaser(advance: true) } },
                                 onTeaserError: { id in if id == teaser { media.markFailed(id); Task { await nextCandidate(after: id) } } })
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
                PageDots(count: items.count, index: index).padding(.bottom, 12)
            }
        }
        .frame(height: height)
        // Pull down at the top: the art grows from its bottom edge to fill the gap (legacy, no extra state).
        .visualEffect { c, p in
            let y = p.frame(in: .global).minY
            return c.scaleEffect(y > 0 ? 1 + y / max(height, 1) : 1, anchor: .bottom)
        }
        // Scrolled more than half of the hero away: the teaser stops (sound included), rotation pauses.
        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < height * 0.5 } action: { away in
            guard away != scrolledAway else { return }
            scrolledAway = away
            if away { endTeaser(advance: false) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: go(index + 1)
            case .decrement: go(index - 1)
            @unknown default: break
            }
        }
        .onAppear {
            visible = true
            if current == nil { current = items.first?.id }
            if fitsTeaser { media.prewarm() }
        }
        .onDisappear { visible = false; endTeaser(advance: false) }
        .onChange(of: items.map(\.id)) { _, ids in if current == nil || !ids.contains(current!) { current = ids.first } }
        .task(id: "\(current ?? "")|\(visible)|\(phase == .active)|\(media.heroTrailersEnabled)|\(scrolledAway)|\(fitsTeaser)") { await settle() }
        .onChange(of: media.playerOpen) { _, open in if open { endTeaser(advance: false) } }
    }

    private func go(_ i: Int) {
        guard !items.isEmpty else { return }
        let n = (i + items.count) % items.count
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { current = items[n].id }
    }

    private func endTeaser(advance: Bool) {
        media.release(owner)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { teaserPlaying = false }
        teaser = nil; teaserFor = nil
        if advance, !interacting, !scrolledAway, items.count > 1 { go(index + 1) }
    }

    /// Settle, then the teaser (iPad 16:9 hero), else rotate after 7 s.
    private func settle() async {
        endTeaser(advance: false)
        guard visible, phase == .active, !scrolledAway, !items.isEmpty else { return }
        let i = index
        // Art for this page and its neighbours (no visible image swaps when paging).
        for j in [i, i + 1, i - 1] where items.indices.contains(j) {
            let v = items[j]
            if art[v.id]?.backdrop == nil {
                let a = await HeroArt.load(v)
                guard !Task.isCancelled else { return }
                art[v.id] = a
            }
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        if fitsTeaser, media.heroTrailersEnabled, !media.playerOpen, let v = items[safe: i] {
            // Prepare the next page's candidates in the background too.
            if let n = items[safe: (i + 1) % items.count] { Task { _ = await media.teaserCandidates(n) } }
            if let id = await media.teaserCandidates(v).first, !Task.isCancelled, current == v.id {
                media.claim(owner)
                teaserFor = v.id
                teaser = id
                return                                   // rotation resumes when the teaser ends or fails
            }
        }
        guard items.count > 1, !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(7))
        guard !Task.isCancelled, !interacting else { return }
        go(i + 1)
    }

    /// A candidate couldn't be embedded: try the next permitted one, else fall back to art + rotation.
    private func nextCandidate(after id: String) async {
        guard let v = items[safe: index], teaserFor == v.id else { return }
        let rest = await media.teaserCandidates(v)
        if let next = rest.first(where: { $0 != id }) {
            teaserPlaying = false
            teaser = next
        } else {
            endTeaser(advance: false)
            guard items.count > 1, !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(7))
            if !interacting { go(index + 1) }
        }
    }
}

private struct HeroPage: View {
    let vod: Vod
    let art: HeroArt
    let height: CGFloat
    let portrait: Bool
    let isCurrent: Bool
    let teaserID: String?
    let teaserPlaying: Bool
    var onTeaserPlaying: (String) -> Void
    var onTeaserEnd: (String) -> Void
    var onTeaserError: (String) -> Void

    @Environment(\.metrics) private var m
    @Environment(\.zoomNamespace) private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @State private var zoom = false
    private let media = MediaCoordinator.shared

    private var favKey: String { (vod.isSeries ? "series:" : "movie:") + vod.id }
    private var artURL: String {
        portrait ? (art.poster ?? art.backdrop ?? vod.icon) : (art.backdrop ?? art.poster ?? vod.icon)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            NavigationLink(value: Route.vod(vod, origin: "hero")) {
                ZStack {
                    // 1 · artwork with Ken Burns (×1.1 over 9 s while this page is shown)
                    Artwork(url: artURL, displayWidth: m.width)
                        .frame(width: m.width, height: height)
                        .scaleEffect(zoom ? 1.1 : 1)
                    // 2 · teaser, revealed only once it is really playing, exactly the hero's 16:9 frame
                    if let id = teaserID {
                        YouTubeTrailerView(videoID: id, muted: media.trailerMuted, captions: media.captionsOn,
                                           onPlaying: { onTeaserPlaying(id) }, onEnded: { onTeaserEnd(id) }, onError: { onTeaserError(id) })
                            .id(id)
                            .frame(width: m.width, height: height)
                            .opacity(teaserPlaying ? 1 : 0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: m.width, height: height)
                .clipped()
                // Scrolling down: the art moves at half speed and dims (legacy parallaxScroll).
                .visualEffect { c, p in
                    let up = min(0, p.frame(in: .global).minY)
                    return c.offset(y: -up * 0.5).brightness(max(-0.35, up / max(height, 1) * 0.35))
                }
                .zoomSource("hero" + vod.id, ns)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Details: \(VodMeta.cleanTitle(vod.name))"))

            // 3 · shading (iPhone: bottom shade + soft blur under the title; iPad: side shade toward the title)
            HeroShading(isWide: m.isWide, teaser: teaserPlaying)
                .allowsHitTesting(false)

            // 4–8 · logo, metadata, buttons — never move when the teaser starts
            info
                .padding(.horizontal, m.margin)
                .padding(.bottom, 40)
                .frame(maxWidth: m.isWide ? 560 : .infinity, alignment: .leading)
                .environment(\.colorScheme, .dark)
        }
        .frame(width: m.width, height: height)
        .clipped()
        .onChange(of: isCurrent, initial: true) { _, on in
            zoom = false
            guard on, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 9)) { zoom = true }
        }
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

/// Legacy HeroShade / TitleBlur / PadSideShade, re-expressed:
/// • iPhone: light top shade for the status bar, art clear to ~55 %, then a soft real blur + shade into the page.
///   While a teaser plays the lower part turns dark grey (#1C1C1E) instead of black (1.2 s cross-fade).
/// • iPad: the title side darkens and fades toward the other side; during a teaser that side turns grey with a light blur.
private struct HeroShading: View {
    let isWide: Bool
    let teaser: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    static let teaserGray = Color(red: 0.11, green: 0.11, blue: 0.118)

    var body: some View {
        ZStack {
            if isWide {
                LinearGradient(stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .black.opacity(0.55), location: 0.3),
                                       .init(color: .black.opacity(0.2), location: 0.5), .init(color: .clear, location: 0.66)],
                               startPoint: .leading, endPoint: .trailing)
                    .opacity(teaser ? 0 : 1)
                ZStack {
                    if !reduceTransparency { Rectangle().fill(.ultraThinMaterial) }
                    LinearGradient(colors: [Self.teaserGray.opacity(0.6), Self.teaserGray.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.3), .init(color: .clear, location: 0.55)],
                                     startPoint: .leading, endPoint: .trailing))
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black, location: 0.6)], startPoint: .top, endPoint: .bottom))
                .opacity(teaser ? 1 : 0)
                .flipsForRightToLeftLayoutDirection(true)
                // bottom edge melts into the page
                LinearGradient(stops: [.init(color: .clear, location: 0.8), .init(color: Palette.canvas, location: 1)], startPoint: .top, endPoint: .bottom)
            } else {
                if !reduceTransparency {
                    Rectangle().fill(.ultraThinMaterial)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black, location: 0.74)], startPoint: .top, endPoint: .bottom))
                }
                LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.15),
                                       .init(color: .clear, location: 0.55), .init(color: Palette.canvas.opacity(0.65), location: 0.82),
                                       .init(color: Palette.canvas, location: 1)], startPoint: .top, endPoint: .bottom)
                    .opacity(teaser ? 0 : 1)
                LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.15),
                                       .init(color: Self.teaserGray.opacity(0), location: 0.5), .init(color: Self.teaserGray.opacity(0.85), location: 0.72),
                                       .init(color: Self.teaserGray, location: 0.9)], startPoint: .top, endPoint: .bottom)
                    .opacity(teaser ? 1 : 0)
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 1.2), value: teaser)
        .accessibilityHidden(true)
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

/// Teaser mute + captions buttons for the screen's toolbar (shown only while a teaser plays).
struct TeaserToolbarControls: View {
    private let media = MediaCoordinator.shared
    var body: some View {
        if media.teaserPlaying {
            HStack(spacing: 8) {
                Button { media.captionsOn.toggle() } label: {
                    Image(systemName: media.captionsOn ? "captions.bubble.fill" : "captions.bubble")
                }
                .accessibilityLabel(media.captionsOn ? Text("Hide Captions") : Text("Show Captions"))
                Button { media.trailerMuted.toggle() } label: {
                    Image(systemName: media.trailerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(media.trailerMuted ? Text("Unmute") : Text("Mute"))
                .accessibilityIdentifier("teaser.mute")
            }
        }
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? { (self?.isEmpty ?? true) ? nil : self }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
