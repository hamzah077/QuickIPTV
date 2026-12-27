import SwiftUI

// MARK: - المباشر (الآيفون): الصفحة الأولى وصفحة القناة — على الصورة المعتمدة
// كل شي هنا من القوائم والدليل المحملين: ما فيه ولا اتصال بث للمعاينة (الاشتراك اتصال واحد)

/// نوع القناة من تصنيفها واسمها: يحدد خلفية الواجهة ولون الإضاءة
enum LiveKind: String {
    case sports, news, movies, docs, kids, shows

    private static let words: [(LiveKind, [String])] = [
        (.kids, ["kids", "cartoon", "children", "disney", "nickelodeon", "spacetoon", "أطفال", "اطفال", "كرتون", "سبيستون"]),
        (.docs, ["documentar", "nat geo", "national geo", "discovery", "history", "وثائق", "ناشونال", "ناشيونال"]),
        (.movies, ["movie", "cinema", "film", "أفلام", "افلام", "سينما"]),
        (.sports, ["sport", "bein", "ssc", "football", "soccer", "league", "alkass", "al kass", "رياضة", "رياضه", "رياضي", "الكأس", "الكاس", "دوري"]),
        (.news, ["news", "arabiya", "jazeera", "cnn", "bbc", "أخبار", "اخبار", "إخباري", "اخباري", "العربية", "الجزيرة", "الحدث"]),
        (.shows, ["entertain", "general", "drama", "series", "variety", "music", "mbc", "rotana", "منوع", "ترفيه", "عامة", "مسلسل", "دراما", "موسيق", "روتانا"]),
    ]

    /// التصنيف أول (أدق)، وبعده الاسم. nil = ما عرفنا (الخلفية من شعار القناة)
    static func of(_ ch: Channel, category: String?) -> LiveKind? {
        for text in [category ?? "", ch.name].map({ $0.lowercased() }) where !text.isEmpty {
            if let k = words.first(where: { $0.1.contains { text.contains($0) } })?.0 { return k }
        }
        return nil
    }

    var art: String { "live-\(rawValue)" }
    var glow: Color {
        switch self {
        case .sports: Color(red: 0.04, green: 0.17, blue: 0.52)
        case .news: Color(red: 0.05, green: 0.2, blue: 0.42)
        case .movies: Color(red: 0.38, green: 0.07, blue: 0.1)
        case .docs: Color(red: 0.04, green: 0.28, blue: 0.27)
        case .kids: Color(red: 0.34, green: 0.14, blue: 0.46)
        case .shows: Color(red: 0.3, green: 0.08, blue: 0.4)
        }
    }
}

/// لون بطاقة القناة من شعارها (مرة لكل شعار، وتبقى بالذاكرة)
enum LiveTint {
    struct Look: Equatable, Sendable {
        /// خلفية البطاقة
        let tile: Color
        /// إضاءة صفحة القناة (nil = الشعار بدون لون)
        let glow: Color?
        /// البطاقة بنفس لون خلفية الصورة: بدون تظليل فوقها (كان يبان مربع الصورة)
        var flat = false
    }
    @MainActor private static var cache: [String: Look] = [:]
    @MainActor static func cached(_ url: String) -> Look? { cache[url] }

    /// [px] نفس مقاس الشعار المعروض = نفس التنزيل بالضبط (بدون طلب ثاني)
    @MainActor static func look(_ url: String, px: CGFloat) async -> Look? {
        if let c = cache[url] { return c }
        guard let u = CachedImage.imageURL(url), let img = await ImageStore.shared.load(u, px: px) else { return nil }
        let l = await Task.detached(priority: .utility) { read(img) }.value
        if let l { if cache.count > 3000 { cache = [:] }; cache[url] = l }
        return l
    }

    /// الشعارات مقصوصة من الفراغ اللي حولها (تنفضى لحالها لو ضاقت الذاكرة)
    private static let cut: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 40 << 20; return c }()
    @MainActor static func logo(_ url: String) -> UIImage? { cut.object(forKey: url as NSString) }

    /// الشعار مقصوص ولون بطاقته (nil = الصورة ما تحملت)
    /// [alts] لو الرابط ما تحمل نجرب اللي بعده، والنتيجة تنحفظ باسم الرابط الأول
    @MainActor static func load(_ url: String, alts: [String] = [], px: CGFloat) async -> UIImage? {
        if let i = logo(url), cache[url] != nil { return i }
        var found: UIImage?
        for s in [url] + alts where !ImageStore.shared.isBroken(s) {
            guard let u = CachedImage.imageURL(s) else { continue }
            found = await ImageStore.shared.load(u, px: px)
            if found != nil || Task.isCancelled { break }
        }
        guard let img = found else { return nil }
        let r = await Task.detached(priority: .utility) { (look: read(img), img: trim(img)) }.value
        if cache[url] == nil, let l = r.look { if cache.count > 3000 { cache = [:] }; cache[url] = l }
        cut.setObject(r.img, forKey: url as NSString, cost: Int(r.img.size.width * r.img.size.height * r.img.scale * r.img.scale * 4))
        return r.img
    }

    /// يقص الفراغ حول الشعار (شفاف، أو لون واحد زي الأبيض): كثير من الشعارات صغيرة بنص صورة مربعة فاضية
    nonisolated private static func trim(_ img: UIImage) -> UIImage {
        guard img.imageOrientation == .up, let cg = img.cgImage else { return img }
        let n = 128
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n)); return true
        }
        guard ok else { return img }
        // الخلفية من الزوايا: كلها شفافة، أو كلها نفس اللون. غير كذا الصورة معبية وما نقص منها
        let at = { (x: Int, y: Int) -> [Int] in let i = (y * n + x) * 4; return (0..<4).map { Int(px[i + $0]) } }
        let corners = [at(1, 1), at(n - 2, 1), at(1, n - 2), at(n - 2, n - 2)], bg = corners[0]
        let clear = corners.allSatisfy { $0[3] < 12 }
        let plain = corners.allSatisfy { (c: [Int]) -> Bool in c[3] > 245 && (0..<3).allSatisfy { abs(c[$0] - bg[$0]) < 20 } }
        guard clear || plain else { return img }
        var x0 = n, y0 = n, x1 = -1, y1 = -1
        for y in 0..<n { for x in 0..<n {
            let i = (y * n + x) * 4
            let on: Bool
            if clear { on = px[i + 3] > 24 } else {
                let dr = abs(Int(px[i]) - bg[0]), dg = abs(Int(px[i + 1]) - bg[1]), db = abs(Int(px[i + 2]) - bg[2])
                on = max(dr, max(dg, db)) > 26
            }
            if on { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
        } }
        guard x1 - x0 >= 5, y1 - y0 >= 2 else { return img }          // ما بان شي واضح
        x0 = max(0, x0 - 1); y0 = max(0, y0 - 1); x1 = min(n - 1, x1 + 1); y1 = min(n - 1, y1 + 1)
        guard x1 - x0 < n - 6 || y1 - y0 < n - 6 else { return img }          // ما حوله فراغ يستاهل
        let kx = CGFloat(cg.width) / CGFloat(n), ky = CGFloat(cg.height) / CGFloat(n)
        let r = CGRect(x: CGFloat(x0) * kx, y: CGFloat(y0) * ky, width: CGFloat(x1 - x0 + 1) * kx, height: CGFloat(y1 - y0 + 1) * ky).integral
        return cg.cropping(to: r).map { UIImage(cgImage: $0, scale: img.scale, orientation: .up) } ?? img
    }

    nonisolated private static func read(_ img: UIImage) -> Look? {
        guard let cg = img.cgImage else { return nil }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n)); return true
        }
        guard ok else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 40 {
            r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]); a += Double(px[i + 3])
        }
        guard a > 0 else { return nil }
        r /= a; g /= a; b /= a
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, al: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &al)
        let gray = s < 0.14
        let glow = gray ? nil : Color(hue: h, saturation: min(s, 0.85), brightness: 0.46)
        // الشعار له خلفية بلون واحد: البطاقة تاخذ نفس لونها (ما يبان مربع داخل مربع)
        let corners = [0, n - 1, n * (n - 1), n * n - 1].map { Array(px[($0 * 4)..<($0 * 4 + 4)]) }
        let solid = corners.allSatisfy { c in c[3] > 245 && (0..<3).allSatisfy { abs(Int(c[$0]) - Int(corners[0][$0])) < 20 } }
        if solid {
            let c = corners[0]
            return Look(tile: Color(red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255), glow: glow, flat: true)
        }
        // شعار أسود شفاف: على بطاقة غامقة ما يبان
        if gray, 0.299 * r + 0.587 * g + 0.114 * b < 0.3 { return Look(tile: Color(white: 0.92), glow: nil) }
        return Look(tile: gray ? Color(white: 0.13) : Color(hue: h, saturation: min(max(s, 0.4), 0.8), brightness: 0.27), glow: glow)
    }
}

/// بطاقة شعار القناة: مستطيل بلونها، والشعار بنسبته الأصلية. ما فيه شعار = اسمها
struct LiveLogoTile: View {
    let ch: Channel
    let w: CGFloat
    let h: CGFloat
    var radius: CGFloat = 12
    var on = false
    @Environment(\.displayScale) private var scale
    /// الشعار المعروض ولأي رابط (البطاقات تنعاد تستخدم)
    @State private var got: (url: String, img: UIImage)?
    @State private var badLogo: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let look = LiveTint.cached(ch.icon), img = got?.url == ch.icon ? got?.img : LiveTint.logo(ch.icon)
        shape.fill(look?.tile ?? Color(white: 0.12))
            .overlay {
                if look?.flat != true { shape.fill(LinearGradient(colors: [.white.opacity(0.07), .clear, .black.opacity(0.16)], startPoint: .top, endPoint: .bottom)) }
            }
            .overlay {
                if ch.icon.isEmpty || badLogo == ch.icon {
                    // ما فيه شعار: الاسم يملى البطاقة (الشرطة السفلية مسافة = ينكسر على سطرين بدل ما يصغر)
                    Text(verbatim: ch.title.replacingOccurrences(of: "_", with: " ")).font(.system(size: h * 0.3, weight: .bold)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.45).multilineTextAlignment(.center).padding(.horizontal, 5).padding(.vertical, 3)
                } else if let img {
                    Image(uiImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .padding(.horizontal, w * 0.08).padding(.vertical, h * 0.15)
                        .transition(.opacity)
                }
            }
            .overlay { shape.strokeBorder(.white.opacity(on ? 0.95 : 0.12), lineWidth: on ? 2 : 0.5) }
            .frame(width: w, height: h)
            .accessibilityHidden(true)
            .task(id: ch.icon) {
                let u = ch.icon
                guard !u.isEmpty else { return }
                let had = LiveTint.logo(u) != nil && LiveTint.cached(u) != nil
                // أكبر من البطاقة: بعد القص يبقى حاد
                let i = await LiveTint.load(u, alts: ch.alts ?? [], px: max(w, h) * scale * 1.6)
                guard !Task.isCancelled else { return }
                guard let i else { badLogo = u; return }
                if had { got = (u, i) } else { withAnimation(.calm(.easeOut(duration: 0.2))) { got = (u, i) } }
            }
    }
}

/// علامات القناة جنب اسمها الرسمي: الجودة (HD) والنسخة الاحتياطية. ما انطابقت = ولا شي (اسم السيرفر فيه كل شي)
struct ChannelBadges: View {
    let ch: Channel
    var body: some View {
        if ch.info != nil, !ch.badgeText.isEmpty {
            HStack(spacing: 4) {
                ForEach(ch.badgeText, id: \.self) { t in
                    Text(verbatim: t).font(.system(size: 10, weight: .bold)).lineLimit(1)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
            }
            .foregroundStyle(.primary)
            .fixedSize()
        }
    }
}

/// خط تقدم البرنامج: يمشي مع اتجاه اللغة (بالعربي يبدأ من اليمين)
struct LiveBar: View {
    let program: EpgItem
    var height: CGFloat = 3
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.26))
                Capsule().fill(Theme.red).frame(width: max(height, g.size.width * ChannelNowLine.progress(program)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// خيارات القناة (الضغط المطول)
private struct LiveActions: View {
    @Environment(AppModel.self) private var model
    let ch: Channel
    var recent = false
    let play: () -> Void
    let link: (Channel) -> Void
    var body: some View {
        let key = "live:\(ch.id)", fav = model.isFav(key)
        Button(action: play) { Label("شاهد الآن", systemImage: "play.fill") }
        Button { model.toggleFav(key) } label: {
            Label(fav ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"), systemImage: fav ? "heart.slash" : "heart")
        }
        Button { link(ch) } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") }
        if recent, let h = model.history.first(where: { $0.key == key }) {
            Button(role: .destructive) { withAnimation(.calm(.smooth(duration: 0.35))) { model.removeHistory(h) } } label: { Label("إزالة من الأخيرة", systemImage: "trash") }
        }
    }
}

// MARK: - زر التصنيفات: يطير من مكانه لمكان عنوان «المباشر» ويثبت

/// حالة الزر: كلها محسوبة من مكان التمرير (بدون حركات تشتغل لحالها) — ترجع بنفس الطريق من أي نقطة.
/// تقراها ثلاث قطع صغيرة بس (الزر، وعنوان الصفحة، وعنوان القسم): الصفحة والقائمة ما تنرسم مع التمرير
@Observable final class LiveDock {
    static let list = "liveList"
    struct Source: Equatable, Sendable { var y: CGFloat = 0, x: CGFloat = 0, size: CGSize = .zero }
    /// كم تمررت الصفحة
    var y: CGFloat = 0
    /// مكان الزر بالصفحة: [y] من أول المحتوى، [x] على الشاشة
    var source = Source()
    /// أعلى الصفحة على الشاشة
    var top: CGFloat = 0
    /// كبسولة الأزرار اللي بالجهة الثانية، وعنوان «المباشر» (على الشاشة)
    var capsule = CGRect.zero
    var title = CGRect.zero
    /// البحث مفتوح: الكبسولة تتمدد على مكان الزر
    var search = false
    var browsing = false

    /// يبطى قريب من مكانه: سرعته أول الطريق = سرعة إصبعك بالضبط (ما فيه نتشة وهو يترك مكانه)، وآخره صفر
    private static let slow: CGFloat = 1.4
    private var gap: CGFloat { source.y + top - capsule.midY }
    /// طول الطريق لفوق
    private var rise: CGFloat { min(150, max(60, gap)) }
    var ready: Bool { source.size.width > 0 && capsule.width > 0 && title.width > 0 }
    /// ٠ = مكانه بالصفحة، ١ = ثابت فوق
    var progress: CGFloat { ready ? min(1, max(0, (y - (gap - rise)) / (rise * Self.slow))) : 0 }
    /// بعدها الزر ثابت (الزيادة: لو تغير مقاس شي وهو ثابت)
    var last: CGFloat { ready ? gap - rise + rise * Self.slow + 200 : .greatestFiniteMagnitude }

    /// الكبسولة وهي مسكرة بس (البحث يمددها، والرجعة تمر بمقاسات بالنص)
    func measured(capsule f: CGRect, open: Bool) {
        guard !open, f.width > 0, capsule.width == 0 || f.width < capsule.width * 1.12 else { return }
        if f != capsule { capsule = f }
    }
    func restAnchor(height: CGFloat) -> CGFloat { ready && height > 0 ? min(0.45, (capsule.midY + 160) / height) : 0.28 }

    /// مكان الزر ومقاسه على الشاشة
    func frame(rtl: Bool, still: Bool) -> CGRect {
        let p = progress, s = source.size
        let room = rtl ? title.maxX - capsule.maxX - 8 : capsule.minX - title.minX - 8
        // عرض الكبسولة المقابلة، وما يصغر عن محتواه
        let w1 = min(max(capsule.width, s.width), max(room, s.width)), h1 = capsule.height
        let x1 = rtl ? title.maxX - w1 / 2 : title.minX + w1 / 2
        let y0 = source.y - y + top
        if still { return p < 0.5 ? Self.rect(source.x, y0, s.width, s.height) : Self.rect(x1, capsule.midY, w1, h1) }
        guard p > 0 else { return Self.rect(source.x, y0, s.width, s.height) }
        // العرضي يسبق العمودي = مسار مقوس، ويبعد عن الكبسولة قبل ما يوصل لها
        let e = Self.smooth(p / 0.8), g = Self.smooth(p)
        return Self.rect(source.x + (x1 - source.x) * e, capsule.midY + rise * pow(1 - p, Self.slow), s.width + (w1 - s.width) * g, s.height + (h1 - s.height) * g)
    }
    static func smooth(_ v: CGFloat) -> CGFloat { let t = min(1, max(0, v)); return t * t * (3 - 2 * t) }
    private static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h) }
}

/// يختفي مع تقدم الزر (يقرا التقدم لحاله)
struct DockFade: ViewModifier {
    let dock: LiveDock
    let from: CGFloat, to: CGFloat
    func body(content: Content) -> some View {
        let o = 1 - LiveDock.smooth((dock.progress - from) / (to - from))
        content.opacity(o).accessibilityHidden(o < 0.5)
    }
}

/// الزر نفسه: واحد طول الوقت (بالصفحة، وبالطريق، وفوق)
struct LiveCategoryButton: View {
    let dock: LiveDock
    let visible: Bool
    @Environment(\.layoutDirection) private var dir
    @Environment(\.accessibilityReduceMotion) private var still

    static var label: some View {
        HStack(spacing: 7) {
            Image(systemName: "square.grid.2x2").font(.subheadline.weight(.medium))
            Text("التصنيفات").font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white).fixedSize()
    }

    var body: some View {
        GeometryReader { g in
            let o = g.frame(in: .global).origin, p = dock.progress
            let f = dock.frame(rtl: dir == .rightToLeft, still: still)
            let show = visible && dock.ready
            // البحث مفتوح: اللي فوق يختفي مع العنوان، واللي بمكانه بالصفحة يبقى. تقليل الحركة: يتلاشى بين المكانين
            let alpha = (dock.search ? 1 - LiveDock.smooth(p) : 1) * (still ? abs(2 * p - 1) : 1)
            Button { dock.browsing = true } label: {
                Self.label.environment(\.layoutDirection, dir)
                    .scaleEffect(1 + 0.06 * (still ? 0 : LiveDock.smooth(p)))
                    .frame(width: max(f.width, 1), height: max(f.height, 1))
            }
            .buttonStyle(GlassPress(radius: max(f.height, 1) / 2))
            .touch44()
            .position(x: f.midX - o.x, y: f.midY - o.y)
            .opacity(show ? alpha : 0)
            .allowsHitTesting(show && alpha > 0.5)
            .accessibilityHidden(!show || alpha <= 0.5)
        }
        .environment(\.layoutDirection, .leftToRight)          // الحساب بإحداثيات الشاشة الفعلية
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .animation(.calm(.smooth(duration: 0.3)), value: visible)
    }
}

// MARK: - الصفحة الأولى

struct LiveHome: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    let query: String
    /// نتائج البحث (تنحسب بالخلفية بصفحة المباشر)
    let found: [Channel]
    /// "" = كل القنوات
    @Binding var cat: String
    let counts: [String: Int]
    let logos: [String: [String]]
    /// القناة، والقائمة اللي تتنقل فيها داخل المشغل، ومكان البطاقة (الصفحة تكبر منه)
    let play: (Channel, [Channel], CGRect?) -> Void
    let link: (Channel) -> Void

    // القوائم تنحسب لما يتغير شي بس (كانت تنبني من آلاف القنوات مع كل رسمة)
    @State private var rows: [Channel] = []
    @State private var rowsCat: String?
    @State private var rowsRev = -1
    @State private var recents: [Channel] = []
    @State private var favs: [Channel] = []
    @State private var last: Channel?
    @State private var names: [String: String] = [:]
    @State private var showFavs = false
    /// زر التصنيفات (طبقة فوق الصفحة: LiveCategoryButton)
    let dock: LiveDock
    @State private var fade = 1.0
    /// نزلت تحت الإعلان: ضباب ورا العنوان والأزرار
    @State private var past = false
    @State private var taps = 0
    @Namespace private var ns

    private var searching: Bool { !SearchNorm.tokens(query).isEmpty }
    private var shelfKey: String {
        let h = model.history.lazy.filter { $0.type == "live" }.prefix(20).map(\.key).joined(separator: ",")
        return "\(model.contentRev)|\(h)|\(model.favs.hashValue)|\(pc.isLive ? pc.req?.key ?? "" : "")"
    }
    private var rowsKey: String {
        "\(cat)|\(model.contentRev)|\(Guide.shared.version)|\(Guide.shared.matched ?? -1)|\(cat == LiveView.favCat ? model.favs.hashValue : 0)"
    }

    var body: some View {
        Group {
            if searching { results.transition(.opacity) } else { home.transition(.opacity) }
        }
        .animation(.calm(.smooth(duration: 0.3)), value: searching)
        .background(Color.black.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .task(id: shelfKey) { loadShelves() }
        .task(id: rowsKey) { await loadRows() }
        .onChange(of: searching) { _, _ in dock.y = 0 }          // قائمة القنوات تنبني من جديد = من أولها
        .sheet(isPresented: Bindable(dock).browsing) {
            LiveCategorySheet(cats: model.liveCats.uniqued(), selected: cat, counts: counts, logos: logos,
                              total: model.channels.count, favs: favs.count) { cat = $0 }
        }
    }

    // MARK: البيانات

    private func loadShelves() {
        let ids = model.history.filter { $0.type == "live" && $0.key.hasPrefix("live:") }.map { String($0.key.dropFirst(5)) }
        let now = pc.isLive ? pc.req.map { String($0.key.dropFirst(5)) } : nil
        let want = Set(ids + (now.map { [$0] } ?? []))
        let liked = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
        var m: [String: Channel] = [:], f: [Channel] = []
        for c in model.channels where m[c.id] == nil && (want.contains(c.id) || liked.contains(c.id)) {
            m[c.id] = c
            if liked.contains(c.id) { f.append(c) }
        }
        var seen = Set<String>()
        recents = Array(ids.compactMap { seen.insert($0).inserted ? m[$0] : nil }.prefix(20))
        favs = f
        last = now.flatMap { m[$0] } ?? recents.first
        names = Dictionary(model.liveCats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    private func loadRows() async {
        let c = cat, switched = rowsCat != nil && rowsCat != c
        // الدليل وصل وأنت نازل بالقائمة: الترتيب ما يتغير من تحت إصبعك
        if !switched, past, !rows.isEmpty, c.isEmpty, rowsRev == model.contentRev { return }
        var list: [Channel]
        if c == LiveView.favCat {
            list = model.channels.filter { model.isFav("live:\($0.id)") }.uniqued()
        } else {
            list = (c.isEmpty ? model.channels : model.channels.filter { $0.categoryId == c }).uniqued()
        }
        // «على الهواء الآن»: اللي لها برنامج الحين أول. (قبل ما تخلص المطابقة بالخلفية ما نسأل الدليل: كل قناة تنحسب على الواجهة)
        if c.isEmpty, (Guide.shared.matched ?? 0) > 0 {
            var on: [Channel] = [], off: [Channel] = []
            let t = Date()
            for (i, ch) in list.enumerated() {
                if i % 300 == 299 { await Task.yield(); if Task.isCancelled { return } }
                if Guide.shared.programs(for: ch)?.contains(where: { $0.start <= t && t < $0.end }) == true { on.append(ch) } else { off.append(ch) }
            }
            list = on + off
        }
        if switched {
            // تبديل التصنيف: القديم يتلاشى والجديد يطلع (تحريك آلاف الصفوف كان يقطع)
            withAnimation(.calm(.easeOut(duration: 0.12))) { fade = 0 }
            try? await Task.sleep(for: .milliseconds(130))
            if Task.isCancelled { fade = 1; return }
        }
        rows = list; rowsCat = c; rowsRev = model.contentRev
        if fade < 1 { withAnimation(.calm(.easeIn(duration: 0.22))) { fade = 1 } }
    }

    /// قنوات نفس التصنيف (للتنقل داخل صفحة القناة)
    private func siblings(_ ch: Channel) -> [Channel] {
        cat.isEmpty || !rows.contains { $0.id == ch.id } ? model.channels.filter { $0.categoryId == ch.categoryId }.uniqued() : rows
    }
    private func start(_ ch: Channel, _ from: CGRect?) { taps += 1; play(ch, siblings(ch), from) }
    private func isOn(_ ch: Channel) -> Bool { pc.isLive && pc.req?.key == "live:\(ch.id)" }

    // MARK: العرض

    private var home: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let ch = last ?? rows.first {
                        LiveHero(ch: ch, category: names[ch.categoryId], on: isOn(ch)) { start(ch, $0) }
                    } else {
                        Color.clear.frame(height: 150)
                    }
                    if !recents.isEmpty || !favs.isEmpty { shelf }
                    if !model.channels.isEmpty {
                        air.id("air")
                        ForEach(rows) { ch in
                            row(ch).opacity(fade)
                        }
                    }
                    if rowsCat != nil, rows.isEmpty { empty }
                }
                .coordinateSpace(.named(LiveDock.list))
                .padding(.bottom, 100)
            }
            // (بعد ما يثبت الزر ما فيه تحديث: القائمة تتمرر لحالها)
            .onScrollGeometryChange(for: CGFloat.self, of: { [dock] in min($0.contentOffset.y, dock.last) }) { _, v in dock.y = v }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { dock.top = $0 }
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > PhoneHomeTV.screenW * 0.62 }) { _, v in
                withAnimation(.calm(.smooth(duration: 0.3))) { past = v }
            }
            .overlay(alignment: .top) {
                LinearGradient(stops: [.init(color: .black.opacity(0.96), location: 0), .init(color: .black.opacity(0.9), location: 0.7), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: PhoneHomeTV.topInset + TopBar.barH + 34)
                    .opacity(past ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .ignoresSafeArea(.container, edges: .top)          // الإعلان يبدأ من ورا الساعة
            // تصنيف جديد وأنت نازل: من أول قنواته
            .onChange(of: rowsCat) { old, _ in
                guard old != nil, past else { return }
                // العنوان وزر التصنيفات بمكانهم بالصفحة (فوق شوي = الزر بنص الطريق)
                proxy.scrollTo("air", anchor: UnitPoint(x: 0.5, y: dock.restAnchor(height: PhoneHomeTV.screenH)))
            }
        }
    }

    // MARK: الأخيرة / المفضلة

    private var shelf: some View {
        let fav = recents.isEmpty || showFavs
        let list = fav ? favs : recents
        let w = ((PhoneHomeTV.screenW - 16 * 2 - 8 * 3) / 4).rounded(.down)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 26) {
                if !recents.isEmpty { shelfTab(String(localized: "الأخيرة"), nil, !fav) { showFavs = false } }
                shelfTab(String(localized: "المفضلة"), "heart", fav) { showFavs = true }
            }
            .padding(.horizontal, 16)
            if list.isEmpty {
                Text("اضغط القلب جنب أي قناة لتظهر هنا").font(.footnote).foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 16).frame(height: w * 0.7, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(list) { ch in
                            LiveShortcut(ch: ch, w: w, on: isOn(ch)) { start(ch, $0) }
                                .contextMenu { LiveActions(ch: ch, recent: !fav, play: { start(ch, nil) }, link: link) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .frame(height: w * 0.7)
                .id(fav)
                .transition(.opacity)
            }
        }
        .padding(.top, 18)
        .sensoryFeedback(.selection, trigger: fav)
    }

    private func shelfTab(_ t: String, _ icon: String?, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button { withAnimation(.calm(.spring(duration: 0.38, bounce: 0.1))) { tap() } } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.body.weight(.medium)) }
                Text(verbatim: t).font(on ? .title3.weight(.bold) : .body.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.55))
            .frame(minHeight: 38)
            .overlay(alignment: .bottom) {
                if on { Capsule().fill(.white).frame(height: 2.5).matchedGeometryEffect(id: "shelfLine", in: ns) }
            }
            .touch44(keep: 38)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: على الهواء الآن

    private var title: String {
        if cat == LiveView.favCat { return String(localized: "المفضلة") }
        return cat.isEmpty ? String(localized: "على الهواء الآن") : names[cat] ?? String(localized: "على الهواء الآن")
    }

    private var air: some View {
        HStack(spacing: 12) {
            Text(verbatim: title).font(.title2.weight(.bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
                .contentTransition(.opacity).accessibilityAddTraits(.isHeader)
                .modifier(DockFade(dock: dock, from: 0.05, to: 0.42))          // الزر يمر من فوقه
            Spacer(minLength: 0)
            // مكان الزر ومقاسه بس (نفس محتواه مخفي) — الزر نفسه بطبقة فوق الصفحة
            LiveCategoryButton.label.padding(.horizontal, 14).frame(height: 36).hidden()
                .onGeometryChange(for: LiveDock.Source.self) {
                    LiveDock.Source(y: $0.frame(in: .named(LiveDock.list)).midY, x: $0.frame(in: .global).midX, size: $0.size)
                } action: { dock.source = $0 }
                .touch44(keep: 36)
                .accessibilityHidden(true)
            .accessibilityIdentifier("liveCats")
        }
        .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 8)
    }

    private func row(_ ch: Channel) -> some View {
        LiveAirRow(ch: ch, category: cat.isEmpty || cat == LiveView.favCat || searching ? names[ch.categoryId] : nil, on: isOn(ch)) { start(ch, $0) }
            .contextMenu { LiveActions(ch: ch, play: { start(ch, nil) }, link: link) }
            .padding(.horizontal, 16)
    }

    @ViewBuilder private var empty: some View {
        if model.loading {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else {
            ContentUnavailableView("لا توجد قنوات", systemImage: "dot.radiowaves.left.and.right",
                                   description: Text(model.channels.isEmpty ? String(localized: "حدث القوائم من الإعدادات") : String(localized: "هذا التصنيف فارغ")))
                .padding(.top, 30)
        }
    }

    private var results: some View {
        let list = found.uniqued()
        return ScrollView {
            LazyVStack(spacing: 0) { ForEach(list) { row($0) } }.padding(.top, 8).padding(.bottom, 100)
        }
        .overlay { if list.isEmpty { ContentUnavailableView.search(text: query) } }
    }
}

// MARK: الإعلان

private struct LiveHero: View {
    let ch: Channel
    let category: String?
    /// شغالة الحين (مصغرة)؟ = «متابعة» تكبرها بدون إعادة اتصال
    let on: Bool
    let play: (CGRect?) -> Void
    @State private var box = FrameBox()

    var body: some View {
        let W = PhoneHomeTV.screenW, H = W * 1.0
        ZStack(alignment: .bottom) {
            LiveArt(ch: ch, kind: LiveKind.of(ch, category: category))
                .id(ch.id).transition(.opacity)
                .frame(width: W, height: H)
                // سحبت لتحت: الصورة تكبر وتعبي الفراغ
                .visualEffect { c, g in
                    let y = max(0, g.frame(in: .scrollView(axis: .vertical)).minY)
                    return c.scaleEffect(1 + y / max(g.size.height, 1), anchor: .bottom)
                }
            TimelineView(.periodic(from: .now, by: 30)) { _ in text(LiveNowNext(ch).now) }
                .padding(.horizontal, 16)
        }
        .frame(width: W)
        .frame(minHeight: H, alignment: .bottom)
        .animation(.calm(.smooth(duration: 0.45)), value: ch.id)
    }

    private func text(_ now: EpgItem?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                LiveBadge()
                if ch.icon.isEmpty {
                    Text(verbatim: ch.title).font(.subheadline.weight(.bold)).lineLimit(1)
                } else {
                    Poster(url: ch.icon, radius: 0, contentMode: .fit, placeholder: false, fallbacks: ch.alts ?? [], align: .leading).frame(width: 54, height: 24)
                    if now != nil { Text(verbatim: ch.title).font(.subheadline.weight(.bold)).lineLimit(1) }
                }
                ChannelBadges(ch: ch)
            }
            Text(verbatim: now?.title ?? ch.title).font(.largeTitle.weight(.bold)).lineLimit(2).minimumScaleFactor(0.65)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 14) {
                Button { play(box.rect) } label: {
                    Label(on ? String(localized: "متابعة") : String(localized: "شاهد الآن"), systemImage: "play.fill")
                        .font(.headline).foregroundStyle(.black).lineLimit(1).fixedSize()
                        .padding(.horizontal, 22).frame(height: 46)
                        .background(.white, in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(PressCard(scale: 0.95))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
                .accessibilityIdentifier("liveWatch")
                if let now {
                    LiveBar(program: now, height: 4)
                    Text(LiveNowNext.remaining(now.end)).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.85)).lineLimit(1).fixedSize()
                } else { Spacer(minLength: 0) }
            }
            .padding(.top, 4)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// خلفية الإعلان: صورة نوع القناة (داخل التطبيق)، وإذا ما عرفنا نوعها شعارها مغبش — وتذوب للأسود
private struct LiveArt: View {
    let ch: Channel
    let kind: LiveKind?
    var body: some View {
        ZStack {
            Color.black
            if let kind {
                Color.clear.overlay { Image(kind.art).resizable().scaledToFill() }.clipped()
            } else {
                LinearGradient(colors: [Color(red: 0.07, green: 0.12, blue: 0.24), .black], startPoint: .top, endPoint: .bottom)
                SoftBackdrop(url: ch.icon, fallbacks: ch.alts ?? []).opacity(0.6)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0), .init(color: .clear, location: 0.26), .init(color: .clear, location: 0.42),
                                   .init(color: .black.opacity(0.72), location: 0.72), .init(color: .black, location: 0.93)], startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// بطاقة اختصار (الأخيرة/المفضلة): ضغطة تشغل
private struct LiveShortcut: View {
    let ch: Channel
    let w: CGFloat
    let on: Bool
    let play: (CGRect?) -> Void
    @State private var box = FrameBox()
    var body: some View {
        Button { play(box.rect) } label: {
            LiveLogoTile(ch: ch, w: w, h: w * 0.7, on: on)
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressCard(scale: 0.94))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
        .accessibilityLabel(Text(verbatim: ch.spoken))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// سطر «على الهواء الآن»: الشعار، البرنامج، القناة، وتقدمه — والقلب
struct LiveAirRow: View {
    @Environment(AppModel.self) private var model
    let ch: Channel
    let category: String?
    let on: Bool
    let play: (CGRect?) -> Void
    @State private var box = FrameBox()

    var body: some View {
        let fav = model.isFav("live:\(ch.id)")
        HStack(spacing: 4) {
            Button { play(box.rect) } label: {
                HStack(spacing: 14) {
                    LiveLogoTile(ch: ch, w: 88, h: 48, radius: 10, on: on)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
                    TimelineView(.periodic(from: .now, by: 30)) { _ in info(LiveNowNext(ch).now) }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressCard())
            Button { model.toggleFav("live:\(ch.id)") } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.title3)
                    .foregroundStyle(fav ? Theme.red : .white)
                    .symbolEffect(.bounce, value: fav)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: fav)
            .accessibilityLabel(fav ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
            .accessibilityValue(Text(verbatim: ch.spoken))
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 0.5) }
        .accessibilityElement(children: .contain)
    }

    private func info(_ now: EpgItem?) -> some View {
        let sub = [now == nil ? nil : ch.title, category].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: now?.title ?? ch.title).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                ChannelBadges(ch: ch)
                if on { Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("تعرض الآن") }
            }
            if !sub.isEmpty { Text(verbatim: sub).font(.footnote).foregroundStyle(.white.opacity(0.62)).lineLimit(1) }
            if let now {
                HStack(spacing: 10) {
                    LiveBar(program: now, height: 2.5)
                    Text(LiveNowNext.remaining(now.end)).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.62)).lineLimit(1).fixedSize()
                }
                .padding(.top, 3)
            }
        }
    }
}

// MARK: - التصنيفات (نافذة زجاج من النظام)

private struct LiveCategorySheet: View {
    @Environment(\.dismiss) private var dismiss
    let cats: [Category]
    let selected: String
    let counts: [String: Int]
    let logos: [String: [String]]
    let total: Int
    let favs: Int
    let pick: (String) -> Void
    @State private var q = ""

    var body: some View {
        let t = SearchNorm.tokens(q)
        let shown = t.isEmpty ? cats : cats.filter { SearchNorm.matches($0.name, t) }
        NavigationStack {
            List {
                if t.isEmpty {
                    row(String(localized: "كل القنوات"), "", total, icon: "square.grid.2x2.fill")
                    row(String(localized: "المفضلة"), LiveView.favCat, favs, icon: "heart.fill")
                }
                ForEach(shown) { c in row(c.name, c.id, counts[c.id] ?? 0, logo: logos[c.id]?.first) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)          // زجاج النافذة يبان
            .overlay { if shown.isEmpty, !t.isEmpty { ContentUnavailableView.search(text: q) } }
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "ابحث عن تصنيف")
            .navigationTitle("التصنيفات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("إغلاق")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private func row(_ name: String, _ id: String, _ n: Int, icon: String? = nil, logo: String? = nil) -> some View {
        Button { pick(id); dismiss() } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(logo == nil ? Color.white.opacity(0.12) : Color.white.opacity(0.94))
                    .frame(width: 42, height: 42)
                    .overlay {
                        if let icon { Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(.white) }
                        else if let logo { Poster(url: logo, radius: 0, contentMode: .fit, placeholder: false).padding(5) }
                        else { Text(verbatim: LiveView.initial(name)).font(.headline).foregroundStyle(.white) }
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name).font(.body.weight(.medium)).lineLimit(1)
                    Text("\(n) قناة").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if id == selected { Image(systemName: "checkmark").font(.body.weight(.semibold)).accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(id == selected ? .isSelected : [])
    }
}

// MARK: - صفحة القناة (تحت الفيديو): القناة، البرنامج، والدليل أو القنوات

struct LiveChannelPage: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @Environment(\.displayScale) private var scale
    let opened: Channel
    @State private var linking: Channel?
    /// 0 = دليل البرامج، 1 = القنوات (nil = الدليل لو موجود، وإلا القنوات)
    @State private var tab: Int?
    @State private var reminderDenied = false
    /// إضاءة الخلفية بلون القناة
    @State private var glow: Color?
    private var reminders: LiveReminders { LiveReminders.shared }

    /// القناة الحالية فعلا (لو قلبت بالسحب على الفيديو تتغير)
    private var ch: Channel { pc.channels.first { "live:\($0.id)" == pc.req?.key } ?? opened }
    private func catName(_ c: Channel) -> String? { model.liveCats.first { $0.id == c.categoryId }?.name }

    var body: some View {
        let ch = ch, cat = catName(ch)
        TimelineView(.periodic(from: .now, by: 30)) { _ in page(ch) }
            .foregroundStyle(.white)
        .background {
            ZStack(alignment: .top) {
                Color.black
                LinearGradient(colors: [(glow ?? LiveKind.of(ch, category: cat)?.glow ?? Color(white: 0.16)).opacity(0.85), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 210)
            }
            .animation(.calm(.smooth(duration: 0.6)), value: glow)
        }
        .task(id: ch.icon) {
            let l = await (ch.icon.isEmpty ? nil : LiveTint.look(ch.icon, px: 60 * scale))
            if !Task.isCancelled { glow = l?.glow }
        }
        .sheet(item: $linking) { EpgLinkSheet(ch: $0) }
        .alert("التنبيهات مقفلة", isPresented: $reminderDenied) {
            Button("الإعدادات") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("فعّل التنبيهات للتطبيق من الإعدادات عشان يذكّرك قبل البرنامج")
        }
    }

    private func page(_ ch: Channel) -> some View {
        let g = LiveNowNext(ch)
        let sel = tab ?? (g.all.isEmpty && !pc.channels.isEmpty ? 1 : 0)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(ch)
                    program(g, ch).padding(.top, 16)
                    Picker("", selection: Binding(get: { sel }, set: { v in withAnimation(.calm(.smooth(duration: 0.25))) { tab = v } })) {
                        Text("دليل البرامج").tag(0)
                        Text("القنوات").tag(1)
                    }
                    .pickerStyle(.segmented).controlSize(.large).labelsHidden()
                    .padding(.top, 20).padding(.bottom, 12)
                    .sensoryFeedback(.selection, trigger: sel)
                    if sel == 0 { guide(g, ch) } else {
                        ForEach(pc.channels.uniqued()) { c in
                            LiveAirRow(ch: c, category: nil, on: c.id == ch.id) { _ in zap(c, from: ch) }
                                .contextMenu { LiveActions(ch: c, play: { zap(c, from: ch) }, link: { linking = $0 }) }
                                .id(c.id)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
            }
            .onChange(of: tab) { _, v in
                guard v == 1 else { return }
                Task { @MainActor in withAnimation(.calm(.smooth(duration: 0.35))) { proxy.scrollTo(ch.id, anchor: .center) } }
            }
        }
    }

    private func header(_ ch: Channel) -> some View {
        let fav = model.isFav("live:\(ch.id)")
        return HStack(spacing: 12) {
            if !ch.icon.isEmpty {
                Poster(url: ch.icon, radius: 0, contentMode: .fit, placeholder: false, fallbacks: ch.alts ?? [], align: .leading).frame(width: 60, height: 34).accessibilityHidden(true)
                Rectangle().fill(.white.opacity(0.4)).frame(width: 1, height: 24)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: ch.title).font(.headline).lineLimit(2).minimumScaleFactor(0.85)
                ChannelBadges(ch: ch)
            }
            Spacer(minLength: 0)
            Button { model.toggleFav("live:\(ch.id)") } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.title3)
                    .foregroundStyle(fav ? Theme.red : .white).symbolEffect(.bounce, value: fav)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain).glassCircle()
            .accessibilityLabel(fav ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
            .sensoryFeedback(.selection, trigger: fav)
            Menu {
                Button { linking = ch } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") }
                Button { pc.autoFullscreen = false; pc.fullscreen = true } label: { Label("ملء الشاشة", systemImage: "arrow.up.left.and.arrow.down.right") }
            } label: {
                Image(systemName: "ellipsis").font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .glassCircle()
            .accessibilityLabel(String(localized: "المزيد"))
        }
    }

    @ViewBuilder private func program(_ g: LiveNowNext, _ ch: Channel) -> some View {
        if let now = g.now {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: now.title).font(.title.weight(.bold)).lineLimit(3).accessibilityAddTraits(.isHeader)
                HStack(spacing: 14) {
                    LiveBar(program: now, height: 4)
                    Text(verbatim: "\(LiveNowNext.time(now.start)) – \(LiveNowNext.time(now.end))")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.75)).lineLimit(1).fixedSize()
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(LiveNowNext.remaining(now.end)))
            }
        } else {
            HStack(spacing: 10) {
                Text("لا يتوفر دليل برامج لهذه القناة").font(.subheadline).foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 0)
                Button("ربط") { linking = ch }.font(.subheadline.weight(.semibold)).touch44()
            }
        }
    }

    // MARK: دليل البرامج: خط زمني

    @ViewBuilder private func guide(_ g: LiveNowNext, _ ch: Channel) -> some View {
        let t = Date()
        let list = Array(g.all.filter { $0.end > t }.uniqued().prefix(16))
        if list.isEmpty {
            Text(g.all.isEmpty ? "لا توجد برامج لهذه القناة في الدليل" : "لا توجد برامج جاية في الدليل")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65)).padding(.top, 6)
        } else {
            ForEach(list) { p in slot(p, ch, first: p.id == list.first?.id, last: p.id == list.last?.id) }
        }
    }

    private func slot(_ p: EpgItem, _ ch: Channel, first: Bool, last: Bool) -> some View {
        let now = p.isNow, on = reminders.has(ch, p)
        return HStack(spacing: 14) {
                Text(verbatim: LiveNowNext.time(p.start)).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(now ? 1 : 0.7))
                    .lineLimit(1).frame(minWidth: 58, alignment: .leading)
                Text(verbatim: p.title).font(now ? .body.weight(.bold) : .body.weight(.medium)).lineLimit(2)
                Spacer(minLength: 0)
                if now {
                    Text("الآن").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 4).background(Theme.red, in: Capsule())
                } else {
                    Button {
                        Task { if await reminders.toggle(ch, p) == nil { reminderDenied = true } }
                    } label: {
                        Image(systemName: on ? "bell.fill" : "bell").font(.body).foregroundStyle(Color.white.opacity(on ? 1 : 0.7))
                            .symbolEffect(.bounce, value: on)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.selection, trigger: on)
                    .accessibilityLabel(on ? String(localized: "إلغاء التذكير") : String(localized: "ذكّرني"))
                    .accessibilityValue(Text(verbatim: p.title))
                }
            }
            .frame(minHeight: 50)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(.white.opacity(0.13)).frame(height: 0.5) } }
            .padding(.leading, 26)
            // الخط الزمني بطول السطر كامل: النقطة وسطه، والخط يوصلها باللي فوقها وتحتها
            .overlay(alignment: .leading) {
                VStack(spacing: 0) {
                    Rectangle().fill(.white.opacity(first ? 0 : 0.3)).frame(width: 1)
                    Circle().fill(now ? Theme.red : Color.white.opacity(0.55)).frame(width: now ? 11 : 8, height: now ? 11 : 8)
                    Rectangle().fill(.white.opacity(last ? 0 : 0.3)).frame(width: 1)
                }
                .frame(width: 12).accessibilityHidden(true)
            }
    }

    /// قناة ثانية بنفس الصفحة: نفس المشغل، والاتصال القديم يقفل قبل الجديد
    private func zap(_ c: Channel, from: Channel) {
        guard c.id != from.id, let u = model.api?.liveURL(c.id) else { return }
        pc.watchLive = c
        pc.play(PlayRequest(url: u, key: "live:\(c.id)", title: c.name, sub: "", type: "live", image: c.icon))
    }
}

// MARK: - فتح صفحة القناة من بطاقتها (والإغلاق بالعكس)

/// تكبر من مكان البطاقة وترجع له. تصغير وتلاشي بس (بدون قص فوق الفيديو: القص يخلي كل فريم ينرسم مرتين)
struct GrowFrom: ViewModifier {
    let rect: CGRect
    let on: Bool
    @Environment(\.layoutDirection) private var dir

    static func transition(_ r: CGRect) -> AnyTransition {
        .modifier(active: GrowFrom(rect: r, on: true), identity: GrowFrom(rect: r, on: false))
    }

    func body(content: Content) -> some View {
        let rect = rect, on = on
        content
            .environment(\.layoutDirection, dir)
            .visualEffect { c, g in
                let f = g.frame(in: .global)
                let W = max(f.width, 1), H = max(f.height, 1)
                let s = min(max(rect.width / W, 0.2), 0.9)
                return c.scaleEffect(on ? s : 1, anchor: UnitPoint(x: (rect.midX - f.minX) / W, y: (rect.midY - f.minY) / H))
            }
            .opacity(on ? 0 : 1)
            .environment(\.layoutDirection, .leftToRight)          // الحساب بإحداثيات الشاشة
    }
}
