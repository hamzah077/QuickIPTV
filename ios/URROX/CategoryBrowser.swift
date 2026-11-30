import SwiftUI

// MARK: - الأنواع (أكشن، دراما…) بدل مجموعات السيرفر

/// أسماء الأنواع: السيرفر يرسلها بالإنجليزي غالباً (Action, Sci-Fi…) أو بالعربي بكتابات مختلفة — نوحّدها
enum Genre {
    /// المفتاح الموحّد (إنجليزي) ← العربي
    static let names: [(key: String, ar: String, en: String, aliases: [String])] = [
        ("action", "أكشن", "Action", ["action", "اكشن", "أكشن", "حركة", "action & adventure"]),
        ("adventure", "مغامرة", "Adventure", ["adventure", "مغامرة", "مغامرات"]),
        ("animation", "رسوم متحركة", "Animation", ["animation", "animated", "رسوم متحركة", "انيميشن", "أنيميشن", "كرتون", "anime", "انمي", "أنمي"]),
        ("comedy", "كوميدي", "Comedy", ["comedy", "كوميدي", "كوميديا"]),
        ("crime", "جريمة", "Crime", ["crime", "جريمة", "جرائم"]),
        ("documentary", "وثائقي", "Documentary", ["documentary", "وثائقي", "وثائقية"]),
        ("drama", "دراما", "Drama", ["drama", "دراما", "درامي"]),
        ("family", "عائلي", "Family", ["family", "عائلي", "عائلية", "kids", "اطفال", "أطفال"]),
        ("fantasy", "فانتازيا", "Fantasy", ["fantasy", "فانتازيا", "خيال"]),
        ("history", "تاريخي", "History", ["history", "historical", "تاريخي", "تاريخ"]),
        ("horror", "رعب", "Horror", ["horror", "رعب"]),
        ("music", "موسيقى", "Music", ["music", "musical", "موسيقى", "موسيقي"]),
        ("mystery", "غموض", "Mystery", ["mystery", "غموض"]),
        ("romance", "رومانسي", "Romance", ["romance", "رومانسي", "رومانسية", "رومانس"]),
        ("scifi", "خيال علمي", "Sci-Fi", ["science fiction", "sci-fi", "scifi", "sci-fi & fantasy", "خيال علمي"]),
        ("thriller", "إثارة", "Thriller", ["thriller", "اثارة", "إثارة", "تشويق"]),
        ("war", "حرب", "War", ["war", "war & politics", "حرب", "حربي"]),
        ("western", "غرب أمريكي", "Western", ["western", "ويسترن"]),
        ("sport", "رياضة", "Sport", ["sport", "sports", "رياضة", "رياضي"]),
        ("biography", "سيرة ذاتية", "Biography", ["biography", "سيرة ذاتية", "سيرة"]),
        ("reality", "واقعي", "Reality", ["reality", "reality-tv", "واقعي", "تلفزيون الواقع"]),
    ]
    private static let lookup: [String: String] = {
        var d: [String: String] = [:]
        for g in names { for a in g.aliases { d[SearchNorm.norm(a)] = g.key } }
        return d
    }()
    private static let display: [String: (ar: String, en: String)] = Dictionary(uniqueKeysWithValues: names.map { ($0.key, ($0.ar, $0.en)) })

    /// "Action, Thriller / دراما" ← ["action", "thriller", "drama"] (اللي ما نعرفه ينترك)
    static func keys(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        var out: [String] = []
        for part in raw.split(whereSeparator: { ",/|،;".contains($0) }) {
            let n = SearchNorm.norm(String(part))
            if let k = lookup[n], !out.contains(k) { out.append(k) }
        }
        return out
    }
    static func name(_ key: String) -> String { (AppLang.isArabic ? display[key]?.ar : display[key]?.en) ?? key }
}

/// نوع كل فيلم (من صفحته — get_vod_info): ينبني شوي شوي بالخلفية وينحفظ (مرة وحدة لكل فيلم)
@MainActor @Observable
final class GenreIndex {
    static let shared = GenreIndex()
    /// رقم الفيلم ← النص اللي يرسله السيرفر ("" = ما له نوع)
    private(set) var map: [String: String] = [:]
    private(set) var running = false
    @ObservationIgnored private var account = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var dirty = 0

    private func file(_ acc: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("genres-\(acc).json")
    }

    func genre(_ id: String) -> String? { map[id] }

    func record(_ id: String, _ raw: String) {
        guard !id.isEmpty, map[id] != raw else { return }
        map[id] = raw; dirty += 1
        if dirty >= 50 { save() }
    }

    private func save() {
        guard !account.isEmpty else { return }
        dirty = 0
        let m = map, url = file(account)
        Task.detached(priority: .utility) { try? JSONEncoder().encode(m).write(to: url, options: .atomic) }
    }

    /// يبدأ (أو يكمّل) تجهيز أنواع الأفلام: الأحدث أول، 8 طلبات مع بعض (يهدّي لو السيرفر بدأ يرفض)، يوقف وأنت تتفرج
    func start(account acc: String, movies: [Vod], api: Xtream) {
        if acc != account {
            task?.cancel(); running = false
            account = acc
            map = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file(acc)))) ?? [:]
        }
        guard !running else { return }
        let todo = movies.filter { $0.genre == nil && map[$0.id] == nil }.map(\.id)
        guard !todo.isEmpty else { return }
        running = true
        task = Task { [weak self] in
            var i = 0
            while i < todo.count, !Task.isCancelled {
                // وأنت تتفرج: ننتظر (السيرفر ما يتحمّل طلبات كثيرة مع البث)
                while PlayerController.shared.req != nil, !Task.isCancelled { try? await Task.sleep(for: .seconds(5)) }
                let batch = Array(todo[i..<min(i + 8, todo.count)])
                i += batch.count
                let res = await withTaskGroup(of: (String, String?).self) { g in
                    for id in batch { g.addTask { (id, (try? await api.vodInfo(id)).map { $0.str("genre") }) } }
                    var out: [(String, String?)] = []
                    for await r in g { out.append(r) }
                    return out
                }
                guard let self, !Task.isCancelled else { return }
                for (id, g) in res { if let g { self.record(id, g) } }      // فشل الطلب = نجرّبه المرة الجاية
                // السيرفر بدأ يرفض (نص الطلبات فشلت)؟ نهدّي شوي — غير كذا نكمّل على طول
                let failed = res.filter { $0.1 == nil }.count
                try? await Task.sleep(for: failed * 2 >= res.count ? .seconds(3) : .milliseconds(60))
            }
            self?.save()
            self?.running = false
        }
    }

    /// كم فيلم انعرف نوعه (للشريط "نجهّز التصنيفات")
    func progress(_ movies: [Vod]) -> Double {
        guard !movies.isEmpty else { return 1 }
        let known = movies.lazy.filter { $0.genre != nil || self.map[$0.id] != nil }.count
        return Double(known) / Double(movies.count)
    }
}

extension PlayerController {
    /// القناة تشتغل على طول (صفحة القناة فوق كل شي — نفس المباشر)
    func watchChannel(_ ch: Channel, list: [Channel], api: Xtream?) {
        guard let api, let u = api.liveURL(ch.id) else { return }
        queue = nil
        channels = list
        var t = Transaction(); t.disablesAnimations = watchLive != nil
        withTransaction(t) { watchVod = nil; watchLive = ch; mini = false }
        play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon))
    }
}

/// التصفّح بالتصنيف (الرئيسية — الجوال): أفلام / مسلسلات / مباشر → التصنيفات (مع بحث) → محتوى التصنيف
struct CategoryBrowser: View {
    enum Kind: Int, CaseIterable { case movies, series, live }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind = .movies
    @State private var q = ""
    @State private var path: [Category] = []
    /// المحتوى مقسوم على التصنيفات (ينحسب بالخلفية مرة لكل نوع)
    @State private var groups: [String: [Vod]] = [:]
    @State private var chGroups: [String: [Channel]] = [:]
    @State private var groupedKind: Kind?
    private var index: GenreIndex { GenreIndex.shared }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("النوع", selection: $kind) {
                    Text("أفلام").tag(Kind.movies)
                    Text("مسلسلات").tag(Kind.series)
                    Text("مباشر").tag(Kind.live)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.bottom, 8)
                catList
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("التصنيفات")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "ابحث عن تصنيف")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                        .accessibilityLabel("إغلاق")
                }
            }
            .navigationDestination(for: Category.self) { c in
                CategoryItems(cat: c, kind: kind, vods: groups[c.id] ?? [], channels: chGroups[c.id] ?? [], close: { dismiss() })
            }
        }
        .task(id: kind) { await regroup() }
        // أنواع جديدة انعرفت (كل 100 فيلم): نعيد التقسيم
        .onChange(of: index.map.count / 100) { _, _ in if kind == .movies { Task { await regroup() } } }
        .onChange(of: kind) { _, _ in q = "" }
    }

    // MARK: التصنيفات

    /// أفلام/مسلسلات: الأنواع (أكشن، دراما…) — المباشر: مجموعات السيرفر
    private var cats: [Category] {
        switch kind {
        case .live: model.liveCats
        case .movies, .series:
            groups.keys.map { Category(id: $0, name: Genre.name($0)) }
                .sorted { (groups[$0.id]?.count ?? 0) > (groups[$1.id]?.count ?? 0) }
        }
    }

    private func count(_ c: Category) -> Int { kind == .live ? (chGroups[c.id]?.count ?? 0) : (groups[c.id]?.count ?? 0) }

    private var shown: [Category] {
        let t = SearchNorm.tokens(q)
        let base = cats.filter { count($0) > 0 }
        return t.isEmpty ? base : base.filter { SearchNorm.matches($0.name, t) }
    }

    private var recent: [Category] {
        let ids = (UserDefaults.standard.stringArray(forKey: Self.recentKey(kind)) ?? [])
        return ids.compactMap { id in cats.first { $0.id == id } }.filter { count($0) > 0 }
    }

    @ViewBuilder private var catList: some View {
        if groupedKind != kind {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if kind == .movies, index.running {
                        let p = index.progress(model.movies)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("نجهّز أنواع الأفلام… \(Int(p * 100))٪").font(.footnote).foregroundStyle(Theme.muted)
                            ProgressView(value: p)
                        }
                        .padding(12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if q.isEmpty && !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("آخر تصنيفات فتحتها").font(.footnote).foregroundStyle(Theme.muted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(recent) { c in
                                        NavigationLink(value: c) {
                                            Text(c.name).font(.subheadline.weight(.medium))
                                                .padding(.horizontal, 12).padding(.vertical, 6)
                                                .background(Theme.surface, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    if shown.isEmpty {
                        ContentUnavailableView.search(text: q).padding(.top, 30)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(shown) { c in
                                NavigationLink(value: c) { catCard(c) }
                                    .buttonStyle(.plain)
                                    .simultaneousGesture(TapGesture().onEnded { Self.remember(c, kind) })
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func catCard(_ c: Category) -> some View {
        let n = count(c)
        let thumbs: [String] = kind == .live ? (chGroups[c.id] ?? []).prefix(3).map(\.icon) : (groups[c.id] ?? []).prefix(3).map(\.icon)
        let unit = kind == .live ? String(localized: "قناة") : kind == .movies ? String(localized: "فيلم") : String(localized: "مسلسل")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                ForEach(Array(thumbs.enumerated()), id: \.offset) { _, u in
                    Poster(url: u, radius: 4, contentMode: kind == .live ? .fit : .fill)
                        .frame(width: kind == .live ? 26 : 22, height: kind == .live ? 26 : 32)
                }
            }
            .frame(height: 32, alignment: .leading)
            .accessibilityHidden(true)
            Text(c.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
            Text("\(n.formatted()) \(unit)").font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: بيانات

    private func regroup() async {
        switch kind {
        case .live:
            let list = model.channels
            chGroups = await Task.detached(priority: .userInitiated) { Dictionary(grouping: list) { $0.categoryId } }.value
        case .movies, .series:
            let list = kind == .movies ? model.movies : model.seriesList
            let known = GenreIndex.shared.map
            groups = await Task.detached(priority: .userInitiated) {
                var d: [String: [Vod]] = [:]
                for v in list {
                    for k in Genre.keys(v.genre ?? known[v.id]) { d[k, default: []].append(v) }
                }
                return d
            }.value
        }
        if !Task.isCancelled { groupedKind = kind }
    }

    static func recentKey(_ k: Kind) -> String { "recentCats:\(k.rawValue)" }
    static func remember(_ c: Category, _ k: Kind) {
        var ids = UserDefaults.standard.stringArray(forKey: recentKey(k)) ?? []
        ids.removeAll { $0 == c.id }
        ids.insert(c.id, at: 0)
        UserDefaults.standard.set(Array(ids.prefix(4)), forKey: recentKey(k))
    }
}

/// محتوى تصنيف واحد: بوسترات (أفلام/مسلسلات) مع ترتيب وبحث، أو قائمة قنوات
private struct CategoryItems: View {
    let cat: Category
    let kind: CategoryBrowser.Kind
    let vods: [Vod]
    let channels: [Channel]
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @State private var q = ""
    @State private var sort = 0          // 0 الأحدث · 1 الأعلى تقييماً · 2 أبجدي

    var body: some View {
        Group {
            if kind == .live { channelList } else { posterGrid }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(cat.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("ابحث في \(cat.name)"))
    }

    private var tokens: [String] { SearchNorm.tokens(q) }

    private var sortedVods: [Vod] {
        let t = tokens
        let base = t.isEmpty ? vods : vods.filter { SearchNorm.matches($0.name, t) }
        switch sort {
        case 1: return base.sorted { (Double($0.rating) ?? 0) > (Double($1.rating) ?? 0) }
        case 2: return base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        default: return base.sorted { $0.added > $1.added }
        }
    }

    private var posterGrid: some View {
        let items = sortedVods
        return ScrollView {
            HStack(spacing: 6) {
                sortChip(String(localized: "الأحدث"), 0)
                sortChip(String(localized: "الأعلى تقييماً"), 1)
                sortChip(String(localized: "أ-ي"), 2)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 4)
            if items.isEmpty {
                ContentUnavailableView.search(text: q).padding(.top, 30)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                    ForEach(items) { v in
                        Button {
                            close()                                    // الصفحة تتسكّر وتنفتح صفحة الفيلم/المسلسل
                            DetailsNav.open(v)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Poster(url: v.icon, radius: 10).aspectRatio(2 / 3, contentMode: .fit)
                                Text(v.name).font(.caption.weight(.medium)).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(v.name)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .animation(.easeOut(duration: 0.2), value: sort)
    }

    private func sortChip(_ t: String, _ k: Int) -> some View {
        Button { sort = k } label: {
            Text(t).font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(sort == k ? Theme.bg : Color.primary)
                .background(sort == k ? Color.primary : Theme.surface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(sort == k ? .isSelected : [])
    }

    private var channelList: some View {
        let t = tokens
        let items = t.isEmpty ? channels : channels.filter { SearchNorm.matches($0.name, t) }
        return List(items) { ch in
            Button {
                close()
                pc.watchChannel(ch, list: channels, api: model.api)
            } label: {
                HStack(spacing: 12) {
                    Poster(url: ch.icon, radius: 20, contentMode: .fit)
                        .frame(width: 40, height: 40)
                        .background(Theme.surface, in: Circle())
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                    Text(ch.name).lineLimit(1)
                    Spacer(minLength: 0)
                    if model.isFav("live:\(ch.id)") { Image(systemName: "heart.fill").foregroundStyle(.pink).font(.caption).accessibilityLabel("مفضلة") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .scrollContentBackground(.hidden)
        .overlay { if items.isEmpty { ContentUnavailableView.search(text: q) } }
    }
}
