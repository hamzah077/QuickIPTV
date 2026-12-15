import SwiftUI

// Movies / Series tabs: a featured hero for the newest titles, then every category as a shelf (lazy).
// "See All" opens a full adaptive poster grid with sorting, category switching and in-grid filtering.

struct LibraryBrowseScreen: View {
    let kind: LibraryKind
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @State private var shelves: [HomeFeed.CategoryShelf] = []
    @State private var signature = ""

    private var items: [Vod] { kind == .movies ? model.movies : model.seriesList }
    private var cats: [Category] { kind == .movies ? model.movieCats : model.seriesCats }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 34) {
                if !items.isEmpty {
                    HeroCarousel(items: Array(items.prefix(6)), height: m.heroHeight * 0.86)
                    Shelf(title: "Recently Added", items: Array(items.prefix(20)), seeAll: { AppRouter.shared.push(.library(kind)) }) {
                        PosterLink(vod: $0, origin: "\(kind.rawValue).recent")
                    }
                    ForEach(shelves) { shelf in
                        Shelf(title: LocalizedStringKey(shelf.title), items: shelf.items,
                              seeAll: { AppRouter.shared.push(.library(kind, categoryId: String(shelf.id.split(separator: ":").last ?? ""), title: shelf.title)) }) {
                            PosterLink(vod: $0, origin: shelf.id)
                        }
                    }
                } else if model.loading {
                    SkeletonShelf(); SkeletonShelf(); SkeletonShelf()
                } else {
                    ContentUnavailableView(kind == .movies ? LocalizedStringKey("No Movies") : LocalizedStringKey("No Series"), systemImage: kind == .movies ? "film" : "tv",
                                           description: Text("Pull down to refresh your lists."))
                        .padding(.top, 80)
                }
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.canvas)
        .navigationTitle(kind == .movies ? "Movies" : "Series")
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.library(kind)) { Label("All", systemImage: "square.grid.2x2") }
            }
        }
        .refreshable { await model.loadAll(force: true) }
        .task(id: "\(model.currentId)|\(items.count)|\(items.first?.id ?? "")") { await build() }
    }

    private func build() async {
        let list = items, categories = cats, k = kind
        shelves = await Task.detached(priority: .userInitiated) {
            var byCat: [String: [Vod]] = [:]
            for v in list where byCat[v.categoryId, default: []].count < 20 { byCat[v.categoryId, default: []].append(v) }
            return categories.compactMap { c -> HomeFeed.CategoryShelf? in
                guard let it = byCat[c.id], !it.isEmpty else { return nil }
                return HomeFeed.CategoryShelf(id: "\(k.rawValue):\(c.id)", title: c.name, kind: k, items: it)
            }
        }.value
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case added, name, rating, year
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self { case .added: "Recently Added"; case .name: "Name"; case .rating: "Rating"; case .year: "Year" }
    }
}

struct LibraryGridScreen: View {
    let kind: LibraryKind
    let categoryId: String?
    let title: String
    @Environment(AppModel.self) private var model
    @Environment(\.metrics) private var m
    @State private var category: String?
    @AppStorage("librarySort") private var sort: LibrarySort = .added
    @State private var query = ""
    @State private var shown: [Vod] = []
    @State private var computing = true

    private var source: [Vod] { kind == .movies ? model.movies : model.seriesList }
    private var cats: [Category] { kind == .movies ? model.movieCats : model.seriesCats }
    private var heading: String {
        if let c = category, let cat = cats.first(where: { $0.id == c }) { return cat.name }
        if !title.isEmpty && category == categoryId { return title }
        return kind == .movies ? String(localized: "All Movies") : String(localized: "All Series")
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: m.gridPosterMin, maximum: m.gridPosterMin * 1.5), spacing: m.shelfSpacing, alignment: .top)],
                      alignment: .leading, spacing: 22) {
                ForEach(shown) { v in GridPoster(vod: v, origin: "grid") }
            }
            .padding(.horizontal, m.margin)
            .padding(.vertical, 12)
        }
        .overlay {
            if computing && shown.isEmpty { ProgressView() }
            else if shown.isEmpty {
                ContentUnavailableView(query.isEmpty ? LocalizedStringKey("Nothing Here") : LocalizedStringKey("No Results"),
                                       systemImage: query.isEmpty ? "square.grid.2x2" : "magnifyingglass")
            }
        }
        .navigationTitle(heading)
        .searchable(text: $query, prompt: Text(kind == .movies ? LocalizedStringKey("Filter movies") : LocalizedStringKey("Filter series")))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Category", selection: $category) {
                        Text(kind == .movies ? LocalizedStringKey("All Movies") : LocalizedStringKey("All Series")).tag(String?.none)
                        ForEach(cats) { Text($0.name).tag(Optional($0.id)) }
                    }
                } label: { Label("Sort and Filter", systemImage: "line.3.horizontal.decrease.circle") }
            }
        }
        .onAppear { if category == nil { category = categoryId } }
        .task(id: "\(category ?? "")|\(sort.rawValue)|\(query)|\(source.count)") { await compute() }
    }

    /// Filtering + sorting off the main actor (libraries can hold tens of thousands of titles).
    private func compute() async {
        computing = true
        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(220)) }
        guard !Task.isCancelled else { return }
        let list = source, cat = category, s = sort
        var base = await Task.detached(priority: .userInitiated) { () -> [Vod] in
            let inCat = cat == nil ? list : list.filter { $0.categoryId == cat }
            switch s {
            case .added: return inCat
            case .name: return inCat.sorted { VodMeta.cleanTitle($0.name).localizedStandardCompare(VodMeta.cleanTitle($1.name)) == .orderedAscending }
            case .rating: return inCat.sorted { (Double($0.rating) ?? 0) > (Double($1.rating) ?? 0) }
            case .year: return inCat.sorted { (VodMeta.year($0.name) ?? "") > (VodMeta.year($1.name) ?? "") }
            }
        }.value
        if !query.isEmpty { base = await SearchNorm.filter(base, SearchNorm.tokens(query)) { $0.name } }
        guard !Task.isCancelled else { return }
        shown = base
        computing = false
    }
}

/// Grid cell: the poster sized by the grid column.
private struct GridPoster: View {
    let vod: Vod
    let origin: String
    @State private var width: CGFloat = 110
    var body: some View {
        PosterLink(vod: vod, origin: origin, width: width)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in if abs(w - width) > 1 { width = w } }
    }
}
