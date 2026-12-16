import SwiftUI

// Home, Movies and Series in the ORIGINAL URROX look (legacy PhoneHomeTV, 0ee06e5), rebuilt on the new architecture
// with the current sizes (LayoutMetrics): a tall key-art hero that tints the page with the poster's colour, Ken Burns,
// soft blur under the title, a shade that melts into the page, kicker pill, title logo, white Play pill, page dots;
// then the original shelves. The teaser comes back on every page (see TEASER_RESTORATION.md for its placement).

enum TVHomeKind: Equatable { case all, movies, series }

struct TVHomeScreen: View {
    let kind: TVHomeKind
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @Environment(\.colorScheme) private var scheme
    @State private var tint: Color?
    @State private var scrolled = false
    @State private var heroImage = ""
    @State private var catRows: [HomeFeed.CategoryShelf] = []
    @State private var catChips: [Category] = []

    private var features: [TVFeature] { TVFeature.build(kind: kind, model: model) }
    /// Top safe-area inset of the key window (the hero and its header draw under the status bar).
    static var windowTopInset: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.keyWindow?.safeAreaInsets.top ?? 47
    }

    private var pageTitle: LocalizedStringKey { kind == .all ? "Home" : kind == .movies ? "Movies" : "Series" }

    var body: some View {
        let f = features
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < -30 } action: { v in
                        withAnimation(.smooth(duration: 0.4)) { scrolled = v }
                    }
                if f.isEmpty {
                    Rectangle().fill(Palette.placeholder).frame(height: m.heroHeight)
                        .overlay { if model.loading { ProgressView() } }
                } else {
                    TVHero(features: f, height: m.heroHeight, tint: tint, title: pageTitle, onImage: { heroImage = $0 })
                }
                if let e = model.error, model.movies.isEmpty {
                    InlineErrorBanner(message: e) { Task { await model.loadAll(force: true) } }
                        .padding(.horizontal, m.margin).padding(.top, 12)
                }
                Group {
                    if kind == .all { TVHomeShelves() } else { kindShelves }
                }
            }
            .padding(.bottom, 24)
            // iPhone: the page takes the poster's colour down to the end of the hero, then melts into the background.
            .background(alignment: .top) {
                if let t = tint, !m.isWide {
                    VStack(spacing: 0) {
                        t.frame(height: m.heroHeight + 400)
                        LinearGradient(colors: [t, Palette.canvas], startPoint: .top, endPoint: .bottom).frame(height: 460)
                    }
                    .offset(y: -400)
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.6), value: tint)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .background(Palette.canvas)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) { TopFade().opacity(scrolled ? 1 : 0) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(pageTitle)
        .refreshable { await model.loadAll(force: true) }
        .task(id: "\(heroImage)|\(scheme == .dark)") {
            guard !m.isWide, !heroImage.isEmpty else { if m.isWide { tint = nil }; return }
            tint = await PosterTint.color(url: heroImage, dark: scheme == .dark) ?? tint
        }
        .task(id: "\(kind)|\(model.movies.count)|\(model.seriesList.count)|\(model.movieCats.count)|\(model.seriesCats.count)") { await buildCats() }
    }

    // MARK: Movies / Series shelves (original): Continue Watching, your most watched, categories chips, a row per category

    @ViewBuilder private var kindShelves: some View {
        let series = kind == .series
        let lk: LibraryKind = series ? .series : .movies
        let cont = Array(model.continueWatching.filter { series ? $0.type == "episode" : $0.type == "movie" }.prefix(15))
        if !cont.isEmpty {
            TVShelfHeader(title: "Continue Watching", action: { AppRouter.shared.push(.history) })
            TVRow { ForEach(cont) { h in TVContinueTile(h: h) } }
        }
        let topK = TVTopWatched.compute(model).filter { $0.isSeries == series }
        if topK.count >= 3 {
            TVShelfHeader(title: "Your Most Watched")
            TVRow { ForEach(Array(topK.enumerated()), id: \.element.id) { i, v in TVRankedPoster(v: v, rank: i + 1) } }
        }
        if !(series ? model.seriesList : model.movies).isEmpty {
            TVShelfHeader(title: "Categories")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    NavigationLink(value: Route.library(lk)) { TVCatChip(title: series ? String(localized: "All Series") : String(localized: "All Movies"), main: true) }
                        .buttonStyle(.plain)
                    ForEach(catChips) { c in
                        NavigationLink(value: Route.library(lk, categoryId: c.id, title: c.name)) { TVCatChip(title: c.name, main: false) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, m.margin)
            }
            .scrollIndicators(.hidden)
        }
        ForEach(catRows) { row in
            TVShelfHeader(title: LocalizedStringKey(row.title), action: {
                AppRouter.shared.push(.library(lk, categoryId: String(row.id.split(separator: ":").last ?? ""), title: row.title))
            })
            TVRow { ForEach(row.items) { v in TVRecentPoster(v: v, origin: row.id) } }
        }
        if model.loading && (series ? model.seriesList : model.movies).isEmpty {
            SkeletonShelf(); SkeletonShelf()
        }
    }

    /// First 12 categories with content, 15 titles each, without the titles already in the hero (original rule).
    private func buildCats() async {
        guard kind != .all else { return }
        let series = kind == .series
        let cats = series ? model.seriesCats : model.movieCats
        let list = series ? model.seriesList : model.movies
        let inHero = Set(features.map(\.vod.id))
        let lk: LibraryKind = series ? .series : .movies
        let result = await Task.detached(priority: .userInitiated) { () -> ([HomeFeed.CategoryShelf], Set<String>) in
            var byCat: [String: [Vod]] = [:]
            var has = Set<String>()
            for v in list {
                has.insert(v.categoryId)
                if !inHero.contains(v.id), (byCat[v.categoryId]?.count ?? 0) < 15 { byCat[v.categoryId, default: []].append(v) }
            }
            let rows = cats.compactMap { c -> HomeFeed.CategoryShelf? in
                guard let it = byCat[c.id], !it.isEmpty else { return nil }
                return HomeFeed.CategoryShelf(id: "\(lk.rawValue):\(c.id)", title: c.name, kind: lk, items: it)
            }
            return (Array(rows.prefix(12)), has)
        }.value
        catRows = result.0
        catChips = cats.filter { result.1.contains($0.id) }
    }
}

// MARK: - Hero items

struct TVFeature: Identifiable {
    let id: String
    let vod: Vod
    let kicker: String
    var history: HistoryItem? = nil
    var favKey: String? = nil

    /// Original order: the last thing you were watching first ("Continue Watching"), then the newest titles.
    @MainActor static func build(kind: TVHomeKind, model: AppModel) -> [TVFeature] {
        var out: [TVFeature] = []
        let ok: (HistoryItem) -> Bool = { h in
            switch kind { case .all: h.type != "live"; case .movies: h.type == "movie"; case .series: h.type == "episode" }
        }
        if let h = model.continueWatching.first(where: ok) {
            let v = PlaybackLauncher.vod(for: h)
            if !v.id.isEmpty { out.append(TVFeature(id: "c:\(h.key)", vod: v, kicker: String(localized: "Continue Watching"), history: h)) }
        }
        let src: [Vod] = kind == .movies ? Array(model.movies.prefix(6)) : kind == .series ? Array(model.seriesList.prefix(6))
            : Array(model.movies.prefix(6)) + Array(model.seriesList.prefix(6))
        for v in src.sorted(by: { $0.added > $1.added }).prefix(kind == .all ? 5 : 6) where !out.contains(where: { $0.vod.id == v.id && $0.vod.isSeries == v.isSeries }) {
            out.append(TVFeature(id: "v:\(v.isSeries ? "s" : "m"):\(v.id)", vod: v,
                                 kicker: v.isSeries ? String(localized: "New Series") : String(localized: "New Movie"),
                                 favKey: (v.isSeries ? "series:" : "movie:") + v.id))
        }
        return out
    }
}

// MARK: - Hero

private struct TVHero: View {
    let features: [TVFeature]
    let height: CGFloat
    let tint: Color?
    let title: LocalizedStringKey
    var onImage: (String) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Int? = 0
    @State private var art: [String: HeroArt] = [:]
    @State private var visible = false
    @State private var scrolledAway = false
    @State private var teaser: String?
    @State private var teaserFor: String?
    @State private var teaserPlaying = false
    @State private var owner = "hero." + UUID().uuidString
    private var safeTop: CGFloat { TVHomeScreen.windowTopInset }
    private let media = MediaCoordinator.shared

    private var cur: Int { min(max(page ?? 0, 0), max(features.count - 1, 0)) }
    private var x: TVFeature { features[cur] }

    private func image(_ f: TVFeature) -> String {
        let a = art[f.vod.id + (f.vod.isSeries ? "s" : "m")] ?? HeroArt.cached(f.vod)
        // iPhone: the TMDB key-art poster; iPad: the wide backdrop (original rule).
        let fallback = f.history?.image ?? f.vod.icon
        return m.isWide ? (a.backdrop ?? a.poster ?? fallback) : (a.poster ?? a.backdrop ?? fallback)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(features.enumerated()), id: \.element.id) { i, f in
                        TVHeroPage(feature: f, url: image(f), height: height, isCurrent: i == cur, tint: tint,
                                   teaserID: i == cur && teaserFor == f.id && media.mayPlay(owner) && !scrolledAway ? teaser : nil,
                                   teaserPlaying: i == cur && teaserPlaying, safeTop: safeTop,
                                   onPlaying: { id in
                                       guard id == teaser, teaserFor == x.id else { return }
                                       withAnimation(reduceMotion ? nil : Motion.teaserReveal) { teaserPlaying = true }
                                       media.teaserPlaying = true
                                   },
                                   onEnd: { id in if id == teaser { endTeaser(advance: true) } },
                                   onError: { id in if id == teaser { media.markFailed(id); Task { await nextCandidate(after: id) } } })
                            .containerRelativeFrame(.horizontal)
                            .id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .scrollPosition(id: $page)

            // Title, buttons: fixed in place; they fade out and the new ones fade in (Apple TV style, original timing).
            heroText(x)
                .id("txt:\(x.id)")
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.35).delay(0.2)),
                                        removal: .opacity.animation(.easeIn(duration: 0.18))))
                .zIndex(10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(OpenTop())
        .overlay(alignment: .bottom) {
            if features.count > 1 {
                HStack(spacing: 5) {
                    ForEach(0..<features.count, id: \.self) { i in
                        Capsule().fill(Color.primary.opacity(i == cur ? 1 : 0.3)).frame(width: i == cur ? 16 : 5, height: 5)
                    }
                }
                .animation(.snappy(duration: 0.35), value: cur)
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) { header }
        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < height * 0.5 } action: { away in
            guard away != scrolledAway else { return }
            scrolledAway = away
            if away { endTeaser(advance: false) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: go(cur + 1)
            case .decrement: go(cur - 1)
            @unknown default: break
            }
        }
        .onAppear { visible = true; onImage(image(x)); media.prewarm() }
        .onDisappear { visible = false; endTeaser(advance: false) }
        .onChange(of: cur) { _, _ in onImage(image(x)) }
        .onChange(of: art.count) { _, _ in onImage(image(x)) }
        .task(id: features.map(\.id).joined()) { await loadArt() }
        .task(id: "\(x.id)|\(visible)|\(phase == .active)|\(media.heroTrailersEnabled)|\(scrolledAway)") { await settle() }
        .onChange(of: media.playerOpen) { _, open in if open { endTeaser(advance: false) } }
        .animation(.smooth(duration: 0.45), value: teaserPlaying)
    }

    /// iPhone: page title big at the top (scrolls with the hero), teaser sound/captions + avatar on the other side.
    /// iPad: only the teaser buttons (the sidebar carries the navigation).
    private var header: some View {
        HStack(spacing: 10) {
            if !m.isWide {
                Text(title).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 1)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if teaserPlaying { TVHeroMediaButtons().transition(.opacity.combined(with: .scale(scale: 0.8))) }
            if !m.isWide {
                Button { AppRouter.shared.showsProfile = true } label: {
                    Text(String(model.current?.name.first ?? "U").uppercased())
                        .font(.headline.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(LinearGradient(colors: [Color(red: 0.36, green: 0.4, blue: 0.95), Color(red: 0.62, green: 0.3, blue: 0.85)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Profile and Library"))
            }
        }
        .padding(.horizontal, m.isWide ? 28 : 20)
        .padding(.top, safeTop + (m.isWide ? 16 : 4))
    }

    private func heroText(_ x: TVFeature) -> some View {
        let wide = m.isWide
        return ZStack(alignment: wide ? .bottomLeading : .bottom) {
            Color.clear
            VStack(alignment: wide ? .leading : .center, spacing: 7) {
                VStack(alignment: wide ? .leading : .center, spacing: 7) {
                    Text(x.kicker).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.5) }
                    TVTitleLogo(vod: x.vod, alignLeading: wide)
                    let meta = metaLine(x)
                    if !meta.isEmpty { Text(meta).font(.caption).foregroundStyle(.primary.opacity(0.7)) }
                }
                .allowsHitTesting(false)
                HStack(spacing: 10) {
                    Button { play(x) } label: {
                        Label(x.history != nil || resumes(x) ? String(localized: "Resume") : String(localized: "Play"), systemImage: "play.fill")
                            .font(.headline).foregroundStyle(.black)
                            .padding(.horizontal, 30).frame(height: 50)
                            .background(Capsule().fill(.white))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.lift)
                    .accessibilityIdentifier("hero.play")
                    if let k = x.favKey {
                        let fav = model.isFav(k)
                        Button { model.toggleFav(k) } label: {
                            Image(systemName: fav ? "checkmark" : "plus").font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 50, height: 50)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .sensoryFeedback(.selection, trigger: fav)
                        .accessibilityLabel(fav ? Text("Remove from Favorites") : Text("Add to Favorites"))
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: wide ? 460 : .infinity, alignment: wide ? .leading : .center)
            .padding(.horizontal, wide ? 44 : 24).padding(.bottom, wide ? 48 : 36)
        }
        .frame(maxWidth: .infinity)
    }

    private func metaLine(_ x: TVFeature) -> String {
        let v = x.vod
        return [v.isSeries ? String(localized: "TV Show") : String(localized: "Movie"),
                v.genre?.components(separatedBy: CharacterSet(charactersIn: ",/")).first?.trimmingCharacters(in: .whitespaces),
                VodMeta.year(v.name), VodMeta.rating(v).map { "★ \($0)" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func resumes(_ x: TVFeature) -> Bool {
        x.vod.isSeries ? model.seriesFrontier(x.vod.id) != nil : model.resumePoint("movie:\(x.vod.id)") > 0
    }

    private func play(_ x: TVFeature) {
        if let h = x.history { PlaybackLauncher.resume(h) } else { PlaybackLauncher.play(x.vod) }
    }

    private func go(_ i: Int) {
        guard !features.isEmpty else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { page = (i + features.count) % features.count }
    }

    private func loadArt() async {
        for f in features {
            let k = f.vod.id + (f.vod.isSeries ? "s" : "m")
            if art[k]?.poster != nil || art[k]?.backdrop != nil { continue }
            let a = await HeroArt.load(f.vod)
            if Task.isCancelled { return }
            withAnimation(.smooth(duration: 0.45)) { art[k] = a }
        }
    }

    private func endTeaser(advance: Bool) {
        media.release(owner)
        withAnimation(reduceMotion ? nil : Motion.teaserHide) { teaserPlaying = false }
        teaser = nil; teaserFor = nil
        if advance, !scrolledAway, features.count > 1 { go(cur + 1) }
    }

    /// Original flow: settle 0.3 s → the title's teaser (teaser first, fallbacks) → otherwise rotate after 7 s.
    private func settle() async {
        endTeaser(advance: false)
        guard visible, phase == .active, !scrolledAway, !features.isEmpty else { return }
        let f = x
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        if media.heroTrailersEnabled, !media.playerOpen {
            if let n = features[safe: (cur + 1) % features.count] { Task { _ = await media.teaserCandidates(n.vod) } }
            if let id = await media.teaserCandidates(f.vod).first, !Task.isCancelled, x.id == f.id {
                media.claim(owner)
                teaserFor = f.id
                teaser = id
                return
            }
        }
        guard features.count > 1, !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(7))
        guard !Task.isCancelled else { return }
        go(cur + 1)
    }

    private func nextCandidate(after id: String) async {
        let f = x
        guard teaserFor == f.id else { return }
        let rest = await media.teaserCandidates(f.vod)
        if let next = rest.first(where: { $0 != id }) {
            teaserPlaying = false
            teaser = next
        } else {
            endTeaser(advance: false)
            guard features.count > 1, !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(7))
            go(cur + 1)
        }
    }
}

/// One hero page: key art (Ken Burns, parallax, pull-to-stretch), the teaser, and the original shading.
private struct TVHeroPage: View {
    let feature: TVFeature
    let url: String
    let height: CGFloat
    let isCurrent: Bool
    let tint: Color?
    let teaserID: String?
    let teaserPlaying: Bool
    let safeTop: CGFloat
    var onPlaying: (String) -> Void
    var onEnd: (String) -> Void
    var onError: (String) -> Void

    @Environment(\.metrics) private var m
    @Environment(\.zoomNamespace) private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom = false
    private let media = MediaCoordinator.shared

    /// Wide hero (iPad) is a true 16:9 frame → the teaser fills it at its native size.
    /// Tall hero (iPhone) → the teaser shows at its native 16:9 size across the full width, right under the header,
    /// over the art (no cropping: YouTube's player is never cut or covered).
    private var teaserFrame: (h: CGFloat, top: CGFloat) {
        if m.isWide { return (height, 0) }
        return (m.width * 9 / 16, safeTop + 56)
    }

    var body: some View {
        NavigationLink(value: Route.vod(feature.vod, origin: "hero")) {
            ZStack(alignment: .top) {
                Artwork(url: url, displayWidth: max(m.width, height))
                    .frame(width: m.width, height: height)
                    .scaleEffect(zoom ? 1.1 : 1)
                    .id(url)
                    .transition(.opacity)
                if let id = teaserID {
                    YouTubeTrailerView(videoID: id, muted: media.trailerMuted, captions: media.captionsOn,
                                       onPlaying: { onPlaying(id) }, onEnded: { onEnd(id) }, onError: { onError(id) })
                        .id(id)
                        .frame(width: m.width, height: teaserFrame.h)
                        .padding(.top, teaserFrame.top)
                        .opacity(teaserPlaying ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: m.width, height: height, alignment: .top)
            .animation(.smooth(duration: 0.45), value: url)
            .clipped()
            // Scrolling down: the art moves at half speed and dims to −35 % (original parallaxScroll).
            .visualEffect { c, p in
                let up = min(0, p.frame(in: .global).minY)
                return c.offset(y: -up * 0.5).brightness(max(-0.35, up / max(height, 1) * 0.35))
            }
            // Soft real blur under the title (iPhone) / side shade toward the title (iPad).
            .overlay {
                if m.isWide { TVPadSideShade(playing: teaserPlaying).allowsHitTesting(false) }
                else { TVTitleBlur(from: 0.5, to: 0.74).allowsHitTesting(false) }
            }
            .overlay { TVHeroShade(tint: tint, gray: !m.isWide && teaserPlaying).allowsHitTesting(false) }
            // Pull down at the top: the art and its shading grow from the bottom by the pull distance.
            .visualEffect { c, p in
                let y = p.frame(in: .global).minY
                return c.scaleEffect(y > 0 ? 1 + y / max(height, 1) : 1, anchor: .bottom)
            }
            .zoomSource("hero" + feature.vod.id, ns)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Details: \(VodMeta.cleanTitle(feature.vod.name))"))
        .onChange(of: isCurrent, initial: true) { _, on in
            zoom = false
            guard on, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 9)) { zoom = true }
        }
    }
}

// MARK: - Original shading

/// Light shade at the top (the clock stays readable), the art clear to ~55 %, then it melts into the page colour
/// (the poster tint on iPhone). While a teaser plays the lower part turns dark grey (#1C1C1E) — 1.2 s cross-fade.
struct TVHeroShade: View {
    var tint: Color?
    var gray = false
    static let teaserGray = Color(red: 0.11, green: 0.11, blue: 0.118)
    var body: some View {
        let end = tint ?? Palette.canvas
        let grayEnd = tint ?? Self.teaserGray
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.15),
                                   .init(color: .clear, location: 0.55), .init(color: end.opacity(0.65), location: 0.82),
                                   .init(color: end, location: 1)], startPoint: .top, endPoint: .bottom)
                .opacity(gray ? 0 : 1)
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.15),
                                   .init(color: grayEnd.opacity(0), location: 0.5), .init(color: grayEnd.opacity(0.85), location: 0.72),
                                   .init(color: grayEnd, location: 0.9)], startPoint: .top, endPoint: .bottom)
                .opacity(gray ? 1 : 0)
        }
        .animation(Motion.heroShade, value: gray)
        .accessibilityHidden(true)
    }
}

/// Real blur that melts in from [from] to [to] (fraction from the top) — covers the teaser too.
struct TVTitleBlur: View {
    var from: CGFloat
    var to: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        if !reduceTransparency {
            Rectangle().fill(.ultraThinMaterial)
                .mask(LinearGradient(stops: [.init(color: .clear, location: from), .init(color: .black, location: to)],
                                     startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
        }
    }
}

/// iPad: the title side darkens and fades across; during a teaser it turns grey with a light blur (title area only).
struct TVPadSideShade: View {
    var playing = false
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .black.opacity(0.55), location: 0.3),
                                   .init(color: .black.opacity(0.2), location: 0.5), .init(color: .clear, location: 0.66)],
                           startPoint: .leading, endPoint: .trailing)
                .opacity(playing ? 0 : 1)
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [TVHeroShade.teaserGray.opacity(0.55), TVHeroShade.teaserGray.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.3),
                                         .init(color: .clear, location: 0.55)], startPoint: .leading, endPoint: .trailing))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black, location: 0.6)], startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, .dark)
            .opacity(playing ? 1 : 0)
            // bottom edge melts into the page
            LinearGradient(stops: [.init(color: .clear, location: 0.8), .init(color: Palette.canvas, location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .flipsForRightToLeftLayoutDirection(true)
        .animation(Motion.heroShade, value: playing)
        .accessibilityHidden(true)
    }
}

/// Clip the sides and bottom only — the top stays open so the art can grow upward while pulling down.
struct OpenTop: Shape {
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.minX, y: r.minY - 3000, width: r.width, height: r.height + 3000)) }
}

/// Blur that fades in at the very top (behind the clock / Dynamic Island) once you scroll.
struct TopFade: View {
    private var top: CGFloat { TVHomeScreen.windowTopInset }
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [Palette.canvas.opacity(0.7), Palette.canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .frame(height: top + 30)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Title as its designed logo (TMDB, transparent) — text while/if missing.
private struct TVTitleLogo: View {
    let vod: Vod
    var alignLeading = false
    @Environment(\.metrics) private var m
    @State private var logo: String?

    var body: some View {
        let l = logo ?? TMDB.cachedLogo(vod)
        Group {
            if let l, !l.isEmpty {
                Artwork(url: l, displayWidth: 300, contentMode: .fit, showsPlaceholder: false)
                    .frame(width: m.isWide ? 340 : 300, height: m.isWide ? 110 : 96)
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
                    .accessibilityLabel(Text(VodMeta.cleanTitle(vod.name)))
                    .transition(.opacity)
            } else {
                Text(VodMeta.cleanTitle(vod.name)).font(.system(size: 40, weight: .heavy)).foregroundStyle(.primary)
                    .multilineTextAlignment(alignLeading ? .leading : .center).lineLimit(2).minimumScaleFactor(0.5)
                    .shadow(color: Palette.canvas.opacity(0.5), radius: 10, y: 2)
                    .opacity(l == nil ? 0 : 1)
            }
        }
        .task(id: vod.id) {
            if let c = TMDB.cachedLogo(vod) { logo = c; return }
            let r = await TMDB.logo(vod) ?? ""
            withAnimation(.smooth(duration: 0.45)) { logo = r }
        }
    }
}

/// Teaser sound + captions (white glass circles over the hero).
private struct TVHeroMediaButtons: View {
    private let media = MediaCoordinator.shared
    var body: some View {
        HStack(spacing: 8) {
            Button { media.captionsOn.toggle() } label: {
                Image(systemName: media.captionsOn ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).frame(width: 42, height: 42)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(media.captionsOn ? Text("Hide Captions") : Text("Show Captions"))
            Button { media.trailerMuted.toggle() } label: {
                Image(systemName: media.trailerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).frame(width: 42, height: 42)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(media.trailerMuted ? Text("Unmute") : Text("Mute"))
            .accessibilityIdentifier("teaser.mute")
        }
    }
}

// MARK: - Original Home shelves

private struct TVHomeShelves: View {
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m

    var body: some View {
        let cont = Array(model.continueWatching.prefix(15))
        if !cont.isEmpty {
            TVShelfHeader(title: "Continue Watching", action: { AppRouter.shared.push(.history) })
            TVRow { ForEach(cont) { h in TVContinueTile(h: h) } }
        }
        let live = liveRow
        if !live.isEmpty {
            TVShelfHeader(title: "Live Now", action: { AppRouter.shared.select(.live) })
            TVRow { ForEach(live) { ch in TVLiveCard(ch: ch, all: live) } }
        }
        let top = TVTopWatched.compute(model)
        if top.count >= 3 {
            TVShelfHeader(title: "Your Most Watched")
            TVRow { ForEach(Array(top.enumerated()), id: \.element.id) { i, v in TVRankedPoster(v: v, rank: i + 1) } }
        }
        if !model.movies.isEmpty {
            TVShelfHeader(title: "New Movies", action: { AppRouter.shared.push(.library(.movies)) })
            TVRow { ForEach(Array(model.movies.prefix(15))) { v in TVRecentPoster(v: v, origin: "newMovies") } }
        } else if model.loading { SkeletonShelf() }
        if !model.seriesList.isEmpty {
            TVShelfHeader(title: "New Series", action: { AppRouter.shared.push(.library(.series)) })
            TVRow { ForEach(Array(model.seriesList.prefix(15))) { v in TVRecentPoster(v: v, origin: "newSeries") } }
        }
        let favs = model.favoriteVods
        if !favs.isEmpty {
            TVShelfHeader(title: "Your Favorites", action: { AppRouter.shared.push(.favorites) })
            TVRow { ForEach(Array(favs.prefix(20))) { v in TVRecentPoster(v: v, origin: "favorites") } }
        }
        if !model.loading && model.error == nil && cont.isEmpty && model.movies.isEmpty && model.seriesList.isEmpty && model.channels.isEmpty {
            ContentUnavailableView("Nothing here yet", systemImage: "play.rectangle", description: Text("Pull down to refresh your lists."))
                .padding(.top, 40)
        }
    }

    /// Favourite channels first, then the last channels you watched, topped up from the list (max 15).
    private var liveRow: [Channel] {
        guard !model.channels.isEmpty else { return [] }
        let fav = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
        let recent = model.history.lazy.filter { $0.type == "live" }.map { String($0.key.dropFirst(5)) }.prefix(15)
        var ids: [String] = []; var seen = Set<String>()
        for c in model.channels where fav.contains(c.id) && seen.insert(c.id).inserted { ids.append(c.id) }
        for id in recent where seen.insert(id).inserted { ids.append(id) }
        var byId: [String: Channel] = [:]
        let need = Set(ids)
        if !need.isEmpty { for c in model.channels where need.contains(c.id) { byId[c.id] = c } }
        var out = ids.compactMap { byId[$0] }
        if out.count < 8 { out += model.channels.lazy.filter { !seen.contains($0.id) }.prefix(8 - out.count) }
        return Array(out.prefix(15))
    }
}

/// Your own ranking from your history (the server has no global ranking).
enum TVTopWatched {
    @MainActor static func compute(_ model: AppModel) -> [Vod] {
        var secs: [String: Double] = [:]
        var sample: [String: HistoryItem] = [:]
        for h in model.history where h.type != "live" && h.pos > 30 {
            let k = h.type == "episode" ? "s:\(h.seriesId)" : "m:\(h.key)"
            secs[k, default: 0] += h.finished ? max(h.dur, h.pos) : h.pos
            if sample[k] == nil { sample[k] = h }
        }
        let best = secs.sorted { $0.value > $1.value }.prefix(10)
        let ids = Set(best.compactMap { sample[$0.key].map { PlaybackLauncher.vod(for: $0).id } })
        var real: [String: Vod] = [:]
        for v in model.movies where ids.contains(v.id) { real["m:\(v.id)"] = v }
        for v in model.seriesList where ids.contains(v.id) { real["s:\(v.id)"] = v }
        return best.compactMap { k, _ in
            guard let h = sample[k] else { return nil }
            let v = PlaybackLauncher.vod(for: h)
            return real["\(v.isSeries ? "s" : "m"):\(v.id)"] ?? v
        }
    }
}

// MARK: - Original shelf pieces (current sizes)

private struct TVShelfHeader: View {
    let title: LocalizedStringKey
    var action: (() -> Void)? = nil
    @Environment(\.metrics) private var m
    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title).font(.system(size: 22, weight: .semibold))
                        Image(systemName: "chevron.forward").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else {
                Text(title).font(.system(size: 22, weight: .semibold))
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, m.margin).padding(.top, 22).padding(.bottom, 10)
    }
}

private struct TVRow<C: View>: View {
    @ViewBuilder let content: () -> C
    @Environment(\.metrics) private var m
    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: m.width < 500 ? 13 : 16) { content() }
                .scrollTargetLayout()
                .padding(.horizontal, m.margin)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
    }
}

/// Wide card: the title over the picture, ▶ progress · time left · ⋯ inside at the bottom (original Apple TV style).
private struct TVContinueTile: View {
    let h: HistoryItem
    @Environment(\.metrics) private var m
    @Environment(AppModel.self) private var model

    var body: some View {
        let w = m.wideWidth, ht = w * 9 / 16
        Button { PlaybackLauncher.resume(h) } label: {
            Artwork(url: h.image, displayWidth: w)
                .frame(width: w, height: ht)
                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false) }
                .overlay(alignment: .center) {
                    Text(VodMeta.cleanTitle(h.title)).font(.system(size: 22, weight: .heavy)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                        .shadow(color: .black.opacity(0.6), radius: 6, y: 1)
                        .padding(.horizontal, 18).offset(y: -6)
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.caption2)
                        if h.dur > 0 && !h.finished {
                            ProgressCapsule(value: h.progressFraction, height: 3).frame(width: 34)
                        }
                        Text(h.type == "episode" && h.finished ? String(localized: "Next Episode") : h.progressLine)
                            .font(.caption2.weight(.semibold).monospacedDigit()).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "ellipsis").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.bottom, 12)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.lift)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(VodMeta.cleanTitle(h.title)))
        .accessibilityHint(Text("Resumes where you left off"))
        .contextMenu {
            Button("Go to Details", systemImage: "info.circle") { AppRouter.shared.push(.vod(PlaybackLauncher.vod(for: h))) }
            Button("Remove from Continue Watching", systemImage: "trash", role: .destructive) { remove() }
        }
        .overlay(alignment: .bottomTrailing) {
            Menu {
                Button("Go to Details", systemImage: "info.circle") { AppRouter.shared.push(.vod(PlaybackLauncher.vod(for: h))) }
                Button("Remove from Continue Watching", systemImage: "trash", role: .destructive) { remove() }
            } label: { Color.clear.frame(width: 44, height: 40).contentShape(.rect) }
            .accessibilityLabel(Text("More"))
        }
    }

    private func remove() { withAnimation(.spring(duration: 0.45, bounce: 0)) { model.removeHistory(h) } }
}

/// Numbered poster: the rank at the top corner, title and genre inside at the bottom.
private struct TVRankedPoster: View {
    let v: Vod
    let rank: Int
    @Environment(\.metrics) private var m
    @Environment(\.zoomNamespace) private var ns
    var body: some View {
        let w = m.posterWidth
        NavigationLink(value: Route.vod(v, origin: "ranked")) {
            Artwork(url: v.icon, displayWidth: w, fallbackTitle: v.name)
                .frame(width: w, height: w * 1.5)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 2) {
                        Text(VodMeta.cleanTitle(v.name)).font(.system(size: 12, weight: .heavy)).lineLimit(1)
                        if let g = v.genre, !g.isEmpty { Text(g).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.bottom, 9).padding(.top, 30)
                    .frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                }
                .overlay(alignment: .topLeading) {
                    Text(verbatim: "\(rank)")
                        .font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                        .padding(.horizontal, 9).padding(.top, 4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false) }
                .zoomSource("ranked" + v.id, ns)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(rank). \(VodMeta.cleanTitle(v.name))"))
        }
        .buttonStyle(.lift)
        .accessibilityIdentifier(v.isSeries ? "poster.series" : "poster.movie")
    }
}

/// Poster with "added …" badge and an in-place favourite heart (original RecentPoster).
private struct TVRecentPoster: View {
    let v: Vod
    let origin: String
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @Environment(\.zoomNamespace) private var ns
    private var key: String { (v.isSeries ? "series:" : "movie:") + v.id }

    var body: some View {
        let w = m.posterWidth
        let fav = model.isFav(key)
        NavigationLink(value: Route.vod(v, origin: origin)) {
            Artwork(url: v.icon, displayWidth: w, fallbackTitle: v.name)
                .frame(width: w, height: w * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false) }
                .overlay(alignment: .bottomTrailing) {
                    if v.added > 0 {
                        Text(Date(timeIntervalSince1970: TimeInterval(v.added)).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                            .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(5)
                    }
                }
                .zoomSource(origin + v.id, ns)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(VodMeta.cleanTitle(v.name)))
        }
        .buttonStyle(.lift)
        .accessibilityIdentifier(v.isSeries ? "poster.series" : "poster.movie")
        .overlay(alignment: .topTrailing) {
            Button { model.toggleFav(key) } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, value: fav)
                    .frame(width: 30, height: 30)
                    .background(fav ? Color.pink : Color.black.opacity(0.45), in: Circle())
                    .padding(4)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: fav)
            .accessibilityLabel(fav ? Text("Remove from Favorites") : Text("Add to Favorites"))
        }
        .contextMenu {
            Button("Play", systemImage: "play.fill") { PlaybackLauncher.play(v) }
        }
    }
}

/// Wide channel card: logo in the middle, LIVE badge, name and the current programme under it.
private struct TVLiveCard: View {
    let ch: Channel
    let all: [Channel]
    @Environment(PlayerController.self) private var pc
    @Environment(\.metrics) private var m
    var body: some View {
        let w = m.channelWidth
        let on = pc.req?.key == "live:\(ch.id)"
        Button { PlaybackLauncher.playChannel(ch, in: all) } label: {
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface)
                    .frame(width: w, height: w * 9 / 16)
                    .overlay { Artwork(url: ch.icon, displayWidth: w, contentMode: .fit, showsPlaceholder: false).padding(w * 0.12) }
                    .overlay(alignment: .topTrailing) {
                        Text("LIVE").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Palette.live, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(8)
                    }
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Color.primary : .clear, lineWidth: 2) }
                Text(ch.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let now = LiveNowNext(ch).now {
                    Text(now.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: w, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.lift)
        .accessibilityLabel(Text(ch.displayName))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct TVCatChip: View {
    let title: String
    let main: Bool
    var body: some View {
        Text(verbatim: title).font(.subheadline.weight(main ? .semibold : .regular))
            .foregroundStyle(main ? Palette.canvas : Color.primary)
            .padding(.horizontal, 16).frame(height: 38)
            .background(main ? Color.primary : Palette.surface, in: Capsule())
            .contentShape(Capsule())
    }
}

// MARK: - Poster colour

/// The page colour taken from the hero poster (original PosterTint): dark & saturated in dark mode, light in light mode.
enum PosterTint {
    static func dominant(_ img: UIImage) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let cg = img.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (CGFloat(px[0]) / 255, CGFloat(px[1]) / 255, CGFloat(px[2]) / 255)
    }
    static func background(_ c: (r: CGFloat, g: CGFloat, b: CGFloat), dark: Bool) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if dark { return Color(hue: h, saturation: min(max(s, 0.25), 0.75), brightness: min(max(b, 0.16), 0.30)) }
        return Color(hue: h, saturation: min(s, 0.30), brightness: 0.96)
    }
    static func color(url: String, dark: Bool) async -> Color? {
        guard let u = ImageStore.url(url), let img = await ImageStore.shared.load(u, px: 64), let c = dominant(img) else { return nil }
        return background(c, dark: dark)
    }
}
