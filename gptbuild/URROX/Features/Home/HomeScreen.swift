import SwiftUI

struct HomeScreen: View {
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection = 0
    @State private var heroVisible = false
    private var featured: [Vod] {
        Array(store.catalog.movies.filter { !$0.icon.isEmpty }.prefix(5)) +
        Array(store.catalog.series.filter { !$0.icon.isEmpty }.prefix(3))
    }
    var body: some View {
        GeometryReader { g in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    #if DEBUG
                    if QAConfiguration.enabled { QALaunchPanel() }
                    #endif
                    if !featured.isEmpty {
                        TabView(selection: $selection) {
                            ForEach(Array(featured.enumerated()), id: \.offset) { idx, vod in
                                HeroCard(vod: vod, selected: selection == idx).tag(idx)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .always))
                        .frame(height: g.size.width > 700 ? min(g.size.width * 0.57, 540) : g.size.height * 0.72)
                        .onAppear { heroVisible = true }
                        .onDisappear { heroVisible = false }
                        .task(id: featured.map(LibraryStore.key)) {
                            selection = 0
                            guard !reduceMotion, featured.count > 1 else { return }
                            while !Task.isCancelled {
                                do { try await Task.sleep(for: .seconds(7)) } catch { return }
                                guard heroVisible, scenePhase == .active, !playback.hasVideo else { continue }
                                withAnimation(Brand.motion) { selection = (selection + 1) % max(1, featured.count) }
                            }
                        }
                    }
                    if store.loading { ProgressView(store.phase).padding(.horizontal) }
                    if let error = store.error { Text(error).font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
                    if featured.isEmpty && !store.loading {
                        ContentUnavailableView("Your library", systemImage: "film.stack", description: Text("Refresh to load your content."))
                    }
                    if !store.history.filter({ !$0.finished }).isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Continue Watching").font(.title2.bold()).padding(.horizontal, 18)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(store.history.filter { !$0.finished }) { item in
                                        Button {
                                            if let api = store.api, let r = item.request(using: api) { playback.start(r, store: store) }
                                        } label: { ResumeTile(entry: item, width: 208) }.buttonStyle(.plain)
                                    }
                                }.padding(.horizontal, 18)
                            }.scrollIndicators(.hidden)
                        }
                    }
                    PosterShelf(title: "Latest Movies", items: Array(store.catalog.movies.prefix(24)), origin: "home.movies")
                    PosterShelf(title: "Latest Series", items: Array(store.catalog.series.prefix(24)), origin: "home.series")
                    PosterShelf(title: "Favorites", items: Array((store.catalog.movies + store.catalog.series).filter { store.isFavorite($0) }.prefix(24)), origin: "home.favorites")
                }.padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .refreshable { await store.refresh() }
        }
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsScreen() } label: { Image(systemName: "person.crop.circle") } }
        }
    }
}

struct HeroCard: View {
    let vod: Vod
    var selected = true
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @State private var backdrop = ""
    @State private var logo = ""
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CinemaArt(source: backdrop.isEmpty ? vod.icon : backdrop)
            LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black.opacity(0.8), location: 0.78), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 12) {
                if !logo.isEmpty {
                    CinemaArt(source: logo, mode: .fit).frame(maxWidth: 300).frame(height: 100)
                } else { Text(vod.name).font(.largeTitle.bold()).lineLimit(3) }
                Text(vod.isSeries ? "TV Show" : "Movie").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                HStack(spacing: 10) {
                    ContentLink(vod: vod, origin: "hero") {
                        Label("Details", systemImage: "info.circle").font(.headline)
                            .padding(.horizontal, 30).padding(.vertical, 13)
                            .foregroundStyle(.black).background(.white, in: .capsule)
                    }
                    if !vod.isSeries {
                        GlassAction(symbol: "play.fill", label: "Play") { if let r = store.movieRequest(vod) { playback.start(r, store: store) } }
                    }
                    GlassAction(symbol: store.isFavorite(vod) ? "heart.fill" : "heart", label: "Favorite") { store.toggle(vod) }
                }
            }.foregroundStyle(.white).padding(24).padding(.bottom, 30)
        }.clipped()
        .task(id: selected) {
            guard selected else { return }
            let image = await TMDB.backdrop(vod)
            if !Task.isCancelled, let image { withAnimation(.easeInOut(duration: 0.3)) { backdrop = image } }
            let title = await TMDB.logo(vod)
            if !Task.isCancelled, let title { logo = title }
        }
    }
}

struct PosterShelf: View {
    let title: LocalizedStringKey
    let items: [Vod]
    let origin: String
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title2.bold()).padding(.horizontal, 18)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items, id: \.self) { vod in
                            ContentLink(vod: vod, origin: origin) { PosterTile(vod: vod) }
                        }
                    }.padding(.horizontal, 18)
                }.scrollIndicators(.hidden)
            }
        }
    }
}
