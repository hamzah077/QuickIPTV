import SwiftUI

// User: knows what they want ("بيت الكاغد", "BBC", "Oppenheimer"). Results appear while typing, grouped by kind,
// Arabic letter variants / diacritics / case / accents ignored. Empty field = recent searches.

struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @AppStorage("recentSearches") private var recentRaw = ""
    @State private var query = ""
    @State private var channels: [Channel] = []
    @State private var movies: [Vod] = []
    @State private var series: [Vod] = []
    @State private var searching = false
    @State private var searchedFor = ""

    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }
    private var tokens: [String] { SearchNorm.tokens(query) }

    var body: some View {
        ScrollView {
            if tokens.isEmpty {
                suggestions
            } else {
                results
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Movies, series and channels")
        .onSubmit(of: .search) { remember(query) }
        .task(id: query) { await run() }
    }

    // MARK: Empty state

    @ViewBuilder private var suggestions: some View {
        VStack(alignment: .leading, spacing: 28) {
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Recent Searches").font(TypeScale.shelfTitle)
                        Spacer()
                        Button("Clear") { recentRaw = "" }.font(.subheadline)
                    }
                    ForEach(recent, id: \.self) { r in
                        Button { query = r } label: {
                            Label(r, systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .padding(.horizontal, m.margin)
            }
            if !model.movies.isEmpty {
                Shelf(title: "Newest Movies", items: Array(model.movies.prefix(15))) { PosterLink(vod: $0, origin: "search.new.m") }
            }
            if !model.seriesList.isEmpty {
                Shelf(title: "Newest Series", items: Array(model.seriesList.prefix(15))) { PosterLink(vod: $0, origin: "search.new.s") }
            }
        }
        .padding(.vertical, 16)
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        let empty = channels.isEmpty && movies.isEmpty && series.isEmpty
        if empty && !searching && searchedFor == query {
            ContentUnavailableView.search(text: query).padding(.top, 60)
        } else {
            LazyVStack(alignment: .leading, spacing: 30) {
                if !channels.isEmpty {
                    Shelf(title: "Channels", subtitle: count(channels.count), items: channels) { ch in
                        Button { remember(query); PlaybackLauncher.playChannel(ch, in: channels) } label: {
                            ChannelLockup(channel: ch, width: m.channelWidth)
                        }
                        .buttonStyle(.lift)
                    }
                }
                if !movies.isEmpty { resultGrid("Movies", movies, origin: "search.m") }
                if !series.isEmpty { resultGrid("Series", series, origin: "search.s") }
            }
            .padding(.vertical, 16)
            .overlay(alignment: .top) { if searching && empty { ProgressView().padding(.top, 40) } }
        }
    }

    private func resultGrid(_ title: LocalizedStringKey, _ items: [Vod], origin: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: title, subtitle: count(items.count)).padding(.horizontal, m.margin)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: m.gridPosterMin, maximum: m.gridPosterMin * 1.4), spacing: m.shelfSpacing, alignment: .top)],
                      alignment: .leading, spacing: 20) {
                ForEach(items) { v in
                    PosterLink(vod: v, origin: origin, width: m.gridPosterMin)
                        .simultaneousGesture(TapGesture().onEnded { remember(query) })
                }
            }
            .padding(.horizontal, m.margin)
        }
    }

    private func count(_ n: Int) -> String { n >= 60 ? "60+" : "\(n)" }

    /// Debounced search across the three libraries, off the main actor; newer keystrokes cancel older searches.
    private func run() async {
        let t = tokens
        guard !t.isEmpty else { channels = []; movies = []; series = []; searchedFor = query; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let q = query
        async let c = SearchNorm.filter(model.channels, t, limit: 60) { $0.name }
        async let mv = SearchNorm.filter(model.movies, t, limit: 60) { $0.name }
        async let sr = SearchNorm.filter(model.seriesList, t, limit: 60) { $0.name }
        let (cc, mm, ss) = await (c, mv, sr)
        guard !Task.isCancelled else { return }
        var numbered = cc
        if let n = Int(q.trimmed), let hit = model.channels.first(where: { $0.num == n }), !numbered.contains(hit) { numbered.insert(hit, at: 0) }
        withAnimation(Motion.fade) {
            channels = numbered; movies = mm; series = ss
            searching = false
            searchedFor = q
        }
    }

    private func remember(_ q: String) {
        let t = q.trimmed
        guard !t.isEmpty else { return }
        recentRaw = ([t] + recent.filter { $0 != t }).prefix(8).joined(separator: "\n")
    }
}
