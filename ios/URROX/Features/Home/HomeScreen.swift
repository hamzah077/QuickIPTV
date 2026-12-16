import SwiftUI

// User: on the couch after work, opens URROX to pick up where they left off or find something new in < 10 s.
// Hierarchy: hero (discover) → Continue Watching (resume) → Live Now → newest movies/series → favorites → categories.

struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @State private var feed = HomeFeed()
    @State private var pastHero = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                if !feed.hero.isEmpty {
                    HeroCarousel(items: feed.hero, height: m.heroHeight)
                } else {
                    Rectangle().fill(Palette.placeholder).frame(height: m.heroHeight)
                        .overlay { if model.loading { ProgressView() } }
                }
                if let e = model.error, model.movies.isEmpty {
                    InlineErrorBanner(message: e) { Task { await model.loadAll(force: true) } }
                        .padding(.horizontal, m.margin)
                }
                HomeShelves(feed: feed)
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.canvas)
        // Past the hero the title switches from white-on-art to the normal label color.
        .onScrollGeometryChange(for: Bool.self) { g in g.contentOffset.y + g.contentInsets.top > m.heroHeight * 0.6 } action: { _, v in
            withAnimation(.easeInOut(duration: 0.2)) { pastHero = v }
        }
        .refreshable { await model.loadAll(force: true) }
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            // Reference: "Home" at top-left over the hero; teaser mute/captions beside the avatar at top-right.
            ToolbarItem(placement: .topBarLeading) {
                Text("Home")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(pastHero ? Color.primary : Color.white)
                    .shadow(color: .black.opacity(pastHero ? 0 : 0.35), radius: 6)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) { TeaserToolbarControls() }
        }
        .task(id: "\(model.currentId)|\(model.movies.count)|\(model.seriesList.count)") { await feed.refresh(model) }
    }
}

/// Everything under the hero. Separate view so hero stretching doesn't re-evaluate the shelves.
private struct HomeShelves: View {
    let feed: HomeFeed
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m

    var body: some View {
        let cw = model.continueWatching
        if !cw.isEmpty {
            Shelf(title: "Continue Watching", items: Array(cw.prefix(20))) { h in
                Button { PlaybackLauncher.resume(h) } label: {
                    WideLockup(image: h.image, title: h.title, subtitle: h.progressLine, progress: h.progressFraction, width: m.wideWidth)
                }
                .buttonStyle(.lift)
                .contextMenu {
                    Button("Resume", systemImage: "play.fill") { PlaybackLauncher.resume(h) }
                    Button("Go to Details", systemImage: "info.circle") { AppRouter.shared.push(.vod(PlaybackLauncher.vod(for: h))) }
                    Button("Remove from Continue Watching", systemImage: "xmark.circle", role: .destructive) { model.removeHistory(h) }
                }
                .accessibilityAction(named: Text("Remove from Continue Watching")) { model.removeHistory(h) }
            }
        }

        let live = liveNow
        if !live.isEmpty {
            Shelf(title: "Live Now", items: live, seeAll: { AppRouter.shared.select(.live) }) { ch in
                Button { PlaybackLauncher.playChannel(ch, in: live) } label: { ChannelLockup(channel: ch, width: m.channelWidth) }
                    .buttonStyle(.lift)
            }
        }

        if !model.movies.isEmpty {
            Shelf(title: "Latest Movies", items: Array(model.movies.prefix(20)),
                  seeAll: { AppRouter.shared.push(.library(.movies)) }) { PosterLink(vod: $0, origin: "latestMovies") }
        } else if model.loading {
            SkeletonShelf()
        }
        if !model.seriesList.isEmpty {
            Shelf(title: "Latest Series", items: Array(model.seriesList.prefix(20)),
                  seeAll: { AppRouter.shared.push(.library(.series)) }) { PosterLink(vod: $0, origin: "latestSeries") }
        } else if model.loading {
            SkeletonShelf()
        }

        let favs = model.favoriteVods
        if !favs.isEmpty {
            Shelf(title: "Favorites", items: Array(favs.prefix(20)), seeAll: { AppRouter.shared.push(.favorites) }) {
                PosterLink(vod: $0, origin: "favorites")
            }
        }

        LazyVStack(alignment: .leading, spacing: 34) {
            ForEach(feed.categoryShelves) { shelf in
                Shelf(title: LocalizedStringKey(shelf.title), items: shelf.items,
                      seeAll: { AppRouter.shared.push(.library(shelf.kind, categoryId: String(shelf.id.split(separator: ":").last ?? ""), title: shelf.title)) }) {
                    PosterLink(vod: $0, origin: shelf.id)
                }
            }
        }
    }

    /// Favorite channels first, then the first channels of the list; only channels the guide can describe show "now".
    private var liveNow: [Channel] {
        let favIds = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
        let favs = favIds.isEmpty ? [] : model.channels.filter { favIds.contains($0.id) }
        let rest = model.channels.prefix(40).filter { !favIds.contains($0.id) }
        return Array((favs + rest).prefix(15))
    }
}
