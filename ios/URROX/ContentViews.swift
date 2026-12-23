import SwiftUI

// MARK: - البحث بأي جزء من الاسم وبأي ترتيب للكلمات (نفس منطق الأندرويد)

enum SearchNorm {
    static func norm(_ s: String) -> String {
        var t = s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        let map: [Character: Character] = ["أ": "ا", "إ": "ا", "آ": "ا", "ة": "ه", "ى": "ي",
                                           "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4", "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9"]
        t = String(t.map { map[$0] ?? $0 })
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
    static func tokens(_ q: String) -> [String] {
        q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { norm(String($0)) }.filter { !$0.isEmpty }
    }
    static func matches(_ name: String, _ t: [String]) -> Bool {
        let n = cache.get(name); return t.allSatisfy { n.contains($0) }
    }
    /// الأسماء المطبعة تنحفظ مرة وحدة (قبل: كل حرف تكتبه يعيد تطبيع آلاف الأسماء = تقطيع في الكتابة)
    static let cache = NormCache()
}

final class NormCache: @unchecked Sendable {
    private var map: [String: String] = [:]
    private let lock = NSLock()
    func get(_ name: String) -> String {
        lock.lock(); defer { lock.unlock() }
        if let n = map[name] { return n }
        if map.count > 120_000 { map.removeAll(keepingCapacity: true) }
        let n = SearchNorm.norm(name); map[name] = n; return n
    }
    /// كل أسماء القائمة بقفل واحد (قبل: قفل لكل اسم، و3 بحوث مع بعض تتزاحم عليه = لاق)
    func getMany(_ names: [String]) -> [String] {
        lock.lock(); defer { lock.unlock() }
        if map.count > 120_000 { map.removeAll(keepingCapacity: true) }
        return names.map { name in
            if let n = map[name] { return n }
            let n = SearchNorm.norm(name); map[name] = n; return n
        }
    }
}

extension SearchNorm {
    /// الفلترة برا الخيط الرئيسي: الكتابة والكيبورد ما يتأثرون مهما كبرت القوائم
    static func filter<T: Sendable>(_ items: [T], _ t: [String], limit: Int = .max, name: @escaping @Sendable (T) -> String) async -> [T] {
        await Task.detached(priority: .userInitiated) {
            let names = cache.getMany(items.map(name))
            var out: [T] = []
            for (i, n) in names.enumerated() where t.allSatisfy({ n.contains($0) }) {
                out.append(items[i]); if out.count >= limit { break }
            }
            return out
        }.value
    }
    /// بعد تحميل القوائم: نجهز الأسماء بالخلفية عشان أول بحث يكون سريع
    static func warm(_ names: [String]) {
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(4))                 // بعد ما يهدى التطبيق من التحميل
            // دفعات (قفل واحد لكل دفعة بدل قفل لكل اسم)
            for i in stride(from: 0, to: names.count, by: 1000) { _ = cache.getMany(Array(names[i..<min(i + 1000, names.count)])) }
        }
    }
}

/// البحث ينتظر لين توقف كتابة شوي (180ms) — المسح فوري
struct Debounced: ViewModifier {
    let text: String
    @Binding var out: String
    func body(content: Content) -> some View {
        content.task(id: text) {
            if text.isEmpty { out = ""; return }
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { out = text }
        }
    }
}
extension View {
    func debounced(_ text: String, into out: Binding<String>) -> some View { modifier(Debounced(text: text, out: out)) }
}

// MARK: - المباشر: شاشة صغيرة فوق + التصنيفات + القنوات

struct LiveView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @Environment(\.horizontalSizeClass) private var hsize
    @Environment(\.verticalSizeClass) private var vsize
    var start: Channel? = nil
    @State private var cat: String = ""
    @State private var q = ""
    @State private var found: [Channel] = []    // نتايج البحث (تنحسب بالخلفية)
    @State private var current: Channel?
    /// البرامج من الدليل — بدون طلبات على السيرفر
    private var epg: [EpgItem] { current.flatMap { Guide.shared.programs(for: $0) } ?? [] }
    @State private var linking: Channel?
    /// عدد القنوات بكل تصنيف (يطلع جنب اسمه)
    @State private var counts: [String: Int] = [:]
    /// أول ٣ شعارات قنوات بكل تصنيف (لمربعات التصنيفات)
    @State private var catLogos: [String: [String]] = [:]
    /// كبسولة التصنيف المختار تنزلق بين التصنيفات
    @Namespace private var chipNS

    private var visible: [Channel] {
        (SearchNorm.tokens(q).isEmpty ? inCat : found).uniqued()
    }
    private var inCat: [Channel] {
        if cat == Self.favCat { return favChannels }
        if cat == Self.allCat { return model.channels }
        return cat.isEmpty ? model.channels : model.channels.filter { $0.categoryId == cat }
    }
    /// كبسولة «المفضلة» (الآيفون)
    static let favCat = "__fav"
    /// «كل القنوات» (الآيفون: الصفحة الأولى تصنيفات، وهذا يعرض الكل)
    static let allCat = "__all"
    private var favChannels: [Channel] {
        let ids = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
        return ids.isEmpty ? [] : model.channels.filter { ids.contains($0.id) }.uniqued()
    }

    var body: some View {
        Group {
            if isPad {
                HStack(alignment: .top, spacing: 20) {          // آيباد: القنوات جنب الشاشة
                    list.frame(width: 320)
                    ScrollView { VStack(alignment: .leading, spacing: 12) { screen; info }.padding(.trailing, 20) }
                }
            } else if vsize == .compact {
                // آيفون بالعرض: التصنيفات بقائمة جنب + القنوات عمودين
                landscape
            } else {
                // آيفون (أسلوب Apple TV): «تشاهد الآن» + التصنيفات + المفضلة + دليل «على الهواء الآن»
                // — القناة تنفتح بصفحتها الخاصة مثل الفيلم
                phoneLive
            }
        }
        .navigationTitle("المباشر")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $linking) { EpgLinkSheet(ch: $0) }
        .modifier(TopBar(query: $q, prompt: String(localized: "ابحث في القنوات"), title: String(localized: "المباشر"), back: start != nil))
        .task(id: model.contentRev) {
            var m: [String: Int] = [:]
            var lg: [String: [String]] = [:], all: [String] = []
            for c in model.channels {
                m[c.categoryId, default: 0] += 1
                guard !c.icon.isEmpty else { continue }
                if (lg[c.categoryId]?.count ?? 0) < 3, !(lg[c.categoryId] ?? []).contains(c.icon) { lg[c.categoryId, default: []].append(c.icon) }
                if all.count < 3, !all.contains(c.icon) { all.append(c.icon) }
            }
            lg[Self.allCat] = all
            counts = m; catLogos = lg
        }
        .task(id: "\(q)|\(cat)|\(model.contentRev)") {
            let t = SearchNorm.tokens(q); guard !t.isEmpty else { return }
            let r = await SearchNorm.filter(inCat, t) { $0.name }
            if !Task.isCancelled { found = r }
        }
        .onAppear {
            pc.hostAppear("live")
            if let s = start, current == nil {
                if pc.req?.key == "live:\(s.id)" { current = s } else { play(s) }      // نفس القناة شغالة؟ نكمل عليها
            }
            if pc.isLive {
                if current == nil { current = model.channels.first { "live:\($0.id)" == pc.req?.key } }
                // الآيباد: رجعت للمباشر = يكبر هنا (الجوال: القناة بصفحتها الخاصة)
                if pc.mini && !PlayerController.phone { withAnimation(.calm(.spring(duration: 0.45, bounce: 0.05))) { pc.mini = false } }
            }
        }
        // طلعت من صفحة المباشر: الجوال = يكمل في المشغل الصغير تحت، الآيباد = يوقف
        .onDisappear {
            pc.hostDisappear("live")
            if pc.isLive && !PlayerController.phone { pc.leftHost() }
            if pc.req == nil { current = nil }
        }
    }

    @ViewBuilder private var screen: some View {
        if current != nil, pc.req?.type == "live", !pc.mini {
            InlinePlayer()
        } else if current != nil, pc.isLive, pc.mini {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit)        // مكانه فاضي وهو يتقلص (مو مربع)
        } else {
            Rectangle().fill(Theme.surface).aspectRatio(16 / 9, contentMode: .fit)
                .overlay(Text("اختر قناة").foregroundStyle(Theme.muted))
        }
    }

    @ViewBuilder private var info: some View {
        if let c = current {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).font(.title3.weight(.bold))
                        if let cn = model.liveCats.first(where: { $0.id == c.categoryId })?.name {
                            Text(cn).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                    Button { model.toggleFav("live:\(c.id)") } label: {
                        Image(systemName: model.isFav("live:\(c.id)") ? "heart.fill" : "heart").font(.title3)
                            .frame(width: Btn.regular, height: Btn.regular)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassCircle()
                    .accessibilityLabel(model.isFav("live:\(c.id)") ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
                    .sensoryFeedback(.selection, trigger: model.isFav("live:\(c.id)"))
                }
                // دليل البرامج: الآن (الوقت + التقدم) ثم التالي
                if let now = epg.first(where: { $0.isNow }) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("الآن: \(now.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text("\(now.start.formatted(date: .omitted, time: .shortened)) – \(now.end.formatted(date: .omitted, time: .shortened))")
                                .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                        }
                        ProgressLine(value: ChannelNowLine.progress(now), height: 4).clipShape(Capsule()).frame(maxHeight: 4)
                    }
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if let nx = epg.first(where: { $0.start >= now.end }) {
                        HStack {
                            Text("التالي: \(nx.title)").lineLimit(1)
                            Spacer()
                            Text(nx.start.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(Theme.muted)
                        }
                        .font(.subheadline).padding(.horizontal, 12)
                    }
                } else {
                    Text("لا يتوفر دليل برامج").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 8) {
            if isPad {
                // الآيباد: التصنيف بقائمة منسدلة فوق القنوات (بدل صف الشرائح)
                Menu {
                    Picker(String(localized: "التصنيف"), selection: $cat) {
                        Text(verbatim: "\(String(localized: "الكل"))  ·  \(model.channels.count)").tag("")
                        ForEach(model.liveCats) { c in Text(verbatim: "\(c.name)  ·  \(counts[c.id] ?? 0)").tag(c.id) }
                    }
                } label: {
                    HStack {
                        Text("التصنيف: \(model.liveCats.first { $0.id == cat }?.name ?? String(localized: "الكل"))").lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    .font(.subheadline).foregroundStyle(.primary)
                    .padding(.horizontal, 16).frame(height: Btn.regular)
                    .contentShape(Capsule())
                }
                .glass(Btn.regular / 2, interactive: true)
                .padding(.horizontal, 8)
            } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    chip(String(localized: "الكل"), "")
                    ForEach(model.liveCats) { c in chip(c.name, c.id) }
                }.padding(.horizontal, 12)
            }
            }
            List(visible) { ch in
                Button { play(ch) } label: {
                    HStack(spacing: 12) {
                        // الآيفون (أسلوب Apple TV): صورة عريضة والشعار بنصها
                        Poster(url: ch.icon, radius: 10, contentMode: .fit).padding(8)
                            .frame(width: 84, height: 47)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(ch.num > 0 ? "\(ch.num). " : "")\(ch.name)").lineLimit(1)
                            ChannelNowLine(ch: ch)          // البرنامج الحالي وتقدمه (من الدليل)
                        }
                        Spacer()
                        if current?.id == ch.id { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.muted) }
                    }
                }
                .listRowBackground(current?.id == ch.id ? Theme.current : Color.clear)
                .contextMenu { Button { linking = ch } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") } }
                .accessibilityAddTraits(current?.id == ch.id ? .isSelected : [])
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)        // الكيبورد ينزل بس لما تسحب القائمة بنفسك
            .overlay {
                if visible.isEmpty {
                    if !q.isEmpty { ContentUnavailableView.search(text: q) }
                    else if !model.loading {
                        ContentUnavailableView("لا توجد قنوات", systemImage: "dot.radiowaves.left.and.right",
                                               description: Text(cat.isEmpty ? String(localized: "حدث القوائم من الإعدادات") : String(localized: "هذا التصنيف فارغ")))
                    }
                }
            }
        }
    }

    private func chip(_ t: String, _ id: String) -> some View {
        let on = cat == id
        return Button { cat = id } label: {
            HStack(spacing: 6) {
                Text(t)
                Text(verbatim: String(count(id))).opacity(0.6).font(.caption)
            }
            .font(.subheadline).padding(.horizontal, 14).padding(.vertical, 8)
                .contentShape(Capsule())
                .fontWeight(on ? .semibold : .regular)
                // الآيفون (أسلوب Apple TV): المختار كبسولة بلون الكتابة والكتابة عكسها
                .foregroundStyle(on ? Theme.bg : Color.primary)
                .background(on ? Color.primary : Theme.surface, in: Capsule())
                .touch44()
        }
        .buttonStyle(.plain)
        // (بدون زجاج: عشرات الأزرار الزجاجية بصف واحد ثقيلة جدا على iOS 26 — إرشادات آبل: الزجاج بقلة)
        .accessibilityAddTraits(cat == id ? .isSelected : [])
    }

    // MARK: الآيفون عمودي (أسلوب Apple TV)

    /// القناة اللي تشاهدها (أو آخر قناة شفتها) — بطاقة «تشاهد الآن» فوق
    private var watching: Channel? {
        let key = pc.isLive ? pc.req?.key : model.history.first { $0.type == "live" }?.key
        guard let id = key?.hasPrefix("live:") == true ? String(key!.dropFirst(5)) : nil else { return nil }
        return model.channels.first { $0.id == id }
    }

    private var listTitle: String {
        if !SearchNorm.tokens(q).isEmpty { return String(localized: "نتائج البحث") }
        if cat == Self.favCat { return String(localized: "المفضلة") }
        if cat == Self.allCat { return String(localized: "كل القنوات") }
        if let c = model.liveCats.first(where: { $0.id == cat }) { return c.name }
        return String(localized: "على الهواء الآن")
    }

    /// آخر القنوات اللي شفتها (الأحدث أول)
    private var recentChannels: [Channel] {
        // القنوات المطلوبة بس (كان يبني قاموس بكل القنوات مع كل رسمة)
        let want = Set(model.history.lazy.filter { $0.type == "live" && $0.key.hasPrefix("live:") }.map { String($0.key.dropFirst(5)) })
        guard !want.isEmpty else { return [] }
        var m: [String: Channel] = [:]
        for c in model.channels where want.contains(c.id) && m[c.id] == nil { m[c.id] = c }
        var seen = Set<String>(), out: [Channel] = []
        for h in model.history where h.type == "live" && h.key.hasPrefix("live:") {
            guard let c = m[String(h.key.dropFirst(5))], seen.insert(c.id).inserted else { continue }
            out.append(c)
            if out.count >= 20 { break }
        }
        return out
    }

    /// التصنيفات بدون تكرار (بعض السيرفرات تكرر رقم التصنيف = الشبكة الكسولة تطيح البرنامج)
    private var uniqueCats: [Category] { model.liveCats.uniqued() }

    /// المباشر بأسلوب Apple Music: البحث فوق، القنوات الأخيرة والمفضلة دوائر بشعاراتها، والتصنيفات مربعات ملونة.
    /// تختار تصنيف = قائمة قنواته (والكبسولات فوق تثبت). القناة تنفتح بصفحتها: الفيديو فوق والدليل/القنوات تحت.
    private var phoneLive: some View {
        let home = cat.isEmpty && SearchNorm.tokens(q).isEmpty
        let favs = favChannels
        return Group {
            if home {
                // الصفحة الأولى: عادي (مو كسول) — قليلة العناصر
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let w = watching {
                            LiveNowWatchingCard(ch: w, playing: pc.isLive && pc.req?.key == "live:\(w.id)") { open(w) }
                                .padding(.horizontal, 16).padding(.top, 6)
                        }
                        let rec = recentChannels
                        if !rec.isEmpty { circleRow(String(localized: "الأخيرة"), rec, all: nil) }
                        if !favs.isEmpty { circleRow(String(localized: "مفضلتك"), Array(favs.prefix(30)), all: Self.favCat) }
                        categoryGrid
                    }
                    .padding(.bottom, 100)
                }
                .transition(.opacity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            HStack(alignment: .firstTextBaseline) {
                                Text(listTitle).font(.title3.weight(.bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                                Spacer()
                                Text("\(visible.count) قناة").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 2)
                            ForEach(visible) { ch in
                                LiveGuideRow(ch: ch, on: pc.req?.key == "live:\(ch.id)") { play(ch) }
                                    .contextMenu { Button { linking = ch } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") } }
                                    .padding(.horizontal, 16)
                            }
                        } header: {
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 8) {
                                    phoneChip(String(localized: "التصنيفات"), "", icon: "square.grid.2x2")
                                    phoneChip(String(localized: "كل القنوات"), Self.allCat)
                                    if !favs.isEmpty { phoneChip(String(localized: "المفضلة"), Self.favCat) }
                                    ForEach(uniqueCats) { c in phoneChip(c.name, c.id) }
                                }
                                .padding(.horizontal, 16)
                            }
                            .padding(.vertical, 8)
                            .background(Theme.bg.opacity(0.96))
                        }
                    }
                    .padding(.bottom, 100)
                }
                .transition(.opacity)
            }
        }
        .animation(.calm(.smooth(duration: 0.45)), value: home)
        .scrollDismissesKeyboard(.interactively)
        .sensoryFeedback(.impact(weight: .light), trigger: current?.id)        // اهتزاز خفيف لما تفتح قناة
        .overlay {
            if !home && visible.isEmpty {
                if !q.isEmpty { ContentUnavailableView.search(text: q) }
                else if !model.loading {
                    ContentUnavailableView("لا توجد قنوات", systemImage: "dot.radiowaves.left.and.right",
                                           description: Text(String(localized: "هذا التصنيف فارغ")))
                }
            } else if home && model.channels.isEmpty && !model.loading {
                ContentUnavailableView("لا توجد قنوات", systemImage: "dot.radiowaves.left.and.right",
                                       description: Text(String(localized: "حدث القوائم من الإعدادات")))
            }
        }
    }

    /// صف دوائر بشعارات القنوات (زي الفنانين بـ Apple Music) — الضغط يشغلها
    private func circleRow(_ title: String, _ list: [Channel], all: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let all {
                    Button { withAnimation(.calm(.smooth(duration: 0.45))) { cat = all } } label: { Text("الكل").font(.callout.weight(.medium)).foregroundStyle(Theme.muted) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list) { ch in
                        Button { play(ch, list: list) } label: {
                            VStack(spacing: 6) {
                                Circle().fill(Theme.surface).frame(width: 76, height: 76)
                                    .overlay { Poster(url: ch.icon, radius: 0, contentMode: .fit, placeholder: false).padding(16) }
                                    .overlay { if pc.req?.key == "live:\(ch.id)" { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
                                Text(verbatim: ch.name).font(.caption).foregroundStyle(.primary.opacity(0.85)).lineLimit(1)
                            }
                            .frame(width: 80)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressCard(scale: 0.94))
                        .contextMenu { Button { linking = ch } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") } }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 22)
    }

    /// التصنيفات قائمة (زي Apple TV): بطاقة رمادية غامقة، كل سطر فيه شعار أول قناة بمربع بزوايا دائرية، والاسم والعدد، وسهم
    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("التصنيفات").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
            LazyVStack(spacing: 0) {
                categoryRow(String(localized: "كل القنوات"), Self.allCat, model.channels.count, last: uniqueCats.isEmpty)
                ForEach(Array(uniqueCats.enumerated()), id: \.element.id) { i, c in
                    categoryRow(c.name, c.id, counts[c.id] ?? 0, last: i == uniqueCats.count - 1)
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
        }
        .padding(.top, 24)
    }

    private func categoryRow(_ name: String, _ id: String, _ n: Int, last: Bool) -> some View {
        let logo = id == Self.allCat ? nil : catLogos[id]?.first
        return Button { withAnimation(.calm(.smooth(duration: 0.45))) { cat = id } } label: {
            HStack(spacing: 12) {
                // شعار أول قناة (وإذا ما فيه: أول حرف من اسم التصنيف، و«كل القنوات» أيقونة الشبكة)
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(logo == nil ? Color.white.opacity(0.1) : Color.white)
                    .frame(width: 44, height: 44)
                    .overlay {
                        if let logo { Poster(url: logo, radius: 0, contentMode: .fit, placeholder: false).padding(6) }
                        else if id == Self.allCat { Image(systemName: "square.grid.2x2.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white) }
                        else { Text(verbatim: Self.initial(name)).font(.system(size: 19, weight: .bold)).foregroundStyle(.white) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    Text("\(n) قناة").font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 70) }
            }
        }
        .buttonStyle(.plain)
    }

    /// أول حرف/رقم من اسم التصنيف (بدون رموز وأعلام)
    static func initial(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: #"^[^\p{L}\p{N}]+"#, with: "", options: .regularExpression)
        return cleaned.first.map { String($0).uppercased() } ?? "•"
    }

    /// كبسولة تصنيف (أسلوب Apple TV): المختارة بلون الكتابة والكتابة عكسها
    private func phoneChip(_ t: String, _ id: String, icon: String? = nil) -> some View {
        let on = cat == id
        // المختارة: الكبسولة البيضاء تنزلق لها من اللي قبلها (نابض ناعم) — والقنوات تتبدل بتلاشي
        return Button { withAnimation(.calm(.spring(duration: 0.45, bounce: 0.18))) { cat = id } } label: {
            Label { Text(t) } icon: { if let icon { Image(systemName: icon) } }
                .labelStyle(.titleAndIcon)
                .font(.subheadline).fontWeight(on ? .semibold : .regular)
                .padding(.horizontal, 16).frame(height: 38)
                .foregroundStyle(on ? Theme.bg : Color.primary)
                .background {
                    if on { Capsule().fill(Color.primary).matchedGeometryEffect(id: "liveChip", in: chipNS) }
                    else { Capsule().fill(Theme.surface) }
                }
                .touch44()
        }
        .buttonStyle(PressCard(scale: 0.94))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// «متابعة»: القناة شغالة (مصغرة) = تكبر صفحتها بدون ما تعيد الاتصال، غير كذا تشتغل
    private func open(_ ch: Channel) {
        Keyboard.hide()
        if pc.isLive, pc.req?.key == "live:\(ch.id)" {
            pc.openSource = (TouchPoint.recent.map { CGRect(origin: $0, size: .zero) } ?? LiveOpen.source)?.pressPoint(width: 90)
            LiveOpen.source = nil
            current = ch
            withAnimation(.calm(.spring(duration: 0.45, bounce: 0.05))) { pc.watchVod = nil; pc.watchLive = ch; pc.mini = false }
        } else { play(ch, list: model.channels.filter { $0.categoryId == ch.categoryId }) }
    }

    // MARK: آيفون بالعرض (شكل ب)

    private var landscape: some View {
        HStack(alignment: .top, spacing: 12) {
            // التصنيفات: قائمة عمودية جنب (أول عنصر = يمين بالعربي)
            ScrollView {
                LazyVStack(spacing: 2) {
                    catRow(String(localized: "الكل"), "")
                    ForEach(model.liveCats) { c in catRow(c.name, c.id) }
                }
                .padding(6)
            }
            .frame(width: 190)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            // القنوات: عمودين
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 8) {
                    ForEach(visible) { ch in channelCell(ch) }
                }
                .padding(.bottom, 80)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if visible.isEmpty {
                    if !q.isEmpty { ContentUnavailableView.search(text: q) }
                    else if !model.loading {
                        ContentUnavailableView("لا توجد قنوات", systemImage: "dot.radiowaves.left.and.right",
                                               description: Text(cat.isEmpty ? String(localized: "حدث القوائم من الإعدادات") : String(localized: "هذا التصنيف فارغ")))
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    /// عدد قنوات التصنيف ("" = الكل)
    private func count(_ id: String) -> Int { id.isEmpty ? model.channels.count : counts[id] ?? 0 }

    private func catRow(_ t: String, _ id: String) -> some View {
        Button { cat = id } label: {
            HStack(spacing: 6) {
                Text(t).lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: String(count(id))).foregroundStyle(.secondary).font(.caption)
            }
            .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .contentShape(Rectangle())
                .background(cat == id ? Theme.current : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(cat == id ? .isSelected : [])
    }

    private func channelCell(_ ch: Channel) -> some View {
        let on = current?.id == ch.id
        return Button { play(ch) } label: {
            HStack(spacing: 10) {
                Poster(url: ch.icon, radius: 8, contentMode: .fit).frame(width: 36, height: 36)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                Text("\(ch.num > 0 ? "\(ch.num). " : "")\(ch.name)").font(.subheadline).lineLimit(1)
                Spacer(minLength: 0)
                if on { Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(Theme.muted) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(on ? Theme.current : Theme.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func play(_ ch: Channel, list: [Channel]? = nil) {
        guard let api = model.api, let u = api.liveURL(ch.id) else { return }
        current = ch
        pc.queue = nil
        pc.channels = list ?? visible
        if PlayerController.phone {
            // من مكان إصبعك بالضبط (لو ما فيه لمسة قريبة: من نص شعار القناة)
            let src = TouchPoint.recent.map { CGRect(origin: $0, size: .zero) } ?? LiveOpen.source
            LiveOpen.source = nil
            if let src, pc.watchLive == nil || pc.mini {
                // من شعار القناة: صفحة التشغيل تكبر منه (وترجع له لما تسكر).
                // فيه نافذة عائمة؟ تنشال بدون حركة أول، عشان الصفحة تطلع من جديد من الشعار
                var t0 = Transaction(); t0.disablesAnimations = true
                withTransaction(t0) { pc.watchVod = nil; pc.watchLive = nil; pc.mini = false }
                pc.openSource = src.pressPoint(width: 90)          // من نص الشعار اللي ضغطته
                pc.play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon))
                Task { @MainActor in
                    withAnimation(.calm(.spring(duration: 0.46, bounce: 0))) { pc.watchLive = ch }
                }
                return
            }
            pc.openSource = nil
            // الجوال: صفحة القناة تطلع فوق كل شي (تنسحب لتحت وتصير مشغل صغير — نفس الفيلم)
            var t = Transaction(); t.disablesAnimations = pc.watchLive != nil       // صفحة قناة مفتوحة؟ نبدل بدون حركة
            withTransaction(t) { pc.watchVod = nil; pc.watchLive = ch; pc.mini = false }
        } else {
            pc.mini = false
            pc.watchVod = nil
        }
        pc.play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon))
    }
}

// MARK: - الأفلام / المسلسلات: تصنيفات + شبكة بوسترات

/// تحت اسم القناة بالقائمة: البرنامج الحالي + خط التقدم (لو القناة بالدليل)
struct ChannelNowLine: View {
    let ch: Channel

    var body: some View {
        if let now = Guide.shared.programs(for: ch)?.first(where: { $0.isNow }) {
            VStack(alignment: .leading, spacing: 3) {
                Text(now.title).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                ProgressLine(value: Self.progress(now), height: 3).clipShape(Capsule()).frame(maxWidth: 160, maxHeight: 3)
            }
        }
    }

    static func progress(_ p: EpgItem) -> Double {
        let total = p.end.timeIntervalSince(p.start)
        return total > 0 ? min(1, max(0, Date().timeIntervalSince(p.start) / total)) : 0
    }
}

/// النص ثم السهم (للقوائم المنسدلة: "التصنيف: الكل ⌄")
struct TrailingIcon: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View {
        HStack(spacing: 6) { c.title; c.icon.font(.caption.weight(.semibold)).foregroundStyle(Theme.muted) }
    }
}

struct VodGridView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hsize
    let series: Bool
    /// يفتح على تصنيف معين (من بطاقات البحث)
    var startCat: String = ""
    @State private var started = false
    @State private var cat = ""
    @State private var q = ""
    @State private var found: [Vod] = []
    /// الترتيب (الآيباد): false = الأحدث (ترتيب السيرفر)، true = بالاسم
    @State private var byName = false

    private var inCat: [Vod] {
        let all = series ? model.seriesList : model.movies
        return cat.isEmpty ? all : all.filter { $0.categoryId == cat }
    }
    /// البحث هنا خاص بالقسم (وبالتصنيف المختار) — النتايج تنحسب بالخلفية
    private var items: [Vod] {
        let base = SearchNorm.tokens(q).isEmpty ? inCat : found
        return byName ? base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : base
    }
    private var cats: [Category] { series ? model.seriesCats : model.movieCats }
    private var catName: String { cats.first { $0.id == cat }?.name ?? String(localized: "الكل") }

    /// الآيباد: العنوان، وجنبه كبسولة زجاج فيها التصنيف والترتيب
    private var padHeader: some View {
        HStack(spacing: 10) {
            Text(series ? String(localized: "المسلسلات") : String(localized: "الأفلام")).font(.largeTitle.weight(.bold))
            Spacer()
            HStack(spacing: 0) {
                Menu {
                    Picker(String(localized: "التصنيف"), selection: $cat) {
                        Text("الكل").tag("")
                        ForEach(cats) { c in Text(c.name).tag(c.id) }
                    }
                } label: {
                    Label("التصنيف: \(catName)", systemImage: "chevron.down").labelStyle(TrailingIcon())
                        .font(.subheadline).padding(.horizontal, 14).frame(height: Btn.regular).contentShape(Rectangle())
                }
                Rectangle().fill(.primary.opacity(0.18)).frame(width: 1, height: 20)
                Menu {
                    Picker(String(localized: "الترتيب"), selection: $byName) {
                        Text("الأحدث").tag(false)
                        Text("بالاسم").tag(true)
                    }
                } label: {
                    Label(byName ? String(localized: "بالاسم") : String(localized: "الأحدث"), systemImage: "chevron.down").labelStyle(TrailingIcon())
                        .font(.subheadline).padding(.horizontal, 14).frame(height: Btn.regular).contentShape(Rectangle())
                }
            }
            .foregroundStyle(.primary)
            .glass(Btn.regular / 2, interactive: true)
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    var body: some View {
        grid.onAppear { if !started { started = true; if !startCat.isEmpty { cat = startCat } } }
    }

    private var grid: some View {
        ScrollView {
            if isPad { padHeader }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    if !isPad { sortChip }           // الآيفون: الترتيب أول كبسولة
                    chip(String(localized: "الكل"), "")
                    ForEach(series ? model.seriesCats : model.movieCats) { c in chip(c.name, c.id) }
                }.padding(.horizontal, 16)
            }
            // الآيفون: «الكل» = كل الأفلام بالشبكة (الرفوف صارت بصفحة الأفلام نفسها — كانت تتكرر هنا)
            if isPad && cat.isEmpty && SearchNorm.tokens(q).isEmpty {
                phoneShelves          // (الكل): بأسلوب تطبيق Apple TV — بطاقة كبيرة ورفوف لكل تصنيف (الآيفون والآيباد)
            } else {
            LazyVGrid(columns: isPad ? [GridItem(.adaptive(minimum: 130), spacing: 12)]
                                     : Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                ForEach(items) { v in
                    DetailsLink(vod: v) {
                        VStack(alignment: .leading, spacing: 4) {
                            VodPoster(vod: v).aspectRatio(2 / 3, contentMode: .fit)    // بدون ظل: عشرات الظلال بالشبكة تثقل التمرير
                            Text(TMDB.displayName(v.name)).font(.caption).lineLimit(1).foregroundStyle(.primary)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(v.name)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(16)
            .padding(.bottom, 80)
            }
        }
        .overlay {
            if items.isEmpty {
                if !q.isEmpty {
                    ContentUnavailableView.search(text: q)
                } else if !model.loading {
                    ContentUnavailableView(series ? String(localized: "لا توجد مسلسلات") : String(localized: "لا توجد أفلام"), systemImage: series ? "tv" : "film",
                                           description: Text(cat.isEmpty ? String(localized: "اسحب الرئيسية للأسفل لتحديث القوائم") : String(localized: "هذا التصنيف فارغ")))
                }
            }
        }
        .navigationTitle(series ? String(localized: "المسلسلات") : String(localized: "الأفلام"))
        .scrollDismissesKeyboard(.interactively)
        .modifier(TopBar(query: $q, prompt: series ? String(localized: "ابحث في المسلسلات") : String(localized: "ابحث في الأفلام"),
                         title: isPad ? (series ? String(localized: "المسلسلات") : String(localized: "الأفلام")) : phoneTitle,
                         largeTitle: true, back: true))
        .task(id: "\(q)|\(cat)|\(model.contentRev)") {
            let t = SearchNorm.tokens(q); guard !t.isEmpty else { return }
            let r = await SearchNorm.filter(inCat, t) { $0.name }
            if !Task.isCancelled { found = r }
        }
    }

    /// الآيفون: العنوان = التصنيف المختار أو «كل الأفلام/المسلسلات»
    private var phoneTitle: String {
        cat.isEmpty ? (series ? String(localized: "كل المسلسلات") : String(localized: "كل الأفلام")) : catName
    }

    /// الآيفون: كبسولة الترتيب (الأحدث / بالاسم)
    private var sortChip: some View {
        Menu {
            Picker(String(localized: "الترتيب"), selection: $byName) {
                Text("الأحدث").tag(false)
                Text("بالاسم").tag(true)
            }
        } label: {
            Label(byName ? String(localized: "بالاسم") : String(localized: "الأحدث"), systemImage: "arrow.up.arrow.down")
                .font(.subheadline).padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(Color.primary)
                .background(Theme.surface, in: Capsule())
                .contentShape(Capsule())
        }
    }

    private func chip(_ t: String, _ id: String) -> some View {
        let on = cat == id
        return Button { cat = id } label: {
            Text(t).font(.subheadline).padding(.horizontal, 14).padding(.vertical, 8)
                .contentShape(Capsule())
                .fontWeight(on ? .semibold : .regular)
                // الآيفون (أسلوب Apple TV): المختار كبسولة بلون الكتابة والكتابة عكسها
                .foregroundStyle(on ? Theme.bg : Color.primary)
                .background(on ? Color.primary : Theme.surface, in: Capsule())
                .touch44()
        }
        .buttonStyle(.plain)
        // (بدون زجاج: عشرات الأزرار الزجاجية بصف واحد ثقيلة جدا على iOS 26 — إرشادات آبل: الزجاج بقلة)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: الآيفون (الكل): بطاقة كبيرة فوق، وبعدها رف لكل تصنيف

    private var phoneShelves: some View {
        let all = series ? model.seriesList : model.movies
        var byCat: [String: [Vod]] = [:]
        for v in all where (byCat[v.categoryId]?.count ?? 0) < 15 { byCat[v.categoryId, default: []].append(v) }
        let shelves = cats.compactMap { c -> (Category, [Vod])? in
            guard let l = byCat[c.id], !l.isEmpty else { return nil }
            return (c, l)
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            if let f = all.first {
                DetailsLink(vod: f) {
                    ZStack(alignment: .bottomLeading) {
                        Poster(url: f.icon, radius: 18).posterZoomSource()
                            .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .allowsHitTesting(false)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(series ? "أحدث المسلسلات" : "أحدث الأفلام").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                            Text(f.name).font(.title2.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                        }
                        .padding(16)
                    }
                    .frame(height: isPad ? 320 : 210)
                    .contentShape(Rectangle())
                }
                .padding(.horizontal, isPad ? 24 : 16).padding(.top, 12)
                .accessibilityLabel(f.name)
            }
            ForEach(shelves, id: \.0.id) { sh in
                let c = sh.0
                let list = sh.1
                HStack {
                    Text(c.name).font(.title3.weight(.bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { cat = c.id } label: { Text("الكل").font(.callout.weight(.medium)).foregroundStyle(Theme.muted) }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 10)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(list) { v in
                            DetailsLink(vod: v) {
                                VStack(alignment: .leading, spacing: 5) {
                                    VodPoster(vod: v, radius: 12).frame(width: isPad ? 150 : 110, height: isPad ? 225 : 165)
                                    Text(TMDB.displayName(v.name)).font(.footnote.weight(.medium)).lineLimit(1).foregroundStyle(.primary)
                                }
                                .frame(width: isPad ? 150 : 110, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(v.name)
                        }
                    }
                    .scrollTargetLayout().padding(.horizontal, 16)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
        .padding(.bottom, 90)
    }
}

// MARK: - صفحة الفيلم/المسلسل: المشغل ثابت فوق، والتفاصيل والحلقات تتحرك تحته

struct DetailsView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    let vod: Vod
    var autoplayKey: String? = nil
    /// داخل صفحة التشغيل (الجوال): المشغل فوق تابع للصفحة نفسها، هنا التفاصيل والحلقات بس
    var inPanel = false
    /// الجوال (الصفحة فوق كل شي): زر الرجوع حقها — بدون شريط تنقل النظام
    var onBack: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vsize

    // بدون قيم أولية: تتعين مرة وحدة في init (SDK 27 خلى @State ماكرو)
    @State private var plot: String
    @State private var meta: String
    @State private var seasons: [Int: [Episode]]
    @State private var season: Int
    @State private var loaded: Bool
    @State private var didLoad = false
    @State private var playTaps = 0
    /// تفاصيل إضافية من السيرفر (طاقم العمل، البلد، الجودة، الصوت…) — أقسام أسفل الصفحة (زي Apple TV)
    @State private var extra = DetailsExtra()
    @State private var aboutOpen = false
    /// البوستر الأكبر من تفاصيل السيرفر (صورة الواجهة فوق) — فاضي = بوستر القائمة
    @State private var bigPoster = ""
    /// البوستر من TMDB مباشرة (ما ينتظر السيرفر) — له الأولوية
    @State private var tmdbPoster = ""
    /** البحث بـ TMDB خلص وما لقى (أو النت فشل): بعدها بس نعرض صورة السيرفر */
    @State private var tmdbDone = false
    /// كم انسحبت الصفحة لتحت وهي بأولها (تكبير صورة الواجهة) — iOS 18+
    /// (بصندوق لحاله: يتغير مع كل بكسل، والصفحة كلها كانت تنبني من جديد معه — الحين يقراه تأثير الصورة بس)
    @State private var over = PullBox()
    /// تفاصيل الفيلم/المسلسل ما وصلت من السيرفر: سطر «إعادة المحاولة» مكان القصة
    @State private var infoFailed = false
    @MainActor static var extraCache: [String: DetailsExtra] = [:]
    /// مكان زر التشغيل على الشاشة: المشغل يكبر منه ويرجع له لما تسكره
    @State private var heroBox = FrameBox()
    /// التيزر ورا البوستر الكبير (أكواد يوتيوب: التيزر أول وبعده التريلر) — nil = ما يشتغل
    @State private var teaser: String?
    @State private var teaserShown = false
    /// نزلت بالصفحة والمحتوى غطى البوستر/التيزر: التيزر يختفي وصوته يوقف، ويرجع لما ترجع فوق
    @State private var heroCovered = false
    @AppStorage("heroTrailer") private var heroTrailerOn = true
    /// شعار اسم الفيلم من TMDB (نفس تصميم الاسم بالفيلم)
    /// بالترتيب: الأول الأنسب والباقي احتياط. nil = ينتظر، فاضية = ما فيه (الاسم كتابة)
    @State private var logos: [String]?
    /// كل الشعارات ما تحملت: كتابة
    @State private var logoBroken = false
    /// رقم TMDB اللي الصفحة مبنية عليه (٠ = لسا). تصحح الرقم = الطاقم والحلقات والصور تنعاد
    @State private var metaID = 0
    /// الآيباد: خلفية TMDB العريضة بدون كتابة — nil = ينتظر، "" = ما فيه
    @State private var padBackdrop: String?
    /// الآيباد: عرض الصفحة الفعلي (يصغر لما تنفتح القائمة الجانبية) — الإعلان يتقاس عليه
    @State private var pageW: CGFloat = 0
    /// الصفحة تفتح غامقة لين يتحمل المهم (البوستر وشعار الاسم) وبعدها تطلع كلها مرة وحدة (زي Apple TV) — بحد أقصى ١٫٥ ث
    @State private var ready = false
    /// من TMDB (زي Apple TV): الطاقم بصورهم، حلقات كل موسم بصورها ووصفها، كل الإعلانات، والسلسلة
    @State private var tmCast: [TMDBPerson] = []
    /// القصة من TMDB بلغة التطبيق (لها الأولوية على قصة السيرفر)
    @State private var tmPlot: String?
    @State private var tmSeasons: [Int: [Int: TMDBEpisode]] = [:]
    @State private var tmVideos: [TMDBVideo] = []
    @State private var tmCollection: TMDBCollection?
    @State private var showCollection = false
    /// جزء اخترته من السلسلة: ينفتح بعد ما تختفي قائمتها
    @State private var partPicked: Vod?
    /// الإعلان اللي ضغطته من الصف (nil = الأول)
    @State private var pickedTrailer: String?
    /// التريلر (يوتيوب) من بيانات السيرفر
    @State private var trailer = ""
    @State private var showTrailer = false
    /// صورة عريضة (backdrop) من بيانات السيرفر — الآيباد: خلفية الصفحة فوق
    @State private var backdrop = ""
    /// القصة كاملة (الآيباد: ٣ أسطر وزر "المزيد")
    @State private var plotOpen = false
    /// معلومات منفصلة (أسلوب Apple TV): التصنيفات فوق تحت الاسم، والسنة والمدة والتقييم تحت القصة
    @State private var genres = ""
    @State private var year = ""
    @State private var duration = ""
    @State private var rating = ""
    @MainActor static var infoCache: [String: (genres: String, year: String, duration: String, rating: String)] = [:]
    /** "وين وصلت" بسطر المعلومات — تنثبت أول ما تنفتح الصفحة (ما تتغير وأنت تتفرج = الصفحة ما "تتحدث") */
    @State private var resumeFrozen: String? = nil
    @Environment(\.openURL) private var openURL
    @MainActor static var trailers: [String: String] = [:]
    @MainActor static var backdrops: [String: String] = [:]
    private var backdropURL: String { backdrop.isEmpty ? (Self.backdrops[ck] ?? "") : backdrop }
    /// أكواد يوتيوب (الأحسن أول، مفصولة بفاصلة) — TMDB الرسمي أول وبعده السيرفر
    private var trailerIDs: String {
        let t = (trailer.isEmpty ? (Self.trailers[ck] ?? "") : trailer).trimmingCharacters(in: .whitespaces)
        return t.components(separatedBy: ",").map { PhoneHomeTV.youtubeID($0) }.filter { !$0.isEmpty }.joined(separator: ",")
    }
    /// التريلر الأول (الرسمي): هو اللي يشتغل بملء الشاشة — ولو يوتيوب يمنع تضمينه يفتح بيوتيوب نفسه
    private var trailerID: String { trailerIDs.components(separatedBy: ",").first ?? "" }

    private var key: String { vod.isSeries ? "series:\(vod.id)" : "movie:\(vod.id)" }
    /// مفتاح المحفوظ بالذاكرة: مع الحساب (نفس الرقم عند مزود ثاني عمل ثاني)
    @MainActor static func scoped(_ k: String) -> String { AppModel.shared.currentId + "|" + k }
    private var ck: String { Self.scoped(key) }
    @MainActor static func forgetAll() { cache = [:]; infoCache = [:]; extraCache = [:]; trailers = [:]; backdrops = [:]; DetailsScroll.y = [:]; TapOrigin.episodes = [:] }
    @MainActor static func forgetSeries() { cache = cache.filter { !$0.key.contains("|series:") } }
    /// المشغل داخل الصفحة: الآيباد بس (الجوال: صفحة التشغيل فوق تعرضه)
    /// الجوال (زي الأندرويد): الفيديو يشتغل مكان الصورة فوق بنفس الصفحة — داخل اللوحة الفيديو تبع اللوحة نفسها
    private var showInline: Bool { !PlayerController.phone && playingHere }

    /// التفاصيل اللي تحملت: صفحة التشغيل تفتح فيها على طول (بدون ما تنعاد وترمش)
    @MainActor static var cache: [String: (plot: String, meta: String, seasons: [Int: [Episode]], season: Int)] = [:]

    init(vod: Vod, autoplayKey: String? = nil, inPanel: Bool = false, onBack: (() -> Void)? = nil) {
        self.vod = vod; self.autoplayKey = autoplayKey; self.inPanel = inPanel; self.onBack = onBack
        let c = Self.cache[Self.scoped(vod.isSeries ? "series:\(vod.id)" : "movie:\(vod.id)")]
        self.plot = c?.plot ?? ""; self.meta = c?.meta ?? ""
        self.seasons = c?.seasons ?? [:]; self.season = c?.season ?? 1
        self.loaded = c != nil
    }
    private func saveCache() { Self.cache[ck] = (plot, meta, seasons, season) }

    /// الجوال: التشغيل يفتح صفحة التشغيل فوق كل شي (تنسحب لتحت وتصير مشغل صغير)، وهالصفحة تسكر تحتها
    private func openWatch() {
        guard PlayerController.phone || isPad, !inPanel else { return }
        // أسلوب Apple TV: المشغل بملء الشاشة فوق الصفحة (والصفحة تبقى تحته)
        var t0 = Transaction(); t0.disablesAnimations = true
        withTransaction(t0) { pc.watchLive = nil; pc.watchVod = nil; pc.mini = false }
        // يكبر من نص اللي ضغطته (الحلقة، أو زر التشغيل لو ظاهر) ويرجع له — غير كذا من نص الشاشة
        let b = TapOrigin.rect ?? heroBox.rect ?? .zero
        TapOrigin.rect = nil
        let screenH = PhoneHomeTV.screenH
        pc.inlineFrame = b.width > 0 && b.minY > 40 && b.maxY < screenH - 40 ? b.pressPoint() : .zero
        pc.appleFull = true
        pc.autoFullscreen = true
        pc.fullscreen = true
    }
    private var playingHere: Bool {
        guard let r = pc.req else { return false }
        return vod.isSeries ? r.seriesId == vod.id : r.key == "movie:\(vod.id)"
    }

    var body: some View {
        #if DEBUG
        let _ = QAProbe.count("DetailsView")
        #endif
        Group {
            // الآيباد بنفس تصميم الآيفون (أسلوب Apple TV) — بإعلان عريض
            if (PlayerController.phone || isPad) && !inPanel { phoneBody } else { classicBody }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // (كان هنا "تجهيز الاتصال" بطلب للفيلم قبل التشغيل — انشال: سيرفرات الاشتراك باتصال واحد تحسبه اتصال
        //  وترفض التشغيل الحقيقي بعده = الفيلم يدور ما يبدأ)
        // الآيباد: رجعت أو رحت لقسم ثاني وهو شغال = يوقف ويحفظ وين وقفت
        // (الجوال: التشغيل بصفحته الخاصة فوق كل شي، تسحبها لتحت تصير مشغل صغير)
        .onDisappear {
            teaser = nil; teaserShown = false          // طلعت من الصفحة: التيزر وصوته يوقف على طول
            if !PlayerController.phone, playingHere { pc.leftHost() }
            // الجوال: رجعت من الصفحة وهو شغال = يصير نافذة عائمة (زي الأندرويد)، وتكبيرها يفتح صفحته
            else if PlayerController.phone, !inPanel, playingHere, !pc.mini, !pc.fullscreen, pc.watchVod == nil {
                pc.watchLive = nil
                pc.watchVod = vod
                withAnimation(PanelHost.ease(1)) { pc.mini = true }
            }
        }
        .onChange(of: season) { _, _ in if loaded { saveCache() } }
        // حلقات الموسم من TMDB (الصور والوصف) — كل ما تغير الموسم
        // (الرقم جزء من المهمة: وصل رقم أصح من السيرفر = تنلغي وتبدأ بالصح)
        .task(id: "tmse|\(vod.id)|\(season)|\(metaID)|\(vod.isSeries)|\(AppLang.isArabic)") {
            guard vod.isSeries, tmSeasons[season] == nil else { return }
            let n = season, id = metaID
            for i in 0..<4 {
                if let m = await TMDB.seasonOrFail(vod, n) {
                    if !Task.isCancelled, id == metaID, !m.isEmpty { withAnimation(.calm(.smooth(duration: 0.45))) { tmSeasons[n] = m } }
                    return
                }
                try? await Task.sleep(for: .seconds(1.5 * Double(i + 1)))          // فشل مؤقت
                if Task.isCancelled { return }
            }
        }
    }

    // MARK: الآيفون — أسلوب Apple TV

    /// نسخة من صفحة الفيلم في تطبيق Apple TV (الآيفون):
    /// صورة كبيرة فوق تذوب بلونها، عليها «جديد» والاسم والتصنيفات وزر تشغيل أبيض وزر ✓، والقصة بسطرين و«المزيد»،
    /// وسطر السنة والمدة والشارات — بعدها الحلقات (مسلسل)، الإعلانات، ذات صلة، طاقم العمل، حول، معلومات، اللغات
    private var phoneBody: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY >= -2 } action: { DetailsNav.shared.atTop = $0 }
                if isPad || landscapeLayout { padHero } else { phoneHero }
                VStack(alignment: .leading, spacing: 34) {
                    if !isPad, loaded, (vod.isSeries ? seasons.isEmpty : (infoFailed && plot.isEmpty)) { retryRow }
                    if vod.isSeries, isPad || !loaded || !seasons.isEmpty { episodes }
                    trailerShelf.id("trailers")
                    similarShelf.id("related")
                    castShelf.id("cast")
                    collectionShelf.id("collection")
                    aboutCard.id("about")
                    infoSection.id("info")
                    languagesSection.id("langs")
                }
                .padding(.horizontal, 16)
                .padding(.top, 26)
            }
            .padding(.bottom, 120)            // آخر شي يطلع فوق شريط التبويبات
            .environment(\.layoutDirection, landscapeLayout ? .leftToRight : AppLang.direction)      // أفقي: كل شي من اليسار
            // سحبة الإغلاق: ارتداد التمرير (rubber band) كان ينزّل المحتوى والبوستر لحالهم داخل الصفحة ويبان فراغ أسود فوقهم.
            // نلغي هالإزاحة = البوستر والمحتوى يثبتون مع الصفحة والصفحة كلها هي اللي تتحرك
            .modifier(HoldWhileClosing(box: over))
        }
        .scrollIndicators(.hidden)
        // عرض الصفحة من الحاوية نفسها (مو من المحتوى): قبل كان يقيس عرض المحتوى اللي هو نفسه بعرض الإعلان (= عرض الشاشة كامل)
        // = الصفحة أعرض من مكانها بعرض القائمة الجانبية وتتوسّط = نصها يدخل تحت القائمة
        .modifier(VisibleScrollWidth { w in
            guard isPad, w > 0, abs(w - pageW) > 1 else { return }
            var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { pageW = w }      // فوراً: البوستر يعبي المكان من أول لحظة
        })
        .sharedScroll(key, restore: false)
        .modifier(OverPull(box: over))
        .modifier(SideEdgeClear())              // الآيباد: الشعار والأزرار جنب القائمة الجانبية واضحة
        .opacity(ready ? 1 : 0)
        .task { await prepareOpen() }
        .background(Theme.bg)
        .ignoresSafeArea(.container, edges: .top)
        // أزرار فوق (رجوع، تحميل ومشاركة) نرسمها بأنفسنا بدل شريط التنقل حق النظام:
        // شريط النظام كان يغير المنطقة الآمنة بعد ما تخلص حركة الفتح = الصفحة تنط لفوق آخر الحركة
        .overlay(alignment: .top) { phoneTopBar }
        .fullScreenCover(isPresented: $showTrailer, onDismiss: { pickedTrailer = nil }) { TrailerPlayer(videoID: pickedTrailer ?? trailerID) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("demoScrollDetails"))) { n in
            withAnimation(.calm(.smooth(duration: 0.6))) { proxy.scrollTo(n.object as? String ?? "", anchor: .top) }
        }
        #endif
        }
    }

    /// يجهز المهم قبل ما تطلع الصفحة: البوستر الكبير (النسخة السريعة) وشعار الاسم — جاهزين بالذاكرة = يطلعون مع الصفحة بدون رمشة
    private func prepareOpen() async {
        if ready { return }
        let W = Self.screenW, sc = Screen.scale
        // الاثنين بالتوازي، وننتظرهم لين ١٫٥ ث بس (اللي ما خلص يكمل تحميل ويطلع لما يوصل)
        let poster = Task { () -> Void in
            if isPad {
                // الآيباد: الخلفية العريضة بمقاس الإعلان
                guard let b = await TMDB.backdrop(vod), let u = CachedImage.imageURL(b) else { return }
                _ = await ImageStore.shared.load(u, px: W * sc * 1.6)
                return
            }
            guard let p = await TMDB.poster(vod), let u = CachedImage.imageURL(TMDB.preview(p)) else { return }
            _ = await ImageStore.shared.load(u, px: W * 1.5 * sc * 1.6)
        }
        let logo = Task { () -> Void in
            guard let l = await TMDB.logos(vod)?.first, let u = CachedImage.imageURL(l) else { return }
            _ = await ImageStore.shared.load(u, px: max(min(W * 0.72, 320), 100) * sc)
        }
        let waitBoth = Task { await poster.value; await logo.value }
        let start = Date()
        let finished = DoneFlag()
        Task { await waitBoth.value; finished.v = true }
        while !finished.v, Date().timeIntervalSince(start) < 1.5, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
        withAnimation(.calm(.smooth(duration: 0.4))) { ready = true }
    }

    /// المسافة من فوق الشاشة (تحت الساعة) — ثابتة من النافذة، ما تتغير وقت الحركات
    static var topInset: CGFloat {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        return scene?.windows.first { $0.isKeyWindow }?.safeAreaInsets.top ?? 47
    }
    static var screenW: CGFloat {
        Screen.window.width
    }
    static var winH: CGFloat {
        Screen.window.height
    }
    /// الوضع الأفقي: الآيفون (ارتفاع مضغوط) أو الآيباد لما العرض أكبر من الطول — العنوان والبوستر والمحتوى كله يبدأ من اليسار
    private var landscapeLayout: Bool {
        isPad ? Self.screenW > Self.winH : vsize == .compact
    }

    /// زر رجوع دائري يسار، وكبسولة زجاج يمين فيها التحميل والمشاركة (زي Apple TV)
    private var phoneTopBar: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button { teaser = nil; teaserShown = false; onBack() } label: {
                    Image(systemName: "chevron.backward").font(.title3.weight(.semibold)).frame(width: 46, height: 46)
                }
                .glassCircle()
                .accessibilityLabel("رجوع")
            }
            Spacer()
            // زر الصوت: يطلع لما يشتغل التيزر (مكتوم من البداية)
            if teaserShown { HeroMediaButtons(size: 46).transition(.opacity.combined(with: .scale(scale: 0.8))) }
            HStack(spacing: 0) {
                if !vod.isSeries {
                    DownloadButton(req: { movieRequest() }, key: "movie:\(vod.id)", size: 46)
                }
                ShareLink(item: vod.name) {
                    Image(systemName: "square.and.arrow.up").font(.title3.weight(.medium)).frame(width: 46, height: 46).offset(y: -1)
                }
                .accessibilityLabel(String(localized: "مشاركة"))
            }
            .padding(.horizontal, 3)
            // زجاج بلمسة غامقة: الزجاج العادي فوق صورة فاتحة (سما) يقلب أبيض والأيقونات البيضاء تختفي (بان بالمحاكي)
            .glassTint(23, .black.opacity(0.3))
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 16)
        .padding(.top, Self.topInset)
        .ignoresSafeArea(edges: .top)
        .animation(.calm(.smooth(duration: 0.45)), value: teaserShown)
    }

    /// زر التشغيل: لو فيه «وين وصلت» = ▶ وخط التقدم والوقت الباقي (زي Apple TV)، غير كذا «تشغيل»
    @ViewBuilder private var playPillLabel: some View {
        let h: HistoryItem? = vod.isSeries ? resumeEpisode().flatMap { e in model.history.first { $0.key == "ep:\(e.0.id)" } }
                                           : model.history.first { $0.key == "movie:\(vod.id)" }
        if let h, h.dur > 0, h.pos > 30, !h.finished {
            HStack(spacing: 10) {
                Image(systemName: "play.fill")
                Capsule().fill(.black.opacity(0.2)).frame(width: 58, height: 5)
                    .overlay(alignment: .leading) { Capsule().fill(.black).frame(width: 58 * max(0.08, min(1, h.pos / h.dur)), height: 5) }
                Text(fmtLeft(max(0, h.dur - h.pos))).monospacedDigit()
            }
            .font(.title3.weight(.semibold))
            .environment(\.layoutDirection, .leftToRight)
            // قارئ الشاشة كان يقول «١د» بس
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: String(localized: "متابعة") + " · " + fmtLeft(max(0, h.dur - h.pos))))
        } else {
            Label(primaryTitle, systemImage: "play.fill").font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    /// الباقي بالدقايق: "1h 50m" ← «١س ٥٠د»
    private func fmtLeft(_ s: Double) -> String {
        let m = Int(s / 60), h = m / 60
        return h > 0 ? String(localized: "\(h)س \(m % 60)د") : String(localized: "\(max(1, m))د")
    }

    private var phoneTopMeta: String {
        [vod.isSeries ? String(localized: "مسلسل") : String(localized: "فيلم"), genres].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// انضاف من شهر أو أقل
    private var isNew: Bool {
        vod.added > 0 && Date().timeIntervalSince1970 - Double(vod.added) < 30 * 86400
    }

    /// الواجهة: الصورة بعرض الشاشة فوق (ورا الساعة)، وتحتها نفس الصورة مغبشة وغامقة تكمل لين آخر سطر المعلومات —
    /// بعدها حد مستقيم والصفحة سوداء (زي Apple TV بالضبط). الكتابة فوقها بيضاء دايم
    /// الآيباد (زي Apple TV): خلفية عريضة بدون كتابة بعرض الصفحة والتيزر فيها، والاسم بتصميمه والأزرار والقصة تحت بالبداية
    private var padHero: some View {
        let land = landscapeLayout
        let compact = !isPad
        let W = compact ? Self.screenW : (pageW > 0 ? pageW : Self.screenW)
        let H = compact ? max(250, min(W * 0.5, Self.winH * 0.96)) : min(W * 0.56, PhoneHomeTV.screenH * 0.82)
        let tm = !tmdbPoster.isEmpty ? tmdbPoster : (TMDB.cachedPoster(vod) ?? "")
        let posterURL = !tm.isEmpty ? TMDB.preview(tm) : CachedImage.hiRes(bigPoster.isEmpty ? vod.icon : bigPoster)
        let pw: CGFloat = compact ? 84 : 112
        return ZStack(alignment: .bottomLeading) {
            padArt
            HStack(alignment: .bottom, spacing: compact ? 14 : 18) {
                // أفقي: البوستر جنب العنوان (يسار)
                if land {
                    Poster(url: posterURL, radius: 10, placeholder: true)
                        .frame(width: pw, height: pw * 1.5)
                        .shadow(color: .black.opacity(0.4), radius: 10, y: 3)
                }
                VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                    // الاسم وتحته التصنيف بكبسولة بحدود شفافة (زي Apple TV) بمنتصف الاسم
                    VStack(alignment: .center, spacing: 6) {
                        padTitleArt(compact: compact)
                        Text(phoneTopMeta).font(compact ? .caption : .subheadline).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 4)
                            .background(.white.opacity(0.08), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.45), lineWidth: 1))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    HStack(spacing: compact ? 10 : 14) {
                        Button { startPrimary() } label: {
                            playPillLabel
                                .foregroundStyle(.black)
                                .padding(.horizontal, compact ? 20 : 26)
                                .frame(minWidth: compact ? 150 : 200).frame(height: compact ? 44 : 52)
                                .background { HoloPill() }
                                .contentShape(Capsule())
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { heroBox.rect = $0 }
                        }
                        .buttonStyle(PressCard(scale: 0.95))
                        .sensoryFeedback(.impact(weight: .light), trigger: playTaps)
                        Button { model.toggleFav(key) } label: {
                            Image(systemName: model.isFav(key) ? "checkmark" : "plus")
                                .font(.title2.weight(.semibold)).foregroundStyle(.white)
                                .frame(width: compact ? 44 : 52, height: compact ? 44 : 52)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .glassCircle()
                        .accessibilityLabel(model.isFav(key) ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
                    }
                    .padding(.top, 4)
                    VStack(alignment: .leading, spacing: 10) {
                        phonePlot
                        if !compact { phoneInfoRow }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: compact ? 440 : 500, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 28 : 44).padding(.bottom, compact ? 16 : 30)
        }
        .frame(width: W, height: H)
        // أفقي: العنوان والبوستر يسار (حتى بالعربي)، وزر الرجوع يبقى يمين
        .environment(\.layoutDirection, land ? .leftToRight : AppLang.direction)
        .task(id: "teaser|\(heroTrailerOn)|\(pc.req == nil)") {
            if teaser != nil { withAnimation(.calm(.smooth(duration: 0.54))) { teaser = nil; teaserShown = false } }
            guard heroTrailerOn, pc.req == nil else { return }
            // القائمة تتجهز من لحظة الضغط (DetailsNav.open) — هنا ننتظر بس لين تخلص حركة الفتح تقريباً (قبل: ٠٫٨ث + بعدها يبدأ الطلب)
            let t0 = Date()
            let ids = await TMDB.trailerList(vod, info: nil, server: trailer, teaserFirst: true, vertical: true)
            let left = 0.35 - Date().timeIntervalSince(t0)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            if Task.isCancelled || ids.isEmpty || pc.req != nil { return }
            teaserShown = false; teaser = ids
        }
        .clipShape(OpenTop())
        .environment(\.colorScheme, .dark)
    }

    /// الآيباد: اسم الفيلم بتصميمه بالبداية (وإذا ما فيه = كتابة)
    @ViewBuilder private func padTitleArt(compact: Bool = false) -> some View {
        let logo = logos ?? TMDB.cachedLogos(vod)
        if let logo, let l = logo.first, !logoBroken {
            Poster(url: l, radius: 0, contentMode: .fit, placeholder: false, fallbacks: Array(logo.dropFirst()), onFail: { logoBroken = true }, align: .center)
                .frame(width: compact ? 240 : 360, height: compact ? 64 : 110)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 2)
                .accessibilityLabel(vod.name)
                .transition(.opacity)
        } else {
            Text(TMDB.title(vod)).font(.system(size: compact ? 30 : 44, weight: .black)).lineLimit(2).minimumScaleFactor(0.5)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 2)
                .opacity(logo == nil ? 0 : 1)
        }
    }

    /// الآيباد: الخلفية العريضة (TMDB بدون كتابة ← خلفية السيرفر ← البوستر) والتيزر فوقها، وتظليل من جهة الكتابة ومن تحت
    private var padArt: some View {
        let bd = padBackdrop ?? TMDB.cachedBackdrop(vod) ?? ""
        let url = !bd.isEmpty ? bd : (padBackdrop == nil ? "" : (backdropURL.isEmpty ? CachedImage.hiRes(vod.icon) : backdropURL))
        return ZStack {
            Theme.bg
            if !url.isEmpty { Poster(url: url, radius: 0, placeholder: false).id(url).transition(.opacity) }
            if let t = teaser {
                HeroTrailer(videoID: t,
                            onPlaying: { withAnimation(.calm(.smooth(duration: 0.6))) { teaserShown = true } },
                            onEnd: { withAnimation(.calm(.smooth(duration: 0.5))) { teaserShown = false; teaser = nil } },
                            onHide: { withAnimation(.calm(.smooth(duration: 0.4))) { teaserShown = false } },
                            muted: HeroSound.shared.muted || heroCovered,
                            cc: HeroCaptions.shared.on)
                    .id(t)
                    .opacity(teaserShown && !heroCovered ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if teaserShown { HeroCaptionText(topPadding: Self.topInset + 46 + 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
            // جهة العنوان: أسود — ووقت التيزر رمادي وتحته بلر (زي الآيفون)، ومن تحت يذوب بلون الصفحة (رمادي وقت التيزر)
            PadSideShade(playing: teaser != nil && teaserShown)
            HeroShade()            // من تحت: يذوب بلون الصفحة (الرمادي والبلر عند العنوان بس)
        }
        .modifier(ExtendUnderSidebar())          // الخلفية تمتد ورا القائمة الجانبية مغبشة (بدون فراغ أسود)
        .animation(.calm(.smooth(duration: 0.54)), value: url)
        .allowsHitTesting(false)
    }

    private var phoneHero: some View {
        let W = Self.screenW
        return VStack(spacing: 0) {
            Color.clear.frame(height: W * 1.5 - 250)
            VStack(spacing: 12) {
                if isNew {
                    Text("جديد").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(.black.opacity(0.3), in: Capsule())
                }
                titleArt(W)
                Text(phoneTopMeta).font(.body).foregroundStyle(.white.opacity(0.9))
                HStack(spacing: 18) {
                    Button { startPrimary() } label: {
                        playPillLabel
                            .foregroundStyle(.black)
                            .padding(.horizontal, 26)
                            .frame(minWidth: W * 0.43).frame(height: 54)
                            .background { HoloPill() }
                            .contentShape(Capsule())
                            // مكان زر التشغيل: المشغل يكبر منه ويرجع له
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { heroBox.rect = $0 }
                    }
                    .buttonStyle(PressCard(scale: 0.95))
                    .sensoryFeedback(.impact(weight: .light), trigger: playTaps)
                    Button { model.toggleFav(key) } label: {
                        Image(systemName: model.isFav(key) ? "checkmark" : "plus")
                            .font(.title2.weight(.semibold)).foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .glassCircle()
                    .accessibilityLabel(model.isFav(key) ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
                    .sensoryFeedback(.selection, trigger: model.isFav(key))
                }
                .padding(.top, 6)
                VStack(alignment: .leading, spacing: 10) {
                    phonePlot
                    phoneInfoRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(.bottom, 18)
        }
        .frame(width: W)
        .background(alignment: .top) { heroArt(W).accessibilityHidden(true) }          // صورة ديكور: الاسم والتفاصيل مكتوبة
        // التيزر ورا البوستر الكبير (زي الرئيسية): يبدأ بعد ما تستقر الصفحة، ويوقف لو شغلت شي
        .task(id: "teaser|\(heroTrailerOn)|\(pc.req == nil)") {
            if teaser != nil { withAnimation(.calm(.smooth(duration: 0.54))) { teaser = nil; teaserShown = false } }
            guard heroTrailerOn, pc.req == nil else { return }
            // القائمة تتجهز من لحظة الضغط (DetailsNav.open) — هنا ننتظر بس لين تخلص حركة الفتح تقريباً (قبل: ٠٫٨ث + بعدها يبدأ الطلب)
            let t0 = Date()
            let ids = await TMDB.trailerList(vod, info: nil, server: trailer, teaserFirst: true, vertical: true)
            let left = 0.35 - Date().timeIntervalSince(t0)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            if Task.isCancelled || ids.isEmpty || pc.req != nil { return }
            teaserShown = false; teaser = ids
        }
        // قص من الجوانب وتحت بس — فوق مفتوح عشان الصورة لما تكبر وقت السحب لتحت تغطي الفراغ فوق
        .clipShape(OpenTop())
        .environment(\.colorScheme, .dark)
    }

    /// اسم الفيلم: شعاره من TMDB (نفس تصميمه بالفيلم) — وإذا ما فيه = كتابة
    @ViewBuilder private func titleArt(_ W: CGFloat) -> some View {
        let logo = logos ?? TMDB.cachedLogos(vod)
        if let logo, let l = logo.first, !logoBroken {
            Poster(url: l, radius: 0, contentMode: .fit, placeholder: false, fallbacks: Array(logo.dropFirst()), onFail: { logoBroken = true })
                .frame(width: min(W * 0.72, 320), height: 100)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 2)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(vod.name)
                .transition(.opacity)
        } else {
            Text(TMDB.title(vod))
                .font(.system(size: 40, weight: .black))
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 2)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .opacity(logo == nil ? 0 : 1)          // ينتظر الشعار (أول مرة بس) — ما يطلع الاسم كتابة وبعدين يتبدل
        }
    }

    private func heroArt(_ W: CGFloat) -> some View {
        // البوستر من موقع TMDB مباشرة — صورة السيرفر بس لو TMDB ما لقى (أو طول)
        // رابط TMDB المحفوظ من قبل = يبدأ التحميل من أول فريم (قبل: يستنى البحث يخلص = البوستر يطلع فجأة متأخر)
        let tm = !tmdbPoster.isEmpty ? tmdbPoster : (TMDB.cachedPoster(vod) ?? "")
        let url = !tm.isEmpty ? tm : (tmdbDone ? CachedImage.hiRes(bigPoster.isEmpty ? vod.icon : bigPoster) : "")
        let isTM = !tm.isEmpty
        return ZStack(alignment: .top) {
            // تحت: نفس الصورة مغبشة وغامقة (لون الصورة يكمل خلف الكتابة)
            SoftBackdrop(url: vod.icon, opaque: true)
                .overlay(Color.black.opacity(0.6))
            // فوق: الصورة واضحة وتذوب من تحت
            Color.clear.frame(width: W, height: W * 1.5)
                .overlay { GeometryReader { g in
                    // بوستر القائمة تحت، والأكبر (من التفاصيل) فوقه أول ما يتحمل — بدون رمادي بينهم
                    ZStack {
                        // يطلع بتلاشي خفيف وسريع (وقبله خلفية غامقة — ما تطلع صورة السيرفر وبعدين تتبدل)
                        // TMDB: نسخة أصغر تطلع بسرعة، والأصلية (نفس الصورة بجودة أعلى) تركب فوقها أول ما توصل
                        if !url.isEmpty {
                            ZStack {
                                if isTM { Poster(url: TMDB.preview(url), radius: 0, placeholder: false) }
                                Poster(url: url, radius: 0, placeholder: false)
                            }
                            .id(url).transition(.opacity)
                        }
                        // التيزر ورا البوستر (التيزر أول، وإذا ما فيه = التريلر): يطلع بتلاشي هادي أول ما يبدأ يعرض
                        if let t = teaser {
                            HeroTrailer(videoID: t,
                                        onPlaying: { withAnimation(.calm(.smooth(duration: 0.6))) { teaserShown = true } },
                                        onEnd: { withAnimation(.calm(.smooth(duration: 0.5))) { teaserShown = false; teaser = nil } },
                                        onHide: { withAnimation(.calm(.smooth(duration: 0.4))) { teaserShown = false } },
                                        muted: HeroSound.shared.muted || heroCovered,
                            cc: HeroCaptions.shared.on)
                                .id(t)
                                .opacity(teaserShown && !heroCovered ? 1 : 0)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        // ترجمة التيزر داخل التيزر نفسه (تنزل معه لما تسحب الصفحة)
                        if teaserShown { HeroCaptionText(topPadding: Self.topInset + 46 + 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.calm(.smooth(duration: 0.54)), value: url)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < $0.size.height * 0.5 } action: { v in
                        if v != heroCovered { withAnimation(.calm(.smooth(duration: 0.45))) { heroCovered = v } }
                    }
                    .parallaxScroll(height: g.size.height)
                } }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.62), .init(color: .clear, location: 0.97)],
                                     startPoint: .top, endPoint: .bottom))
            // بلر ذايب ورا الاسم (زي Apple TV): الاسم المكتوب بالبوستر نفسه يغبش وما يتلخبط مع الشعار
            TitleBlur(from: 0.4, to: 0.62)
            // منطقة الكتابة (الاسم والأزرار والقصة) أغمق = تنقرا أوضح
            LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .clear, location: 0.12),
                                   .init(color: .clear, location: 0.36), .init(color: .black.opacity(0.55), location: 0.58),
                                   .init(color: .black.opacity(0.8), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        // سحبت لتحت وأنت بأول الصفحة: الصورة تكبر من تحت لفوق بنفس مسافة السحب
        // (ما يبان آخرها فوق ولا فراغ — زي Apple TV). المسافة من التمرير نفسه (مو الشاشة) = ما تتأثر بحركات الصفحة
        // المسافة = كم انسحبت الصفحة لتحت فعلا (من التمرير نفسه) — صفر وهي واقفة، وصفر وقت سحبة الإغلاق
        // (قبل: من مكانها بالشاشة = الصورة تكبر وهي واقفة، وتكبر جدا وقت سحبة الإغلاق)
        .modifier(StretchUp(box: over))
        .allowsHitTesting(false)
    }

    /// القصة بسطرين، و«المزيد» كبسولة بآخر السطر الثاني (زي Apple TV)
    @ViewBuilder private var phonePlot: some View {
        if !plot.isEmpty {
            if plotOpen || plot.count <= 90 {
                Text(plot).font(.body).foregroundStyle(.white.opacity(0.88))
                    .onTapGesture { withAnimation(.calm(.snappy)) { plotOpen = false } }
                    .accessibilityAddTraits(.isButton)
            } else {
                Text(plot).font(.body).foregroundStyle(.white.opacity(0.88)).lineLimit(2)
                    .padding(.trailing, 70)
                    .overlay(alignment: .bottomTrailing) {
                        Button { withAnimation(.calm(.snappy)) { plotOpen = true } } label: {
                            Text("المزيد").font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 10).padding(.vertical, 3)
                                .background(.white.opacity(0.16), in: Capsule())
                                .padding(.vertical, 10).contentShape(Rectangle()).padding(.vertical, -10)
                        }
                        .buttonStyle(.plain)
                    }
            }
        }
    }

    /// شارة بإطار (التصنيف العمري، الصوت) أو معبّاة (الجودة)
    private func badge(_ t: String, filled: Bool = false) -> some View {
        Text(verbatim: t).font(.caption2.weight(.bold)).lineLimit(1)
            .foregroundStyle(filled ? Color.black : Color.white.opacity(0.85))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background { if filled { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.85)) } }
            .overlay { if !filled { RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.7), lineWidth: 1) } }
    }

    @ViewBuilder private var phoneInfoRow: some View {
        let parts = [year, duration].filter { !$0.isEmpty }
        if !parts.isEmpty || !rating.isEmpty || !extra.age.isEmpty || !extra.quality.isEmpty {
            HStack(spacing: 8) {
                if !parts.isEmpty { Text(parts.joined(separator: " · ")).font(.body).foregroundStyle(.white.opacity(0.8)) }
                if !extra.age.isEmpty { badge(extra.age) }
                if !extra.quality.isEmpty { badge(extra.quality, filled: true) }
                if !extra.channels.isEmpty { badge(extra.channels) }
                if !rating.isEmpty { badge("★ \(rating)") }
            }
        }
    }

    // MARK: أقسام تحت الواجهة (زي Apple TV)

    private func header(_ t: String, chevron: Bool = true) -> some View {
        HStack(spacing: 4) {
            Text(t).font(.title2.weight(.bold))
            if chevron { Image(systemName: "chevron.forward").font(.title3.weight(.bold)).foregroundStyle(.secondary) }
        }
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var trailerShelf: some View {
        if !tmVideos.isEmpty {
            // كل الإعلانات الرسمية (TMDB): صف يتمرر — الصورة والاسم والنوع، والضغط يشغله بملء الشاشة
            let w = isPad ? 300 : Self.screenW * 0.6
            VStack(alignment: .leading, spacing: 12) {
                header(String(localized: "الإعلانات"))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(tmVideos) { v in
                            Button { pickedTrailer = v.key; showTrailer = true } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.clear.frame(width: w, height: w * 9 / 16)
                                        .overlay { Poster(url: "https://img.youtube.com/vi/\(v.key)/hqdefault.jpg", radius: 0) }
                                        .overlay {
                                            Image(systemName: "play.fill").font(.title3).foregroundStyle(.black)
                                                .frame(width: 44, height: 44).background(.white.opacity(0.9), in: Circle())
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(verbatim: TMDB.displayName(v.name)).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                                    Text(v.type).font(.caption).foregroundStyle(Theme.muted)
                                }
                                .frame(width: w, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressCard())
                        }
                    }
                }
                .scrollClipDisabled()
            }
        } else if !trailerID.isEmpty {
            let w = isPad ? 340 : Self.screenW * 0.63
            VStack(alignment: .leading, spacing: 12) {
                header(String(localized: "الإعلانات"))
                Button { showTrailer = true } label: {
                    Color.clear.frame(width: w, height: w * 0.7)
                        .overlay { Poster(url: "https://img.youtube.com/vi/\(trailerID)/hqdefault.jpg", radius: 0) }
                        .overlay {
                            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        }
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("إعلان \(vod.name)").font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                Label(String(localized: "إعلان"), systemImage: "play.fill").font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .foregroundStyle(.white)
                            .padding(14)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.08), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressCard())
                .accessibilityLabel(String(localized: "الإعلان"))
            }
        }
    }

    /// طاقم العمل: دوائر (أول حرفين من الاسم — السيرفر ما يرسل صورهم) والاسم والدور تحت
    @ViewBuilder private var castShelf: some View {
        // من TMDB (بصورهم واسم الشخصية) — وإذا ما فيه: أسماء السيرفر بأول حرفين
        let people: [(String, String, String)] = !tmCast.isEmpty ? tmCast.map { ($0.name, $0.role, $0.photo) }
            : extra.directors.map { ($0, String(localized: "مخرج"), "") } + extra.cast.map { ($0, String(localized: "تمثيل"), "") }
        if !people.isEmpty {
            let d = isPad ? 120 : Self.screenW * 0.265
            VStack(alignment: .leading, spacing: 12) {
                header(String(localized: "طاقم العمل"), chevron: false)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(people.enumerated()), id: \.offset) { _, p in
                            VStack(spacing: 6) {
                                Circle().fill(LinearGradient(colors: [Color.primary.opacity(0.16), Color.primary.opacity(0.07)], startPoint: .top, endPoint: .bottom))
                                    .frame(width: d, height: d)
                                    .overlay { Text(verbatim: Self.initials(p.0)).font(.system(size: d * 0.3, weight: .semibold)).foregroundStyle(.secondary) }
                                    .overlay { if !p.2.isEmpty { Poster(url: p.2, radius: d / 2, placeholder: false).frame(width: d, height: d) } }
                                    .accessibilityHidden(true)
                                Text(verbatim: p.0).font(.subheadline).lineLimit(1)
                                Text(p.1).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            .frame(width: d)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    /// السلسلة (TMDB): كرت فيه بوسترات الأجزاء وجزءك محدد — الضغط يفتح الأجزاء (الموجود بالسيرفر ينفتح)
    @ViewBuilder private var collectionShelf: some View {
        if let c = tmCollection {
            let mine = c.parts.firstIndex { TMDB.match($0.title, year: $0.year, in: [vod]) != nil }
            VStack(alignment: .leading, spacing: 12) {
                header(String(localized: "المجموعة"))
                Button { showCollection = true } label: {
                    HStack(spacing: 14) {
                        HStack(spacing: -18) {
                            ForEach(Array(c.parts.prefix(3).enumerated()), id: \.offset) { i, p in
                                Poster(url: p.poster, radius: 8).frame(width: 58, height: 87)
                                    .overlay { if i == mine { RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white, lineWidth: 2) } }
                                    .shadow(color: .black.opacity(0.4), radius: 4, x: 2)
                                    .zIndex(Double(3 - i))
                            }
                        }
                        .environment(\.layoutDirection, .leftToRight)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: c.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                            Text(mine.map { String(localized: "\(c.parts.count) أفلام · هذا الجزء \($0 + 1)") } ?? String(localized: "\(c.parts.count) أفلام"))
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressCard())
            }
            .sheet(isPresented: $showCollection, onDismiss: { if let v = partPicked { partPicked = nil; DetailsNav.open(v) } }) { CollectionSheet(collection: c, current: vod) { partPicked = $0 } }
        }
    }

    static func initials(_ n: String) -> String {
        n.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined()
    }

    /// حول: بطاقة رمادية فيها الاسم والتصنيفات والقصة (٤ أسطر و«المزيد»)
    @ViewBuilder private var aboutCard: some View {
        if !plot.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                header(String(localized: "حول"), chevron: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: TMDB.title(vod)).font(.title3.weight(.semibold))
                    if !extra.allGenres.isEmpty {
                        Text(verbatim: extra.allGenres.uppercased()).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    Text(plot).font(.body).foregroundStyle(Theme.muted)
                        .lineLimit(aboutOpen ? nil : 4)
                        .padding(.top, 14)
                        .overlay(alignment: .bottomTrailing) {
                            if !aboutOpen && plot.count > 160 {
                                Text("المزيد").font(.body.weight(.bold)).foregroundStyle(.primary)
                                    .padding(.leading, 18)
                                    .background(LinearGradient(colors: [Theme.aboutBG.opacity(0), Theme.aboutBG], startPoint: .leading, endPoint: UnitPoint(x: 0.3, y: 0.5)))
                            }
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Theme.aboutBG, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onTapGesture { withAnimation(.calm(.snappy)) { aboutOpen.toggle() } }
                .accessibilityElement(children: .combine)          // بطاقة وحدة (كان كل سطر زر لحاله)
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func infoRows(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            header(title, chevron: false)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.0).font(.subheadline)
                    Text(verbatim: r.1).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder private var infoSection: some View {
        let rows: [(String, String)] = [
            (String(localized: "تاريخ الإصدار"), extra.released.isEmpty ? year : extra.released),
            (String(localized: "المدة"), duration),
            (String(localized: "التصنيف العمري"), extra.age),
            (String(localized: "بلد الإنتاج"), extra.country),
            (String(localized: "المخرج"), extra.directors.joined(separator: "، ")),
            (String(localized: "التقييم"), rating.isEmpty ? "" : "★ \(rating) / 10"),
            (String(localized: "الجودة"), extra.video),
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty { infoRows(String(localized: "معلومات"), rows) }
    }

    @ViewBuilder private var languagesSection: some View {
        let rows: [(String, String)] = [
            (String(localized: "الصوت الأصلي"), extra.language),
            (String(localized: "الصوت"), extra.audio),
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty { infoRows(String(localized: "اللغات"), rows) }
    }

    private var classicBody: some View {
        VStack(spacing: 0) {
            // المشغل ثابت فوق (ما يتحرك مع القائمة) — ياخذ مقاسه كامل أول (بعرض الصفحة) والباقي للقائمة تحته
            if showInline { InlinePlayer().frame(maxWidth: .infinity).layoutPriority(1) }
            // الجوال: الصورة ثابتة فوق بنفس مقاس الفيديو بالضبط — لما تضغط تشغيل الفيديو ياخذ مكانها
            // والكلام تحته ما يتحرك (نفس المكان ونفس التمرير)
            if PlayerController.phone && !inPanel {
                // (أسلوب Apple TV: الصورة تذوب بالأسود من تحت، وزر التشغيل العريض تحت العنوان)
                Color.black.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { Poster(url: vod.icon, radius: 0).opacity(0.75) }
                    .overlay { LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom).allowsHitTesting(false) }
                    .clipped()
            }
            ScrollView {
                if isPad && !inPanel { padContent } else {
                VStack(alignment: .leading, spacing: 14) {
                    if PlayerController.phone && !inPanel {
                        // الصفحة فوق؟ (السحب لتحت يسكرها بس وهي فوق — غير كذا يمرر عادي)
                        Color.clear.frame(height: 0)
                            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY >= -2 } action: { DetailsNav.shared.atTop = $0 }
                    }
                    if !showInline && !inPanel && !PlayerController.phone {
                        Poster(url: vod.icon, radius: 0).frame(height: 230).clipped().opacity(0.55)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        if PlayerController.phone && !inPanel {
                            phoneHeader          // الآيفون: العنوان بالنص وزر تشغيل عريض (أسلوب Apple TV)
                        } else {
                        if !metaLine.isEmpty { Text(metaLine).font(.subheadline).foregroundStyle(Theme.muted) }
                        Text(TMDB.title(vod)).font(.title.weight(.bold))
                        actions
                        }
                        if !plot.isEmpty {
                            if PlayerController.phone && !inPanel {
                                // أسلوب Apple TV: القصة مختصرة بسطرين ونص، و«المزيد» يفتحها
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(plot).font(.subheadline).foregroundStyle(.primary.opacity(0.8))
                                        .lineLimit(plotOpen ? nil : 3)
                                    if plot.count > 140 {
                                        Button(plotOpen ? String(localized: "أقل") : String(localized: "المزيد")) {
                                            withAnimation(.calm(.snappy)) { plotOpen.toggle() }
                                        }
                                        .font(.subheadline.weight(.semibold)).buttonStyle(.plain)
                                    }
                                }
                            } else {
                                Text(plot).font(.body).foregroundStyle(.primary.opacity(0.85)).frame(maxWidth: 680, alignment: .leading)   // الآيباد: عرض قراءة مريح
                            }
                        }
                        if vod.isSeries { episodes }
                        if !inPanel && !vod.isSeries { similarShelf.padding(.top, 8) }   // أسلوب Apple TV: أفلام مشابهة تحت
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 40)
                }
            }
            .sharedScroll(key, restore: inPanel)
        }
    }

    /// الآيباد بأسلوب تطبيق Apple TV: صورة عريضة بعرض الصفحة (تمتد تحت القائمة الجانبية)، وفوقها من تحت
    /// العنوان والمعلومات والأزرار والقصة — وبعدها الحلقات بصف يتمرر بالعرض
    private var padContent: some View {
        VStack(alignment: .leading, spacing: 28) {
            ZStack(alignment: .bottomLeading) {
                padHeroImage
                // أسلوب Apple TV: بدون بوستر جانبي — العنوان والمعلومات بالنص، وتحتها زر تشغيل عريض والأزرار
                HStack(spacing: 0) {
                    VStack(alignment: .center, spacing: 14) {
                        Text(TMDB.title(vod)).font(.largeTitle.weight(.bold)).lineLimit(2).minimumScaleFactor(0.8)
                            .multilineTextAlignment(.center)
                        padMetaRow
                        Button { startPrimary() } label: {
                            Label(primaryTitle, systemImage: "play.fill").font(.headline)
                                .foregroundStyle(Theme.bg)
                                .frame(maxWidth: 460).frame(height: Btn.large)
                                .background(Color.primary, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .sensoryFeedback(.impact(weight: .light), trigger: playTaps)
                        HStack(spacing: 12) { sideButtons }
                        if !plot.isEmpty {
                            VStack(alignment: .center, spacing: 4) {
                                Text(plot).font(.body).foregroundStyle(.primary.opacity(0.85))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(plotOpen ? nil : 3)
                                    .frame(maxWidth: 620)
                                if plot.count > 180 {
                                    Button(plotOpen ? String(localized: "أقل") : String(localized: "المزيد")) {
                                        withAnimation(.calm(.snappy)) { plotOpen.toggle() }
                                    }
                                    .font(.subheadline.weight(.semibold)).buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.horizontal, 40).padding(.bottom, 8)
            }
            .frame(minHeight: showInline ? 0 : 520, alignment: .bottom)

            if vod.isSeries { episodes.padding(.horizontal, 40) }
            if !vod.isSeries { similarShelf.padding(.horizontal, 40) }
        }
        .padding(.bottom, 40)
    }

    /// الصورة فوق: العريضة لو موجودة، وإلا البوستر مغبش (عشان ما يتمطط)
    @ViewBuilder private var padHeroImage: some View {
        if !showInline {
            Group {
                if !backdropURL.isEmpty {
                    Poster(url: CachedImage.hiRes(backdropURL), radius: 0)
                        .frame(maxWidth: .infinity).frame(height: 520).clipped()
                } else {
                    SoftBackdrop(url: vod.icon)
                        .frame(maxWidth: .infinity).frame(height: 520)
                        .opacity(0.6)
                }
            }
            .heroExtension()
            // تتلاشى لتحت في لون الخلفية عشان النص فوقها يبان (فاتح أو ليلي)
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.25),
                                       .init(color: Theme.bg.opacity(0.75), location: 0.68),
                                       .init(color: Theme.bg, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            // (زر التشغيل العريض تحت العنوان — الفيديو يشتغل مكان الصورة)
        }
    }

    /// سطر المعلومات: فيلم/مسلسل · السنة · النوع · المدة — والتقييم بشارة صغيرة
    private var padMetaRow: some View {
        HStack(spacing: 10) {
            if !metaLine.isEmpty { Text(metaLine).font(.subheadline.weight(.medium)).foregroundStyle(.secondary) }
            if let r = Double(vod.rating), r > 0 {
                Label(String(format: "%.1f", r), systemImage: "star.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(Capsule().stroke(.secondary.opacity(0.5), lineWidth: 1))
            }
        }
    }

    /// الجوال: زر التشغيل والأزرار بصف واحد — الآيباد: زر التشغيل وتحته الأزرار
    private var actions: some View {
        // زر التشغيل فوق على الصورة (مكان المشغل) — هنا الأزرار الثانية بس، وبصفحة التشغيل نفس الشي
        // (كذا لما يشتغل الفيديو الصفحة تحته تبقى نفسها بالضبط — ما يطلع زر تشغيل تحت ولا تتغير)
        HStack(spacing: isPad ? 12 : 10) {
            sideButtons
            Spacer(minLength: 0)
        }
        .glassGroup(when: isPad)          // الآيباد (iOS 26): الأزرار زجاج وحدة متناسقة
    }

    /// سطر المعلومات + وين وصلت (كانت مكتوبة على زر التشغيل)
    private var metaLine: String {
        [meta, resumeFrozen ?? currentResume].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var currentResume: String { primaryTitle == String(localized: "تشغيل") ? "" : primaryTitle }

    private func startPrimary() {
        var t = Transaction(); t.disablesAnimations = true      // بدون حركة: الزر ما يطلع من تحت
        withTransaction(t) { primary() }
        playTaps += 1
    }

    /// الآيفون (أسلوب Apple TV): الاسم والمعلومات بالنص، تحتها زر تشغيل عريض، وتحته الأزرار الثانية
    private var phoneHeader: some View {
        VStack(spacing: 10) {
            Text(TMDB.title(vod)).font(.title.weight(.bold)).multilineTextAlignment(.center).lineLimit(3)
            if !metaLine.isEmpty {
                Text(metaLine).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            Button { startPrimary() } label: {
                Label(primaryTitle, systemImage: "play.fill").font(.headline)
                    .foregroundStyle(Theme.bg)
                    .frame(maxWidth: .infinity).frame(height: Btn.large)
                    .background(Color.primary, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .light), trigger: playTaps)
            .padding(.top, 2)
            HStack(spacing: 12) { sideButtons }
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var sideButtons: some View {
        if !vod.isSeries {
            DownloadButton(req: { movieRequest() }, key: "movie:\(vod.id)", size: Btn.large).glassCircle()
        }
        if !trailerID.isEmpty {
            // التريلر: يشتغل داخل التطبيق (ولو يوتيوب رفض = تطبيق يوتيوب/المتصفح)
            Button { showTrailer = true } label: {
                Image(systemName: "play.rectangle").font(.title3).frame(width: Btn.large, height: Btn.large)
            }.glassCircle()
            .accessibilityLabel(String(localized: "الإعلان"))
            .fullScreenCover(isPresented: $showTrailer, onDismiss: { pickedTrailer = nil }) { TrailerPlayer(videoID: pickedTrailer ?? trailerID) }
        }
        Button { model.toggleFav(key) } label: {
            Image(systemName: model.isFav(key) ? "heart.fill" : "heart").font(.title3).frame(width: Btn.large, height: Btn.large)
        }.glassCircle()
        .accessibilityLabel(model.isFav(key) ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
        .sensoryFeedback(.selection, trigger: model.isFav(key))         // اهتزاز خفيف (إرشادات آبل)
    }

    // MARK: أفلام مشابهة

    /** أفلام من نفس التصنيف (من قائمتك — بدون بيانات مخترعة) */
    private var similar: [Vod] {
        let list = vod.isSeries ? model.seriesList : model.movies
        if vod.isSeries && isPad { return [] }
        let cat = vod.categoryId.isEmpty ? (list.first { $0.id == vod.id }?.categoryId ?? "") : vod.categoryId
        guard !cat.isEmpty else { return [] }
        return Array(list.lazy.filter { $0.categoryId == cat && $0.id != vod.id }.prefix(20))
    }

    @ViewBuilder private var similarShelf: some View {
        let sim = similar
        if (PlayerController.phone || isPad) && !inPanel, !sim.isEmpty {
            let w = isPad ? 150 : Self.screenW * 0.265
            VStack(alignment: .leading, spacing: 12) {
                header(String(localized: "ذات صلة"))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(sim) { v in
                            DetailsLink(vod: v) {
                                VodPoster(vod: v, radius: 10).frame(width: w, height: w * 1.5).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(v.name)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        } else if !sim.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("أفلام مشابهة").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(sim) { v in
                            DetailsLink(vod: v) {
                                VStack(alignment: .leading, spacing: 5) {
                                    VodPoster(vod: v, radius: 10).frame(width: isPad ? 130 : 104, height: isPad ? 195 : 156)
                                    Text(TMDB.displayName(v.name)).font(.footnote.weight(.medium)).lineLimit(1)
                                }
                                .frame(width: isPad ? 130 : 104, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    /// السيرفر ما أرسل الحلقات/التفاصيل: سبب وزر، بدل صف حلقات فاضي
    private var retryRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(vod.isSeries ? String(localized: "ما وصلت الحلقات من السيرفر") : String(localized: "ما وصلت التفاصيل من السيرفر"))
                .font(.subheadline).foregroundStyle(Theme.muted)
            Button {
                InfoCache.forgetFailures(); didLoad = false; loaded = false
                Task { await load() }
            } label: {
                Label("إعادة المحاولة", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 44).background(Theme.surface, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: الحلقات

    @ViewBuilder private var episodes: some View {
        // الآيباد والآيفون (أسلوب Apple TV): الموسم فوق والحلقات بطاقات بالعرض — صفحة التشغيل: القائمة
        if (isPad || PlayerController.phone) && !inPanel { padEpisodes } else { phoneEpisodes }
    }

    /// الآيباد: "الحلقات" وجنبها اختيار الموسم، والحلقات بطاقات بصف يتمرر بالعرض (أسلوب Apple TV)
    private var padEpisodes: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if isPad { Text("الحلقات").font(.title2.weight(.bold)) }
                if !isPad, seasons.count <= 1 { Text("الحلقات").font(.title3.weight(.bold)) }
                if isPad || seasons.count <= 1 { Spacer() }
                if seasons.count > 1 {
                    Menu {
                        Picker(String(localized: "الموسم"), selection: $season) {
                            ForEach(seasons.keys.sorted(), id: \.self) { n in Text("الموسم \(n)").tag(n) }
                        }
                    } label: {
                        if isPad {
                            Label("الموسم \(season)", systemImage: "chevron.down").labelStyle(TrailingIcon())
                                .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                .padding(.horizontal, 16).frame(height: Btn.regular).contentShape(Capsule())
                                .glass(Btn.regular / 2, interactive: true)
                        } else {
                            // الآيفون (زي Apple TV): «الموسم ١ ⇅» نص عريض بدون كبسولة
                            HStack(spacing: 5) {
                                Text("الموسم \(season)").font(.title2.weight(.bold))
                                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.primary).frame(height: Btn.regular).contentShape(Rectangle())
                        }
                    }
                } else if let only = seasons.keys.first {
                    Text("الموسم \(only)").font(.subheadline).foregroundStyle(.secondary)
                }
                if !isPad && seasons.count > 1 { Spacer() }        // الآيفون: اختيار الموسم بالبداية
            }
            if !loaded { ProgressView().frame(maxWidth: .infinity) }
            let frontier = pc.req == nil ? model.seriesFrontier(vod.id)?.key : nil
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(seasons[season] ?? []) { e in episodeTile(e, frontier: frontier).frame(width: isPad ? 300 : 290).id(e.id) }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled()
                // يبدأ من آخر حلقة شاهدتها
                .onAppear { if let f = frontier, let e = (seasons[season] ?? []).first(where: { "ep:\($0.id)" == f }) { proxy.scrollTo(e.id, anchor: .leading) } }
            }
        }
    }

    private var phoneEpisodes: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons.keys.sorted(), id: \.self) { s in
                        Button { season = s } label: {
                            Text("الموسم \(s)").padding(.horizontal, 16).padding(.vertical, 8)
                                .contentShape(Capsule())
                                .fontWeight(season == s ? .semibold : .regular)
                .foregroundStyle(Color.primary)
                                .background(season == s ? Theme.selected : Theme.surface, in: Capsule())
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(season == s ? .isSelected : [])
                    }
                }
            }
            if !loaded { ProgressView().frame(maxWidth: .infinity) }
            let frontier = pc.req == nil ? model.seriesFrontier(vod.id)?.key : nil      // مرة وحدة للقائمة كلها
            LazyVStack(spacing: 4) {
                ForEach(seasons[season] ?? []) { e in episodeRow(e, frontier: frontier) }
            }
        }
    }

    @ViewBuilder private func episodeTile(_ e: Episode, frontier: String?) -> some View {
        if isPad { episodeTilePad(e, frontier: frontier) } else { episodeCard(e, frontier: frontier) }
    }

    /// صور الحلقة بالترتيب: لقطتها من TMDB ← من السيرفر ← صور ثانية لها ← خلفية المسلسل ← بوستره. اللي ما تتحمل نتخطاها
    private func episodePictures(_ e: Episode, _ tm: TMDBEpisode?) -> [String] {
        let bd = TMDB.cachedBackdrop(vod).map { $0.replacingOccurrences(of: "/t/p/original/", with: "/t/p/w780/") } ?? ""
        return ([tm?.still ?? "", e.image] + e.more + [bd, backdropURL, bigPoster, vod.icon]).filter { !$0.isEmpty }
    }

    /// الآيفون (أسلوب Apple TV): بطاقة كبيرة — اللقطة فوق وتذوب بخلفية مغبشة منها، تحتها «EPISODE N» والعنوان والقصة، وآخرها ▶ المدة و«···»
    private func episodeCard(_ e: Episode, frontier: String?) -> some View {
        let k = "ep:\(e.id)"
        let h = model.history.first { $0.key == k }
        let playing = pc.req?.key == k
        let watched = h?.finished ?? false
        let tm = tmSeasons[e.season]?[e.num]
        let plot = e.plot.isEmpty ? (tm?.overview ?? "") : e.plot
        let title = e.title.isEmpty || e.title.lowercased().contains("episode") ? (tm?.name.isEmpty == false ? tm!.name : e.title) : e.title
        let dur = !e.duration.isEmpty ? e.duration : ((tm?.runtime ?? 0) > 0 ? String(localized: "\(tm!.runtime) د") : "")
        let pics = episodePictures(e, tm), still = pics.first ?? "", rest = Array(pics.dropFirst())
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button { TapOrigin.rect = TapOrigin.episodes[e.id]; playEpisode(e) } label: {
            ZStack(alignment: .top) {
                // خلفية مغبشة من اللقطة نفسها + تغميق
                SoftBackdrop(url: still, strength: 26, fallbacks: rest).overlay(Color.black.opacity(0.5))
                // اللقطة الواضحة فوق وتذوب لتحت
                Poster(url: still, radius: 0, fallbacks: rest).frame(height: 150)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 5) {
                    Spacer(minLength: 128)
                    Text(String(localized: "الحلقة \(e.num)")).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7)).textCase(.uppercase)
                    Text(verbatim: title.isEmpty ? String(localized: "الحلقة \(e.num)") : title).font(.headline).foregroundStyle(.white).lineLimit(1)
                    if !plot.isEmpty {
                        Text(verbatim: plot).font(.subheadline).foregroundStyle(.white.opacity(0.72)).lineLimit(3).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Image(systemName: playing ? "waveform" : watched ? "checkmark" : "play.fill").font(.caption2)
                        if let h, h.dur > 0, h.pos > 30, !watched { ProgressLine(value: h.pos / h.dur, height: 4).frame(width: 46).clipShape(Capsule()) }
                        Text(verbatim: dur).font(.subheadline.monospacedDigit())
                        Spacer(minLength: 44)          // مكان «···» (فوق البطاقة، مو داخل زرها)
                    }
                    .frame(height: 28)
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 270)
            .clipShape(shape)
            .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.5))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TapOrigin.episodes[e.id] = $0 }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        // القائمة كانت داخل زر البطاقة: ضغطتها أحيانا تشغل الحلقة، وقارئ الشاشة ما يوصل لها
        .overlay(alignment: .bottomTrailing) {
            Menu {
                Button { playEpisode(e) } label: { Label("تشغيل", systemImage: "play.fill") }
                Button { if let r = episodeRequest(e) { Downloads.shared.start(r) } } label: { Label("تحميل", systemImage: "arrow.down.circle") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .padding(.trailing, 12).padding(.bottom, 8)
            .accessibilityLabel(String(localized: "المزيد"))
        }
    }

    /// الآيباد: الحلقة كبطاقة — صورة ١٦:٩ (رقمها فوق وخط التقدم تحت) وتحتها العنوان والحالة
    private func episodeTilePad(_ e: Episode, frontier: String?) -> some View {
        let k = "ep:\(e.id)"
        let h = model.history.first { $0.key == k }
        let playing = pc.req?.key == k
        let current = playing || frontier == k
        let watched = h?.finished ?? false
        // من TMDB: صورة اللقطة والوصف (لو السيرفر ما أرسلها) والاسم والمدة، و«جديد» لو نزلت آخر أسبوعين
        let tm = tmSeasons[e.season]?[e.num]
        let plot = e.plot.isEmpty ? (tm?.overview ?? "") : e.plot
        let title = e.title.isEmpty || e.title.lowercased().contains("episode") ? (tm?.name.isEmpty == false ? tm!.name : e.title) : e.title
        let dur = !e.duration.isEmpty ? e.duration : ((tm?.runtime ?? 0) > 0 ? String(localized: "\(tm!.runtime) د") : "")
        let pics = episodePictures(e, tm)
        let isNew: Bool = {
            guard let a = tm?.air, let d = Self.airFmt.date(from: a) else { return false }
            return d <= Date() && Date().timeIntervalSince(d) < 14 * 86400
        }()
        return Button { TapOrigin.rect = TapOrigin.episodes[e.id]; playEpisode(e) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { Poster(url: pics.first ?? "", radius: 12, fallbacks: Array(pics.dropFirst())) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TapOrigin.episodes[e.id] = $0 }
                    .overlay(alignment: .topLeading) {
                        Text(verbatim: "\(e.num)").font(.caption.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule()).padding(8)
                    }
                    .overlay(alignment: .bottom) {
                        if let h, h.dur > 0, h.pos > 30, !watched { ProgressLine(value: h.pos / h.dur, height: 4).clipShape(Capsule()).padding(.horizontal, 6).padding(.bottom, 6) }
                    }
                    .overlay {
                        if current { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.primary.opacity(0.5), lineWidth: 2) }
                    }
                HStack(spacing: 6) {
                    Text(playing ? String(localized: "▶ تعرض الآن") : current ? String(localized: "آخر حلقة شاهدتها") : watched ? String(localized: "✓ شاهدتها") : [String(localized: "الحلقة \(e.num)"), dur].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(watched && !current ? Color.green.opacity(0.8) : Theme.muted)
                    if isNew && !watched {
                        Text("جديد").font(.caption2.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1).background(.white, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(verbatim: title.isEmpty ? String(localized: "الحلقة \(e.num)") : title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                if !plot.isEmpty {
                    Text(verbatim: plot).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            // التحميل (كان زر بآخر السطر بالجوال)
            Button { if let r = episodeRequest(e) { Downloads.shared.start(r) } } label: { Label("تحميل", systemImage: "arrow.down.circle") }
        }
    }

    static let airFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    private func episodeRow(_ e: Episode, frontier: String?) -> some View {
        let k = "ep:\(e.id)"
        let h = model.history.first { $0.key == k }
        let playing = pc.req?.key == k
        let current = playing || frontier == k
        let watched = h?.finished ?? false
        return Button { TapOrigin.rect = TapOrigin.episodes[e.id]; playEpisode(e) } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottom) {
                    Poster(url: e.image.isEmpty ? vod.icon : e.image, radius: 10).frame(width: 124, height: 70)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TapOrigin.episodes[e.id] = $0 }
                    if let h, h.dur > 0, h.pos > 30, !watched { ProgressLine(value: h.pos / h.dur, height: 3).padding(.horizontal, 4).padding(.bottom, 4) }
                }
                .frame(width: 124, height: 70)      // خط التقدم ما يوسع الصورة (كان يزحزحها ويطلع براها)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(e.num). \(e.title.isEmpty ? String(localized: "الحلقة \(e.num)") : e.title)").font(.subheadline).lineLimit(2).foregroundStyle(.primary)
                    Text(playing ? String(localized: "▶ تعرض الآن") : current ? String(localized: "آخر حلقة شاهدتها") : watched ? String(localized: "✓ شاهدتها") : e.duration)
                        .font(.caption.monospacedDigit()).foregroundStyle(watched && !current ? Color.green.opacity(0.8) : Theme.muted)
                }
                Spacer()
                DownloadButton(req: { episodeRequest(e) }, key: k, size: 42)
            }
            .padding(8)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))       // السطر كله ينضغط (مو بس النص والصورة)
            .background(current ? Theme.current : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))     // رمادي خفيف
            .overlay { if current { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.primary.opacity(0.2), lineWidth: 1) } }
        }
        .buttonStyle(.plain)
    }

    // MARK: التشغيل

    private var primaryTitle: String {
        if vod.isSeries {
            guard let r = resumeEpisode() else { return String(localized: "تشغيل") }
            let (e, done) = r
            if done { return String(localized: "الحلقة التالية · م\(e.season) ح\(e.num)") }
            return model.seriesFrontier(vod.id) == nil ? String(localized: "تشغيل · م\(e.season) ح\(e.num)") : String(localized: "متابعة · م\(e.season) ح\(e.num)")
        }
        return model.resumePoint("movie:\(vod.id)") > 0 ? String(localized: "متابعة") : String(localized: "تشغيل")
    }

    /// وين وصلت: أبعد حلقة شاهدتها فعلا (أو اللي بعدها لو خلصتها)
    private func resumeEpisode() -> (Episode, Bool)? {
        let all = seasons.keys.sorted().flatMap { seasons[$0] ?? [] }
        guard !all.isEmpty else { return nil }
        guard let f = model.seriesFrontier(vod.id), let i = all.firstIndex(where: { "ep:\($0.id)" == f.key }) else { return (all[0], false) }
        if f.finished, i + 1 < all.count { return (all[i + 1], true) }
        return (all[i], false)
    }

    private func primary() {
        if vod.isSeries { if let r = resumeEpisode() { playEpisode(r.0) } }
        else { playMovie() }
    }

    private func movieRequest() -> PlayRequest? {
        guard let api = model.api, let u = api.vodURL(vod.id, ext: vod.ext.isEmpty ? "mp4" : vod.ext) else { return nil }
        return PlayRequest(url: u, key: "movie:\(vod.id)", title: vod.name, sub: "", type: "movie", image: vod.icon,
                           start: model.resumePoint("movie:\(vod.id)"))
    }

    private func episodeRequest(_ e: Episode) -> PlayRequest? {
        let all = seasons.keys.sorted().flatMap { seasons[$0] ?? [] }
        let q = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: all)
        return q.index(of: "ep:\(e.id)").flatMap { q.request($0) }
    }

    private func playMovie() {
        guard let r = movieRequest() else { return }
        pc.mini = false
        pc.queue = nil
        pc.play(r)
        openWatch()
    }

    private func playEpisode(_ e: Episode) {
        let all = seasons.keys.sorted().flatMap { seasons[$0] ?? [] }
        let q = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: all)
        pc.mini = false
        pc.queue = q
        if let i = q.index(of: "ep:\(e.id)"), let r = q.request(i) { pc.play(r); openWatch() }
    }

    /// التصنيفات (أول اثنين) والسنة والتقييم — من بيانات السيرفر بس
    private func setInfo(_ info: [String: Any], year y: String) {
        genres = info.str("genre").components(separatedBy: CharacterSet(charactersIn: ",/"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(2).joined(separator: " · ")
        year = String(y.prefix(4))
        let r = Double(info.str("rating")) ?? 0
        rating = r > 0 ? String(format: "%.1f", r) : ""
        Self.infoCache[ck] = (genres, year, duration, rating)
        extra = DetailsExtra(info)
        Self.extraCache[ck] = extra
    }

    /// "01:31:00" → "1س 31د"
    static func shortDuration(_ d: String) -> String {
        let p = d.split(separator: ":").compactMap { Int($0) }
        guard p.count >= 2 else { return d }
        let h = p.count == 3 ? p[0] : 0, m = p.count == 3 ? p[1] : p[0]
        if h == 0 && m == 0 { return "" }
        return h > 0 ? String(localized: "\(h)س \(m)د") : String(localized: "\(m)د")
    }

    /// متى انفتحت الصفحة: بيانات السيرفر ما تنحط لين تخلص حركة الفتح (ترتيب الصفحة كاملة وسط الحركة = تقطيع)
    @State private var openedAt = Date()
    private func settleOpen() async {
        let left = ZoomIn.duration + 0.05 - Date().timeIntervalSince(openedAt)
        if left > 0 { try? await Task.sleep(for: .seconds(left)) }
    }

    /// يجيب صور العمل وشعاره ويحطها. ينادى مرتين: على طول، وبعد ما توصل تفاصيل السيرفر.
    /// المصدر واحد (سجل العمل بـ TMDB): أي طلب قديم يخلص متأخر يقرا السجل الأخير، فما يرجع شي غلط فوق الصح
    private func refreshMeta(_ info: [String: Any]?) async {
        for n in 0..<4 {
            let r = await TMDB.art(vod, info: info)
            if Task.isCancelled { return }
            applyMeta(final: r != nil)
            if r != nil { break }
            try? await Task.sleep(for: .seconds(1.2 * Double(n + 1)))          // فشل مؤقت (مو «ما فيه»)
        }
        applyMeta(final: true)
    }

    private func applyMeta(final: Bool) {
        let r = TMDB.record(vod)
        withAnimation(.calm(.smooth(duration: 0.45))) {
            if let r, r.id > 0 {
                let l = TMDB.cachedLogos(vod) ?? (final ? [] : nil)
                if l != logos { logos = l; logoBroken = false }
                if r.poster != tmdbPoster, !r.poster.isEmpty || r.artAt != nil { tmdbPoster = r.poster }
                if isPad, !r.backdrop.isEmpty || final, r.backdrop != padBackdrop { padBackdrop = r.backdrop }
            } else if final {
                if logos == nil { logos = [] }
                if isPad, padBackdrop == nil { padBackdrop = "" }
            }
            if final { tmdbDone = true }
        }
        guard let r, r.id > 0, r.id != metaID else { return }
        // أول رقم، أو رقم أصح: التفاصيل المبنية على القديم تنشال
        if metaID != 0 { tmSeasons = [:]; tmPlot = nil }
        metaID = r.id
        Task { await loadExtras(r.id) }
    }

    /// الطاقم والمقاطع والسلسلة والقصة من TMDB
    private func loadExtras(_ id: Int) async {
        async let c = TMDB.credits(vod)
        async let v = TMDB.videos(vod)
        async let col = TMDB.collection(vod)
        async let ov = TMDB.overview(vod)
        let (cc, vv, co, o) = await (c, v, col, ov)
        guard id == metaID else { return }          // تصحح الرقم والطلب شغال
        withAnimation(.calm(.smooth(duration: 0.45))) {
            tmCast = cc; tmVideos = vv; tmCollection = co
            if let o { tmPlot = o; plot = o }
        }
    }

    private func load() async {
        if !didLoad {
            if let c = Self.infoCache[ck] { genres = c.genres; year = c.year; duration = c.duration; rating = c.rating }
            if let x = Self.extraCache[ck] { extra = x }
        }
        guard let api = model.api, !didLoad else { return }
        didLoad = true
        infoFailed = false
        // الصور والشعار والتفاصيل من TMDB على طول باللي نعرفه (ما تنتظر تفاصيل السيرفر)
        Task { await refreshMeta(nil) }
        if loaded {
            if !vod.isSeries, let r = movieRequest() { ParallelStream.prewarm(r.url) }
            if vod.isSeries, let e = resumeEpisode()?.0, let r = episodeRequest(e) { ParallelStream.prewarm(r.url) }
            if resumeFrozen == nil { resumeFrozen = currentResume }; autoplay(); return
        }          // من الذاكرة (فتحت الصفحة قبل شوي): بدون تحميل ثاني
        // الفيلم: تجهيز التشغيل (حجم الملف + أوله + آخره) بعد ما توصل التفاصيل — مو معها:
        // اتصالات التجهيز مع طلب التفاصيل بنفس اللحظة على سيرفر بطيء = طلب التفاصيل يفشل (تختفي القصة والتقييم)
        defer { if !vod.isSeries, let r = movieRequest() { ParallelStream.prewarm(r.url) } }
        if vod.isSeries {
            let res = try? await api.seriesInfo(vod.id)
            if res == nil || (res?.info.isEmpty ?? true) { infoFailed = true }
            if let res {
                await settleOpen()
                let info = res.info, s = res.seasons
                plot = info.str("plot")
                if let t = tmPlot { plot = t }      // القصة بلغة التطبيق (TMDB) لها الأولوية
                bigPoster = PhoneHomeTV.bigPoster(info)
                Task { await refreshMeta(info) }          // رقم TMDB والسنة من السيرفر: لو أصح من بحثنا يتبدل كل شي
                let srvTrailer = info.str("youtube_trailer").isEmpty ? info.str("trailer") : info.str("youtube_trailer")
                let at = ck; Task { let l = await TMDB.trailerList(vod, info: info, server: srvTrailer); if !l.isEmpty { trailer = l; Self.trailers[at] = l } }
                backdrop = Self.firstBackdrop(info); Self.backdrops[ck] = backdrop
                meta = [String(localized: "مسلسل"), String(info.str("releaseDate").prefix(4)), info.str("genre").components(separatedBy: ",").first ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                setInfo(info, year: info.str("releaseDate"))
                seasons = s
                season = resumeEpisode()?.0.season ?? s.keys.sorted().first ?? 1
                // الحلقة اللي بتكملها: نجهز تشغيلها من الحين
                if let e = resumeEpisode()?.0, let r = episodeRequest(e) { ParallelStream.prewarm(r.url) }
            }
        } else if let info = try? await api.vodInfo(vod.id), !info.isEmpty {
            await settleOpen()
            plot = info.str("plot").isEmpty ? info.str("description") : info.str("plot")
            if let t = tmPlot { plot = t }      // القصة بلغة التطبيق (TMDB) لها الأولوية
            bigPoster = PhoneHomeTV.bigPoster(info)
            Task { await refreshMeta(info) }          // رقم TMDB والسنة من السيرفر: لو أصح من بحثنا يتبدل كل شي
            let srvTrailer = info.str("youtube_trailer").isEmpty ? info.str("trailer") : info.str("youtube_trailer")
            let at = ck; Task { let l = await TMDB.trailerList(vod, info: info, server: srvTrailer); if !l.isEmpty { trailer = l; Self.trailers[at] = l } }
            backdrop = Self.firstBackdrop(info); Self.backdrops[ck] = backdrop
            meta = [String(localized: "فيلم"), String(info.str("releasedate").prefix(4)), info.str("genre").components(separatedBy: ",").first ?? "", info.str("duration")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            setInfo(info, year: info.str("releasedate"))
            duration = Self.shortDuration(info.str("duration"))
            Self.infoCache[ck]?.duration = duration
        } else {
            infoFailed = true
        }
        loaded = true
        // مسلسل وصل بدون حلقات ما ينحفظ (كانت الصفحة تفتح فاضية لين تقفل التطبيق)
        if vod.isSeries ? !seasons.isEmpty : !plot.isEmpty || !meta.isEmpty { saveCache() }
        if resumeFrozen == nil { resumeFrozen = currentResume }
        autoplay()
    }

    /// أول صورة عريضة من بيانات السيرفر (backdrop_path يجي قائمة أو نص)
    static func firstBackdrop(_ info: [String: Any]) -> String {
        if let a = info["backdrop_path"] as? [Any], let f = a.first as? String, f.hasPrefix("http") { return f }
        let s = info.str("backdrop_path")
        return s.hasPrefix("http") ? s : ""
    }

    /// "متابعة المشاهدة": يشتغل على طول
    private func autoplay() {
        if let k = autoplayKey, !playingHere {
            if vod.isSeries {
                if let f = model.seriesFrontier(vod.id), f.finished, let r = resumeEpisode() { playEpisode(r.0) }
                else if let e = seasons.values.flatMap({ $0 }).first(where: { "ep:\($0.id)" == k }) { playEpisode(e) }
            } else { playMovie() }
        }
    }
}

/// كم انسحب التمرير لتحت عن أوله (السحب وأنت فوق) — iOS 18+ (قبله: صفر)
@MainActor @Observable final class PullBox { var v: CGFloat = 0 }

/// سحبة الإغلاق: نلغي إزاحة الارتداد عشان المحتوى يثبت مع الصفحة
private struct HoldWhileClosing: ViewModifier {
    let box: PullBox
    func body(content: Content) -> some View { content.offset(y: DetailsNav.shared.closing ? -box.v : 0) }
}

/// صورة الواجهة تكبر لفوق بقد السحب
private struct StretchUp: ViewModifier {
    let box: PullBox
    func body(content: Content) -> some View {
        let over = DetailsNav.shared.closing ? 0 : box.v
        content.visualEffect { c, p in
            let h = max(p.size.height, 1)
            return c.scaleEffect((h + over) / h, anchor: .bottom)
        }
    }
}

struct OverPull: ViewModifier {
    let box: PullBox
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { max(0, -($0.contentOffset.y + $0.contentInsets.top)).rounded() }) { _, v in
                if v != box.v { box.v = v }
            }
        } else { content }
    }
}

/// بيانات إضافية من get_vod_info / get_series_info (بس اللي يرسله السيرفر — ما نخترع شي)
struct DetailsExtra {
    var cast: [String] = []
    var directors: [String] = []
    var country = ""
    var released = ""
    var age = ""
    var allGenres = ""
    var quality = ""          // 4K / HD
    var video = ""            // "4K · HEVC"
    var channels = ""         // 5.1
    var language = ""
    var audio = ""
    init() {}
    init(_ info: [String: Any]) {
        func names(_ k: String) -> [String] {
            info.str(k).components(separatedBy: CharacterSet(charactersIn: ",،/"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        cast = Array((names("cast").isEmpty ? names("actors") : names("cast")).prefix(15))
        directors = Array(names("director").prefix(3))
        country = info.str("country").trimmingCharacters(in: .whitespaces)
        let rel = info.str("releasedate").isEmpty ? info.str("releaseDate") : info.str("releasedate")
        released = rel.trimmingCharacters(in: .whitespaces)
        let a = info.str("mpaa_rating").isEmpty ? info.str("age") : info.str("mpaa_rating")
        age = (a == "0" || a == "0+") ? "" : a.trimmingCharacters(in: .whitespaces)
        allGenres = names("genre").joined(separator: "، ")
        if let v = info["video"] as? [String: Any] {
            let w = v.int("width"), h = v.int("height")
            quality = w >= 3000 || h >= 2000 ? "4K" : (w >= 1200 || h >= 700 ? "HD" : (w > 0 ? "SD" : ""))
            let codec = v.str("codec_name").uppercased()
            video = [quality, w > 0 ? "\(w)×\(h)" : "", codec].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if let au = info["audio"] as? [String: Any] {
            let ch = au.int("channels")
            channels = ch >= 8 ? "7.1" : (ch >= 6 ? "5.1" : "")
            let codec = au.str("codec_name").uppercased()
            let tag = (au["tags"] as? [String: Any])?.str("language") ?? ""
            if !tag.isEmpty, tag != "und" {
                language = Locale.current.localizedString(forLanguageCode: tag) ?? tag
            }
            let chText = ch >= 8 ? "7.1" : (ch >= 6 ? "5.1" : (ch == 2 ? String(localized: "ستيريو") : ""))
            let spec = [codec, chText].filter { !$0.isEmpty }.joined(separator: " ")
            audio = [language, spec.isEmpty ? "" : "(\(spec))"].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}

// MARK: - البحث (أسلوب Apple TV)

/// نتايج البحث الجاهزة (تنحسب بالخلفية من القوائم المحفوظة — بدون أي طلب للسيرفر)
struct SearchHits: Sendable, Equatable {
    var q = ""
    var vods: [Vod] = []
    var ch: [Channel] = []
    var suggestions: [String] = []
}

/// محرك البحث: ترتيب بالصلة (مطابق تماما ← بداية العنوان ← بداية كلمة ← عبارة ← جزء ← تصحيح خطأ إملائي)
enum SearchEngine {
    nonisolated static func run(q: String, movies: [Vod], series: [Vod], channels: [Channel], cats: [String], recent: [String]) -> SearchHits {
        let toks = SearchNorm.tokens(q)
        guard !toks.isEmpty else { return SearchHits(q: q) }
        let qn = toks.joined()
        func rank(_ name: String) -> Int? {
            let n = SearchNorm.cache.get(name)
            guard toks.allSatisfy({ n.contains($0) }) else { return nil }
            if n == qn { return 0 }
            if n.hasPrefix(qn) { return 1 }
            let words = SearchNorm.tokens(name)
            if toks.allSatisfy({ t in words.contains { $0.hasPrefix(t) } }) { return 2 }
            if n.contains(qn) { return 3 }
            return 4
        }
        var vs: [(Int, Vod)] = []
        for v in movies { if let r = rank(v.name) { vs.append((r, v)) } }
        for v in series { if let r = rank(v.name) { vs.append((r, v)) } }
        // نفس الرتبة: الأحدث إضافة أول، وبعده الاسم (ترتيب ثابت)
        vs.sort { ($0.0, -$0.1.added, $0.1.name) < ($1.0, -$1.1.added, $1.1.name) }
        var vods = vs.prefix(80).map(\.1)
        var chs = channels.filter { c in toks.allSatisfy { SearchNorm.cache.get(c.name).contains($0) } }.prefix(30).map { $0 }
        if let n = Int(q.trimmingCharacters(in: .whitespaces)), let hit = channels.first(where: { $0.num == n }), !chs.contains(hit) { chs.insert(hit, at: 0) }
        // ما لقينا شي: تصحيح خطأ إملائي بسيط (حرف واحد) على كلمات العناوين
        if vods.isEmpty, chs.isEmpty, qn.count >= 4 {
            var near: [Vod] = []
            for v in movies + series {
                let words = SearchNorm.tokens(v.name)
                if words.contains(where: { w in abs(w.count - qn.count) <= 1 && editDistanceAtMostOne(w, qn) }) { near.append(v); if near.count >= 40 { break } }
            }
            vods = near
        }
        // الاقتراحات: عناوين فعلية + قنوات + تصنيفات + عمليات بحث سابقة (بدون تكرار)
        var sug: [String] = [], seen = Set<String>()
        func add(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespaces)
            let k = SearchNorm.norm(t)
            guard !t.isEmpty, k.contains(qn), seen.insert(k).inserted, sug.count < 5 else { return }
            sug.append(t)
        }
        for r in recent { add(r) }
        for v in vods.prefix(12) { add(TMDB.clean(v.name).0.lowercased()) }
        for c in chs.prefix(2) { add(c.name.lowercased()) }
        for c in cats where SearchNorm.norm(c).hasPrefix(qn) { add(c.lowercased()) }
        return SearchHits(q: q, vods: Array(vods), ch: Array(chs), suggestions: sug)
    }

    nonisolated private static func editDistanceAtMostOne(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        if x == y { return true }
        if abs(x.count - y.count) > 1 { return false }
        var i = 0, j = 0, diff = 0
        while i < x.count, j < y.count {
            if x[i] == y[j] { i += 1; j += 1; continue }
            diff += 1; if diff > 1 { return false }
            if x.count > y.count { i += 1 } else if x.count < y.count { j += 1 } else { i += 1; j += 1 }
        }
        return diff + (x.count - i) + (y.count - j) <= 1
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var q = ""
    @State private var hits = SearchHits()
    @State private var active = false
    @State private var submitted = false
    @State private var recent: [String] = []
    @State private var movieTiles: [CatTile] = []
    @State private var seriesTiles: [CatTile] = []
    @State private var catNames: [String: String] = [:]
    @FocusState private var focused: Bool

    private var accountKey: String { "recentSearches:\(model.current?.id ?? "")" }
    private var hasQuery: Bool { !SearchNorm.tokens(q).isEmpty }
    /// بصمة المكتبة: تتغير بس لما ينضاف/يتبدل محتوى أو يتغير الحساب = الأغلفة ثابتة بين التحديثات
    private var signature: String { "\(model.current?.id ?? "")|\(model.contentRev)" }

    var body: some View {
        Group {
            if isPad { padBody } else { phoneBody }
        }
        .task(id: signature) { loadRecent(); await buildTiles() }
        // فتحت نتيجة بدون ما تضغط «بحث» بالكيبورد (أغلب الناس): كلمة البحث كانت ما تنحفظ بالأخيرة
        // (بعد ما تغطيها الصفحة — مو وقت الدفع: تغيير الحالة وقتها يقدر يلغي الفتح)
        .onDisappear { if hasQuery, DetailsNav.shared.paths[.search]?.isEmpty == false { remember(q) } }
        .task(id: "\(q)|\(model.contentRev)") { await runSearch() }          // القوائم تحدثت والنتائج قدامك: تتحدث معها
    }

    // MARK: آيفون — عنوان كبير + كبسولة؛ وقت الكتابة: الكبسولة تطلع وينفتح زر إغلاق دائري، والشريط السفلي يختفي

    private var phoneBody: some View {
        VStack(spacing: 0) {
            if !active {
                Text("بحث").font(.largeTitle.weight(.bold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            HStack(spacing: 10) {
                capsule
                if active {
                    Button { closeSearch() } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44).glass(22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "إغلاق"))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18).padding(.top, active ? 6 : 0).padding(.bottom, 10)
            ScrollViewReader { _ in
                ScrollView {
                    content
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Color(.systemBackground))
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(active ? .hidden : .visible, for: .tabBar)
        .animation(.calm(.smooth(duration: 0.4)), value: active)
        .onChange(of: focused) { _, f in if f, !active { withAnimation(.calm(.smooth(duration: 0.4))) { active = true; submitted = false } } }
    }

    private var capsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.body.weight(.medium)).foregroundStyle(.secondary)
            TextField("أفلام، مسلسلات، قنوات", text: $q)
                .focused($focused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { submit() }
                .onChange(of: q) { _, _ in submitted = false }
            if !q.isEmpty {
                // يمسح الكلمة ويبقي الكيبورد والتركيز
                Button { q = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle()).padding(.horizontal, -12)
                }
                .buttonStyle(.plain).accessibilityLabel(String(localized: "مسح"))
            } else if !active {
                // الإملاء: زر الميكروفون اللي بالكيبورد (آبل ما تسمح بتشغيله برمجياً) — هنا يفتح الحقل
                Button { focused = true } label: { Image(systemName: "mic.fill").foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle()).padding(.horizontal, -12) }
                    .buttonStyle(.plain).accessibilityLabel(String(localized: "إملاء"))
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .glass(22)
        .contentShape(Capsule())
        .onTapGesture { focused = true }
    }

    private func closeSearch() {
        focused = false
        Keyboard.hide()
        withAnimation(.calm(.smooth(duration: 0.4))) { active = false; submitted = false }
        q = ""
    }

    private func submit() {
        remember(q)
        submitted = true
        focused = false
    }

    // MARK: آيباد — نفس المحتوى مع شريط البحث الأصلي للنظام (حتى ما ينكسر شريط التبويبات العلوي)

    private var padBody: some View {
        ScrollView { content }
            .scrollDismissesKeyboard(.interactively)
            .searchable(text: $q, prompt: "أفلام، مسلسلات، قنوات")
            .onSubmit(of: .search) { remember(q); submitted = true }
            .onChange(of: q) { _, _ in submitted = false }
            .navigationTitle("بحث")
    }

    // MARK: المحتوى

    @ViewBuilder private var content: some View {
        if !hasQuery {
            if active || (isPad && focusedPad) { recentList } else { discovery }
        } else {
            resultsList
        }
    }
    private var focusedPad: Bool { false }

    private var discovery: some View {
        VStack(alignment: .leading, spacing: 0) {
            tiles(String(localized: "الأفلام"), movieTiles, series: false)
            tiles(String(localized: "المسلسلات"), seriesTiles, series: true)
        }
        .padding(.bottom, 24)
    }

    /// بحث فاضي والبحث شغال: عمليات البحث الأخيرة (نقدر نحذف وحدة أو نمسح الكل)
    private var recentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("عمليات البحث الأخيرة").font(.headline)
                Spacer()
                if !recent.isEmpty { Button { recent = []; saveRecent() } label: { Text("مسح").font(.subheadline).touch44(keep: 20) } }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 6)
            if recent.isEmpty {
                Text("ما فيه عمليات بحث سابقة").font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.top, 20)
            }
            ForEach(recent, id: \.self) { t in
                HStack(spacing: 12) {
                    Button { q = t; submit() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).frame(width: 24)
                            Text(t).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { recent.removeAll { $0 == t }; saveRecent() } label: { Image(systemName: "xmark").font(.footnote).foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(String(localized: "حذف"))
                }
                .padding(.leading, 18).padding(.trailing, 12).frame(height: 46)
                Divider().padding(.leading, 54)
            }
        }
    }

    private var resultsList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !submitted {
                ForEach(hits.suggestions, id: \.self) { s in
                    Button { q = s; submit() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Color.accentColor).frame(width: 24)
                            Self.emphasized(s, q).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 18).frame(height: 46).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 54)
                }
            }
            if hits.q == q, hits.vods.isEmpty, hits.ch.isEmpty {
                ContentUnavailableView.search(text: q).padding(.top, 50)
            }
            ForEach(hits.vods) { v in SearchRow(vod: v, genre: catNames[v.categoryId] ?? "") }
            if !hits.ch.isEmpty {
                Text("القنوات").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 4)
                ForEach(hits.ch) { c in
                    NavigationLink { LiveView(start: c) } label: {
                        HStack(spacing: 12) {
                            Poster(url: c.icon, radius: 8, contentMode: .fit).frame(width: 44, height: 44).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name).lineLimit(1)
                                Text("قناة \(c.num)").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 74)
                }
            }
        }
        .padding(.bottom, 24)
    }

    /// الجزء المكتوب أبيض، والباقي رمادي (زي Apple TV)
    /// (المدى من النص نفسه: قبل كان من نسخة lowercased وينقص فيها النص الأصلي = التطبيق ينهار مع كلمة عربية من «الأخيرة»)
    private static func emphasized(_ s: String, _ q: String) -> Text {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let r = s.range(of: t, options: .caseInsensitive) else { return Text(s).foregroundStyle(.secondary) }
        var a = AttributedString(s)
        a.swiftUI.foregroundColor = .secondary
        if let lo = AttributedString.Index(r.lowerBound, within: a), let hi = AttributedString.Index(r.upperBound, within: a) { a[lo..<hi].swiftUI.foregroundColor = .primary }
        return Text(a)
    }

    // MARK: البطاقات

    @ViewBuilder private func tiles(_ title: String, _ items: [CatTile], series: Bool) -> some View {
        if !items.isEmpty {
            Text(title).font(.headline).padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 10)
            // آيفون: ٣ أعمدة ثابتة — آيباد/أفقي: أعمدة تتكيف مع العرض
            LazyVGrid(columns: isPad ? [GridItem(.adaptive(minimum: 170), spacing: 12)] : Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                      spacing: isPad ? 12 : 10) {
                ForEach(items) { t in
                    // الضغط يفتح القسم كامل (مو الفيلم اللي عليه الغلاف)
                    GridLink(series: series, cat: t.id) { CatTileView(tile: t) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    /// لكل قسم فيه محتوى: أحدث عنصر (بتاريخ الإضافة مو سنة الفيلم) عنده بوستر صالح — TMDB المحفوظ، وإلا بوستر السيرفر.
    /// كله من القائمة والكاش اللي بالجهاز: صفر طلبات للسيرفر
    private func buildTiles() async {
        let (mv, sr, mc, sc) = (model.movies, model.seriesList, model.movieCats, model.seriesCats)
        catNames = Dictionary((mc + sc).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let (m, s) = await Task.detached(priority: .utility) { (CatTile.build(mv, mc), CatTile.build(sr, sc)) }.value
        guard !Task.isCancelled else { return }
        // نبدل بس لما يتغير شي (باقي الشبكة ما تنبني من جديد) — وبحركة تلاشي ناعمة للغلاف
        if m != movieTiles || s != seriesTiles {
            withAnimation(.calm(.smooth(duration: 0.6))) { movieTiles = m; seriesTiles = s }
        }
    }

    // MARK: البحث

    private func runSearch() async {
        let cur = q
        guard !SearchNorm.tokens(cur).isEmpty else { hits = SearchHits(); return }
        try? await Task.sleep(for: .milliseconds(140))           // انتظار قصير (الكتابة المتتابعة تلغي اللي قبلها)
        guard !Task.isCancelled else { return }
        let (mv, sr, ch) = (model.movies, model.seriesList, model.channels)
        let names = (model.movieCats + model.seriesCats + model.liveCats).map(\.name)
        let rec = recent
        let res = await Task.detached(priority: .userInitiated) {
            SearchEngine.run(q: cur, movies: mv, series: sr, channels: ch, cats: names, recent: rec)
        }.value
        // نتيجة قديمة ما تغطي على الأحدث
        if !Task.isCancelled, cur == q { hits = res }
    }

    // MARK: آخر عمليات البحث (لكل حساب)

    private func loadRecent() {
        let d = UserDefaults.standard
        if let a = d.stringArray(forKey: accountKey) { recent = a; return }
        // قديم: كان مخزن بقيمة وحدة للكل — ننقله للحساب الحالي مرة وحدة
        let legacy = (d.string(forKey: "recentSearches") ?? "").split(separator: "\n").map(String.init)
        recent = legacy; if !legacy.isEmpty { d.set(legacy, forKey: accountKey) }
    }
    private func saveRecent() { UserDefaults.standard.set(recent, forKey: accountKey) }
    private func remember(_ t: String) {
        let t = t.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        recent = ([t] + recent.filter { $0 != t }).prefix(8).map { $0 }
        saveRecent()
    }
}

/// صف نتيجة: ملصق ٢:٣ (٤٤×٦٦) + العنوان + سطر (النوع · التصنيف · السنة) + قائمة ⋯ — بدون بطاقات ولا ظلال
private struct SearchRow: View {
    @Environment(AppModel.self) private var model
    let vod: Vod
    let genre: String

    private var key: String { (vod.isSeries ? "series:" : "movie:") + vod.id }
    private var meta: String {
        let year = TMDB.clean(vod.name).1 ?? vod.year
        return [vod.isSeries ? String(localized: "مسلسل") : String(localized: "فيلم"), genre, year ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            DetailsLink(vod: vod) {
                HStack(spacing: 12) {
                    VodPoster(vod: vod, radius: 6).frame(width: 44, height: 66)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(TMDB.displayName(vod.name)).font(.body).lineLimit(1)
                        Text(meta).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            // القائمة منفصلة عن زر الفتح: الضغط عليها ما يفتح الصفحة
            Menu {
                DetailsOpenButton(vod: vod)
                Button { model.toggleFav(key) } label: {
                    Label(model.isFav(key) ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"),
                          systemImage: model.isFav(key) ? "heart.slash" : "heart")
                }
                ShareLink(item: vod.name) { Label(String(localized: "مشاركة"), systemImage: "square.and.arrow.up") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "المزيد"))
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 7)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 74) }
    }
}

private struct DetailsOpenButton: View {
    let vod: Vod
    var body: some View {
        Button { DetailsNav.open(vod) } label: { Label(String(localized: "عرض التفاصيل"), systemImage: "info.circle") }
    }
}

struct CatTile: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let url: String?

    /// الأقسام اللي فيها محتوى بس (الفاضي مخفي). الغلاف = بوستر أحدث عنصر (تاريخ الإضافة) عنده بوستر صالح؛
    /// ما فيه بوستر صالح بأحدث عنصر → اللي بعده. الترتيب ثابت بترتيب السيرفر
    nonisolated static func build(_ list: [Vod], _ cats: [Category]) -> [CatTile] {
        var best: [String: (added: Int, url: String)] = [:]
        var has = Set<String>()
        for v in list {
            has.insert(v.categoryId)
            let u = TMDB.cachedPoster(v) ?? v.icon
            guard !u.isEmpty, CachedImage.imageURL(u) != nil else { continue }
            if let b = best[v.categoryId], b.added >= v.added { continue }
            best[v.categoryId] = (v.added, u)
        }
        return cats.filter { has.contains($0.id) }.map { CatTile(id: $0.id, name: $0.name, url: best[$0.id]?.url) }
    }
}

/// بطاقة قسم (أسلوب Apple TV): بوستر طولي ٢:٣ كامل، واسم القسم أسفل البداية فوق تدرج غامق خفيف
private struct CatTileView: View {
    let tile: CatTile
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.surface
            if let u = tile.url {
                Poster(url: u, radius: 0).id(u).transition(.opacity)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.72), location: 0), .init(color: .black.opacity(0.28), location: 0.4),
                                   .init(color: .clear, location: 0.65)], startPoint: .bottom, endPoint: .top)
            Text(tile.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .lineLimit(2).multilineTextAlignment(.leading)
                .padding(9)
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.calm(.smooth(duration: 0.6)), value: tile.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.name)
    }
}

/// نتايج البحث الشامل: قنوات · أفلام · مسلسلات
struct SearchResults: View {
    @Environment(AppModel.self) private var model
    let q: String
    @State private var hits: (q: String, ch: [Channel], mv: [Vod], sr: [Vod])?

    var body: some View {
        let t = SearchNorm.tokens(q)
        List {
            if t.isEmpty {
                EmptyView()
            } else if let h = hits {
                // النتايج السابقة تبقى لين تجهز الجديدة (بدون ما تفضى وترمش)
                if h.ch.isEmpty && h.mv.isEmpty && h.sr.isEmpty {
                    ContentUnavailableView.search(text: h.q).listRowBackground(Color.clear)
                }
                if !h.ch.isEmpty {
                    SwiftUI.Section("القنوات") {
                        ForEach(h.ch) { c in
                            NavigationLink { LiveView(start: c) } label: {
                                HStack(spacing: 10) {
                                    Poster(url: c.icon, radius: 8, contentMode: .fit).frame(width: 40, height: 40).accessibilityHidden(true)
                                    Text(c.name)
                                }
                            }
                        }
                    }
                }
                // أسلوب Apple TV: النتايج بوسترات بصف يتمرر بالعرض
                if !h.mv.isEmpty { SwiftUI.Section("الأفلام") { posterRow(h.mv) } }
                if !h.sr.isEmpty { SwiftUI.Section("المسلسلات") { posterRow(h.sr) } }
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)      // قبل: .immediately = أي تغير بالقائمة ينزل الكيبورد
        .task(id: q) {
            let t = SearchNorm.tokens(q); guard !t.isEmpty else { return }
            let (chs, mvs, srs) = (model.channels, model.movies, model.seriesList)
            async let c = SearchNorm.filter(chs, t, limit: 50) { $0.name }
            async let m = SearchNorm.filter(mvs, t, limit: 60) { $0.name }
            async let r = SearchNorm.filter(srs, t, limit: 60) { $0.name }
            let res = (q: q, ch: await c, mv: await m, sr: await r)
            if !Task.isCancelled { hits = res }
        }
    }

    private func posterRow(_ vs: [Vod]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 10) {
                ForEach(vs) { v in
                    DetailsLink(vod: v) {
                        VStack(alignment: .leading, spacing: 5) {
                            VodPoster(vod: v, radius: 10).frame(width: 100, height: 150)
                            Text(TMDB.displayName(v.name)).font(.footnote.weight(.medium)).lineLimit(1)
                        }
                        .frame(width: 100, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

// MARK: - الشريط اللي فوق (آيفون): بحث خاص بالصفحة + إعدادات في كل صفحة + تحميلات في الرئيسية

struct TopBar: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hsize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Binding var query: String
    var prompt: String
    var home = false
    /// عنوان الصفحة (الجوال): كبير تحت الكبسولة (الأفلام/المسلسلات) أو صغير جنبها (المباشر)
    var title: String? = nil
    var largeTitle = false
    /// الصفحة مفتوحة من صفحة ثانية (مثلا قناة من البحث): زر رجوع
    var back = false
    /// الرئيسية (الجوال): زر "اختر لي" (فيلم عشوائي) بالكبسولة
    var shuffle: (() -> Void)? = nil
    /// الرئيسية (الجوال): زر التصفح بالتصنيف
    var categories: (() -> Void)? = nil
    /// الآيفون (الرئيسية): بدون خلفية — الكبسولة تطفو فوق الإعلان اللي تحتها
    var clear = false
    /// اللي تكتبه: يتحدث فورا بالحقل، والصفحة تاخذه بعد ما توقف كتابة (الصفحة ما تنعاد مع كل حرف = بدون لاق)
    @State private var text = ""
    @State private var open = false
    @State private var showSettings = false
    /// مرّرت المحتوى تحت الشريط؟ (يطلع الضباب) — يتغير عند الحد بس
    @State private var scrolled = false
    @FocusState private var focused: Bool

    static let barH: CGFloat = 54

    @ViewBuilder func body(content: Content) -> some View {
        if isPad {
            // آيباد: نفس اللي قبل (البحث الشامل والإعدادات في القائمة الجانبية)
            if home {
                content.toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        NavigationLink { DownloadsView() } label: { Image(systemName: "arrow.down.circle").topIcon() }
                            .accessibilityLabel("التحميلات")
                        NavigationLink { SettingsView() } label: { Image(systemName: "gearshape").topIcon() }
                            .accessibilityLabel("الإعدادات")
                    }
                }
            } else {
                content.searchable(text: $text, prompt: prompt)
                    .task(id: text) { await push() }
            }
        } else {
            // الجوال: كبسولة (بحث · تحميلات · إعدادات) تتمدد ويصير البحث داخلها.
            // ارتفاع الشريط ثابت (مسكر ومفتوح) = المحتوى تحته ما يتحرك وقت الفتح، ونفس المكان بكل الصفحات
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) { header }
                .modifier(TrackScrolled(scrolled: $scrolled))
                .task(id: text) { await push() }
                .sheet(isPresented: $showSettings) {
                    NavigationStack {
                        SettingsView(inSheet: true).toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("تم") { showSettings = false } }
                        }
                    }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
        }
    }

    // MARK: الشريط (الجوال)

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .trailing) {
                // يمين (RTL): رجوع + العنوان الصغير — يختفي وقت البحث
                HStack(spacing: 6) {
                    if back {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.backward").font(.system(size: 18, weight: .semibold))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).glassCircle()
                        .accessibilityLabel("رجوع")
                    }
                    if let title, !largeTitle { Text(title).font(.title3.weight(.bold)).lineLimit(1) }
                    Spacer(minLength: 0)
                }
                .opacity(open ? 0 : 1)
                .allowsHitTesting(!open)

                capsule
            }
            .frame(height: Self.barH)
            if let title, largeTitle {
                Text(title).font(.largeTitle.weight(.bold)).lineLimit(1)
                    .opacity(open ? 0 : 1)                       // وقت البحث يختفي (مكانه ثابت = بدون قفزة)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .background((clear ? Color.clear : Theme.bg).ignoresSafeArea(edges: .top))      // نفس خلفية الصفحات بالضبط (ليلي وفاتح)
        // تحت الشريط: المحتوى يذوب فيه وأنت تمرر (بدل ما ينقص بحد) — نفس الضباب اللي فوق الرئيسية
        .overlay(alignment: .bottom) {
            if !clear && scrolled {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    LinearGradient(colors: [Theme.bg.opacity(0.85), Theme.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                }
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .frame(height: 22)
                .offset(y: 22)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .environment(\.colorScheme, clear ? .dark : scheme)      // فوق الإعلان: أيقونات فاتحة دايما
    }

    private var capsule: some View {
        HStack(spacing: 0) {
            if open {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.muted)
                    TextField(prompt, text: $text)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { focused = false }
                        .onAppear { Task { @MainActor in focused = true } }     // الكيبورد يطلع على طول
                    if !text.isEmpty {
                        Button { text = ""; query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("مسح البحث")
                    }
                    Rectangle().fill(.primary.opacity(0.2)).frame(width: 1, height: 26)
                    capIcon("xmark", String(localized: "إغلاق البحث")) { toggle() }
                }
                .padding(.leading, 16).padding(.trailing, 4)
                .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    if let categories { capIcon("square.grid.2x2", String(localized: "التصنيفات")) { categories() } }
                    if let shuffle { capIcon("shuffle", String(localized: "اختر لي")) { shuffle() } }
                    capIcon("magnifyingglass", String(localized: "بحث")) { toggle() }
                    // (الإعدادات صارت بالشريط اللي تحت)
                    if home {
                        NavigationLink { DownloadsView() } label: { capLabel("arrow.down.to.line") }
                            .buttonStyle(.plain).accessibilityLabel("التحميلات")
                    }
                }
                .padding(.horizontal, 5)
                .transition(.opacity)
            }
        }
        .font(.body)
        .frame(height: Self.barH)
        .frame(maxWidth: open ? .infinity : nil)
        .glass(Self.barH / 2)
    }

    private func capLabel(_ sym: String) -> some View {
        Image(systemName: sym).font(.system(size: 20, weight: .medium))
            .frame(width: 42, height: Self.barH).contentShape(Rectangle())
    }

    private func capIcon(_ sym: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { capLabel(sym) }.buttonStyle(.plain).accessibilityLabel(label)
    }

    /// الكبسولة تتمدد/ترجع بحركة ناعمة (بس الشريط اللي فوق يتحرك، مو الصفحة)
    private func toggle() {
        if open { focused = false; text = ""; query = "" }
        withAnimation(.calm(.spring(duration: 0.49, bounce: 0.12))) { open.toggle() }
    }

    /// ينتظر 200ms من آخر حرف وبعدها يعطي الصفحة النص — المسح فوري
    private func push() async {
        if text.isEmpty { if !query.isEmpty { query = "" }; return }
        try? await Task.sleep(for: .milliseconds(200))
        if !Task.isCancelled, query != text { query = text }
    }
}

extension Image {
    /// أيقونات الشريط اللي فوق (بحث · تحميلات · إعدادات): بحجمها الأصلي، والشريط أعلى شوي (40)
    func topIcon() -> some View {
        frame(minWidth: 30, minHeight: 40).contentShape(Rectangle())
    }
}

// MARK: - السجل والإعدادات

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false
    var body: some View {
        List(model.displayHistory) { h in
            // الضغط يفتح العمل ويكمل من مكانك (قبل: السجل يعرض بس وما يفتح شي)
            Group {
                if h.type == "live" {
                    if let ch = model.channels.first(where: { "live:\($0.id)" == h.key }) {
                        NavigationLink { LiveView(start: ch) } label: { row(h) }
                    } else { row(h) }
                } else {
                    NavigationLink { HistoryDestination(h: h) } label: { row(h) }
                }
            }
            // ضغط مطول = حذف (ومعه السحب لليسار)
            .contextMenu {
                Button(role: .destructive) { model.removeHistory(h) } label: { Label("حذف من السجل", systemImage: "trash") }
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { model.removeHistory(h) } label: { Label("حذف", systemImage: "trash") }.tint(.red)
            }
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if model.displayHistory.isEmpty {
                ContentUnavailableView("السجل فارغ", systemImage: "clock.arrow.circlepath",
                                       description: Text("تظهر هنا الأفلام والحلقات والقنوات التي تشاهدها"))
            }
        }
        .navigationTitle("السجل")
        .toolbar {
            if !model.displayHistory.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmClear = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel(String(localized: "حذف سجل المشاهدة"))
                }
            }
        }
        .confirmationDialog("حذف سجل المشاهدة كامل؟", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("حذف الكل", role: .destructive) { model.clearHistory() }
            Button("إلغاء", role: .cancel) {}
        } message: { Text("ما يمكن التراجع عن الحذف، وينحذف من المزامنة أيضا.") }
    }

    private func row(_ h: HistoryItem) -> some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                Poster(url: h.image, radius: 8, contentMode: h.type == "live" ? .fit : .fill).frame(width: 90, height: 52)
                if h.dur > 0, !h.finished { ProgressLine(value: h.pos / h.dur, height: 3).padding(.horizontal, 4).padding(.bottom, 3) }
            }
            .frame(width: 90, height: 52)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(h.title).lineLimit(1)
                if !h.sub.isEmpty { Text(h.sub).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
            }
        }
    }
}

/// صفحة العمل من السجل / متابعة المشاهدة: يفتح ويكمل من مكانك
struct HistoryDestination: View {
    let h: HistoryItem
    var body: some View { DetailsView(vod: Self.vod(h), autoplayKey: h.key) }

    static func vod(_ h: HistoryItem) -> Vod {
        h.type == "episode"
            ? Vod(id: h.seriesId, name: h.title, icon: h.image, categoryId: "", ext: "", rating: "", isSeries: true, added: 0)
            : Vod(id: String(h.key.dropFirst(6)), name: h.title, icon: h.image, categoryId: "",
                  ext: (h.url as NSString).pathExtension, rating: "", isSeries: false, added: 0)
    }
}

// MARK: - فتح صفحة الفيلم/المسلسل (الجوال): تطلع من النص بتلاشي وتكبير خفيف بدل الانزلاق من الجنب

@Observable final class DetailsNav {
    static let shared = DetailsNav()
    /// صفحة شبكة تصنيف (أفلام/مسلسلات) داخل نفس مسار التنقل — عشان الرجوع من الفيلم يرجع لها (مو لأول التبويب)
    struct GridRoute: Hashable { let series: Bool; let cat: String }
    struct Item: Identifiable, Hashable {
        let id = UUID(); let vod: Vod; let autoplayKey: String?; var source: CGRect? = nil; var tab: AppSection? = nil; var heroImage: String? = nil; var origin: String? = nil
        var grid: GridRoute? = nil
        static func grid(series: Bool, cat: String) -> Item {
            Item(vod: Vod(id: "", name: "", icon: "", categoryId: cat, ext: "", rating: "", isSeries: series, added: 0), autoplayKey: nil, grid: GridRoute(series: series, cat: cat))
        }
        /// مصدر الحركة: نفس البوستر اللي ضغطته بالضبط (أو الإعلان الكبير). رقم الفيلم لحاله ما يكفي: نفسه يطلع برفين،
        /// ورقم فيلم ممكن يطابق رقم مسلسل = كان ممكن يرجع لبوستر ثاني
        var zoomID: String { heroImage != nil ? Self.heroID(vod) : origin ?? vod.id }
        static func heroID(_ v: Vod) -> String { "hero:\(v.isSeries ? "s" : "m"):\(v.id)" }
    }
    /// الآيفون: الصفحة تنفتح بدفع (NavigationStack) لكل تبويب وبحركة zoom النظام، والرجوع بسحبة النظام — الآيباد يبقى بالطريقة القديمة
    @MainActor static var stackMode = false
    var paths: [AppSection: [Item]] = [:]
    /// التبويب الظاهر الحين (الآيفون): الصفحة تنفتح داخله — يتحدث من PhoneShell
    @MainActor static var currentTab: AppSection?
    var item: Item?
    /// صفحة التفاصيل متمررة لفوق؟ (ما يعيد رسم شي — يقراه السحب بس)
    @ObservationIgnored var atTop = true
    /// سحبة الإغلاق شغالة (صورة الواجهة ما تكبر وقتها)
    var closing = false
    /// سحبة الرجوع من الطرف (صفحة الإعلان): كم نزحت الصفحة بعرض الشاشة — الصفحة اللي تحتها تتحرك معها
    var edgeX: CGFloat = 0

    /// [heroImage]: صورة الإعلان الكبير (الحركة تبدأ منها بنفس مقاسها ومكانها)
    @MainActor static func open(_ vod: Vod, autoplayKey: String? = nil, from source: CGRect? = nil, heroImage: String? = nil, box: FrameBox? = nil) {
        Keyboard.hide()                     // فتحت الفيلم من البحث: الكيبورد ينزل
        // البوستر الكبير يبدأ يتحمل من لحظة الضغط (وقت حركة الفتح) — يوصل والصفحة جاهزة
        if let sc = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen {
            TMDB.prefetchHero(vod, width: sc.bounds.width, scale: sc.scale)
        }
        // التيزر: قائمة الفيديوهات تبدأ تنطلب من لحظة الضغط (تنحفظ) = الصفحة تلقاها جاهزة
        if UserDefaults.standard.object(forKey: "heroTrailer") as? Bool ?? true { Task { _ = await TMDB.trailers(vod, teaserFirst: true) } }
        shared.atTop = true
        if stackMode {
            let it = Item(vod: vod, autoplayKey: autoplayKey, source: source, tab: currentTab, heroImage: heroImage, origin: box?.id)
            shared.paths[currentTab ?? .home, default: []].append(it)
            return
        }
        // من بوستر: نابض هادي (بدون ارتداد) — غير كذا نفس الحركة القديمة
        // من الإعلان الكبير: انزلاق من الجنب (دفع صفحة عادي زي Apple TV)
        let a: Animation = (heroImage != nil || source != nil) ? .spring(duration: 0.32, bounce: 0) : .smooth(duration: 0.35)
        withAnimation(.calm(a)) { shared.item = Item(vod: vod, autoplayKey: autoplayKey, source: source, tab: currentTab, heroImage: heroImage) }
    }
    /// من المشغل أو من قائمة: يفتح صفحة العمل، إلا لو هي نفسها اللي تحت (كانت تنفتح نسخة ثانية فوقها)
    @MainActor static func show(_ vod: Vod) {
        if stackMode, let top = shared.paths[currentTab ?? .home]?.last, top.grid == nil, top.vod.id == vod.id, top.vod.isSeries == vod.isSeries { return }
        open(vod)
    }
    /// يقفل صفحة الفيلم [item] بس لو هي لسا آخر صفحة بالمسار (سحبة النظام ممكن سبقتنا). الحركة كلها zoom النظام
    @MainActor static func close(ifLast item: Item) {
        guard stackMode, shared.paths[item.tab ?? currentTab ?? .home]?.last?.id == item.id else { return }
        _ = shared.paths[item.tab ?? currentTab ?? .home]?.removeLast()
    }
    @MainActor static func close(animated: Bool = true) {
        if stackMode {
            let t = currentTab ?? .home
            if !(shared.paths[t] ?? []).isEmpty { shared.paths[t]?.removeLast() }
            return
        }
        let toPoster = shared.item?.source != nil
        let slide = shared.item?.heroImage != nil
        if animated { withAnimation(.calm(slide || toPoster ? .spring(duration: 0.28, bounce: 0) : .easeIn(duration: 0.2))) { shared.item = nil } }
        else { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { shared.item = nil } }
    }
}

/// رابط شبكة تصنيف: الآيفون = داخل مسار التنقل (الرجوع من الفيلم يرجع للتصنيف)، غيره رابط عادي
struct GridLink<L: View>: View {
    let series: Bool
    var cat: String = ""
    @ViewBuilder let label: () -> L
    var body: some View {
        if DetailsNav.stackMode {
            NavigationLink(value: DetailsNav.Item.grid(series: series, cat: cat)) { label() }
        } else {
            NavigationLink { VodGridView(series: series, startCat: cat) } label: { label() }
        }
    }
}

/// رابط صفحة الفيلم: الجوال = الحركة الجديدة، الآيباد = نفس التنقل العادي
struct DetailsLink<L: View>: View {
    @Environment(\.horizontalSizeClass) private var hsize
    let vod: Vod
    var autoplayKey: String? = nil
    @ViewBuilder let label: () -> L

    var body: some View {
        // الآيفون والآيباد: نفس الحركة (الصفحة تكبر من البوستر، أسلوب Apple TV)
        Button { DetailsNav.open(vod, autoplayKey: autoplayKey, from: box.rect, box: box) } label: { label().environment(\.posterZoomID, box.id) }
            .buttonStyle(LiftPress())          // البوستر يرتفع بظل لحظة الضغط (زي Apple TV)
            // الصفحة تكبر من صورة البوستر وترجع لها (VodPoster يعلّم نفسه): الشارات والأسماء برا الحركة فما تكبر معها
            // مكان البوستر ينحفظ بدون ما يعيد رسم الرابط (التمرير ما يصير فيه لاق)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
    }
    @State private var box = FrameBox()
}

/// مكان البوستر على الشاشة — كلاس عادي (مو مراقب): تغيّره مع التمرير ما يرسم شي من جديد
final class FrameBox {
    /// هوية هالبوستر بالذات (مو الفيلم)
    let id = UUID().uuidString
    var rect: CGRect? = nil
}

/// حركة وبعدها شغل: على نهاية الحركة الفعلية، مو على مدة نخمنها (الجهاز المشغول كان يقص الحركة قبل ما تخلص).
/// [cap]: لو انقطعت الحركة وما وصل خبر نهايتها ننهي على أي حال، والشغل ينفذ مرة وحدة بس
@MainActor enum Motion {
    static func run(_ a: Animation, until: AnimationCompletionCriteria = .logicallyComplete, cap: Double, _ body: @escaping () -> Void, then: @escaping @MainActor () -> Void) {
        let once = DoneFlag()
        let end: @MainActor () -> Void = { if !once.v { once.v = true; then() } }
        withAnimation(a, completionCriteria: until) { body() } completion: { end() }
        Task { @MainActor in try? await Task.sleep(for: .seconds(cap)); end() }
    }
}

/// علامة «خلص» بسيطة بين مهمتين (تجهيز صفحة الفيلم)
final class DoneFlag: @unchecked Sendable { var v = false }

/// تشغيل مباشر بدون صفحة الفلم (زر «تشغيل/متابعة» بالإعلان الكبير): المشغل يكبر من مكان إصبعك ويرجع له
@MainActor enum DirectPlay {
    static func start(_ vod: Vod, key: String) {
        let model = AppModel.shared, pc = PlayerController.shared
        guard let api = model.api else { DetailsNav.open(vod, autoplayKey: key); return }
        let from = TouchPoint.recent.map { CGRect(origin: $0, size: .zero).pressPoint() } ?? .zero
        if !vod.isSeries {
            guard let u = api.vodURL(vod.id, ext: vod.ext.isEmpty ? "mp4" : vod.ext) else { return }
            let r = PlayRequest(url: u, key: "movie:\(vod.id)", title: vod.name, sub: "", type: "movie", image: vod.icon,
                                start: model.resumePoint("movie:\(vod.id)"))
            pc.mini = false; pc.queue = nil
            pc.play(r)
            open(from)
            return
        }
        // مسلسل نص حلقة: يبدأ على طول من رابط الحلقة المحفوظ، والحلقات تتحمل ورا (عشان «الحلقة التالية»)
        if let h = model.history.first(where: { $0.key == key }), h.type == "episode", !h.finished,
           let u = model.playURL(h) {
            let r = PlayRequest(url: u, key: h.key, title: h.title, sub: h.sub, type: "episode", image: h.image,
                                seriesId: h.seriesId, season: h.season, epNum: h.epNum, start: model.resumePoint(h.key))
            pc.mini = false; pc.queue = nil
            pc.play(r)
            open(from)
            Task { @MainActor in
                guard let s = try? await api.seriesInfo(vod.id), pc.req?.key == key else { return }
                let all = s.seasons.keys.sorted().flatMap { s.seasons[$0] ?? [] }
                pc.queue = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: all)
            }
            return
        }
        // مسلسل: نجيب الحلقات (عشان «الحلقة التالية» تشتغل) ونكمل من مكانك
        Task { @MainActor in
            guard let s = try? await api.seriesInfo(vod.id) else { DetailsNav.open(vod, autoplayKey: key); return }
            let all = s.seasons.keys.sorted().flatMap { s.seasons[$0] ?? [] }
            let q = SeriesQueue(seriesId: vod.id, name: vod.name, image: vod.icon, list: all)
            var i = q.index(of: key) ?? 0
            if let f = model.seriesFrontier(vod.id), let fi = q.index(of: f.key) { i = f.finished && fi + 1 < all.count ? fi + 1 : fi }
            guard let r = q.request(i) else { DetailsNav.open(vod, autoplayKey: key); return }
            pc.mini = false; pc.queue = q
            pc.play(r)
            open(from)
        }
    }

    private static func open(_ from: CGRect) {
        let pc = PlayerController.shared
        pc.watchVod = nil
        pc.mini = false
        pc.inlineFrame = from
        pc.appleFull = true
        pc.autoFullscreen = true
        pc.fullscreen = true
    }
}

/// مكان الشي اللي انضغط (مثلا صورة الحلقة): المشغل يكبر من نصه — يتقرا مرة وحدة وينمسح
@MainActor enum TapOrigin {
    static var rect: CGRect?
    /// أماكن صور الحلقات على الشاشة (تتحدث مع التمرير بدون ما تعيد رسم شي)
    static var episodes: [String: CGRect] = [:]
}

/// فتح صفحة الفيلم من البوستر بأسلوب تطبيق Apple TV (محلل فريم فريم من تسجيل التطبيق نفسه):
/// ١) بطاقة بلون الخلفية تكبر من البوستر لين تعبي الشاشة (~٠٫٣ ث)، وصورة البوستر داخلها تذوب للأسود
/// ٢) بعدها محتوى الصفحة يظهر بتلاشي بمكانه (بدون تكبير ولا إزاحة)
/// الصفحة نفسها ما تتصغر ولا تنقص أبدا = ما فيه إعادة ترتيب ولا نطة؛ اللي يتحرك بس مستطيل وصورة.
/// Animatable: تقدم واحد خطي بكل فريم، ونحسب منه المرحلتين بمنحنياتها
struct ZoomIn: ViewModifier, Animatable {
    var p: Double
    let rect: CGRect
    let screen: CGSize
    var poster: String = ""
    /// الحركة من الإعلان الكبير: الصورة بمقاس الإعلان نفسه (نفس القص)
    var heroSized = false
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }
    /// المدة كاملة، ونصيب التكبير منها
    static let duration = 0.55
    static let split = 0.47

    func body(content: Content) -> some View {
        let W = max(screen.width, 1), H = max(screen.height, 1)
        let t = min(1, p / Self.split)
        let e = 1 - pow(1 - t, 3)                                // يبدأ سريع ويهدى لين يوقف (زي Apple)
        let f = max(0, min(1, (p - Self.split * 0.85) / (1 - Self.split * 0.85)))
        let fade = f * f * (3 - 2 * f)
        let x = rect.minX * (1 - e), y = rect.minY * (1 - e)
        // مستطيل الرابط أحيانا يشمل اسم الفيلم تحت البوستر: نقص البوستر بنسبته (٢:٣) بس — وإلا الصورة تنقص وتتكبر زيادة
        let ph = min(rect.height, rect.width * 1.5)
        // الوجهة: البوستر يصير بانر الصفحة (عرض الشاشة × طول الغلاف) وزواياه تتربع — مو شاشة كاملة
        let tH = min(W * 1.5, H)
        let w = rect.width + (W - rect.width) * e, h = ph + (tH - ph) * e
        let r = 12 * (1 - e)
        content
            .opacity(p >= 1 ? 1 : fade)
            .background(alignment: .topLeading) {
                // من الإعلان الكبير: ما نرسم صورة ثانية (كانت تنقص بشكل غير الإعلان وتنط) — الإعلان نفسه يبقى تحتها والصفحة تظهر فوقه بالتدريج
                if p < 1 && !heroSized {
                    ZStack {
                        Theme.bg
                        if !poster.isEmpty {
                            // الصورة بمقاسها الأصلي (من الكاش) وتتكبر بنفس نسبة المستطيل — قبل: تبقى صغيرة بنص مستطيل أسود
                            CachedImage(url: poster, size: heroSized ? rect.size : CGSize(width: rect.width, height: rect.width * 1.5))
                                .scaleEffect(w / max(rect.width, 1), anchor: .topLeading)
                                .frame(width: w, height: h, alignment: .topLeading)
                                .clipped()
                                .opacity(1 - fade)          // البوستر يبقى واضح، والصفحة تظهر فوقه بالتدريج
                        }
                    }
                    .frame(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
                    .offset(x: x, y: y)
                    .allowsHitTesting(false)
                }
            }
    }
}

struct ZoomFrom: ViewModifier {
    let rect: CGRect
    let on: Bool        // true = بمقاس البوستر
    /// الشفافية وهي بمقاس البوستر: الفتح يبدأ باهت شوي، والإغلاق يذوب كامل فوق البوستر
    /// (قبل: يوقف باهت فوق البوستر لين يخلص النابض = طيف يبقى ثانية تقريبا — بان بالمحاكي)
    var dim: Double = 0.3
    @Environment(\.layoutDirection) private var dir

    static func transition(_ r: CGRect) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: ZoomFrom(rect: r, on: true), identity: ZoomFrom(rect: r, on: false)),
            removal: .modifier(active: ZoomFrom(rect: r, on: true, dim: 0), identity: ZoomFrom(rect: r, on: false, dim: 0)))
    }

    /// الطول للقص (أكبر من اللازم ما يضر)
    private static var screenH: CGFloat {
        Screen.window.height
    }

    /// الحساب بـ visualEffect (يقرا مكان الصفحة بدون ما يغلفها).
    /// قبل: GeometryReader يغلف الصفحة ويرتبها داخل المنطقة الآمنة وقت الحركة، وبعد ما تخلص تتمدد خلف الساعة
    /// = الصورة والعنوان يقفزون لفوق آخر الحركة
    func body(content: Content) -> some View {
        let rect = rect, on = on, H0 = Self.screenH
        let s0 = min(max(rect.width / max(Screen.window.width, 1), 0.05), 0.95)
        return content
            .environment(\.layoutDirection, dir)          // الصفحة نفسها بلغتها (عربي/إنجليزي)
            .mask(alignment: .top) {
                // مسكر = بمقاس البوستر وزواياه، مفتوح = أكبر من الشاشة (ما يقص شي، حتى خلف الساعة)
                RoundedRectangle(cornerRadius: on ? 12 / s0 : 0, style: .continuous)
                    .frame(height: on ? min(rect.height / s0, H0) : H0 + 2000)
                    .offset(y: on ? 0 : -1000)
            }
            .visualEffect { c, g in
                let full = g.frame(in: .global)
                let W = max(full.width, 1), H = max(full.height, 1)
                let s = min(max(rect.width / W, 0.05), 0.95)
                // النقطة اللي تبقى مكانها: A + s·(0 − A) = الهدف ⇒ A = الهدف / (1 − s)
                let ax = (rect.minX - full.minX) / (1 - s)
                let ay = (rect.minY - full.minY) / (1 - s)
                return c.scaleEffect(on ? s : 1, anchor: UnitPoint(x: ax / W, y: ay / H))
            }
            .opacity(on ? dim : 1)
            .environment(\.layoutDirection, .leftToRight)     // الحساب بالإحداثيات الفعلية للشاشة
    }
}

struct DetailsOverlay: View {
    let item: DetailsNav.Item
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var dir
    /// مكان الصفحة على الشاشة (للحساب لين البوستر)
    @State private var frame: CGRect = .zero
    /// السحب لتحت: الصفحة تنزل مع إصبعك
    @State private var pull: CGFloat = 0
    @State private var pulling = false
    /// سحبة الرجوع من الطرف شغالة (صفحة الإعلان تتبع الإصبع)
    @State private var edging = false
    /// الرجوع للبوستر: الصفحة تطير من مكانها (حتى لو مسحوبة) لين البوستر بالضبط، وتذوب فيه — بعدها تنشال بدون حركة
    /// (قبل: الحركة تبدأ من مكان غلط بعد السحب، وتوقف شبه شفافة فوق البوستر لين يخلص النابض = شبح يبقى شوي ويختفي)
    @State private var flying = false
    @State private var faded = false
    /// الفتح من البوستر: ٠ = بمقاس البوستر، ١ = الشاشة كاملة
    @State private var zoomP: Double = 0
    /// لون خلفية الصفحة من البوستر
    @State private var tint: Color? = nil
    @Environment(\.colorScheme) private var scheme

    private var size: CGSize { frame.size }
    private static var screen: CGSize {
        Screen.window
    }

    var body: some View {
        let W = max(frame.width, 1), H = max(frame.height, 1)
        let src = item.source ?? .zero
        let fs = min(max(src.width / W, 0.05), 0.95)
        let srcH = min(src.height, src.width * 1.5)       // البوستر بس (بدون اسم الفيلم تحته)
        let pullScale = reduceMotion ? 1 : 1 - min(pull / H, 1) * 0.4
        let scale = flying ? fs : pullScale
        // مركز الارتكاز بالنص: نحرك الصفحة المصغرة لين تنطبق زاويتها فوق على زاوية البوستر
        let dx = flying ? src.minX - frame.minX - W / 2 + fs * W / 2 : 0
        let dy = flying ? src.minY - frame.minY - H / 2 + fs * H / 2 : (reduceMotion ? pull : 0)
        let edge = DetailsNav.shared.edgeX * (dir == .rightToLeft ? -1 : 1)
        let card = flying || pull > 0

        // بدون NavigationStack (الأزرار فوق نرسمها بأنفسنا) — والمنطقة الآمنة تنشال من الحاوية برا (PhoneShell)
        DetailsView(vod: item.vod, autoplayKey: item.autoplayKey, onBack: { close() })
        // خلفية بلون البوستر (تذوب للخلفية العادية تحت) — تتبدل بنعومة أول ما اللون يجهز
        .background {
            ZStack(alignment: .top) {
                Theme.bg
                if let t = tint { LinearGradient(colors: [t, Theme.bg], startPoint: .top, endPoint: .bottom).frame(height: 720).transition(.opacity) }
            }
            .ignoresSafeArea()
            .animation(.calm(.smooth(duration: 0.5)), value: tint)
        }
        .task(id: item.vod.icon) { tint = await PosterTint.color(url: item.vod.icon, dark: scheme == .dark) }
        .environment(\.layoutDirection, dir)                  // الصفحة نفسها بلغتها (عربي/إنجليزي)
        // الزوايا الدائرية وقت السحب بس — غير كذا القص يتمدد برا الشاشة
        // أسلوب Apple TV: وأنت تسحب الصفحة تصغر وتصير بطاقة تتبع إصبعك، وتفلتها = ترجع للبوستر بمقاسه وزواياه
        .mask(alignment: .top) {
            RoundedRectangle(cornerRadius: flying ? 12 / fs : (pull > 0 ? 40 : 0), style: .continuous)
                .frame(height: flying ? min(srcH / fs, H) : (card ? H : H + 2000))
                .offset(y: card ? 0 : -1000)
        }
        .scaleEffect(scale, anchor: flying ? .center : .top)      // السحب: الصفحة تصغر من فوق وتبقى ثابتة بمكانها (بدون ما تنزل وتبان فراغ فوقها)
        .offset(x: dx + edge, y: dy)
        .opacity(faded ? 0 : 1)
        .shadow(color: .black.opacity(pull > 0 && !flying ? 0.5 : 0), radius: 30)
        .allowsHitTesting(!flying && !faded)
        // الفتح: الصفحة تكبر من البوستر — كل فريم محسوب من تقدم واحد (قبل: انتقال SwiftUI يوصل ٩٣٪ وينط للشاشة كاملة بفريم واحد)
        .modifier(ZoomIn(p: item.source == nil || item.heroImage != nil || reduceMotion ? 1 : zoomP, rect: item.source ?? .zero, screen: Self.screen, poster: item.heroImage ?? VodPoster.url(item.vod), heroSized: item.heroImage != nil))
        .environment(\.layoutDirection, .leftToRight)       // الإزاحة بالإحداثيات الفعلية للشاشة
        // مكان الصفحة: بس لما تكون بمقاسها الكامل — وقت التكبير يتغير كل فريم، وكل تغيير يعيد بناء الصفحة كاملة (= تقطيع)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
            // (الآيباد: الصفحة بعرض المحتوى — جنب القائمة الجانبية لو مفتوحة)
            if !flying, abs(r.width - Self.screen.width) < 2 || (isPad && zoomP >= 1), r != frame { frame = r }
        }
        .onAppear {
            guard item.source != nil, item.heroImage == nil, !reduceMotion, zoomP < 1 else { return }
            // تقدم خطي، والمنحنيات محسوبة داخل ZoomIn لكل مرحلة (تكبير البطاقة ثم ظهور المحتوى)
            withAnimation(.calm(.linear(duration: ZoomIn.duration))) { zoomP = 1 }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("demoCloseDetails"))) { _ in close() }
        #endif
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onChanged { d in
                    guard !flying else { return }
                    // صفحة الإعلان: سحبة الرجوع من الطرف تتبع الإصبع، والصفحة اللي تحتها تظهر معها (زي الرجوع العادي)
                    if item.heroImage != nil, !reduceMotion {
                        let w = max(size.width, 1)
                        let fromEdge = dir == .rightToLeft ? d.startLocation.x > w - 28 : d.startLocation.x < 28
                        if edging || (fromEdge && abs(d.translation.width) > abs(d.translation.height)) {
                            edging = true
                            let dx = dir == .rightToLeft ? -d.translation.width : d.translation.width
                            var t = Transaction(); t.disablesAnimations = true
                            withTransaction(t) { DetailsNav.shared.edgeX = min(max(dx, 0), w) }
                            return
                        }
                    }
                    let dy = d.translation.height
                    if !pulling {
                        // تبدأ السحبة لتحت من البوستر فوق بس، والصفحة بأولها (مو متمررة).
                        // قبل: «أو الصفحة بأولها» + مكان الإصبع بالشاشة (مو بالصفحة) = وأنت تحت بالصفحة وتسحب عشان تطلع،
                        // السحبة تنحسب إغلاق والصفحة تتسكر
                        let header = d.startLocation.y < size.width * 1.5 - 60
                        // أقل حساسية: سحبة واضحة لتحت (٣٠ نقطة ومستقيمة) قبل ما تبدأ الصفحة تتحرك
                        guard dy > 30, abs(dy) > abs(d.translation.width) * 2, header, DetailsNav.shared.atTop else { return }
                        pulling = true
                        DetailsNav.shared.closing = true
                    }
                    pull = max(0, dy - 30)
                }
                .onEnded { d in
                    DetailsNav.shared.closing = false
                    guard !flying else { return }
                    if edging {
                        edging = false
                        let w = max(size.width, 1)
                        let dx = dir == .rightToLeft ? -d.translation.width : d.translation.width
                        let pdx = dir == .rightToLeft ? -d.predictedEndTranslation.width : d.predictedEndTranslation.width
                        if dx > w * 0.38 || pdx > w * 0.75 {
                            withAnimation(.calm(.smooth(duration: 0.3))) { DetailsNav.shared.edgeX = w } completion: {
                                DetailsNav.close(animated: false)
                                DetailsNav.shared.edgeX = 0
                            }
                        } else {
                            withAnimation(.calm(.smooth(duration: 0.35))) { DetailsNav.shared.edgeX = 0 }
                        }
                        return
                    }
                    if pulling {
                        pulling = false
                        // تقفل بس لو سحبت مسافة واضحة، أو سحبة سريعة بعد مسافة معقولة (قبل: ٩٠ نقطة أو أي رمية خفيفة)
                        if pull > 170 || (pull > 70 && d.predictedEndTranslation.height > 520) {
                            close()
                        } else {
                            withAnimation(.calm(.spring(duration: 0.45, bounce: 0.2))) { pull = 0 }
                        }
                        return
                    }
                    // سحبة من طرف الشاشة لجوا = رجوع (نفس سحبة الرجوع المعتادة)
                    let w = size.width
                    let x0 = d.startLocation.x, dx = d.translation.width
                    if (x0 < 28 && dx > 90) || (x0 > w - 28 && dx < -90), abs(d.translation.height) < 80 { close() }
                }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: pull > 120)
    }

    /// الرجوع: من بوستر = تطير له وتذوب فيه بحركة محددة الوقت (تخلص بالضبط، بدون ذيل)، غير كذا الحركة العادية
    func close() {
        guard item.source != nil, !reduceMotion, frame.width > 1 else { DetailsNav.close(); return }
        guard !flying, !faded else { return }
        // من الإعلان الكبير: الصفحة ما تصغر ولا تتحرك — تذوب بمكانها وتكشف الإعلان تحتها (نفس مبدأ الفتح)
        if item.heroImage != nil { DetailsNav.close(); return }
        withAnimation(.calm(.spring(duration: 0.3, bounce: 0))) { flying = true }
        // تذوب بآخر الطريق (فوق البوستر نفسه) — وأول ما تختفي تنشال
        withAnimation(.calm(.easeIn(duration: 0.14).delay(0.14))) { faded = true } completion: {
            DetailsNav.close(animated: false)
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = "auto"
    @AppStorage("appLang") private var appLang = "auto"
    @State private var langChanged = false
    @State private var adding = false
    @State private var editing: Account?
    @State private var viewing: Account?
    /// تأكيد قبل الحذف (سحبة وحدة كانت تمسح الحساب وبيانات دخوله على طول)
    @State private var deleting: Account?
    /// مفتوحة كنافذة من تحت (الجوال): نافذة التحديث لازم تطلع داخلها عشان تبان فوقها
    var inSheet = false
    @AppStorage("enginePref") private var enginePref = "auto"
    /// الإعلان الكبير بالرئيسية: يثبت ٤ ثواني = يشتغل تريلره مكانه (بدون صوت)
    @AppStorage("heroTrailer") private var heroTrailer = true
    /// رقم الإصدار من التطبيق نفسه (قبل: "1.0" ثابت)
    static let version: String = {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = i?["CFBundleVersion"] as? String ?? ""
        let c = i?["BuildCommit"] as? String ?? ""
        return (b.isEmpty || b == v ? v : "\(v) (\(b))") + (c.isEmpty ? "" : " · \(c)")
    }()

    var body: some View {
        List {
            SwiftUI.Section("الحسابات") {
                ForEach(model.accounts) { a in
                    // الضغط يفتح الحساب للتعديل — التبديل بالسحب لليمين أو الضغط المطول
                    Button { viewing = a } label: {
                        HStack {
                            Label { Text(verbatim: a.name) } icon: { SettingsIcon(sym: "person.fill", color: .purple) }
                            Spacer()
                            if a.id == model.currentId { Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("الحساب الحالي") }
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                    }
                    .accessibilityHint("يفتح بيانات الحساب")
                    .swipeActions(edge: .trailing) {
                        Button("حذف") { deleting = a }.tint(.red)     // أحمر (لون التطبيق العام كان يخليه أبيض)
                    }
                    .swipeActions(edge: .leading) {
                        if a.id != model.currentId {
                            Button("استخدام") { model.open(a); Task { await model.loadAll(force: true) } }.tint(.green)
                        }
                    }
                    .contextMenu {
                        Button { editing = a } label: { Label("تعديل", systemImage: "pencil") }
                        if a.id != model.currentId {
                            Button { model.open(a); Task { await model.loadAll(force: true) } } label: { Label("استخدام هذا الحساب", systemImage: "checkmark.circle") }
                        }
                        Button(role: .destructive) { deleting = a } label: { Label("حذف", systemImage: "trash") }
                    }
                }
                Button { adding = true } label: { SettingsLabel("إضافة حساب", "plus", .green) }
                    .foregroundStyle(.primary)
            }
            SwiftUI.Section("المكتبة") {
                NavigationLink { DownloadsView() } label: { SettingsLabel("التحميلات", "arrow.down", .blue) }
                if !isPad {
                    Picker(selection: Bindable(Downloads.shared).wifiOnly) {
                        Label("واي فاي فقط", systemImage: "wifi").tag(true)
                        Label("واي فاي والبيانات الخلوية", systemImage: "antenna.radiowaves.left.and.right").tag(false)
                    } label: { SettingsLabel("التحميل عبر", "wifi", .cyan) }
                }
                NavigationLink { HistoryView() } label: { SettingsLabel("سجل المشاهدة", "clock.arrow.circlepath", .orange) }
                NavigationLink { BackupView() } label: { SettingsLabel("النسخة الاحتياطية", "externaldrive.fill", .green) }
            }
            SwiftUI.Section("القوائم") {
                NavigationLink { EpgSettingsView() } label: { SettingsLabel("دليل البرامج", "list.bullet.rectangle.fill", .teal) }
                Button { model.popupUpdate() } label: { SettingsLabel("تحديث القوائم", "arrow.clockwise", .indigo) }
                    .foregroundStyle(.primary)
                Picker(selection: Bindable(model).autoUpdateDays) {
                    Text("إيقاف").tag(0)
                    Text("كل يوم").tag(1)
                    Text("كل يومين").tag(2)
                    Text("كل 3 أيام").tag(3)
                    Text("كل أسبوع").tag(7)
                    Text("كل شهر").tag(30)
                } label: { SettingsLabel("التحديث التلقائي للقوائم", "clock.arrow.2.circlepath", .indigo) }
            }
            SyncSettingsSection()
            SwiftUI.Section {
                Toggle(isOn: $heroTrailer) { SettingsLabel("تشغيل الإعلان في الواجهة", "film.fill", .pink) }
                    .tint(.green)
                // محرك التشغيل: تلقائي (آبل ثم MPV ويتعلم الأسرع)، أو MPV لكل شي
                Picker(selection: $enginePref) {
                    Text("تلقائي").tag("auto")
                    Text(verbatim: "MPV").tag("mpv")
                } label: { SettingsLabel("محرك التشغيل", "play.fill", .red) }
            } header: {
                Text("التشغيل")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MPV أسرع بفتح أغلب سيرفرات IPTV. «تلقائي» يبدأ بمشغل آبل (يدعم صورة داخل صورة) ويتحول لـ MPV لو احتاج.")
                    // MPV طيّح التطبيق؟ نرجع «تلقائي» ونعرض السبب (صوّره وأرسله)
                    if let c = UserDefaults.standard.string(forKey: MPVEngine.crashKey) {
                        Text(verbatim: "⚠️ MPV " + c)
                            .font(.caption2.monospaced()).foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
            }
            SwiftUI.Section("المظهر واللغة") {
                Picker(selection: $appearance) {
                    Text("تلقائي").tag("auto")
                    Text("فاتح").tag("light")
                    Text("ليلي").tag("dark")
                } label: { SettingsLabel("المظهر", "circle.lefthalf.filled", .gray) }
                Picker(selection: $appLang) {
                    Text("تلقائي").tag("auto")
                    Text(verbatim: "العربية").tag("ar")
                    Text(verbatim: "English").tag("en")
                } label: { SettingsLabel("اللغة", "globe", .blue) }
                .onChange(of: appLang) { _, v in AppLang.set(v); langChanged = true }
            }
            SwiftUI.Section {
                // العنوان يمين والقيمة يسار (نفس باقي سطور الإعدادات) — الاسم الإنجليزي يتكتب من اليسار لليمين لحاله
                LabeledContent("الإصدار") { Text(Self.version).monospacedDigit() }
                // كم أخذ آخر تشغيل يبدأ (يساعد نعرف وش يبطئ): الثواني · المشغل · النوع
                if !PlayerController.lastStart.isEmpty {
                    LabeledContent("آخر تشغيل بدأ خلال") { Text(PlayerController.lastStart).monospacedDigit() }
                    if !PlayerController.lastDetail.isEmpty {
                        // وين راح الوقت (MPV): فتح الملف من السيرفر، وأول صورة، وكم مرة اتصل بالسيرفر
                        Text(PlayerController.lastDetail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                LabeledContent("المطور") { Text(verbatim: "Hamzah Aldini").environment(\.layoutDirection, .leftToRight) }
            } header: {
                Text(verbatim: "URROX PLAYER")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("الإعدادات")
        .alert("أعد فتح التطبيق لتتغير اللغة", isPresented: $langChanged) { Button("تم", role: .cancel) {} }
        .confirmationDialog("حذف الحساب؟", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { a in
            Button("حذف", role: .destructive) { model.removeAccount(a) }
            Button("إلغاء", role: .cancel) {}
        } message: { a in Text("يحذف «\(a.name)» وبيانات دخوله من التطبيق (لا يتأثر اشتراكك)") }
        .sheet(isPresented: $adding) { LoginView() }
        .sheet(item: $editing) { a in LoginView(edit: a) }
        .sheet(item: $viewing) { a in NavigationStack { AccountDetailsView(accountId: a.id) } }
        // نافذة تحديث القوائم فوق الإعدادات
        .overlay { if inSheet && model.updPopup { UpdatePopup().transition(.opacity) } }
        .animation(.calm(.smooth(duration: 0.4)), value: model.updPopup)
    }
}


/// أيقونة الإعدادات: رمز أبيض داخل مربع ملون بزوايا (زي إعدادات الآيفون)
struct SettingsIcon: View {
    let sym: String
    let color: Color
    var body: some View {
        Image(systemName: sym)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// سطر بالإعدادات: الأيقونة الملونة والعنوان
struct SettingsLabel: View {
    let title: LocalizedStringKey
    let sym: String
    let color: Color
    init(_ title: LocalizedStringKey, _ sym: String, _ color: Color) { self.title = title; self.sym = sym; self.color = color }
    var body: some View {
        Label { Text(title).foregroundStyle(.primary) } icon: { SettingsIcon(sym: sym, color: color) }
    }
}

/// مكان التمرير بصفحة الفيلم/المسلسل: صفحة التشغيل تفتح على نفس المكان اللي كنت فيه (ما تقفز لفوق)
enum DetailsScroll { @MainActor static var y: [String: CGFloat] = [:] }

extension View {
    @ViewBuilder func sharedScroll(_ key: String, restore: Bool) -> some View {
        if #available(iOS 18.0, *) { modifier(SharedScroll(key: key, restore: restore)) } else { self }
    }
}

@available(iOS 18.0, *)
private struct SharedScroll: ViewModifier {
    let key: String
    let restore: Bool
    @State private var pos = ScrollPosition(edge: .top)
    func body(content: Content) -> some View {
        content
            .scrollPosition($pos)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, y in
                DetailsScroll.y[key] = max(0, y)
            }
            .onAppear {
                guard restore, let y = DetailsScroll.y[key], y > 0 else { return }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { pos.scrollTo(y: y) }
                Task { @MainActor in withTransaction(t) { pos.scrollTo(y: y) } }     // بعد ما ينرسم المحتوى
            }
    }
}


/// iOS 18+: هل الصفحة متمررة تحت الشريط (يتغير مرة وحدة عند الحد، مو مع كل حركة)
private struct TrackScrolled: ViewModifier {
    @Binding var scrolled: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 6 }) { _, v in
                withAnimation(.calm(.smooth(duration: 0.4))) { scrolled = v }
            }
        } else {
            content
        }
    }
}


/// أجزاء السلسلة (TMDB): كل جزء بصورته وسنته — اللي موجود بالسيرفر ينفتح، والباقي باهت «غير متوفر»
struct CollectionSheet: View {
    let collection: TMDBCollection
    let current: Vod
    let onPick: (Vod) -> Void
    /// الأجزاء الموجودة بالسيرفر (nil = لسا ندور)
    @State private var found: [String: Vod]?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(collection.parts) { p in
                    let v = found?[p.id]
                    let mine = v?.id == current.id
                    Button {
                        guard let v, !mine else { return }
                        onPick(v)          // الصفحة تنفتح بعد ما تختفي القائمة فعلا (onDismiss)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Poster(url: p.poster, radius: 8).frame(width: 54, height: 81)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: p.title).font(.headline).lineLimit(2)
                                Text(verbatim: p.year).font(.subheadline).foregroundStyle(Theme.muted)
                                if mine { Text("تشاهد هذا الجزء").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                                else if v == nil, found != nil { Text("غير متوفر").font(.caption).foregroundStyle(Theme.muted) }
                            }
                            Spacer()
                            if v != nil && !mine { Image(systemName: "chevron.forward").foregroundStyle(.secondary) }
                        }
                        .opacity(v == nil && found != nil ? 0.45 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(v == nil || mine)
                }
            }
            .navigationTitle(Text(verbatim: collection.name))
            .task { found = await TMDB.matches(collection.parts, in: model.movies) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}


/// عرض المكان الظاهر داخل السكرول (بدون مكان القائمة الجانبية) — من السكرول نفسه مو من محتواه
/// (المحتوى بعرض الإعلان = لو قسناه نلف بحلقة: الإعلان ياخذ عرضه من نفسه)
struct VisibleScrollWidth: ViewModifier {
    let action: (CGFloat) -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { $0.containerSize.width - $0.contentInsets.leading - $0.contentInsets.trailing }) { _, w in action(w) }
        } else {
            content.onGeometryChange(for: CGFloat.self) { $0.size.width - $0.safeAreaInsets.leading - $0.safeAreaInsets.trailing } action: { action($0) }
        }
    }
}
