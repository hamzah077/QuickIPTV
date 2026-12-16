import SwiftUI

struct BrowseScreen: View {
    let series: Bool
    @Environment(LibraryStore.self) private var store
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                PosterShelf(title: "Recently Added", items: Array(items.prefix(24)), origin: series ? "series.new" : "movies.new")
                ForEach(categories) { cat in
                    VStack(alignment: .leading, spacing: 10) {
                        NavigationLink(value: Destination.category(cat.id, series, cat.name)) {
                            HStack { Text(cat.name).font(.title2.bold()); Spacer(); Image(systemName: "chevron.right") }
                                .padding(.horizontal, 18)
                        }.buttonStyle(.plain)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(Array(items.lazy.filter { $0.categoryId == cat.id }.prefix(18)), id: \.self) { vod in
                                    ContentLink(vod: vod, origin: "browse:" + cat.id) { PosterTile(vod: vod) }
                                }
                            }.padding(.horizontal, 18)
                        }.scrollIndicators(.hidden)
                    }
                }
            }.padding(.vertical, 16)
        }
        .navigationTitle(series ? "Series" : "Movies")
    }
    private var items: [Vod] { series ? store.catalog.series : store.catalog.movies }
    private var categories: [Category] { series ? store.catalog.seriesCategories : store.catalog.movieCategories }
}

struct CategoryScreen: View {
    let id: String
    let series: Bool
    let name: String
    @Environment(LibraryStore.self) private var store
    var body: some View {
        PosterGrid(items: (series ? store.catalog.series : store.catalog.movies).filter { $0.categoryId == id }, origin: "category:" + id)
            .navigationTitle(name)
    }
}

struct PosterGrid: View {
    let items: [Vod]
    let origin: String
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 180), spacing: 12)], alignment: .center, spacing: 18) {
                ForEach(items, id: \.self) { v in
                    ContentLink(vod: v, origin: origin) { PosterTile(vod: v, width: 110) }
                }
            }.padding(18)
        }
    }
}

struct FavoritesScreen: View {
    @Environment(LibraryStore.self) private var store
    var body: some View {
        let items = (store.catalog.movies + store.catalog.series).filter { store.isFavorite($0) }
        Group {
            if items.isEmpty { ContentUnavailableView("No Favorites", systemImage: "heart") }
            else { PosterGrid(items: items, origin: "favorites") }
        }.navigationTitle("Favorites")
    }
}

struct LiveScreen: View {
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @State private var filter = ""
    var body: some View {
        List {
            ForEach(store.catalog.channels.lazy.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }.prefix(500).map { $0 }) { channel in
                Button { if let r = store.liveRequest(channel) { playback.start(r, store: store) } } label: {
                HStack(spacing: 12) {
                    CinemaArt(source: channel.icon).frame(width: 56, height: 36).clipShape(.rect(cornerRadius: 6))
                    Text(channel.name.replacingOccurrences(of: "_", with: " "))
                    Spacer()
                    Text(String(channel.num)).font(.caption).foregroundStyle(.secondary)
                }
                }.buttonStyle(.plain)
            }
        }
        .navigationTitle("Live TV")
        .searchable(text: $filter)
    }
}

struct SettingsScreen: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage("language") private var language = "en"
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("enginePref") private var engine = "automatic"
    var body: some View {
        Form {
            Section("Account") {
                if let account = store.account { Text(account.name) }
                Button("Refresh Library") { Task { await store.refresh() } }.disabled(store.loading)
                if store.loading { ProgressView(store.phase) }
                Button("Sign out", role: .destructive) { store.signOut() }.disabled(store.loading)
            }
            Section("Appearance") {
                Picker("Language", selection: $language) {
                    Text("English").tag("en"); Text("العربية").tag("ar")
                }
                Picker("Theme", selection: $appearance) {
                    Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }
            }
            Section("Playback") {
                Picker("Engine", selection: $engine) {
                    ForEach(PlaybackEngine.allCases) { value in Text(value.title).tag(value.rawValue) }
                }
            }
            Section("About") { Text("URROX GPT — development build") }
        }.navigationTitle("Settings")
    }
}
