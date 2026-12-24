import ImageIO
import SwiftUI
import UIKit

enum Theme {
    /// الخلفية: نفس خلفية النظام (أسود بالليلي، أبيض بالفاتح)
    static let bg = Color(uiColor: .systemBackground)
    static let surface = Color.primary.opacity(0.07)
    /// بطاقة «حول» بصفحة الفيلم (رمادي النظام: #1C1C1E بالداكن)
    static let aboutBG = Color(uiColor: .secondarySystemBackground)
    static let muted = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.66, green: 0.68, blue: 0.72, alpha: 1) : UIColor(red: 0.39, green: 0.39, blue: 0.42, alpha: 1) })      // الفاتح: ٥٫٩ إلى ١ على الأبيض (رمادي النظام ٣٫٤ — خفيف على النص الصغير)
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
    /// لو الأولى ما تحملت أو خربانة: اللي بعدها بالترتيب
    var fallbacks: [String] = []
    /// ولا وحدة اشتغلت
    var onFail: (() -> Void)? = nil
    /// مكان الصورة داخل الإطار (fit): بالنص، أو بالبداية (شعار الاسم بالآيباد)
    var align: Alignment = .center

    var body: some View {
        // Color.clear ياخذ مقاس الإطار بالضبط، والصورة تتعبى داخله وتنقص — ما تطلع برا حدودها
        Color.clear
            .overlay {
                GeometryReader { g in
                    CachedImage(url: url, size: g.size, contentMode: contentMode, placeholder: placeholder, fallbacks: fallbacks, onFail: onFail, align: align)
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
    /// الشكل يبقى مثل ما هو ومساحة اللمس ٤٤ نقطة على الأقل. [keep]: الارتفاع الظاهر (الزيادة ما تحرك اللي حولها)
    func touch44(keep h: CGFloat? = nil) -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            .padding(.vertical, h.map { -max(0, (44 - $0) / 2) } ?? 0)
    }
}

/// مقاسات النافذة والشاشة من المشهد نفسه (بدل UIScreen.main المهملة)
@MainActor enum Screen {
    static var scene: UIWindowScene? {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return all.first { $0.activationState == .foregroundActive } ?? all.first
    }
    /// نافذة التطبيق (تتغير مع التدوير)
    static var window: CGSize { (scene?.windows.first { $0.isKeyWindow }?.bounds ?? scene?.screen.bounds)?.size ?? CGSize(width: 402, height: 874) }
    /// الشاشة كاملة
    static var full: CGSize { scene?.screen.bounds.size ?? window }
    static var scale: CGFloat { scene?.screen.scale ?? 3 }
    static var nativeScale: CGFloat { scene?.screen.nativeScale ?? 3 }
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

    /// بوستر الرف الصغير = بوستر السيرفر (بالاسم). البوستر الكبير (الصفحة والإعلان) = بوستر TMDB بدون اسم
    static func url(_ v: Vod) -> String { v.icon }

    var body: some View {
        Poster(url: Self.url(vod), radius: radius).posterZoomSource()
    }
}

// MARK: - علامة تصوير السينما (HDCAM، TSCAM…)

/// الآيفون: نسخة مصورة من السينما، مكتوبة باسم السيرفر → نفس المكتوب (nil = ما فيه علامة)
@MainActor enum CamTag {
    /// واضحة وين ما كانت بالاسم
    private static let sure = try? NSRegularExpression(pattern: #"(?i)(?<![a-z0-9])(hd[ ._-]?cam[ ._-]?rip|(?:hd|hq|ts|tc)[ ._-]?cam|cam[ ._-]?rip|(?:hd|hq)[ ._-]?t[sc]|tele[ ._-]?sync|tele[ ._-]?cine|pre[ ._-]?dvd|dvd[ ._-]?scr)(?![a-z0-9])"#)
    /// القصيرة ممكن تكون اسم فيلم (Cam): بحروف كبيرة، وبعد الاسم أو السنة أو داخل قوس — أو «CAM |» بأول الاسم
    private static let short = try? NSRegularExpression(pattern: #"(?:[(\[|:_–-]\s*|[0-9][)\]]?[\s.]+|[a-z\u0600-\u06FF][)\]]?[\s.]+)(CAM|TS|TC)(?![A-Za-z0-9])|^\s*[\[(]?(CAM)[\])]?\s*[|:–\]-]"#)
    /// (محفوظ: البوسترات تطلبه مع كل رسمة)
    private static var mem: [String: String] = [:]

    static func of(_ name: String) -> String? {
        guard !isPad else { return nil }
        if let m = mem[name] { return m.isEmpty ? nil : m }
        let r = find(name)
        if mem.count > 4000 { mem = [:] }
        mem[name] = r ?? ""
        return r
    }

    private static func find(_ s: String) -> String? {
        let all = NSRange(s.startIndex..., in: s)
        for re in [sure, short] {
            guard let m = re?.firstMatch(in: s, range: all) else { continue }
            for g in 1..<m.numberOfRanges { if let r = Range(m.range(at: g), in: s) { return s[r].uppercased() } }
        }
        return nil
    }
}

extension View {
    /// العلامة فوق البوستر بالجهة المقابلة للقلب
    func camBadge(_ v: Vod, _ at: Alignment = .topLeading) -> some View {
        overlay(alignment: at) {
            if let t = CamTag.of(v.name) {
                Text(verbatim: t).font(.caption2.weight(.bold)).lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.large)          // ما تكبر على القلب
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(7)
                    .allowsHitTesting(false)
            }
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

    /// nil = الصورة أصغر من المطلوب أو صيغة ما تنقرا (نكمل بالطريقة العادية)
    private static func downsample(_ d: Data, px: CGFloat) -> UIImage? {
        guard px >= 1, let src = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, max(w, h) > px else { return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int(px.rounded(.up))]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary).map { UIImage(cgImage: $0) }
    }

    #if DEBUG
    func qaPurge() { mem.removeAllObjects() }
    #endif

    /// روابط ثابت إنها خربانة (404 أو ملف مو صورة): نتخطاها نص ساعة. انقطاع النت ما ينحسب
    private var broken: [String: Date] = [:]
    func isBroken(_ url: String) -> Bool { lock.withLock { broken[url].map { Date().timeIntervalSince($0) < 1800 } ?? false } }
    private func markBroken(_ u: URL, _ why: String) {
        lock.withLock { if broken.count > 500 { broken = [:] }; broken[u.absoluteString] = Date() }
        session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: u))
        TMDB.log("image failed: \(why) \(u.host == "image.tmdb.org" ? u.path : "server image")")
    }

    func cached(_ key: String) -> UIImage? { mem.object(forKey: key as NSString) }

    func load(_ url: URL, px: CGFloat) async -> UIImage? {
        let key = "\(url.absoluteString)#\(Int(px))"
        if let i = cached(key) { return i }
        let t: Task<UIImage?, Never> = lock.withLock {
            if let t = inflight[key] { return t }
            let t = Task<UIImage?, Never>.detached(priority: .utility) { [session] in
            guard let (data, resp) = try? await session.data(from: url) else { return nil }
            if let c = (resp as? HTTPURLResponse)?.statusCode, c >= 400 {
                // خطأ مؤقت من السيرفر ما ينحفظ (الكاش يرجع المحفوظ دايم = الصورة ما كانت ترجع أبدا)
                // ضغط أو عطل بالسيرفر (429/5xx): مؤقت، المحاولة الجاية تطلبها. «مو موجودة» بس اللي نتخطاها نص ساعة
                if c == 408 || c == 429 || c >= 500 { session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url)) }
                else { self.markBroken(url, "http \(c)") }
                return nil
            }
            // تصغير وقت الفك نفسه: بوستر TMDB الأصلي (٢٠٠٠×٣٠٠٠) كان ينفك كامل بالذاكرة (~٢٤ ميقا للصورة) وبعدها يتصغر
            if let small = Self.downsample(data, px: px) { return small }
            guard let img = UIImage(data: data) else { self.markBroken(url, "decode"); return nil }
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

/// خلفية مغبشة خفيفة: الصورة والتغبيش على مقاس صغير (٨٠ نقطة) وبعدها تتكبر — نفس النتيجة بدون بلور ضخم على الشاشة كلها
/// (البلور الكبير كان يثقل المعالج الرسومي وقت التمرير والانتقال)
struct SoftBackdrop: View {
    let url: String
    /// نفس قيمة البلور القديم (بالنقاط على الشاشة الكاملة)
    var strength: CGFloat = 40
    var opaque = false
    var fallbacks: [String] = []
    private let base: CGFloat = 80
    var body: some View {
        GeometryReader { g in
            let k = max(g.size.width, 1) / base
            Poster(url: url, radius: 0, fallbacks: fallbacks)
                .frame(width: base, height: max(g.size.height / k, 1))
                .blur(radius: strength / k, opaque: opaque)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
        }
        .allowsHitTesting(false)
    }
}

struct CachedImage: View {
    /// روابط صور السيرفر أحيانا فيها مسافات أو حروف عربية أو فراغ بالآخر = URL(string:) يرجع nil والصورة ما تطلع
    /// صور الواجهة الكبيرة (فوق الصفحات): TMDB يرسل مقاس صغير (w185/w500…) — نطلب الأصلي بأعلى جودة.
    /// غير TMDB: نفس الرابط (جودته من السيرفر)
    nonisolated static func hiRes(_ raw: String) -> String {
        guard raw.contains("image.tmdb.org/t/p/"),
              let r = raw.range(of: #"/t/p/[^/]+/"#, options: .regularExpression) else { return raw }
        return raw.replacingCharacters(in: r, with: "/t/p/original/")
    }

    nonisolated static func imageURL(_ raw: String) -> URL? {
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
    var fallbacks: [String] = []
    var onFail: (() -> Void)? = nil
    var align: Alignment = .center
    @Environment(\.displayScale) private var scale
    @State private var img: UIImage?
    @State private var imgKey = ""                      // الخلايا تنعاد تستخدم: لازم نعرف الصورة لأي رابط

    private var px: CGFloat {
        let v = max(size.width, size.height) * scale * (contentMode == .fill ? 1.6 : 1)
        return v.isFinite ? min(max(v, 0), 8000) : 0          // مقاس غريب (لا نهائي) كان يطيح Int(px)
    }
    /// روابط الصورة الظاهرة الحين: وصل رابط أحسن لنفس الشي (لقطة الحلقة بدل بوستر المسلسل) = القديمة تبقى لين يتحمل، بدون ومضة
    @State private var shown: Set<String> = []
    private var same: Bool { !fallbacks.isEmpty && !shown.isDisjoint(with: urls) }
    /// أول رابط مو معروف إنه خربان
    private var urls: [String] { var seen = Set<String>(); return ([url] + fallbacks).filter { !$0.isEmpty && seen.insert($0).inserted } }
    private func key(_ u: String) -> String { "\(u)#\(Int(px))" }
    private var key: String { fallbacks.isEmpty ? key(url) : urls.joined(separator: "|") + "#\(Int(px))" }
    private var ready: UIImage? {
        if fallbacks.isEmpty { return ImageStore.shared.cached(key) }
        return urls.first { !ImageStore.shared.isBroken($0) }.flatMap { ImageStore.shared.cached(key($0)) }
    }

    var body: some View {
        ZStack {
            if let img = (imgKey == key || same ? img : nil) ?? ready {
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
            if imgKey != key { if !same { img = nil }; imgKey = key; shown = Set(urls) }
            // جاهزة بالكاش: نمسكها هنا كمان — لو الكاش فضى (ذاكرة) والبطاقة لسا ظاهرة كانت تصير رمادية
            if let c = ready { if img == nil || !fallbacks.isEmpty { img = c }; return }
            guard size.width > 1 else { return }
            let k = key
            var loaded: UIImage?
            for s in urls where !ImageStore.shared.isBroken(s) {
                guard let u = Self.imageURL(s) else { continue }
                loaded = await ImageStore.shared.load(u, px: px)
                if loaded != nil || Task.isCancelled { break }
            }
            if loaded == nil, !Task.isCancelled, k == imgKey { onFail?() }
            if !Task.isCancelled, k == imgKey { withAnimation(.calm(.easeOut(duration: 0.15))) { img = loaded ?? (fallbacks.isEmpty ? nil : img) } }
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
            .animation(.calm(.spring(duration: 0.45, bounce: 0.45)), value: pressed)
    }
}

extension View {
    /// زجاج المشغل (فوق الفيديو): Liquid Glass الشفاف — الفيديو يبان من خلاله بدون بلر رمادي. iOS 26+؛ قبلها الزجاج العادي
    @ViewBuilder
    func playerGlass(_ radius: CGFloat = 999, tint: Color = .clear) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            modifier(PlayerGlass(radius: radius, tint: tint))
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
/// بوستر يرتفع لحظة الضغط بظل (أسلوب Apple TV قبل فتح الصفحة)
struct LiftPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.06 : 1)
            .shadow(color: .black.opacity(configuration.isPressed ? 0.55 : 0), radius: 14, y: 8)
            .zIndex(configuration.isPressed ? 1 : 0)
            .animation(.calm(.smooth(duration: 0.18)), value: configuration.isPressed)
    }
}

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
            .animation(.calm(.spring(duration: 0.45, bounce: 0.45)), value: pressed)
    }
}

/// بطاقة/سطر يتضغط: يصغر شوي ويخفت وهو مضغوط، ويرجع بنابض (يبين إن الضغطة وصلت)
struct PressCard: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.calm(.spring(duration: 0.45, bounce: 0.3)), value: configuration.isPressed)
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

#if compiler(>=6.2)
/// زجاج المشغل شفاف فوق الفيديو؛ مع «تقليل الشفافية» أو «زيادة التباين» يصير معتم عشان الأزرار تنقرأ فوق مشهد فاتح
@available(iOS 26.0, *)
private struct PlayerGlass: ViewModifier {
    let radius: CGFloat
    let tint: Color
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.glassEffect(opaque || contrast == .increased ? .regular.tint(.black.opacity(0.6)) : .clear.tint(tint), in: .rect(cornerRadius: radius))
    }
}
#endif
