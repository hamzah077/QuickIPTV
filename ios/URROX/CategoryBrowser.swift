import SwiftUI

/// يمسح ملفات أنواع الأفلام القديمة (من الميزة الملغية)
enum GenreCleanup {
    static func run() {
        let fm = FileManager.default
        guard let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        for f in files where f.hasPrefix("genres-") && f.hasSuffix(".json") { try? fm.removeItem(at: dir.appendingPathComponent(f)) }
    }
}

extension PlayerController {
    /// القناة تشتغل على طول (صفحة القناة فوق كل شي — نفس المباشر)
    func watchChannel(_ ch: Channel, list: [Channel], api: Xtream?) {
        guard let api, let u = api.liveURL(ch.id) else { return }
        queue = nil
        openSource = nil          // من مكان ثاني (الرئيسية/البحث): الحركة العادية من تحت
        channels = list
        var t = Transaction(); t.disablesAnimations = watchLive != nil
        withTransaction(t) { watchVod = nil; watchLive = ch; mini = false }
        play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon))
    }
}

/// التصفح بالتصنيف (الرئيسية — الجوال): أفلام / مسلسلات / مباشر → التصنيفات (مع بحث) → محتوى التصنيف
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
        .task(id: "\(kind)|\(model.contentRev)") { await regroup() }
        .onChange(of: kind) { _, _ in q = "" }
    }

    // MARK: التصنيفات

    /// تصنيفات السيرفر نفسها (من القوائم المحملة — بدون أي طلبات زيادة على السيرفر)
    private var cats: [Category] {
        switch kind {
        case .live: model.liveCats
        case .movies: model.movieCats
        case .series: model.seriesCats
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
                    if q.isEmpty && !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("آخر التصنيفات التي فتحتها").font(.footnote).foregroundStyle(Theme.muted)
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
            let g = await Task.detached(priority: .userInitiated) { Dictionary(grouping: list) { $0.categoryId } }.value
            if !Task.isCancelled { chGroups = g }
        case .movies, .series:
            let list = kind == .movies ? model.movies : model.seriesList
            let g = await Task.detached(priority: .userInitiated) { Dictionary(grouping: list) { $0.categoryId } }.value
            if !Task.isCancelled { groups = g }          // بدلت النوع والحساب شغال: الأفلام كانت ممكن تنحط على المسلسلات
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
    @State private var sort = 0          // 0 الأحدث · 1 الأعلى تقييما · 2 أبجدي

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
                sortChip(String(localized: "الأعلى تقييما"), 1)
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
                            close()                                    // الصفحة تتسكر وتنفتح صفحة الفيلم/المسلسل
                            DetailsNav.open(v)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Poster(url: v.icon, radius: 10).aspectRatio(2 / 3, contentMode: .fit)
                                Text(TMDB.displayName(v.name)).font(.caption.weight(.medium)).lineLimit(1)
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
        .animation(.calm(.smooth(duration: 0.4)), value: sort)
    }

    private func sortChip(_ t: String, _ k: Int) -> some View {
        Button { sort = k } label: {
            Text(t).font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .fontWeight(sort == k ? .semibold : .regular)
                .foregroundStyle(Color.primary)
                .background(sort == k ? Theme.selected : Theme.surface, in: Capsule())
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
