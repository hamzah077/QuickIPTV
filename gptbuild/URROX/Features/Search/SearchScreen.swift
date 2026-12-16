import SwiftUI

struct DiscoveryCategory: Identifiable, Sendable {
    let category: Category
    let series: Bool
    let poster: String
    var id: String { (series ? "s:" : "m:") + category.id }
}

actor SearchIndex {
    static let shared = SearchIndex()
    private var entries: [(Vod, String)] = []
    private var channelEntries: [(Channel, String)] = []
    func rebuild(_ catalog: CatalogSnapshot) -> [DiscoveryCategory] {
        let all = catalog.movies + catalog.series
        entries = all.map { ($0, Self.normalize($0.name)) }
        channelEntries = catalog.channels.map { ($0, Self.normalize($0.name + " " + String($0.num))) }
        func cards(_ categories: [Category], _ items: [Vod], _ series: Bool) -> [DiscoveryCategory] {
            var newest: [String: Vod] = [:]
            for item in items where !item.icon.isEmpty {
                if newest[item.categoryId].map({ item.added > $0.added }) ?? true { newest[item.categoryId] = item }
            }
            let available = Set(items.map(\.categoryId))
            return categories.filter { available.contains($0.id) }.map {
                DiscoveryCategory(category: $0, series: series, poster: newest[$0.id].map { TMDB.cachedPoster($0) ?? $0.icon } ?? "")
            }
        }
        return cards(catalog.movieCategories, catalog.movies, false) + cards(catalog.seriesCategories, catalog.series, true)
    }

    func match(_ query: String) -> [Vod] {
        let q = Self.normalize(query)
        guard !q.isEmpty else { return [] }
        var exact: [Vod] = [], prefixes: [Vod] = [], other: [Vod] = []
        for (item, title) in entries {
            if title == q { exact.append(item) }
            else if title.hasPrefix(q) { prefixes.append(item) }
            else if title.contains(q) { other.append(item) }
        }
        return Array((exact + prefixes + other).prefix(250))
    }

    func matchChannels(_ query: String) -> [Channel] {
        let q = Self.normalize(query)
        guard !q.isEmpty else { return [] }
        return Array(channelEntries.lazy.filter { $0.1.contains(q) }.prefix(100).map { $0.0 })
    }

    nonisolated private static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
        return folded.replacingOccurrences(of: "أ", with: "ا")
            .replacingOccurrences(of: "إ", with: "ا")
            .replacingOccurrences(of: "آ", with: "ا")
            .replacingOccurrences(of: "ى", with: "ي")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SearchScreen: View {
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    @Environment(\.horizontalSizeClass) private var sizeClass
    @FocusState private var focused: Bool
    @State private var active = false
    @State private var query = ""
    @State private var categories: [DiscoveryCategory] = []
    @State private var results: [Vod] = []
    @State private var channels: [Channel] = []
    @State private var recent: [String] = []
    @State private var indexVersion = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !active { Text("Search").font(.largeTitle.bold()).padding(.horizontal, 18) }
            header
            if active { resultsList } else { discoveryGrid }
        }
        .padding(.top, 8)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(focused ? .hidden : .visible, for: .tabBar)
        .onAppear { recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
        .onChange(of: focused) { _, value in if value { withAnimation(Brand.motion) { active = true } } }
        .task(id: store.catalogRevision) {
            categories = await SearchIndex.shared.rebuild(store.catalog)
            indexVersion = UUID()
        }
        .task(id: query + indexVersion.uuidString) {
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
            let found = await SearchIndex.shared.match(query)
            let foundChannels = await SearchIndex.shared.matchChannels(query)
            if !Task.isCancelled { results = found; channels = foundChannels }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                TextField("Shows, Movies, and More", text: $query)
                    .focused($focused).submitLabel(.search).onSubmit { remember(query); focused = false }
                if !query.isEmpty {
                    Button { query = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(13).background(.thinMaterial, in: .capsule)
            if active {
                GlassAction(symbol: "xmark", label: "Close Search") {
                    focused = false
                    withAnimation(Brand.motion) { active = false; query = "" }
                }
            }
        }.padding(.horizontal, 18)
    }
    private var resultsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if query.isEmpty { recentRows }
                if !query.isEmpty && results.isEmpty && channels.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(Array(results.prefix(3)), id: \.self) { v in
                    Button { query = v.name; remember(query); focused = false } label: {
                        HStack { Image(systemName: "magnifyingglass").foregroundStyle(Color.accentColor); Text(v.name); Spacer() }.padding(.vertical, 14)
                    }.buttonStyle(.plain)
                    Divider()
                }
                ForEach(results, id: \.self) { v in resultRow(v); Divider() }
                ForEach(channels) { ch in
                    Button {
                        remember(query); focused = false
                        if let r = store.liveRequest(ch) { playback.start(r, store: store) }
                    } label: {
                        HStack(spacing: 12) {
                            CinemaArt(source: ch.icon, mode: .fit).frame(width: 46, height: 44)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ch.name).lineLimit(2)
                                Text("Live TV").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "play.circle")
                        }.padding(.vertical, 10)
                    }.buttonStyle(.plain)
                    Divider()
                }
            }.padding(.horizontal, 18)
        }.scrollDismissesKeyboard(.interactively)
    }
    private var recentKey: String { "search-history:" + (store.account?.id ?? "") }
    private func remember(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        recent.removeAll { $0.localizedCaseInsensitiveCompare(q) == .orderedSame }
        recent.insert(q, at: 0)
        recent = Array(recent.prefix(20))
        UserDefaults.standard.set(recent, forKey: recentKey)
    }
    private var recentRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !recent.isEmpty {
                HStack {
                    Text("Recent Searches").font(.headline)
                    Spacer()
                    Button("Clear") { recent = []; UserDefaults.standard.removeObject(forKey: recentKey) }
                }.padding(.vertical, 8)
                ForEach(recent, id: \.self) { text in
                    HStack {
                        Button { query = text; remember(text); focused = false } label: {
                            Label(text, systemImage: "clock").lineLimit(1)
                        }.buttonStyle(.plain)
                        Spacer()
                        Button {
                            recent.removeAll { $0 == text }
                            UserDefaults.standard.set(recent, forKey: recentKey)
                        } label: { Image(systemName: "xmark.circle").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).accessibilityLabel("Remove")
                    }.padding(.vertical, 8)
                    Divider()
                }
            }
        }
    }
    private func resultRow(_ v: Vod) -> some View {
        HStack(spacing: 12) {
            ContentLink(vod: v, origin: "search") {
                HStack(spacing: 12) {
                    CinemaArt(source: v.icon).frame(width: 46, height: 69).clipShape(.rect(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(v.name).lineLimit(2)
                        Text(v.isSeries ? "TV Show" : "Movie").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            Menu { Button("Favorite") { store.toggle(v) } } label: {
                Image(systemName: "ellipsis").frame(width: 36, height: 44)
            }
        }.padding(.vertical, 9)
    }
    private var columns: [GridItem] {
        if sizeClass == .compact { return Array(repeating: GridItem(.flexible(), spacing: 10), count: 3) }
        return [GridItem(.adaptive(minimum: 150), spacing: 12)]
    }
    private var discoveryGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(categories) { card in
                    NavigationLink(value: Destination.category(card.category.id, card.series, card.category.name)) {
                        CategoryArtwork(card: card)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 18)
        }
    }
}

private struct CategoryArtwork: View {
    let card: DiscoveryCategory
    var body: some View {
        CinemaArt(source: card.poster)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                Text(card.category.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2).padding(10)
            }
            .clipShape(.rect(cornerRadius: Brand.corner))
    }
}
