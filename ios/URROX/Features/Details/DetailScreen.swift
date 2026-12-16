import SwiftUI

// 0.5s: the film's key art fills the top, its logo sits over it, a white Play button right below.
// User: deciding "is this worth watching tonight?" — or jumping back into a series. Play is never more than one tap away.

struct DetailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @Environment(\.scenePhase) private var phase
    @State private var detail: DetailModel
    @State private var overscroll: CGFloat = 0
    @State private var pastHeader = false
    @State private var plotExpanded = false
    @State private var trailerToShow: TrailerID?
    @State private var bgTrailer: String?
    @State private var bgPlaying = false
    @State private var visible = false
    private let media = MediaCoordinator.shared

    init(vod: Vod) { _detail = State(initialValue: DetailModel(vod: vod)) }

    private var vod: Vod { detail.vod }
    private var owner: String { "detail:\(detail.key)" }
    private var portrait: Bool { m.width < m.height && !m.isWide }
    private var headerHeight: CGFloat {
        // Wide (iPad): a true 16:9 header, so a teaser fills it at native size (no crop, no visible boundaries).
        if m.isWide { return min((m.width * 9 / 16).rounded(), m.height * 0.8) }
        return portrait ? min(m.width * 1.3, m.height * 0.68) : m.height * 0.85
    }

    @Environment(PlayerController.self) private var pc
    private var playsInline: Bool {
        guard m.isWide, pc.inlineHost, let r = pc.req else { return false }
        return PlaybackLauncher.matches(r, detail.key)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if playsInline {
                    InlinePlayerView()
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .safeAreaPadding(.top, 60)
                        .transition(.opacity)
                } else {
                    header
                }
                VStack(alignment: .leading, spacing: 30) {
                    actions
                    if !detail.plot.isEmpty { plot }
                    if vod.isSeries { EpisodesSection(detail: detail) }
                    if !detail.cast.isEmpty { castShelf }
                    if !detail.collection.isEmpty {
                        Shelf(title: LocalizedStringKey(detail.collectionName.isEmpty ? String(localized: "Collection") : detail.collectionName),
                              items: detail.collection) { PosterLink(vod: $0, origin: "collection") }
                    }
                    if !detail.related.isEmpty {
                        Shelf(title: "More Like This", items: detail.related) { PosterLink(vod: $0, origin: "related") }
                    }
                    InformationSection(detail: detail)
                }
                .padding(.top, 18)
                .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.canvas)
        .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { _, y in
            let o = max(0, -y)
            if abs(o - overscroll) > 0.5 || o == 0 { overscroll = o }
            let past = y > headerHeight - 120
            if past != pastHeader { withAnimation(Motion.fade) { pastHeader = past } }
        }
        .navigationTitle(pastHeader ? detail.title : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { TeaserToolbarControls() }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: detail.title) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(Text("Share"))
            }
        }
        .task { await detail.load(model) }
        .task(id: "\(visible)|\(phase == .active)|\(detail.trailers.first ?? "")|\(media.heroTrailersEnabled)") { await backgroundTrailer() }
        .onAppear {
            visible = true
            if m.isWide { PlaybackLauncher.inlineContext = detail.key }
        }
        .onDisappear {
            visible = false
            stopBackgroundTrailer()
            if PlaybackLauncher.inlineContext == detail.key { PlaybackLauncher.inlineContext = nil }
            // Inline playback ends with the page (PiP keeps going).
            if pc.inlineHost, let r = pc.req, PlaybackLauncher.matches(r, detail.key), !PiP.shared.active { pc.stop() }
        }
        .animation(Motion.standard, value: playsInline)
        .onChange(of: media.playerOpen) { _, open in if open { stopBackgroundTrailer() } }
        .fullScreenCover(item: $trailerToShow) { TrailerScreen(videoID: $0.id) }
    }

    // MARK: Header

    private var header: some View {
        let h = headerHeight + overscroll
        return ZStack(alignment: .bottom) {
            Artwork(url: portrait ? (detail.art.poster ?? detail.art.backdrop ?? vod.icon) : (detail.art.backdrop ?? detail.art.poster ?? vod.icon),
                    displayWidth: m.width)
                .frame(width: m.width, height: h)
                .overlay {
                    if let id = bgTrailer, media.mayPlay(owner) {
                        YouTubeTrailerView(videoID: id, muted: media.trailerMuted, captions: media.captionsOn,
                                           onPlaying: { withAnimation(.smooth(duration: 0.6)) { bgPlaying = true }; media.teaserPlaying = true },
                                           onEnded: stopBackgroundTrailer,
                                           onError: { media.markFailed(id); Task { await nextTrailer(after: id) } })
                            .id(id)
                            .frame(width: m.width, height: h)
                            .opacity(bgPlaying ? 1 : 0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            LinearGradient(colors: [.clear, .black.opacity(0.3), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .frame(height: h * 0.45)
                .padding(.bottom, h * 0.1)
                .allowsHitTesting(false)
            titleBlock
                .padding(.horizontal, m.margin)
                .padding(.bottom, 22)
                .environment(\.colorScheme, .dark)
        }
        .frame(width: m.width, height: h)
        .offset(y: -overscroll)
        .padding(.bottom, -overscroll)
    }

    /// Teaser only where the header is a true 16:9 frame (iPad); iPhone keeps the artwork.
    private var headerFitsTeaser: Bool { m.isWide && abs(m.width / max(headerHeight, 1) - 16.0 / 9.0) < 0.06 }

    private var titleBlock: some View {
        VStack(alignment: m.isWide ? .leading : .center, spacing: 10) {
            Group {
                if let logo = detail.art.logo {
                    Artwork(url: logo, displayWidth: m.width * 0.7, contentMode: .fit, showsPlaceholder: false)
                        .frame(maxWidth: m.isWide ? 420 : m.width * 0.74, maxHeight: m.isWide ? 140 : 100)
                        .accessibilityLabel(Text(detail.title))
                        .accessibilityAddTraits(.isHeader)
                } else {
                    Text(detail.title)
                        .font(TypeScale.heroTitle)
                        .lineLimit(3).minimumScaleFactor(0.6)
                        .multilineTextAlignment(m.isWide ? .leading : .center)
                        .onArtwork()
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .frame(maxWidth: .infinity, alignment: m.isWide ? .leading : .center)
            MetaRow(detail: detail)
                .frame(maxWidth: .infinity, alignment: m.isWide ? .leading : .center)
        }
        .frame(maxWidth: m.isWide ? 620 : .infinity, alignment: .leading)
    }

    // MARK: Actions

    private var actions: some View {
        let play = primaryAction
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PrimaryPlayButton(title: play.title, progress: play.progress) { play.action() }
                    .accessibilityIdentifier("detail.play")
                    .frame(maxWidth: m.isWide ? 300 : .infinity)
                    .disabled(detail.loading && vod.isSeries)
                if !detail.trailers.isEmpty {
                    GlassIconButton(systemImage: "film", label: "Trailer", size: 50) {
                        stopBackgroundTrailer()
                        trailerToShow = TrailerID(id: detail.trailers[0])
                    }
                }
                GlassIconButton(systemImage: model.isFav(detail.key) ? "checkmark" : "plus",
                                label: model.isFav(detail.key) ? "Remove from Favorites" : "Add to Favorites", size: 50) {
                    model.toggleFav(detail.key)
                }
                .sensoryFeedback(.success, trigger: model.isFav(detail.key))
                if !vod.isSeries {
                    DownloadControl(key: "movie:\(vod.id)", request: { PlaybackLauncher.movieRequest(vod) }, size: 50)
                }
            }
            if let sub = play.subtitle {
                Text(sub).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: m.isWide ? 300 : .infinity, alignment: m.isWide ? .leading : .center)
            }
            if detail.failed && !detail.loading {
                InlineErrorBanner(message: String(localized: "Couldn't load all details from the server.")) {
                    Task { await detail.load(model, force: true) }
                }
            }
        }
        .padding(.horizontal, m.margin)
    }

    private struct PlayAction { var title: String; var subtitle: String?; var progress: Double?; var action: () -> Void }

    private var primaryAction: PlayAction {
        if vod.isSeries {
            let all = detail.allEpisodes
            guard let pick = PlaybackLauncher.resumeEpisode(series: vod, all: all) else {
                return PlayAction(title: String(localized: "Play"), subtitle: nil, progress: nil) { }
            }
            let e = pick.episode
            let h = model.history.first { $0.key == "ep:\(e.id)" }
            let label = String(localized: "S\(e.season) E\(e.num)")
            if pick.isNext { return PlayAction(title: String(localized: "Next Episode"), subtitle: label, progress: nil) { play(e) } }
            if let h, h.pos > 30, !h.finished {
                return PlayAction(title: String(localized: "Resume"), subtitle: h.progressLine.contains(label) ? h.progressLine : "\(label) · \(h.progressLine)", progress: h.progressFraction) { play(e) }
            }
            return PlayAction(title: String(localized: "Play"), subtitle: label, progress: nil) { play(e) }
        }
        let resume = model.resumePoint("movie:\(vod.id)")
        if resume > 0, let h = model.history.first(where: { $0.key == "movie:\(vod.id)" }) {
            return PlayAction(title: String(localized: "Resume"), subtitle: h.progressLine, progress: h.progressFraction) { PlaybackLauncher.playMovie(vod) }
        }
        return PlayAction(title: String(localized: "Play"), subtitle: detail.runtime.isEmpty ? nil : detail.runtime, progress: nil) { PlaybackLauncher.playMovie(vod) }
    }

    private func play(_ e: Episode) { PlaybackLauncher.playEpisode(e, series: vod, all: detail.allEpisodes) }

    // MARK: Plot, cast

    private var plot: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(detail.plot)
                .font(.callout)
                .lineLimit(plotExpanded ? nil : 3)
                .foregroundStyle(.primary.opacity(0.85))
            if detail.plot.count > 160 {
                Button(plotExpanded ? LocalizedStringKey("Less") : LocalizedStringKey("More")) { withAnimation(Motion.standard) { plotExpanded.toggle() } }
                    .font(.footnote.weight(.bold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, m.margin)
    }

    private var castShelf: some View {
        Shelf(title: "Cast & Crew", items: detail.cast.map { CastItem(person: $0) }) { c in
            VStack(spacing: 6) {
                Artwork(url: c.person.photo, displayWidth: 84, fallbackTitle: String(c.person.name.prefix(1)))
                    .frame(width: 84, height: 84)
                    .clipShape(.circle)
                Text(c.person.name).font(.caption.weight(.semibold)).lineLimit(1)
                Text(c.person.role).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 92)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Background trailer

    private func backgroundTrailer() async {
        stopBackgroundTrailer()
        guard visible, phase == .active, media.heroTrailersEnabled, headerFitsTeaser,
              let id = detail.trailers.first(where: { !media.failed.contains($0) }) else { return }
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled, !media.playerOpen else { return }
        media.claim(owner)
        bgTrailer = id
    }

    /// That video refused embedding: the next permitted candidate, else the artwork stays.
    private func nextTrailer(after id: String) async {
        guard let next = detail.trailers.first(where: { $0 != id && !media.failed.contains($0) }) else { stopBackgroundTrailer(); return }
        bgPlaying = false
        bgTrailer = next
    }

    private func stopBackgroundTrailer() {
        media.release(owner)
        withAnimation(.easeInOut(duration: 0.4)) { bgPlaying = false }
        bgTrailer = nil
    }
}

struct TrailerID: Identifiable, Hashable { let id: String }

private struct CastItem: Identifiable {
    let person: TMDBPerson
    var id: String { person.name + person.role }
}

/// "2024 · Drama · Action · 1h 52m · ★ 7.8 · 4K · 5.1"
private struct MetaRow: View {
    let detail: DetailModel
    var body: some View {
        let parts = [detail.vod.isSeries ? String(localized: "TV Show") : nil, detail.year, detail.genres, detail.runtime]
            .compactMap { $0 }.filter { !$0.isEmpty }
        HStack(spacing: 6) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if i > 0 { Text(verbatim: "·") }
                Text(verbatim: p).lineLimit(1)
            }
            .font(TypeScale.meta)
            .foregroundStyle(.white.opacity(0.82))
            if !detail.rating.isEmpty {
                Label(detail.rating, systemImage: "star.fill")
                    .font(TypeScale.meta).foregroundStyle(.white.opacity(0.82))
                    .labelStyle(.titleAndIcon)
            }
            if detail.extra.age.contains(where: \.isNumber) { Badge(text: detail.extra.age) }
            if !detail.extra.quality.isEmpty { Badge(text: detail.extra.quality) }
            if !detail.extra.channels.isEmpty { Badge(text: detail.extra.channels) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Facts the server sends (no fabricated metadata).
private struct InformationSection: View {
    let detail: DetailModel
    @Environment(\.metrics) private var m

    var body: some View {
        let e = detail.extra
        let rows: [(LocalizedStringKey, String)] = [
            ("Released", e.released), ("Genre", e.allGenres), ("Country", e.country),
            ("Director", e.directors.joined(separator: ", ")), ("Cast", e.cast.prefix(6).joined(separator: ", ")),
            ("Audio", e.audio), ("Video", e.video), ("Rated", e.age.contains(where: \.isNumber) ? e.age : "")
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Information").font(TypeScale.shelfTitle).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: m.isWide ? 260 : 150), alignment: .topLeading)], alignment: .leading, spacing: 16) {
                    ForEach(rows.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rows[i].0).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            Text(rows[i].1).font(.footnote).lineLimit(4)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.horizontal, m.margin)
        }
    }
}
