import SwiftUI
import UIKit

enum Theme {
    /// الخلفية: نفس خلفية النظام (أسود بالليلي، أبيض بالفاتح)
    static let bg = Color(uiColor: .systemBackground)
    static let surface = Color.primary.opacity(0.07)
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

    var body: some View {
        // Color.clear ياخذ مقاس الإطار بالضبط، والصورة تتعبى داخله وتنقص — ما تطلع برا حدودها
        Color.clear
            .overlay {
                GeometryReader { g in
                    CachedImage(url: url, size: g.size, contentMode: contentMode)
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
    @Environment(\.displayScale) private var scale
    @State private var img: UIImage?
    @State private var imgKey = ""                      // الخلايا تنعاد تستخدم: لازم نعرف الصورة لأي رابط

    private var px: CGFloat { max(size.width, size.height) * scale * (contentMode == .fill ? 1.6 : 1) }
    private var key: String { "\(url)#\(Int(px))" }

    var body: some View {
        ZStack {
            if let img = (imgKey == key ? img : nil) ?? ImageStore.shared.cached(key) {
                Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
                    .frame(width: size.width, height: size.height)
            } else {
                Theme.surface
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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .glass(radius)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .brightness(configuration.isPressed ? 0.12 : 0)
            .animation(.spring(duration: 0.25, bounce: 0.35), value: configuration.isPressed)
    }
}

/// زر أيقونة داخل كبسولة زجاج: يخفت وهو مضغوط (يبين إن اللمسة وصلت)
struct PressDim: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.45 : 1)
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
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
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// نفس ألوان أيقونة التطبيق (مأخوذة من Apple TV) — من اليسار لليمين
    static let colors: [Color] = [
        Color(red: 0.54, green: 0.44, blue: 0.88), Color(red: 0.60, green: 0.50, blue: 0.94), Color(red: 0.54, green: 0.62, blue: 0.94),
        Color(red: 0.53, green: 0.72, blue: 0.95), Color(red: 0.45, green: 0.77, blue: 0.88), Color(red: 0.50, green: 0.82, blue: 0.71),
        Color(red: 0.66, green: 0.84, blue: 0.45), Color(red: 0.90, green: 0.76, blue: 0.37), Color(red: 0.91, green: 0.54, blue: 0.49),
        Color(red: 0.93, green: 0.59, blue: 0.68)
    ]

    var body: some View {
        ZStack {
            Capsule().fill(Color(white: 0.985))
            // الألوان من اليسار لليمين، وتطلع من تحت (فوق أبيض) — نفس الأيقونة
            Capsule()
                .fill(LinearGradient(colors: Self.colors,
                                     startPoint: UnitPoint(x: phase ? -0.25 : 0, y: 0.5),
                                     endPoint: UnitPoint(x: phase ? 1 : 1.25, y: 0.5)))
                .mask {
                    Capsule().fill(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.38),
                                                          .init(color: .black.opacity(0.9), location: 1)],
                                                  startPoint: .top, endPoint: .bottom))
                }
            Capsule().strokeBorder(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .top, endPoint: .center), lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 6).repeatForever(autoreverses: true)) { phase = true }
        }
    }
}
