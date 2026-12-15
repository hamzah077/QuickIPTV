import SwiftUI
import Observation

/// Home content derived from the library off the main actor (category grouping over tens of thousands of items).
@MainActor @Observable
final class HomeFeed {
    struct CategoryShelf: Identifiable, Sendable {
        let id: String
        let title: String
        let kind: LibraryKind
        let items: [Vod]
    }

    private(set) var hero: [Vod] = []
    private(set) var categoryShelves: [CategoryShelf] = []
    @ObservationIgnored private var signature = ""

    /// Rebuilds only when the library actually changed.
    func refresh(_ model: AppModel) async {
        let sig = "\(model.currentId)|\(model.movies.count)|\(model.seriesList.count)|\(model.movies.first?.id ?? "")|\(model.seriesList.first?.id ?? "")"
        guard sig != signature else { return }
        signature = sig
        let movies = model.movies, series = model.seriesList
        let movieCats = model.movieCats, seriesCats = model.seriesCats
        let built = await Task.detached(priority: .userInitiated) { () -> ([Vod], [CategoryShelf]) in
            // Hero: the newest titles, movies and series interleaved (real library content only).
            let m = movies.prefix(4), s = series.prefix(3)
            var hero: [Vod] = []
            for i in 0..<max(m.count, s.count) {
                if i < m.count { hero.append(m[m.index(m.startIndex, offsetBy: i)]) }
                if i < s.count { hero.append(s[s.index(s.startIndex, offsetBy: i)]) }
            }
            func group(_ list: [Vod], _ cats: [Category], _ kind: LibraryKind, limit: Int) -> [CategoryShelf] {
                var byCat: [String: [Vod]] = [:]
                for v in list where byCat[v.categoryId, default: []].count < 20 { byCat[v.categoryId, default: []].append(v) }
                return cats.compactMap { c -> CategoryShelf? in
                    guard let items = byCat[c.id], items.count >= 4 else { return nil }
                    return CategoryShelf(id: "\(kind.rawValue):\(c.id)", title: c.name, kind: kind, items: items)
                }
                .prefix(limit).map { $0 }
            }
            let shelves = group(movies, movieCats, .movies, limit: 6) + group(series, seriesCats, .series, limit: 4)
            return (Array(hero.prefix(7)), shelves)
        }.value
        guard !Task.isCancelled else { return }
        hero = built.0
        categoryShelves = built.1
    }
}

extension HistoryItem {
    /// "S1 E3 · 20 min left" / "Next Episode" / "1h 05m left".
    var progressLine: String {
        let ep = type == "episode" && season > 0 ? String(localized: "S\(season) E\(epNum)") : ""
        if type == "episode" && finished { return [ep, String(localized: "Next Episode")].filter { !$0.isEmpty }.joined(separator: " · ") }
        if dur > 0 {
            let left = Duration.seconds(max(0, dur - pos)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            return [ep, String(localized: "\(left) left")].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return ep.isEmpty ? sub : ep
    }
    var progressFraction: Double { dur > 0 ? min(max(pos / dur, 0), 1) : 0 }
}
