import SwiftUI
import UIKit

enum Theme {
    /// الخلفية: نفس خلفية النظام (أسود بالليلي، أبيض بالفاتح)
    static let bg = Color(uiColor: .systemBackground)
    static let surface = Color.primary.opacity(0.07)
    /// بطاقة «حول» بصفحة الفيلم (رمادي النظام: #1C1C1E بالداكن)
    static let aboutBG = Color(uiColor: .secondarySystemBackground)
    static let muted = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.66, green: 0.68, blue: 0.72, alpha: 1) : .secondaryLabel })
    static let red = Color(red: 0.898, green: 0.282, blue: 0.302)         // #E5484D (التقدم والمباشر)
    static let current = Color.primary.opacity(0.12)
    /// الخيار المختار (التصنيف/الموسم/الترتيب): رمادي أوضح والكتابة بلونها — مو أبيض بالليلي (كان يطلع فاقع)
    static let selected = Color.primary.opacity(0.2)
    /// لون التحديد بالقائمة الجانبية والشريط اللي فوق (الآيباد): أزرق النظام — نفس تطبيقات أبل.
    /// يشتغل بالمكانين: خلفية المختار بالقائمة (والكتابة بيضاء فوقه)، ولون المختار بالشريط، ولون الأيقونات
    /// (الرمادي كان يطفي الأيقونات، والأبيض يخفي كتابة المختار)
    static let sidebarSelection = Color(uiColor: .systemBlue)                        // تحديد الحالي (رمادي)
}

// MARK: - الزجاج: Liquid Glass على iOS 26، وزجاج عادي على 17/18

extension View {
    /// زجاج بشكل كبسولة/مستطيل مدور.
    /// [interactive] صار ما يستخدم الزجاج التفاعلي: كان ياخذ اللمسة قبل الزر اللي تحته = الضغطة أحيانا ما تنفذ.
    /// الزر يبين إنه انضغط من ستايله (GlassPress / PressDim)
    @ViewBuilder
    func glass(_ radius: CGFloat = 999, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            self.legacyGlass(radius)
        }
        #else
        self.legacyGlass(radius)
        #endif
    }

    /// زجاج بس لما [on] — زر داخل شريط زجاج ما ياخذ زجاج ثاني (الزجاج ما يعكس زجاج = شكل متكسر)
    @ViewBuilder
    func glass(_ radius: CGFloat = 999, interactive: Bool = false, when on: Bool) -> some View {
        if on { self.glass(radius, interactive: interactive) } else { self }
    }

    /// مجموعة عناصر زجاج (أزرار متجاورة): iOS 26 يرسمها مرة وحدة وتندمج لما تقرب من بعض = متناسقة وأخف.
    /// [spacing] لازم يساوي المسافة الفعلية بين العناصر.
    @ViewBuilder
    func glassGroup(spacing: CGFloat = 0, when on: Bool = true) -> some View {
        #if compiler(>=6.2)
        if on, #available(iOS 26.0, *) { GlassEffectContainer(spacing: spacing) { self } } else { self }
        #else
        self
        #endif
    }

    /// صورة الغلاف الكبيرة (الآيباد): iOS 26 = تمتد وتتغبش تحت القائمة الجانبية العائمة بدل ما تنقص عندها
    @ViewBuilder
    func heroExtension() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.backgroundExtensionEffect() } else { self }
        #else
        self
        #endif
    }

    /// زر التشغيل الأساسي: الآيباد = بلون الثيم (PrimaryPill)، الآيفون = الزر الرمادي زي ما كان
    @ViewBuilder
    func primaryPlayStyle() -> some View {
        if isPad { self.buttonStyle(PrimaryPill()) } else { self.buttonStyle(PressGray()).foregroundStyle(.primary) }
    }

    /// زجاج دائري (بدون التفاعلي — نفس السبب فوق) ومنطقة لمس بالدائرة كاملة
    @ViewBuilder
    func glassCircle() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.contentShape(Circle()).glassEffect(.regular, in: .circle)
        } else {
            self.background(.ultraThinMaterial, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
        }
        #else
        self.background(.ultraThinMaterial, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
        #endif
    }

    fileprivate func legacyGlass(_ radius: CGFloat) -> some View {
        self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.primary.opacity(0.16), lineWidth: 0.5))
    }
}

// MARK: - صورة من رابط (مع كاش بسيط)

struct Poster: View {
    let url: String
    var radius: CGFloat = 12
    var contentMode: ContentMode = .fill
    /// false = شفاف لين تتحمل (طبقة فوق صورة ثانية: ما يطلع رمادي بينهم)
    var placeholder = true
    /// مكان الصورة داخل الإطار (fit): بالنص، أو بالبداية (شعار الاسم بالآيباد)
    var align: Alignment = .center

    var body: some View {
        // Color.clear ياخذ مقاس الإطار بالضبط، والصورة تتعبى داخله وتنقص — ما تطلع برا حدودها
        Color.clear
            .overlay {
                GeometryReader { g in
                    CachedImage(url: url, size: g.size, contentMode: contentMode, placeholder: placeholder, align: align)
                }
                // الصورة المعباة تطلع برا الإطار (مقصوصة بالشكل بس): كانت تسرق اللمس من البوستر اللي جنبها
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// عنوان قسم + "الكل"
struct SectionHeader: View {
    // (العنوان أثقل من النص عشان الأقسام تنفصل بالعين)
    let title: String
    var more: (() -> Void)? = nil
    var body: some View {
        HStack {
            Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let more { Button("الكل", action: more).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted) }
        }
        .padding(.horizontal, 16)
    }
}

extension View {
    /// ظل خفيف تحت البوستر: يرفعه شوي عن الخلفية الداكنة
    /// الظل على شكل مستطيل مدور ثابت تحت البوستر (مو على الصورة نفسها) = أخف بكثير بالرسم
    func posterDepth(_ r: CGFloat = 12) -> some View {
        background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(.black).shadow(color: .black.opacity(0.45), radius: 6, y: 3))
    }
}

/// مقاسات الأزرار الموحدة (الآيباد) — كل الأزرار من هالأرقام بس
enum Btn {
    /// الزر الأساسي (تشغيل/متابعة) والأزرار الدائرية اللي جنبه
    static let large: CGFloat = 50
    /// الأزرار العادية: القوائم المنسدلة، المفضلة، أزرار الشريط
    static let regular: CGFloat = 44
    /// الأزرار الصغيرة داخل بطاقة (المشغل بالقائمة الجانبية) — منطقة اللمس تبقى 44
    static let small: CGFloat = 36
}

/// الزر الأساسي بلون الثيم: أبيض والنص أسود بالليلي، أسود والنص أبيض بالفاتح.
/// iOS 26 = زجاج بلون الثيم يتجاوب مع اللمس — الأقدم = نفس اللون بدون زجاج، ويصغر شوي لما تضغطه
struct PrimaryPill: ButtonStyle {
    @ViewBuilder
    func makeBody(configuration c: Configuration) -> some View {
        let label = c.label
            .font(.headline)
            .foregroundStyle(Theme.bg)
            .frame(minHeight: Btn.large)
            .padding(.horizontal, 20)
            .contentShape(Capsule())
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            label.glassEffect(.regular.tint(.primary), in: .capsule)
                .scaleEffect(c.isPressed ? 0.96 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: c.isPressed)
        } else {
            label.background(Color.primary, in: Capsule())
                .scaleEffect(c.isPressed ? 0.96 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: c.isPressed)
        }
        #else
        label.background(Color.primary, in: Capsule())
            .scaleEffect(c.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.3), value: c.isPressed)
        #endif
    }
}

/// خط التقدم الأحمر
struct ProgressLine: View {
    let value: Double   // 0...1
    var height: CGFloat = 3
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.3))
                Rectangle().fill(Theme.red).frame(width: g.size.width * max(0, min(1, value)))
            }
        }
        .frame(height: height)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// المقاس: آيباد (عريض) أو آيفون
struct IsWide: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var isWide: Bool { get { self[IsWide.self] } set { self[IsWide.self] = newValue } }
}


// MARK: - لون الخلفية التابع للبوستر (أسلوب Apple TV)

private struct HeroTintKey: EnvironmentKey { static let defaultValue: Color? = nil }
extension EnvironmentValues {
    /// لون الخلفية المأخوذ من بوستر الإعلان (nil = الخلفية العادية)
    var heroTint: Color? { get { self[HeroTintKey.self] } set { self[HeroTintKey.self] = newValue } }
}

enum PosterTint {
    /// اللون السائد للصورة (متوسط صورة مصغرة جدا) — يرجع RGB خام
    static func dominant(_ img: UIImage) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let cg = img.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (CGFloat(px[0]) / 255, CGFloat(px[1]) / 255, CGFloat(px[2]) / 255)
    }
    /// نضبط اللون للخلفية: داكن مشبع بالثيم الغامق، فاتح خفيف بالثيم الفاتح (عشان الكتابة تبقى مقروءة)
    static func background(_ c: (r: CGFloat, g: CGFloat, b: CGFloat), dark: Bool) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if dark { return Color(hue: h, saturation: min(max(s, 0.25), 0.75), brightness: min(max(b, 0.16), 0.30)) }
        return Color(hue: h, saturation: min(s, 0.30), brightness: 0.96)
    }
    static func color(url: String, dark: Bool) async -> Color? {
        guard let u = URL(string: CachedImage.hiRes(url)) ?? URL(string: url),
              let img = await ImageStore.shared.load(u, px: 64), let c = dominant(img) else { return nil }
        return background(c, dark: dark)
    }
}

// MARK: - بوستر الفيلم/المسلسل الصغير من TMDB (نفسه يكبر لبوستر الصفحة)

/// البوستر الصغير بالصفوف من TMDB (مقاس w342) — لو ما لقينا (أو لسه ما رجع) نعرض صورة السيرفر.
/// نفس رابط TMDB هو اللي تكبر منه صفحة الفيلم (preview ثم الأصلي) = نفس الصورة تكبر بدون تبديل
struct VodPoster: View {
    let vod: Vod
    var radius: CGFloat = 12
    @State private var resolvedFor = ""
    @State private var resolved = ""

    /// الرابط المعروض الحين (من الذاكرة بدون انتظار)
    static func url(_ v: Vod) -> String {
        if let p = TMDB.cachedPoster(v) { return small(p) }
        return v.icon
    }
    static func small(_ p: String) -> String { p.replacingOccurrences(of: "/t/p/original/", with: "/t/p/w342/") }

    var body: some View {
        Poster(url: resolvedFor == vod.id && !resolved.isEmpty ? resolved : Self.url(vod), radius: radius)
            .task(id: vod.id) {
                guard !vod.id.isEmpty, TMDB.cachedPoster(vod) == nil else { return }
                if let p = await TMDB.poster(vod), !Task.isCancelled { resolved = Self.small(p); resolvedFor = vod.id }
            }
    }
}

// MARK: - صور مع ذاكرة (بدال AsyncImage اللي يعيد التنزيل مع كل تمرير)

/// يحمل الصورة مرة وحدة، يصغرها لمقاس الخانة (أخف على الذاكرة والتمرير)، ويحفظها بالذاكرة وبالجهاز
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()
    private let mem = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        mem.totalCostLimit = 120 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 20 * 1024 * 1024, diskCapacity: 400 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad          // مرة وحدة من النت، بعدها من الجهاز
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: cfg)
    }

    func cached(_ key: String) -> UIImage? { mem.object(forKey: key as NSString) }

    func load(_ url: URL, px: CGFloat) async -> UIImage? {
        let key = "\(url.absoluteString)#\(Int(px))"
        if let i = cached(key) { return i }
        let t: Task<UIImage?, Never> = lock.withLock {
            if let t = inflight[key] { return t }
            let t = Task<UIImage?, Never>.detached(priority: .utility) { [session] in
            guard let (data, _) = try? await session.data(from: url), let img = UIImage(data: data) else { return nil }
            // نصغرها لمقاس الخانة بس (صور البوسترات أحيانا ٢٠٠٠ بكسل)
            let scale = px / max(img.size.width, img.size.height)
            let out = scale < 1 ? (await img.byPreparingThumbnail(ofSize: CGSize(width: img.size.width * scale, height: img.size.height * scale)) ?? img)
                                : (await img.byPreparingForDisplay() ?? img)
            return out
        }
            inflight[key] = t
            return t
        }
        let img = await t.value
        lock.withLock { inflight[key] = nil }
        if let img { mem.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }
}

struct CachedImage: View {
    /// روابط صور السيرفر أحيانا فيها مسافات أو حروف عربية أو فراغ بالآخر = URL(string:) يرجع nil والصورة ما تطلع
    /// صور الواجهة الكبيرة (فوق الصفحات): TMDB يرسل مقاس صغير (w185/w500…) — نطلب الأصلي بأعلى جودة.
    /// غير TMDB: نفس الرابط (جودته من السيرفر)
    static func hiRes(_ raw: String) -> String {
        guard raw.contains("image.tmdb.org/t/p/"),
              let r = raw.range(of: #"/t/p/[^/]+/"#, options: .regularExpression) else { return raw }
        return raw.replacingCharacters(in: r, with: "/t/p/original/")
    }

    static func imageURL(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let u = URL(string: t), u.scheme != nil, u.host != nil { return u }
        if let e = t.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlQueryAllowed)),
           let u = URL(string: e), u.scheme != nil, u.host != nil { return u }
        return nil
    }

    let url: String
    let size: CGSize
    var contentMode: ContentMode = .fill
    var placeholder = true
    var align: Alignment = .center
    @Environment(\.displayScale) private var scale
    @State private var img: UIImage?
    @State private var imgKey = ""                      // الخلايا تنعاد تستخدم: لازم نعرف الصورة لأي رابط

    private var px: CGFloat {
        let v = max(size.width, size.height) * scale * (contentMode == .fill ? 1.6 : 1)
        return v.isFinite ? min(max(v, 0), 8000) : 0          // مقاس غريب (لا نهائي) كان يطيح Int(px)
    }
    private var key: String { "\(url)#\(Int(px))" }

    var body: some View {
        ZStack {
            if let img = (imgKey == key ? img : nil) ?? ImageStore.shared.cached(key) {
                Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
                    .frame(width: size.width, height: size.height, alignment: align)
            } else if placeholder {
                Theme.surface
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: key) {
            if imgKey != key { img = nil; imgKey = key }
            guard size.width > 1, ImageStore.shared.cached(key) == nil, let u = Self.imageURL(url) else { return }
            let k = key
            let loaded = await ImageStore.shared.load(u, px: px)
            if !Task.isCancelled, k == imgKey { withAnimation(.easeOut(duration: 0.15)) { img = loaded } }
        }
    }
}


/// زر زجاج للمشغل: الزجاج داخل الزر نفسه (مو تفاعلي) + منطقة لمس بشكله كامل + ضغطة تصغّره شوي.
/// قبل: الزجاج التفاعلي (glassEffect .interactive) كان ياخذ اللمسة قبل الزر = أحيانا ما ينفذ.
struct GlassPress: ButtonStyle {
    var radius: CGFloat = 999
    /// المشغل فوق الفيديو: زجاج شفاف (Liquid Glass «clear») بدل العادي
    var clear = false
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // تأثير ليكود جلاس وأنت ضاغط: الزجاج ينتفخ ويضوي (لمعة بيضاء من فوق) ويرجع بنابض —
        // بدون الزجاج التفاعلي حق النظام (كان ياكل اللمسة)
        return Group {
            if clear { configuration.label.contentShape(shape).playerGlass(radius, tint: .white.opacity(pressed ? 0.28 : 0)) }
            else { configuration.label.contentShape(shape).glassTint(radius, .white.opacity(pressed ? 0.28 : 0)) }
        }
            .overlay {
                shape.fill(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .center))
                    .opacity(pressed ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .scaleEffect(pressed ? 1.12 : 1)
            .animation(.spring(duration: 0.34, bounce: 0.45), value: pressed)
    }
}

extension View {
    /// زجاج المشغل (فوق الفيديو): Liquid Glass الشفاف — الفيديو يبان من خلاله بدون بلر رمادي. iOS 26+؛ قبلها الزجاج العادي
    @ViewBuilder
    func playerGlass(_ radius: CGFloat = 999, tint: Color = .clear) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.clear.tint(tint), in: .rect(cornerRadius: radius))
        } else {
            self.glass(radius)
        }
        #else
        self.glass(radius)
        #endif
    }

    /// زجاج بلون خفيف فوقه (يتحرك ناعم لما يتغير اللون)
    @ViewBuilder
    func glassTint(_ radius: CGFloat, _ tint: Color) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.tint(tint), in: .rect(cornerRadius: radius))
        } else {
            self.glass(radius).overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint).allowsHitTesting(false) }
        }
        #else
        self.glass(radius).overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint).allowsHitTesting(false) }
        #endif
    }
}

/// زر أيقونة داخل كبسولة زجاج: يخفت وهو مضغوط (يبين إن اللمسة وصلت)
struct PressDim: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        // داخل الكبسولة: فقاعة زجاج فاتحة تطلع ورا الأيقونة وتكبر (مثل أزرار iOS 26)
        return configuration.label
            .background {
                Circle().fill(.white.opacity(pressed ? 0.24 : 0)).padding(3)
                    .scaleEffect(pressed ? 1.12 : 0.7)
            }
            .scaleEffect(pressed ? 1.1 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.45), value: pressed)
    }
}

/// بطاقة/سطر يتضغط: يصغر شوي ويخفت وهو مضغوط، ويرجع بنابض (يبين إن الضغطة وصلت)
struct PressCard: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.28, bounce: 0.3), value: configuration.isPressed)
    }
}

extension CGRect {
    /// مربع صغير (16:9) بنص المكان اللي ضغطته — المشغل يكبر من هالنقطة ويرجع يصغر لها
    func pressPoint(width w: CGFloat = 72) -> CGRect {
        CGRect(x: midX - w / 2, y: midY - w * 9 / 32, width: w, height: w * 9 / 16)
    }
}

/// خلفية زر التشغيل (نفس روح أيقونة التطبيق): أبيض، وألوان قوس قزح هادية تذوب على الأطراف وتتحرك ببطء،
/// ولمعة رفيعة فوق مثل الزجاج — النص يبقى أبيض والكتابة سودا واضحة
struct HoloPill: View {
    /// فلات: أبيض سادة (بدون ظل ولا ألوان)
    var body: some View {
        Capsule().fill(.white).allowsHitTesting(false)
    }
}
