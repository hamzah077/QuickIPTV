import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// الصفحات اللي شريطها مخفي (كبسولة البحث): سحبة الرجوع من الطرف تبقى شغالة
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        g == interactivePopGestureRecognizer ? viewControllers.count > 1 : true
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case home, live, movies, series, downloads, history, settings, search
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return String(localized: "الرئيسية")
        case .live: return String(localized: "المباشر")
        case .movies: return String(localized: "الأفلام")
        case .series: return String(localized: "المسلسلات")
        case .downloads: return String(localized: "التحميلات")
        case .history: return String(localized: "السجل")
        case .settings: return String(localized: "الإعدادات")
        case .search: return String(localized: "بحث")
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .live: return "dot.radiowaves.left.and.right"
        case .movies: return "movieclapper"
        case .series: return "tv"
        case .downloads: return "arrow.down.circle"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        case .search: return "magnifyingglass"
        }
    }
    @ViewBuilder var screen: some View {
        switch self {
        case .home: HomeView()
        case .live: LiveView()
        case .movies: VodGridView(series: false)
        case .series: VodGridView(series: true)
        case .downloads: DownloadsView()
        case .history: HistoryView()
        case .settings: SettingsView()
        case .search: SearchView()
        }
    }
}

// MARK: - آيفون: تبويبات زجاج عائمة (البحث والإعدادات فوق في كل صفحة)

struct PhoneShell: View {
    @Environment(PlayerController.self) private var pc
    @Environment(AppModel.self) private var model
    @State private var tab: AppSection = .home

    /// صفحة التشغيل/المشغل الصغير ظاهر؟ (فيلم/مسلسل بصفحته، أو أي شي صغرته)
    private var panelOn: Bool { pc.req != nil && (pc.watchVod != nil || pc.watchLive != nil || pc.mini) }

    var body: some View {
        ZStack {
            tabs
                .accessibilityHidden(pc.fullscreen || (panelOn && !pc.mini))          // المشغل أو صفحة القناة فوقها: قارئ الشاشة كان يمر على أزرار الصفحة اللي ورا
            // (السحب كله داخل PanelHost: إصبعك يتحرك = هي بس اللي تنرسم، مو الأقسام كلها — بدون لاج)
            if panelOn {
                PanelHost(tab: $tab)
                    // تطلع من تحت، وتختفي (إغلاق/رجوع للمباشر) بتصغير خفيف وتلاشي — نفس الأندرويد
                    // المصغر يتسكر بتلاشي بس (بدون تكبير/تصغير)
                    // المباشر من شعار قناة: تكبر منه وترجع له (نفس صفحة الفيلم من البوستر)
                    // أسلوب Apple TV (المباشر كذلك): تطلع من تحت وتنزل لتحت وقت الإغلاق
                    // (المباشر من بطاقة قناة: تكبر من مكانها، ومن مكان ثاني: من تحت)
                    .transition(reduceMotion || pc.mini ? .opacity : pc.watchLive != nil ? pc.openSource.map { GrowFrom.transition($0) } ?? .slideFromBottom : .slideFromBottom)
                    .zIndex(5)
            }
            if pc.fullscreen && !pc.overSheet { FullscreenPlayer().zIndex(10) }
        }
        // الصفحة تنفتح بالتبويب اللي أنت فيه وقت الضغط (قبل: تبقى بالتبويب اللي انفتحت فيه أول مرة —
        // فتحت فيلم بالرئيسية ورحت للأفلام وضغطت فيلم = ينفتح بالرئيسية المخفية وكأنه ما فتح)
        .onChange(of: tab, initial: true) { _, t in DetailsNav.currentTab = t; nav.item = nav.paths[t]?.last }
        .onChange(of: nav.paths) { _, p in nav.item = p[tab]?.last }
        .onAppear { DetailsNav.stackMode = true }
        .onDisappear { DetailsNav.stackMode = false }
        .sensoryFeedback(.selection, trigger: tab)
        .animation(pc.watchVod == nil ? PanelHost.dismiss : PanelHost.spring, value: pc.watchVod?.id)
        .animation(pc.watchLive == nil ? PanelHost.dismiss : PanelHost.spring, value: pc.watchLive == nil)
        // لفيت الجوال أفقي وصفحة التشغيل مفتوحة = ملء الشاشة (زي يوتيوب) — رجعته عمودي = يطلع من ملء الشاشة
        .onChange(of: vsize) { _, v in
            if v == .compact { landscapeFullscreen() }
            else if pc.fullscreen && !pc.appleFull { pc.autoFullscreen = false; pc.fullscreen = false }
        }
        // وأنت بالعرض: تشغل فيلم/حلقة/قناة (أو تكبر المشغل الصغير) = يفتح بملء الشاشة على طول
        .onChange(of: pc.req?.key) { _, _ in landscapeFullscreen() }
        .onChange(of: pc.mini) { _, _ in landscapeFullscreen() }
    }

    /// بالعرض ما فيه مكان لصفحة التشغيل: المشغل يفتح بملء الشاشة
    private func landscapeFullscreen() {
        guard vsize == .compact, pc.req != nil, !pc.fullscreen, !pc.mini,
              pc.watchVod != nil || pc.watchLive != nil else { return }
        pc.autoFullscreen = true; pc.fullscreen = true
    }

    @Environment(\.verticalSizeClass) private var vsize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let nav = DetailsNav.shared

    /// نفس الجديد: ضغطة على التبويب اللي أنت فيه ترجعك لأوله (تقفل صفحة الفيلم المفتوحة)
    private var tabSelection: Binding<AppSection> {
        Binding(get: { tab }, set: { t in
            if t == tab, let p = nav.paths[t], !p.isEmpty {
                nav.paths[t] = []
            }
            tab = t
        })
    }

    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: tabSelection) {
                Tab(AppSection.home.title, systemImage: AppSection.home.icon, value: AppSection.home) { DetailsStack(.home) { HomeView() } }
                Tab(AppSection.live.title, systemImage: AppSection.live.icon, value: AppSection.live) { DetailsStack(.live) { LiveView() } }
                // الأفلام والمسلسلات بنفس تصميم الرئيسية (إعلان كبير + صفوف)
                Tab(AppSection.movies.title, systemImage: AppSection.movies.icon, value: AppSection.movies) { DetailsStack(.movies) { KindHome(kind: .movies) } }
                Tab(AppSection.series.title, systemImage: AppSection.series.icon, value: AppSection.series) { DetailsStack(.series) { KindHome(kind: .series) } }
                // البحث داخل نفس الكبسولة (مو دائرة مفصولة)
                Tab(AppSection.search.title, systemImage: AppSection.search.icon, value: AppSection.search) { DetailsStack(.search) { SearchView() } }
            }
        } else {
            TabView(selection: tabSelection) {
                ForEach([AppSection.home, .live, .movies, .series, .search], id: \.self) { s in
                    DetailsStack(s) {
                        if s == .movies { KindHome(kind: .movies) } else if s == .series { KindHome(kind: .series) } else { s.screen }
                    }
                    .tabItem { Label(s.title, systemImage: s.icon) }.tag(s)
                }
            }
        }
    }
}

/// مصدر حركة الفتح: namespace التبويب الحالي (البوسترات تعلّم نفسها، والصفحة تكبر منها)
private struct ZoomNSKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var zoomNS: Namespace.ID? {
        get { self[ZoomNSKey.self] }
        set { self[ZoomNSKey.self] = newValue }
    }
}
/// هوية البوستر داخل DetailsLink: الصورة نفسها تصير مصدر الحركة (بدون الشارات اللي فوقها)
private struct PosterZoomKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var posterZoomID: String? {
        get { self[PosterZoomKey.self] }
        set { self[PosterZoomKey.self] = newValue }
    }
}
private struct PosterZoomSource: ViewModifier {
    @Environment(\.posterZoomID) private var id
    @Environment(\.zoomNS) private var ns
    func body(content: Content) -> some View {
        if let id, let ns { content.matchedTransitionSource(id: id, in: ns) } else { content }
    }
}
extension View {
    @ViewBuilder func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if let ns { matchedTransitionSource(id: id, in: ns) } else { self }
    }
    func posterZoomSource() -> some View { modifier(PosterZoomSource()) }
}

/// تبويب بمسار تنقل خاص فيه: صفحة الفيلم تنفتح بدفع بحركة zoom النظام من البوستر (نفس الجديد)،
/// والرجوع كله من النظام: زر الرجوع والسحب لتحت ومن الطرف نفس الحركة. لا تضيف حركة إغلاق ثانية فوقها:
/// كانت الصفحة تتقلص بحركتنا وتختفي، وبعدها النظام يعيد نفس الإغلاق من البداية = سواد والبوستر يكبر فجأة
struct DetailsStack<Root: View>: View {
    let section: AppSection
    @ViewBuilder let root: () -> Root
    @Namespace private var ns
    @State private var nav = DetailsNav.shared

    init(_ section: AppSection, @ViewBuilder _ root: @escaping () -> Root) {
        self.section = section; self.root = root
    }

    var body: some View {
        NavigationStack(path: Binding(get: { nav.paths[section] ?? [] }, set: { nav.paths[section] = $0 })) {
            root()
                .navigationDestination(for: DetailsNav.Item.self) { it in
                    if let g = it.grid {
                        VodGridView(series: g.series, startCat: g.cat)
                    } else {
                        DetailsPage(item: it)
                            .navigationTransition(.zoom(sourceID: it.zoomID, in: ns))
                    }
                }
        }
        .environment(\.zoomNS, ns)
    }
}

/// صفحة الفيلم داخل المسار: خلفية بلون البوستر (تذوب للخلفية العادية) والصفحة تمتد فوق وتحت
struct DetailsPage: View {
    let item: DetailsNav.Item
    @Environment(\.colorScheme) private var scheme
    @State private var tint: Color?

    var body: some View {
        #if DEBUG
        let _ = QAProbe.count("DetailsPage")
        #endif
        DetailsView(vod: item.vod, autoplayKey: item.autoplayKey, onBack: { DetailsNav.close(ifLast: item) })
            .id(item.id)
            .background {
                ZStack(alignment: .top) {
                    Theme.bg
                    if let t = tint { LinearGradient(colors: [t, Theme.bg], startPoint: .top, endPoint: .bottom).frame(height: 720).transition(.opacity) }
                }
                .ignoresSafeArea()
                .animation(.calm(.smooth(duration: 0.5)), value: tint)
            }
            .task(id: item.vod.icon) { tint = await PosterTint.color(url: item.vod.icon, dark: scheme == .dark) }
            .ignoresSafeArea(.container, edges: .vertical)      // فوق وتحت بس (بالعرض: حواف الشاشة تبقى محمية)
            .toolbar(.hidden, for: .navigationBar)
            .modifier(BehindPlayer())
    }
}

/// المشغل فوق الصفحة: قارئ الشاشة ما يمر على أزرارها (إخفاء التبويبات ما يوصل للصفحات المفتوحة داخلها).
/// لحالها عشان فتح المشغل ما يعيد بناء الصفحة
private struct BehindPlayer: ViewModifier {
    func body(content: Content) -> some View { content.accessibilityHidden(PlayerController.shared.fullscreen) }
}

/// انزلاق من جنب الشاشة (إحداثيات فعلية، مو معكوسة بالعربي — الاتجاه نحدده من اللغة)
struct SlideX: ViewModifier {
    var x: CGFloat
    func body(content: Content) -> some View { content.offset(x: x) }
    static func transition(rtl: Bool) -> AnyTransition {
        let w = PhoneHomeTV.screenW
        return .modifier(active: SlideX(x: rtl ? -w : w), identity: SlideX(x: 0))
    }
}

extension Animation {
    /// "تقليل الحركة" مفعل: تلاشي قصير بدل النابض/الانزلاق
    static func calm(_ a: Animation) -> Animation { PanelHost.reduceMotion ? .easeInOut(duration: 0.2) : a }
}

// MARK: - طبقة صفحة التشغيل والنافذة العائمة (حالة السحب هنا لحالها)

struct PanelHost: View {
    @Environment(PlayerController.self) private var pc
    @Binding var tab: AppSection
    /// أثناء سحب صفحة التشغيل: وين وصلت (0 صفحة كاملة … 1 نافذة عائمة)
    @State private var dragT: CGFloat?
    /// مكان النافذة العائمة (زاوية) ومخبية على الحافة؟
    @State private var miniHidden = 0

    /// نابض ناعم: يبدأ بسرعة إصبعك ويهدى بدون ارتداد مزعج
    /// "تقليل الحركة" مفعل في الجهاز: تلاشي قصير هادي بدل النابض والانزلاق
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    static var spring: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.32, bounce: 0) }
    /// نزول صفحة التشغيل: أسرع شوي من الطلوع (مقاس تسجيل المرجع)
    static var dismiss: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.28, bounce: 0) }
    /// نفس منحنى الأندرويد بالضبط: يبدأ بسرعة ويهدى بالتدريج، والمدة حسب المسافة الباقية
    static func ease(_ dist: CGFloat) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.5 + 0.15 * Double(min(1, abs(dist))))
    }

    var body: some View {
        GeometryReader { g in
            let ins = g.safeAreaInsets
            let W = g.size.width + ins.leading + ins.trailing
            let H = g.size.height + ins.top + ins.bottom
            let t = dragT ?? (pc.mini ? 1 : 0)
            ZStack(alignment: .topLeading) {
                // الصفحة اللي تحت تغمق شوي وهي مغطاة، وتوضح كل ما نزلت الصفحة
                Color.black.opacity(Double((1 - t) * 0.7)).allowsHitTesting(false)
                WatchPanel(W: W, H: H, top: ins.top, bottom: ins.bottom, t: t,
                           corner: Binding(get: { pc.miniCorner }, set: { pc.miniCorner = $0 }), hiddenSide: $miniHidden,
                           onDrag: { dy, ended in drag(dy, ended, range: WatchPanel.range(W: W, H: H, top: ins.top, bottom: ins.bottom)) },
                           onExpand: { expand() })
            }
            .frame(width: W, height: H, alignment: .topLeading)
            .environment(\.layoutDirection, .leftToRight)      // الحساب بالبكسل من اليسار؛ المحتوى نفسه عربي
            .offset(x: -ins.leading, y: -ins.top)
        }
    }

    /// سحب الصفحة الكاملة لتحت: تتبع الإصبع، ولما تترك: ثلث المسافة (أو سحبة سريعة) = نافذة عائمة
    private func drag(_ dy: CGFloat, _ ended: Bool, range: CGFloat) {
        let v = min(1, max(0, dy / range))
        guard ended else {
            var tr = Transaction(); tr.disablesAnimations = true          // يتبع الإصبع على طول (بدون تأخير)
            withTransaction(tr) { dragT = v }
            return
        }
        let to: CGFloat = v > 0.3 ? 1 : 0
        let cur = dragT ?? (pc.mini ? 1 : 0)          // زر التصغير (بدون سحب) يبدأ من الصفحة الكاملة
        withAnimation(Self.ease(to - cur)) {
            if to == 1 { pc.mini = true; miniHidden = 0 }
            dragT = nil
        }
    }

    /// تكبير: فيلم/مسلسل = صفحته ترجع كاملة، قناة = صفحة المباشر، بدون صفحة = ملء الشاشة
    private func expand() {
        guard let r = pc.req else { return }
        if pc.watchVod != nil || pc.watchLive != nil {
            withAnimation(Self.ease(1)) { pc.mini = false }
        } else if r.type == "live" {
            tab = .live
            withAnimation(.calm(.smooth(duration: 0.4))) { pc.mini = false }
        } else {
            pc.autoFullscreen = false
            withAnimation(.calm(.default)) { pc.fullscreen = true }
        }
    }
}

// MARK: - آيباد: قائمة جانبية (أسلوب iPadOS)

struct IPadShell: View {
    @Environment(PlayerController.self) private var pc

    var body: some View {
        ZStack {
            if #available(iOS 18.0, *) { PadTabs() } else { PadSplit() }
            if pc.fullscreen { FullscreenPlayer().zIndex(10) }
        }
    }
}

/// آيباد (iOS 18 وأحدث) بأسلوب iPadOS: قائمة جانبية من النظام (زجاج حقيقي على iPadOS 26+) تنطوي لشريط تبويبات فوق.
/// كل الأقسام بالقائمة والشريط اللي فوق، اسم التطبيق فوق، والتشغيل الحالي تحت مع زر إيقاف وإغلاق.
@available(iOS 18.0, *)
private struct PadTabs: View {
    enum Item: Hashable { case section(AppSection), search }
    @State private var sel: Item = .section(.home)
    /// الترتيب: المشاهدة أول، بعدها مكتبتك، والإعدادات آخر شي (والبحث من النظام)
    private static let order: [AppSection] = [.home, .live, .movies, .series, .history, .downloads, .settings]

    var body: some View {
        // نفس الأقسام وبنفس الترتيب في القائمة الجانبية وفي الشريط اللي فوق (لما تنطوي القائمة):
        // بدون مجموعات — الأقسام اللي داخل مجموعة ما تطلع بالشريط اللي فوق
        TabView(selection: $sel) {
            ForEach(Self.order) { s in
                Tab(s.title, systemImage: s.icon, value: Item.section(s)) {
                    NavigationStack { Self.page(s) }.tint(Color.primary).overlay { PadDetailsHost(owner: s) }
                }
            }
            Tab(value: Item.search, role: .search) { NavigationStack { SearchView() }.tint(Color.primary).overlay { PadDetailsHost(owner: .search) } }
        }
        // صفحة الفيلم تنفتح بالتبويب اللي أنت فيه
        .onChange(of: sel, initial: true) { _, v in
            if case .section(let s) = v { DetailsNav.currentTab = s } else { DetailsNav.currentTab = .search }
        }
        .tabViewStyle(.sidebarAdaptable)
        // المختار بالقائمة والشريط: أزرق النظام (واضح بالليلي والفاتح) — الصفحات نفسها ترجع للونها
        .tint(Theme.sidebarSelection)
        .tabViewSidebarHeader {
            Text(verbatim: "URROX").font(.title2.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .tabViewSidebarBottomBar { SidebarNowPlaying() }
    }

    /// الرئيسية والأفلام والمسلسلات بنفس تصميم الآيفون (أسلوب Apple TV: إعلان عريض كبير + رفوف)
    @ViewBuilder private static func page(_ s: AppSection) -> some View {
        switch s {
        case .home: PhoneHomeTV().toolbar(.hidden, for: .navigationBar)
        case .movies: PhoneHomeTV(kind: .movies).toolbar(.hidden, for: .navigationBar)
        case .series: PhoneHomeTV(kind: .series).toolbar(.hidden, for: .navigationBar)
        default: s.screen
        }
    }
}

/// الآيباد: صفحة الفيلم/المسلسل فوق محتوى التبويب (نفس الآيفون — تكبر من البوستر وترجع له)
@available(iOS 18.0, *)
private struct PadDetailsHost: View {
    let owner: AppSection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let nav = DetailsNav.shared
    /// المسافة اللي عطاها النظام لهالطبقة نفسها (جهة القائمة الجانبية)
    @State private var own: CGFloat = 0
    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { v in
                    var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { own = v }
                }
            if let it = nav.item, it.tab == owner {
                // مكان القائمة الجانبية: لو النظام عطى الصفحة المسافة = ما نضيف شي (قبل: تنحسب مرتين = فراغ أسود)،
                // ولو ما عطاها (القائمة الزجاجية العائمة) = نضيف الناقص كمنطقة آمنة: المحتوى يبدأ جنبها والخلفية تمتد وراها مغبشة
                DetailsOverlay(item: it)
                    .safeAreaPadding(.leading, max(0, PadSidebar.shared.inset - own))
                    .id(it.id)
                    .transition(reduceMotion ? .opacity : (it.source.map { .asymmetric(insertion: .identity, removal: ZoomFrom.transition($0)) } ?? .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.94)),
                        removal: .opacity.combined(with: .scale(scale: 0.97)))))
            }
        }
        .background { Theme.bg.opacity(nav.item?.tab == owner ? 1 : 0).ignoresSafeArea() }
        .ignoresSafeArea(.container, edges: .vertical)
    }
}

/// عرض القائمة الجانبية بالآيباد — تقيسه الرئيسية (هي دايم تقيسه صح)، وصفحة الفيلم تستخدمه
@Observable final class PadSidebar {
    @MainActor static let shared = PadSidebar()
    var inset: CGFloat = 0
}

/// أسفل القائمة الجانبية: اللي يشتغل الحين — إيقاف مؤقت، و✕ يقفله ويوقف التشغيل.
/// (بدون زجاج: القائمة نفسها زجاج، والزجاج ما يعكس زجاج)
private struct SidebarNowPlaying: View {
    @Environment(PlayerController.self) private var pc

    var body: some View {
        Group {
            if let r = pc.req {
                HStack(spacing: 10) {
                    Poster(url: r.image, radius: 8).frame(width: 54, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("يشغل الآن").font(.caption.weight(.semibold))
                        Text(r.title).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { pc.togglePlay() } label: {
                        Image(systemName: pc.isPlaying ? "pause.fill" : "play.fill").font(.footnote.weight(.bold))
                            .frame(width: Btn.small, height: Btn.small).background(Theme.surface, in: Circle())
                            .frame(width: Btn.regular, height: Btn.regular).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pc.isPlaying ? String(localized: "إيقاف مؤقت") : String(localized: "تشغيل"))
                    Button { pc.closeMini() } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold))
                            .frame(width: Btn.small, height: Btn.small).background(Theme.surface, in: Circle())
                            .frame(width: Btn.regular, height: Btn.regular).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "إغلاق وإيقاف التشغيل"))
                }
                .padding(.vertical, 4).padding(.leading, 8)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.calm(.spring(duration: 0.52, bounce: 0.2)), value: pc.req?.key)
    }
}

/// آيباد (iOS 17): القائمة الجانبية القديمة مع زر طي
private struct PadSplit: View {
    @State private var sel: AppSection? = .home
    @State private var cols: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $cols) {
            List(selection: $sel) {
                ForEach(AppSection.allCases.filter { $0 != .search }) { s in Label(s.title, systemImage: s.icon).tag(s) }
                NavigationLink { SearchView() } label: { Label("بحث", systemImage: "magnifyingglass") }
            }
            .navigationTitle("URROX")
        } detail: {
            NavigationStack { (sel ?? .home).screen }
        }
    }
}

// MARK: - تسجيل الدخول: الاسم ← المستخدم ← المرور ← السيرفر

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var edit: Account? = nil
    @State private var name = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var server = ""
    @State private var busy = false
    @State private var err: String?
    @State private var showPass = false
    /// الخانة اللي تكتب فيها: الصفحة تتمرر لها فوق الكيبورد، و"التالي" ينقلك للي بعدها
    enum Field: Hashable { case name, user, pass, server }
    @FocusState private var focus: Field?
    /// استرجاع نسخة احتياطية من شاشة الدخول
    @State private var importing = false
    @State private var picked: HistoryBackup?
    @State private var pendingBackup: HistoryBackup?

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(edit == nil ? "URROX PLAYER" : String(localized: "تعديل الحساب"))
                    .font(focus == nil ? .largeTitle.weight(.bold) : .title2.weight(.bold)).padding(.top, focus == nil ? 40 : 12)
                if focus == nil { Text(edit == nil ? String(localized: "أضف حساب Xtream Codes للبدء") : String(localized: "عدل البيانات ثم اضغط حفظ")).foregroundStyle(Theme.muted) }     // وقت الكتابة: مساحة أكثر
                field(String(localized: "الاسم"), String(localized: "أي اسم تريده (يظهر في الترحيب)"), $name, icon: "person", content: .name)
                    .focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .user }.id(Field.name)
                field(String(localized: "اسم المستخدم"), String(localized: "اسم المستخدم"), $user, ltr: true, icon: "at", content: .username)
                    .focused($focus, equals: .user).submitLabel(.next).onSubmit { focus = .pass }.id(Field.user)
                field(String(localized: "كلمة المرور"), String(localized: "كلمة المرور"), $pass, secure: true, icon: "lock", content: .password)
                    .focused($focus, equals: .pass).submitLabel(.next).onSubmit { focus = .server }.id(Field.pass)
                field(String(localized: "عنوان الخادم"), String(localized: "عنوان الخادم أو الرمز (أو الصق رابط الاشتراك)"), $server, ltr: true, icon: "globe", content: .URL, keyboard: .URL)
                    .focused($focus, equals: .server)
                    .submitLabel(.go)
                    .onSubmit { focus = nil; Task { await submit() } }        // زر "انتقال" في الكيبورد يدخل مباشرة
                    .id(Field.server)
                if let err { Text(err).font(.footnote).foregroundStyle(Theme.red) }
                if busy {
                    HStack(spacing: 8) { ProgressView(); Text("جار البحث عن سيرفر شغّال… (يجرّب كل العناوين مع بعض)").font(.footnote).foregroundStyle(Theme.muted) }
                        .frame(maxWidth: .infinity)
                }
                Button { focus = nil; Task { await submit() } } label: {
                    HStack { if busy { ProgressView() }; Text(edit == nil ? String(localized: "دخول") : String(localized: "حفظ")).font(.headline) }
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(Color.primary, in: Capsule()).foregroundStyle(Theme.bg)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .padding(.top, 6)
                .id("go")
                if edit == nil {
                    // استرجاع نسخة احتياطية: يطلع اسم المستخدم والسيرفر اللي فيها، ويرجع الحساب وإعداداته
                    Button { focus = nil; FilePicker.pick { url in if let url { importBackup(url) } } } label: {
                        Label("استرجاع نسخة احتياطية", systemImage: "arrow.counterclockwise")
                            .font(.headline).frame(maxWidth: .infinity).frame(height: 50)
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: focus) { _, f in
            guard let f else { return }
            // آخر خانة: نبين زر الدخول تحتها بعد
            Task { try? await Task.sleep(for: .milliseconds(250))
                withAnimation(.calm(.smooth(duration: 0.45))) {
                    if f == .server { proxy.scrollTo("go", anchor: .bottom) } else { proxy.scrollTo(f, anchor: .bottom) }
                } }
        }
        .animation(.calm(.smooth(duration: 0.4)), value: focus == nil)
        }
        .onAppear { if let e = edit { name = e.name; user = e.username; pass = e.password; server = e.servers.joined(separator: ", ") } }
        .alert("استرجاع النسخة", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } })) {
            Button((picked?.password ?? "").isEmpty ? String(localized: "تعبئة البيانات") : String(localized: "استرجاع ودخول")) {
                guard let b = picked else { return }
                pendingBackup = b
                if let u = b.username { user = u }
                if let s = b.server { server = s }
                if !b.account.isEmpty { name = b.account }
                if let p = b.password, !p.isEmpty { pass = p; Task { await submit() } } else { focus = .pass }
                picked = nil
            }
            Button("إلغاء", role: .cancel) { picked = nil }
        } message: {
            if let b = picked {
                Text(String(localized: "اسم المستخدم: \(b.username ?? "—")\nالخادم: \(b.server ?? "—")\n\(b.history.count) في السجل · \(b.favs?.count ?? 0) مفضلة")
                     + ((b.password ?? "").isEmpty ? "\n\n" + String(localized: "لا تحتوي النسخة على كلمة المرور — اكتبها ثم اضغط دخول.") : ""))
            }
        }
    }

    private func importBackup(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = AppModel.readPicked(url), let b = AppModel.readHistoryBackup(d) else {
            err = String(localized: "هذا الملف ليس نسخة احتياطية من URROX"); return
        }
        err = nil
        picked = b
    }

    private func field(_ label: String, _ hint: String, _ v: Binding<String>, ltr: Bool = false, secure: Bool = false,
                       icon: String, content: UITextContentType? = nil, keyboard: UIKeyboardType = .default) -> some View {
        // نمط حقول iOS 26/27: كبسولة معبأة بلون النظام بدون حدود، أيقونة بالبداية، وزر مسح (أو العين لكلمة المرور) بالنهاية
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 18)
            HStack(spacing: 10) {
                Image(systemName: icon).font(.body).foregroundStyle(.secondary)
                    .frame(width: 22).accessibilityHidden(true)
                Group {
                    if secure && !showPass { SecureField(hint, text: v) } else { TextField(hint, text: v) }
                }
                .font(.body)
                .textContentType(content)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                if secure {
                    Button {
                        showPass.toggle(); focus = .pass         // التبديل يبدل الخانة، نرجع الكتابة فيها
                    } label: {
                        Image(systemName: showPass ? "eye.slash" : "eye").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showPass ? String(localized: "إخفاء كلمة المرور") : String(localized: "إظهار كلمة المرور"))
                } else if !v.wrappedValue.isEmpty {
                    Button { v.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "مسح"))
                }
            }
            .environment(\.layoutDirection, ltr || secure ? .leftToRight : AppLang.direction)
            .padding(.leading, 16).padding(.trailing, 4).frame(height: 52)
            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
    }

    /// يقبل لصق رابط الاشتراك كامل (get.php?username=…&password=…)
    private func splitLink() {
        guard let c = URLComponents(string: server), let q = c.queryItems,
              let u = q.first(where: { $0.name == "username" })?.value, let p = q.first(where: { $0.name == "password" })?.value else { return }
        user = u; pass = p
        server = "\(c.scheme ?? "http")://\(c.host ?? "")" + (c.port.map { ":\($0)" } ?? "")
    }

    private func submit() async {
        splitLink()
        guard !user.isEmpty, !pass.isEmpty, !server.isEmpty else { err = String(localized: "املأ جميع الحقول"); return }
        let list = ServerCodes.resolve(server)
        guard let first = list.first else { err = String(localized: "الرمز غير معروف — اكتب عنوان الخادم أو رمز صحيح"); return }
        busy = true; err = nil
        let a = Account(id: edit?.id ?? UUID().uuidString, name: name.isEmpty ? user : name, server: first, username: user, password: pass, alts: list.count > 1 ? Array(list.dropFirst()) : nil)
        do {
            if edit != nil { try await model.updateAccount(a) } else { try await model.addAccount(a) }
            if let b = pendingBackup { model.applyBackup(b); pendingBackup = nil }      // النسخة الاحتياطية
            busy = false
            dismiss()                    // نافذة الإضافة/التعديل تتسكر (أول دخول: ما فيه نافذة، تجاهل)
        } catch { err = error.localizedDescription; busy = false }
    }
}

// MARK: - الرئيسية

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @State private var q = ""
    @State private var browsing = false
    /// عرض الرئيسية (الآيباد): يحدد كم بطاقة بالصف — القائمة الجانبية مقفلة = أعرض = بطاقات أكثر
    @State private var homeW: CGFloat = 0

    /// كم عمود يتسع بعرض الصفحة (بطاقة ما تصغر عن [min])
    private func padCols(min: CGFloat) -> Int { max(2, Int((max(homeW, 600) - 32 + 14) / (min + 14))) }

    @State private var showSettings = false

    var body: some View {
        if PlayerController.phone {
            // الآيفون (زي تطبيق Apple TV بالضبط): «الرئيسية» كبيرة فوق الإعلان وصورة الحساب جنبها — البحث بالشريط تحت
            PhoneHomeTV(onProfile: { showSettings = true }, covered: showSettings)
                .toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $showSettings) {
                    NavigationStack {
                        SettingsView(inSheet: true).toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("تم") { showSettings = false } }
                        }
                    }
                    .modifier(PlayerOverSheet())
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
                .task { GenreCleanup.run() }
        } else { padBody }
    }

    private var padBody: some View {
        Group {
            if !SearchNorm.tokens(q).isEmpty { SearchResults(q: q) }     // البحث في الرئيسية شامل
            else { PhoneHomeTV() }                                       // الآيباد: بأسلوب تطبيق Apple TV (إعلان كبير + رفوف)
        }
        .modifier(TopBar(query: $q, prompt: String(localized: "ابحث في كل شيء: قنوات، أفلام، مسلسلات"), home: true,
                         title: nil, largeTitle: false, shuffle: isPad ? nil : { surprise() },
                         categories: isPad ? nil : { browsing = true },
                         clear: SearchNorm.tokens(q).isEmpty))          // الكبسولة تطفو فوق الإعلان
        .sheet(isPresented: $browsing) { CategoryBrowser().presentationDragIndicator(.visible) }
        // (ألغي: تجهيز أنواع الأفلام بالخلفية كان يرسل طلب لكل فيلم = السيرفر يحظر الحساب)
        .task { GenreCleanup.run() }
    }

    /// "اختر لي": فيلم عشوائي (من اللي ما شفته، وإذا شفت كل شي من الكل)
    private func surprise() {
        let seen = Set(model.history.map(\.key))
        let pool = model.movies.filter { !seen.contains("movie:\($0.id)") }
        guard let v = (pool.isEmpty ? model.movies : pool).randomElement() else { return }
        DetailsNav.open(v)
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // فوق: آخر شي كنت تتابعه بغلاف كبير (يمتد تحت القائمة الجانبية) — ما فيه = الترحيب
                if let h = model.continueWatching.first { ContinueHero(h: h) }
                else { Text(model.greeting).font(.largeTitle.weight(.bold)).padding(.horizontal, 16).padding(.top, 8) }
                if model.loading && model.movies.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                if let e = model.error { Text(e).foregroundStyle(Theme.muted).padding(.horizontal, 16) }

                // متابعة المشاهدة: صف واحد بعرض الصفحة (٤ والقائمة مفتوحة، ٥ وهي مقفلة)
                let cont = Array(model.continueWatching.prefix(padCols(min: 200)))
                if !cont.isEmpty {
                    SectionHeader(title: String(localized: "متابعة المشاهدة"))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: padCols(min: 200)), alignment: .leading, spacing: 14) {
                        ForEach(cont) { h in PadContinueTile(h: h) }
                    }
                    .padding(.horizontal, 16)
                }

                // المباشر الآن: المفضلة (أو أول القنوات) مع البرنامج الحالي — ٣ أو ٤ بالصف
                let favIds = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
                let favCh = favIds.isEmpty ? [] : model.channels.filter { favIds.contains($0.id) }
                let liveNow = Array((favCh.isEmpty ? model.channels : favCh).prefix(padCols(min: 260)))
                if !liveNow.isEmpty {
                    SectionHeader(title: String(localized: "المباشر الآن"))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: padCols(min: 260)), alignment: .leading, spacing: 12) {
                        ForEach(liveNow) { ch in PadLiveCard(ch: ch) }
                    }
                    .padding(.horizontal, 16)
                }

                // مضاف حديثا: شبكة بوسترات (٦ أو ٨ بالصف)
                let recent = Array(model.movies.prefix(padCols(min: 130) * 2))
                if !recent.isEmpty {
                    SectionHeader(title: String(localized: "مضاف حديثا"))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: padCols(min: 130)), spacing: 14) {
                        ForEach(recent) { v in
                            DetailsLink(vod: v) { Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay { VodPoster(vod: v) } }
                                .accessibilityLabel(v.name)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                posterRow(String(localized: "أحدث المسلسلات"), Array(model.seriesList.prefix(20)))
                let favV = model.favoriteVods
                posterRow(String(localized: "مفضلتك"), favV)
                if !model.loading && model.error == nil && model.movies.isEmpty && model.seriesList.isEmpty && model.channels.isEmpty {
                    ContentUnavailableView("لا يوجد محتوى بعد", systemImage: "play.rectangle",
                                           description: Text("اسحب الصفحة للأسفل لتحديث القوائم"))
                        .padding(.top, 40)
                }
            }
            .padding(.bottom, 90)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { homeW = $0 }
        .refreshable { await model.loadAll(force: true) }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private func posterRow(_ title: String, _ items: [Vod]) -> some View {
        if !items.isEmpty {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(items) { v in
                        DetailsLink(vod: v) { VodPoster(vod: v).frame(width: 110, height: 162) }
                            .accessibilityLabel(v.name)
                    }
                }.padding(.horizontal, 16)
            }
        }
    }
}

/// الآيباد: بطاقة متابعة المشاهدة بعرض العمود (صورة ١٦:٩ وخط التقدم)
struct PadContinueTile: View {
    let h: HistoryItem

    var body: some View {
        DetailsLink(vod: HistoryDestination.vod(h), autoplayKey: h.key) {
            VStack(alignment: .leading, spacing: 5) {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { Poster(url: h.image, radius: 14) }
                    .overlay(alignment: .bottom) {
                        if h.dur > 0 { ProgressLine(value: h.pos / h.dur, height: 4).clipShape(Capsule()).padding(.horizontal, 6).padding(.bottom, 6) }
                    }
                Text(h.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(h.continueText).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("يكمل من حيث توقفت")
    }
}

/// الآيباد: قناة بالرئيسية — الشعار والاسم والبرنامج الحالي وتقدمه
struct PadLiveCard: View {
    let ch: Channel

    var body: some View {
        NavigationLink { LiveView(start: ch) } label: {
            HStack(spacing: 12) {
                Poster(url: ch.icon, radius: 12, contentMode: .fit).padding(6).frame(width: 56, height: 56)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(ch.name).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                    ChannelNowLine(ch: ch)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ch.name)
    }
}

/// الآيباد: غلاف "تابع من حيث توقفت" فوق الرئيسية — الضغط يكمل التشغيل
struct ContinueHero: View {
    let h: HistoryItem

    var body: some View {
        DetailsLink(vod: HistoryDestination.vod(h), autoplayKey: h.key) {
            ZStack(alignment: .bottomLeading) {
                Poster(url: CachedImage.hiRes(h.image), radius: 0)
                    .frame(maxWidth: .infinity).frame(height: 320)
                    .background(Color(white: 0.17))
                    .clipped()
                    .heroExtension()
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 8) {
                    Text("تابع من حيث توقفت").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                    Text(h.title).font(.largeTitle.weight(.bold)).foregroundStyle(.white).lineLimit(2)
                    Text(h.continueText).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                    if h.dur > 0 { ProgressLine(value: h.pos / h.dur, height: 4).clipShape(Capsule()).frame(maxWidth: 320, maxHeight: 4) }
                    // نفس الزر الأساسي (لون الثيم) — فوق الصورة الغامقة دايما بشكل الليلي عشان يبان
                    Label("تابع المشاهدة", systemImage: "play.fill").font(.headline)
                        .foregroundStyle(Theme.bg)
                        .padding(.horizontal, 22).frame(height: Btn.large)
                        .background(Color.primary, in: Capsule())
                        .padding(.top, 6)
                }
                .padding(28)
                .environment(\.colorScheme, .dark)
            }
            .frame(height: 320)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("يكمل من حيث توقفت")
    }
}

extension HistoryItem {
    /// تحت كرت المتابعة: "م1 ح3 · متبقي 20:00" أو "الحلقة التالية"
    var continueText: String {
        // الحلقة: "م1 ح3" من رقم الموسم والحلقة (يتترجم) — غيرها: الوصف المحفوظ
        let s = type == "episode" && season > 0 ? String(localized: "م\(season) ح\(epNum)") : sub
        if type == "episode" && finished { return [s, String(localized: "الحلقة التالية")].filter { !$0.isEmpty }.joined(separator: " · ") }
        if dur > 0 { return [s, String(localized: "متبقي \(fmtTime(dur - pos))")].filter { !$0.isEmpty }.joined(separator: " · ") }
        return s
    }
}

/// «متابعة المشاهدة»: الجوال يفتح المشغل مباشرة (بدون صفحة الفيلم/المسلسل قبله) — الآيباد نفس التنقل العادي
private struct ContinueLink<L: View>: View {
    let h: HistoryItem
    @ViewBuilder let label: () -> L
    var body: some View {
        if isPad {
            DetailsLink(vod: HistoryDestination.vod(h), autoplayKey: h.key) { label() }
        } else {
            Button { DirectPlay.start(HistoryDestination.vod(h), key: h.key) } label: { label() }
        }
    }
}

private struct ContinueTile: View {
    let h: HistoryItem

    /// أسلوب Apple TV: بطاقة عريضة كبيرة، الاسم فوق الصورة، وتحت داخلها: ▶ وخط التقدم والوقت الباقي و«⋯»
    private var w: CGFloat { ShelfSize.cardW }
    @Environment(\.zoomNS) private var zoomNS
    @Environment(\.layoutDirection) private var dir
    /// هوية هالبطاقة: صفحة التفاصيل تكبر من صورتها وترجع لها (نفس حركة بوسترات الرفوف)
    @State private var box = FrameBox()

    var body: some View {
        ContinueLink(h: h) {
            Poster(url: h.image, radius: 18)
                .frame(width: w, height: w * 0.69)
                .zoomSource(box.id, zoomNS)
                // أساس غامق تحت الصورة: الاسم الأبيض يبان حتى قبل ما تتحمل (بالفاتح كان رمادي فاتح والاسم ما يبان)
                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .allowsHitTesting(false)
                }
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false) }
                .overlay(alignment: .center) {
                    Text(h.title).font(.title2.weight(.heavy)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                        .shadow(color: .black.opacity(0.6), radius: 6, y: 1)
                        .padding(.horizontal, 18).offset(y: -6)
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.caption2)
                        if h.dur > 0 && !h.finished {
                            ProgressLine(value: h.pos / h.dur, height: 3).clipShape(Capsule()).frame(width: 34, height: 3)
                        }
                        Text(h.type == "episode" && h.finished ? String(localized: "الحلقة التالية") : h.continueText)
                            .font(.caption2.weight(.semibold).monospacedDigit()).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "ellipsis").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.bottom, 12)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(h.title))
        .accessibilityHint("يكمل من حيث توقفت")
        // ضغط مطول على البطاقة = إزالة من السجل (بدون ما تدخل صفحة السجل)
        .contextMenu { menu }
        // «⋯» اللي بالبطاقة صار زر فعلي: نفس الخيار
        .overlay(alignment: .bottomTrailing) {
            Menu { menu } label: {
                Color.clear.frame(width: 44, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "خيارات"))
        }
        // زر التفاصيل فوق يمين (باللغتين). زر لحاله فوق البطاقة، مو داخل زرها: ضغطته ما تشغل، والضغط على باقي البطاقة ما يفتح التفاصيل
        .overlay(alignment: dir == .rightToLeft ? .topLeading : .topTrailing) {
            if !isPad, hasDetails {
                Button { openDetails() } label: {
                    Image(systemName: "info.circle").resizable().scaledToFit().fontWeight(.medium)
                        .frame(width: 26, height: 26)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.38), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressCard(scale: 0.9))
                .padding(1)          // ٤٤ للمس حول ٢٦ ظاهرة: الأيقونة نفسها تبعد ١٠ عن الحافة
                .accessibilityLabel(Self.detailsText)
                .accessibilityValue(Text(verbatim: h.title))
                .accessibilityIdentifier("cwInfo")
            }
        }
    }

    private static var detailsText: String { String(localized: "cw.viewDetails", defaultValue: "عرض التفاصيل") }
    /// نفس الخيارات بزر «⋯» وبالضغط المطول
    @ViewBuilder private var menu: some View {
        if !isPad, hasDetails { Button { openDetails() } label: { Label(Self.detailsText, systemImage: "info.circle") } }
        Button(role: .destructive) { remove() } label: { Label("إزالة من متابعة المشاهدة", systemImage: "trash") }
    }

    /// (سجل قديم بدون رقم المسلسل: ما نعرف أي صفحة نفتح)
    private var hasDetails: Bool { h.type == "episode" ? !h.seriesId.isEmpty : h.type == "movie" }
    /// صفحة الفيلم، أو المسلسل كامل بمواسمه وحلقاته. بدون autoplayKey = ما يشتغل شي
    private func openDetails() {
        let v = HistoryDestination.vod(h), m = AppModel.shared
        // من المكتبة لو موجود: اسم المسلسل وبوستره، مو صورة الحلقة
        DetailsNav.open((v.isSeries ? m.seriesList : m.movies).first { $0.id == v.id } ?? v, box: box)
    }

    private func remove() {
        withAnimation(.calm(.spring(duration: 0.45, bounce: 0))) { AppModel.shared.removeHistory(h) }
    }
}

/// بوستر مضاف حديثا: متى انضاف + قلب المفضلة من مكانه
/// بوستر مرقّم (أسلوب Apple TV): الرقم فوق بزاوية البوستر
private struct RankedPoster: View {
    let v: Vod
    let rank: Int

    var body: some View {
        DetailsLink(vod: v) {
            VodPoster(vod: v, radius: 16)
                .frame(width: ShelfSize.w, height: ShelfSize.h)
                // الاسم والتصنيف داخل البوستر تحت (زي Apple TV)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 2) {
                        Text(v.name).font(.caption.weight(.heavy)).lineLimit(1)
                        if let g = v.genre, !g.isEmpty { Text(g).font(.caption2).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.bottom, 9).padding(.top, 30)
                    .frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                }
                .overlay(alignment: .topLeading) {
                    Text(verbatim: "\(rank)")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                        .padding(.horizontal, 9).padding(.top, 4)
                }
                .camBadge(v, .topTrailing)          // الرقم ماخذ الجهة الثانية، وما فيه قلب
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false) }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(width: ShelfSize.w, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(rank). \(v.name)"))
        }
        .buttonStyle(.plain)
    }
}

/// مقاس بوسترات الرفوف بأسلوب Apple TV: بوستر عمودي ٢:٣ كبير، يبين منه رفين ونص تقريبا بالآيفون
enum ShelfSize {
    /// الآيفون: عرض البوستر ٢٦٪ من عرض الشاشة (مقاس تطبيق Apple TV من التسجيل: ١١٥ من ٤٤٠)
    static var w: CGFloat { isPad ? 176 : (PhoneHomeTV.screenW * 0.262).rounded() }
    static var h: CGFloat { w * 1.5 }
    static var gap: CGFloat { isPad ? 16 : 13 }
    /// هامش الصفوف من الجنب (٢٠ بالآيفون زي Apple TV)
    static var margin: CGFloat { isPad ? 16 : 20 }
    /// بطاقة «متابعة المشاهدة»: ٦٢٫٥٪ من عرض الشاشة، نسبتها ١٫٤٥ (من التسجيل)
    static var cardW: CGFloat { isPad ? 330 : (PhoneHomeTV.screenW * 0.625).rounded() }
}

struct RecentPoster: View {
    @Environment(AppModel.self) private var model
    let v: Vod
    /// داخل شبكة: ياخذ عرض الخانة (بدل مقاس الرف الثابت)
    var fill = false
    private var key: String { v.isSeries ? "series:\(v.id)" : "movie:\(v.id)" }
    private var badgeColor: Color {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-qaBadge") { return Color(red: 1, green: 0, blue: 1) }      // تحليل الفريمات يقيس مساحة الشارة
        #endif
        return .black.opacity(0.65)
    }

    @ViewBuilder private var poster: some View {
        if fill {
            VodPoster(vod: v, radius: 16).aspectRatio(2 / 3, contentMode: .fit)
        } else {
            VodPoster(vod: v, radius: 16).frame(width: ShelfSize.w, height: ShelfSize.h)
        }
    }

    var body: some View {
        let fav = model.isFav(key)
        DetailsLink(vod: v) {
            VStack(alignment: .leading, spacing: 0) {
            poster
                .camBadge(v)
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false) }
                .overlay(alignment: .bottomTrailing) {
                    if v.added > 0 {
                        Text(Date(timeIntervalSince1970: TimeInterval(v.added)).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                            .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(badgeColor, in: Capsule())
                            .padding(5)
                    }
                }
            }
            .frame(width: fill ? nil : ShelfSize.w, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(v.name))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button { model.toggleFav(key) } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, value: fav)
                    .frame(width: 30, height: 30)
                    .background(fav ? Color.pink : Color.black.opacity(0.45), in: Circle())
                    .padding(4)
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: fav)
            .accessibilityLabel(fav ? String(localized: "إزالة من المفضلة") : String(localized: "أضف للمفضلة"))
        }
    }
}

// MARK: - الرئيسية (الآيفون) بأسلوب تطبيق Apple TV: إعلان كبير يملأ أعلى الشاشة (يتقلب) + رفوف

struct PhoneHomeTV: View {
    @Environment(\.zoomNS) private var zoomNS
    /// الرئيسية، أو صفحة الأفلام/المسلسلات بنفس التصميم
    enum Kind { case all, movies, series }
    var kind: Kind = .all
    /// الآيفون: صورة الحساب فوق (تفتح الإعدادات)
    var onProfile: (() -> Void)? = nil
    /// الإعدادات مفتوحة فوق الصفحة: التيزر وصوته يوقف والإعلان ما يتقلب (النافذة ما تطلّع الصفحة = onDisappear ما ينادى)
    var covered = false
    /// صفحة الأفلام/المسلسلات: صفوف التصنيفات (محسوبة مرة وحدة لما تتغير القوائم)
    @State private var catRows: [(cat: Category, items: [Vod])] = []
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @State private var page = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    /// لون الخلفية من بوستر الإعلان الحالي (الآيفون)
    @State private var tint: Color? = nil
    @State private var heroBox = FrameBox()
    /// «الأكثر مشاهدة عندك» محسوبة مرة وحدة (مو مع كل تقليبة للإعلان)
    @State private var top: [Vod] = []
    /// مرّرت لتحت (يطلع الضباب فوق) — يتغير مرة وحدة عند الحد، مو مع كل حركة
    @State private var scrolled = false
    /// الآيفون: كبسولات التصنيفات واقفة أعلى الشاشة
    @State private var chipsPinned = false
    /// كم انسحبت الصورة عن مكانها (٠ = واقفة، ٠٫٥ = بالنص) — للكتابة بس (ما تعيد رسم الصفحة)
    @State private var heroFade = HeroFade()
    /// الإعلان ثبت ٤ ثواني: تريلره يشتغل مكانه بدون صوت (يطفى من الإعدادات)
    @AppStorage("heroTrailer") private var heroTrailerOn = true
    @State private var trailerID: String?
    /// التريلر لأي صفحة بالضبط (ما يطلع على الصفحة اللي قبلها/بعدها وقت التقليب)
    @State private var trailerPage = -1
    @State private var trailerPlaying = false
    /// كود يوتيوب لكل فيلم/مسلسل (فاضي = ما له تريلر) — طلب واحد للسيرفر لكل عنصر
    @MainActor static var trailerIDs: [String: String] = [:]

    /// الآيباد: عرض الصفحة الفعلي (يصغر لما تنفتح القائمة الجانبية) — الإعلان يتقاس عليه
    @State private var pageW: CGFloat = 0
    /// الآيباد: مكان القائمة الجانبية (لو مفتوحة) — الكتابة والأزرار تبدأ جنبها مو تحت توهجها
    @State private var sideInset: CGFloat = 0
    private var heroH: CGFloat {
        guard isPad else { return max(520, Self.screenH * 0.74) }
        let w = pageW > 0 ? pageW : Self.screenW
        return min(w * 0.62, Self.screenH * 0.8)
    }
    static var screenW: CGFloat {
        Screen.window.width
    }

    /// عنصر بالإعلان اللي فوق: آخر شي تتابعه، وبعده أحدث الأفلام والمسلسلات
    fileprivate struct Feature: Identifiable {
        let id: String
        let title: String
        let kicker: String
        let image: String
        let vod: Vod
        let autoplayKey: String?
        let favKey: String?
        let progress: Double?
        /// الوقت الباقي بالثواني («تابع من حيث توقفت»)
        var left: Double? = nil
        /// النوع · التصنيف (من بيانات السيرفر فقط)
        var meta: String = ""
        /// صفحة الأفلام/المسلسلات: سطرين من القصة
        var plot: String = ""
    }

    /// صفحة الأفلام/المسلسلات: صورة عريضة وتفاصيل الإعلان (من بيانات السيرفر — تنحفظ، ما تنطلب مرة ثانية)
    struct HeroInfo { var backdrop = ""; var meta = ""; var plot = ""; var poster = "" }

    /// أكبر بوستر يرسله السيرفر بتفاصيل الفيلم/المسلسل (غالبا من TMDB — ينطلب بأعلى جودة عن طريق hiRes)
    static func bigPoster(_ info: [String: Any]) -> String {
        for k in ["cover_big", "movie_image", "cover"] {
            let u = info.str(k).trimmingCharacters(in: .whitespaces)
            if u.hasPrefix("http") { return u }
        }
        return ""
    }
    @MainActor static var heroInfo: [String: HeroInfo] = [:]
    /// بوسترات الإعلان من TMDB مباشرة (ما تنتظر السيرفر) — لها الأولوية بالرئيسية
    @MainActor static var tmdbHero: [String: String] = [:]
    /// يتغير لما توصل تفاصيل جديدة (عشان الإعلان ينرسم فيها)
    @State private var infoTick = 0
    /// كل التصنيفات اللي فيها محتوى (كبسولات «التصنيفات»)
    @State private var catChips: [Category] = []

    @MainActor private static func infoKey(_ v: Vod) -> String { DetailsView.scoped((v.isSeries ? "series:" : "movie:") + v.id) }
    @MainActor static func forgetAll() { heroInfo = [:]; tmdbHero = [:]; trailerIDs = [:] }

    private var features: [Feature] {
        var out: [Feature] = []
        if let h = model.continueWatching.first(where: { kindOK($0) }) {
            // «تابع من حيث توقفت» كذلك: القصة والتفاصيل مكانها (نفس باقي الإعلانات)
            let cv = HistoryDestination.vod(h)
            let ci = cv.id.isEmpty ? nil : Self.heroInfo[Self.infoKey(cv)]
            let ct = cv.id.isEmpty ? nil : Self.tmdbHero[Self.infoKey(cv)]
            out.append(Feature(id: "c:\(h.key)", title: h.title, kicker: String(localized: "تابع من حيث توقفت"),
                               image: ct == nil ? "" : CachedImage.hiRes((ct?.isEmpty == false ? ct : nil) ?? (ci?.poster).flatMap { $0.isEmpty ? nil : $0 } ?? h.image),
                               vod: cv, autoplayKey: h.key, favKey: nil,
                               progress: h.dur > 0 && !h.finished ? h.pos / h.dur : nil,
                               left: h.dur > 0 && !h.finished ? max(0, h.dur - h.pos) : nil,
                               meta: ci?.meta ?? "", plot: ci?.plot ?? ""))
        }
        let src: [Vod] = kind == .movies ? Array(model.movies.prefix(6)) : kind == .series ? Array(model.seriesList.prefix(6))
            : Array(model.movies.prefix(6)) + Array(model.seriesList.prefix(6))
        // اللي تكمله موجود أول الإعلان: ما يتكرر بعده (مصدرين لحركة وحدة = الصفحة ممكن ترجع للبوستر الغلط)
        let first = out.first?.vod
        let rec = src.sorted { $0.added > $1.added }.filter { $0.id != first?.id || $0.isSeries != first?.isSeries }.prefix(kind == .all ? 5 : 6)
        _ = infoTick
        for v in rec {
            var meta = [v.isSeries ? String(localized: "مسلسل") : String(localized: "فيلم"), v.genre ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            var image = v.icon, plot = ""
            // الأفلام/المسلسلات (أسلوب Apple TV): الصورة العريضة والسنة والتصنيف والمدة والقصة لو وصلت
            // الرئيسية كذلك: القصة والسنة والتصنيف والمدة والتقييم (الصورة تبقى البوستر)
            // الرئيسية: البوستر من موقع TMDB مباشرة؛ ما خلص البحث = لا صورة (خلفية غامقة)، ما لقى = صورة السيرفر
            let tm = Self.tmdbHero[Self.infoKey(v)]
            // كل الصفحات (الرئيسية والأفلام والمسلسلات) بنفس الطريقة: بوستر طولي من TMDB (قبل: الأفلام/المسلسلات
            // كانت تحط الصورة العريضة بمكان طولي = تكبر وتنقص جدا)
            image = tm.map { $0.isEmpty ? v.icon : $0 } ?? ""
            if let i = Self.heroInfo[Self.infoKey(v)] {
                if tm == "", !i.poster.isEmpty { image = i.poster }      // TMDB ما لقى: الأكبر من السيرفر
                if tm == "", isPad, !i.backdrop.isEmpty { image = i.backdrop }       // الآيباد: خلفية السيرفر العريضة
                if !i.meta.isEmpty { meta = i.meta }
                plot = i.plot
            }
            out.append(Feature(id: "v:\(v.isSeries ? "s" : "m"):\(v.id)", title: TMDB.plainTitle(v),
                               kicker: v.isSeries ? String(localized: "مسلسل جديد") : String(localized: "فيلم جديد"),
                               image: CachedImage.hiRes(image), vod: v, autoplayKey: v.isSeries ? nil : "movie:\(v.id)",
                               favKey: v.isSeries ? "series:\(v.id)" : "movie:\(v.id)", progress: nil, meta: meta, plot: plot))
        }
        return out
    }

    /// السجل: الفيلم/المسلسل حسب الصفحة
    private func kindOK(_ h: HistoryItem) -> Bool {
        switch kind {
        case .all: return h.type != "live"
        case .movies: return h.type == "movie"
        case .series: return h.type == "episode"
        }
    }

    private var pageTitle: String {
        switch kind {
        case .all: String(localized: "الرئيسية")
        case .movies: String(localized: "أفلام")
        case .series: String(localized: "مسلسلات")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < -30 } action: { v in
                        withAnimation(.calm(.smooth(duration: 0.4))) { scrolled = v }
                    }
                    // عرض الصفحة: القائمة الجانبية تنفتح/تتسكر = الإعلان يصغر/يكبر معها بنعومة
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                        guard isPad, abs(w - pageW) > 1 else { return }
                        var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { pageW = w }      // فوراً: البوستر يعبي المكان من أول لحظة
                    }
                hero
                    .overlay(alignment: .top) { if let onProfile { homeHeader(onProfile) } }
                    // الآيباد: زر الصوت تحت الشريط اللي فوق (يطلع لما يشتغل التريلر)
                    .overlay(alignment: .topTrailing) {
                        if isPad && trailerPlaying {
                            HeroMediaButtons(size: 44).padding(.trailing, 28).padding(.top, Self.topInset + 64)
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                    }
                    // ترجمة التيزر: بالأعلى تحت صف الأزرار
                    .overlay(alignment: .top) {
                        if trailerPlaying { HeroCaptionText(topPadding: Self.topInset + (isPad ? 120 : 56)).ignoresSafeArea(edges: .top) }
                    }
                    .animation(.calm(.smooth(duration: 0.45)), value: trailerPlaying)
                if let e = model.error, model.movies.isEmpty {
                    // كان السبب مكتوب لحاله بدون أي زر
                    VStack(alignment: .leading, spacing: 10) {
                        Text(e).font(.footnote).foregroundStyle(Theme.muted)
                        Button { Task { await model.loadAll(force: true) } } label: {
                            Label("إعادة المحاولة", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).frame(minHeight: 44).background(Color.primary.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16).padding(.top, 12)
                }
                if model.loading && model.movies.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.top, 24) }
                if isPad || kind == .all {
                    Group { if kind == .all { shelves } else { kindShelves } }
                        // الآيباد: الرفوف ما تمر تحت القائمة الجانبية وأنت تسحبها (والإعلان فوق يمتد وراها مغبش)
                        .mask { Rectangle().padding(.vertical, -60) }
                } else {
                    kindShelves
                }
            }
            .padding(.bottom, 24)
            // الآيفون: خلفية بلون البوستر — ثابتة لين نهاية الإعلان وبعدها تذوب للخلفية العادية (تتحرك مع التمرير)
            .background(alignment: .top) {
                if let t = tint, !isPad {
                    VStack(spacing: 0) {
                        t.frame(height: heroH + 400)
                        LinearGradient(colors: [t, Theme.bg], startPoint: .top, endPoint: .bottom).frame(height: 460)
                    }
                    .offset(y: -400)          // يغطي فوق الإعلان كمان (لما تسحب لتحت)
                    .transition(.opacity)
                }
            }
            .animation(.calm(.smooth(duration: 0.6)), value: tint)
        }
        .environment(\.heroTint, isPad ? nil : tint)
        .task(id: "\(features.isEmpty ? "" : features[min(page, features.count - 1)].image)|\(scheme == .dark)") {
            guard !isPad, !features.isEmpty else { tint = nil; return }
            tint = await PosterTint.color(url: features[min(page, features.count - 1)].image, dark: scheme == .dark) ?? tint
        }
        .scrollBounceBehavior(.always)
        .modifier(SideEdgeClear())              // الآيباد: الكتابة جنب القائمة الجانبية واضحة (بدون ظل/بلر الطرف)
        // مكان القائمة الجانبية (الآيباد): من الصفحة نفسها قبل ما نتجاهل المنطقة الآمنة فوق
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { v in
            guard isPad else { return }
            var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { sideInset = v }
            PadSidebar.shared.inset = v          // صفحة الفيلم تاخذ نفس المقاس (هي ما توصلها المسافة من النظام دايم)
        }
        .ignoresSafeArea(edges: .top)                      // الإعلان يبدأ من أعلى الشاشة (تحت الكبسولة)
        // مرّرت: ضباب يتلاشى فوق (ورا الساعة والجزيرة)
        .overlay(alignment: .top) { TopFade().opacity(scrolled && !chipsPinned ? 1 : 0) }          // الكبسولات واقفة فوق: ضبابها هي (هذا كان يغطيها)
        // (بدون «اسحب للتحديث»: كان يتعارض مع تمدد الإعلان ويعيد تحميل الصفحة وأنت تسحب — التحديث من الإعدادات)
        // طلعت من الصفحة (قسم ثاني/صفحة فوقها): التيزر وصوته يوقف على طول
        .onDisappear { trailerID = nil; trailerPlaying = false; trailerPage = -1 }
        .task(id: "\(kind)|\(model.contentRev)") { await buildCatRows() }
        .onChange(of: rankKey, initial: true) { top = topWatched }
        .task(id: "\(kind)|\(model.movies.first?.id ?? "")|\(model.seriesList.first?.id ?? "")") { await loadHeroInfo() }
        // بوسترات الإعلان من TMDB مباشرة (الرئيسية): ما تنتظر تفاصيل السيرفر
        .task(id: "tmdb|\(kind)|\(model.movies.first?.id ?? "")|\(model.seriesList.first?.id ?? "")|\(model.history.first?.key ?? "")|\(TMDBChanges.shared.n)") {
            let all = features
            // بالترتيب (الأول أول): رابط البوستر من TMDB، وبعده تحميل الصورة نفسها بمقاس الإعلان (لما تقلب تطلع على طول)
            let px = max(pageW > 0 ? pageW : Screen.window.width, heroH) * Screen.scale * 1.6
            for f in all where !f.vod.id.isEmpty {
                if Task.isCancelled { return }
                let k = Self.infoKey(f.vod)
                // شعار الاسم (يتحمل مع البوستر عشان يطلع على طول)
                if TMDB.cachedLogos(f.vod) == nil, let l = await TMDB.logos(f.vod)?.first, let u = URL(string: l) {
                    _ = await ImageStore.shared.load(u, px: TitleLogo<EmptyView>.px)
                }
                // (تصحح رقم العمل = بوستره القديم يتبدل)
                if let t = Self.tmdbHero[k], !t.isEmpty, t == (isPad ? TMDB.cachedBackdrop(f.vod) : TMDB.cachedPoster(f.vod)) { continue }
                // الآيباد (عريض زي Apple TV): خلفية عريضة بدون كتابة — الآيفون: البوستر
                let p = (isPad ? await TMDB.backdrop(f.vod) : await TMDB.poster(f.vod)) ?? ""          // ما لقى (أو النت فشل) = صورة السيرفر
                if !p.isEmpty, let u = URL(string: p) { _ = await ImageStore.shared.load(u, px: px) }      // الصورة جاهزة قبل ما تنعرض
                Self.tmdbHero[k] = p
                withAnimation(.calm(.smooth(duration: 0.45))) { infoTick += 1 }
            }
        }
        // روابط التريلرات للإعلان كله بالخلفية (واحد ورا الثاني): لما يثبت الإعلان يكون رابطه جاهز — يبدأ على طول بدل ما ينتظر رد السيرفر
        .task(id: "trailers|\(kind)|\(model.movies.first?.id ?? "")|\(model.seriesList.first?.id ?? "")|\(heroTrailerOn)") {
            guard heroTrailerOn else { return }
            HeroTrailer.prewarm()
            let all = features
            let first = min(page, max(0, all.count - 1))
            for i in all.indices.sorted(by: { abs($0 - first) < abs($1 - first) }) {
                if Task.isCancelled { return }
                _ = await trailerFor(all[i].vod)
            }
        }
    }

    static var screenH: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? 800
    }
    static var topInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 47
    }

    /// «الرئيسية» كبيرة يمين/يسار (حسب اللغة) وصورة الحساب بالجهة الثانية — تتمرر مع الإعلان
    private func homeHeader(_ onProfile: @escaping () -> Void) -> some View {
        HStack {
            Text(pageTitle).font(.largeTitle.weight(.bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 1)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            // زر الصوت: يطلع لما يشتغل تريلر الإعلان (مكتوم من البداية)
            if trailerPlaying { HeroMediaButtons().transition(.opacity.combined(with: .scale(scale: 0.8))).padding(.trailing, 8) }
            Button(action: onProfile) {
                Text(String(model.current?.name.first ?? "U").uppercased())
                    .font(.headline.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(LinearGradient(colors: [Color(red: 0.36, green: 0.4, blue: 0.95), Color(red: 0.62, green: 0.3, blue: 0.85)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "الحساب والإعدادات"))
        }
        .padding(.horizontal, 20)
        .padding(.top, Self.topInset + 4)
        .animation(.calm(.smooth(duration: 0.45)), value: trailerPlaying)
    }

    /// يتغير لما يتغير السجل أو تتحمل القوائم
    private var rankKey: String {
        "\(model.history.count)|\(model.history.first?.key ?? "")|\(Int(model.history.first?.pos ?? 0) / 300)|\(model.movies.count)|\(model.seriesList.count)"
    }

    // MARK: الإعلان

    @ViewBuilder private var hero: some View {
        let f = features
        if f.isEmpty {
            Color.clear.frame(height: 120)
        } else {
            // سحبت لتحت وأنت فوق: الصورة تكبر من تحت لفوق وتعبي الفراغ (الكتابة والأزرار بنفس مقاسها) — زي Apple TV
            StretchHero(h: heroH, url: f[min(page, f.count - 1)].image) {
            // أسلوب Apple TV: الإعلان ما ينسحب مع البطاقة — الصورة تذوب للي بعدها بمكانها،
            // والعنوان والأزرار والشرح يختفون بسرعة ويطلعون الجديدين بنفس المكان
            let cur = min(page, f.count - 1)
            let x = f[cur]
            let hh = heroH
            ZStack(alignment: .bottom) {
                // الصور: تنسحب مع إصبعك (وتتقلب لحالها بنفس الانسحاب)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0..<f.count, id: \.self) { i in
                            // التريلر داخل صورة الإعلان نفسها (ورا التظليل والكتابة والأزرار — ما يغطي شي) وبنفس مقاسها بالضبط
                            ParallaxPoster(url: f[i].image, kenBurns: true, h: hh, fallback: nil,      // الصورة تقرب بهدوء لين يطلع التريلر (كل الصفحات)
                                           trailer: i == trailerPage && i == cur ? trailerID : nil, trailerShown: trailerPlaying,
                                           onTrailerPlaying: { withAnimation(.calm(.smooth(duration: 0.6))) { trailerPlaying = true } },
                                           onTrailerHide: { withAnimation(.calm(.smooth(duration: 0.4))) { trailerPlaying = false } },
                                           onTrailerEnd: { trailerEnded(count: f.count) })
                                .containerRelativeFrame(.horizontal)
                                // الضغط على البوستر (أو الاسم فوقه) = صفحة الفيلم/المسلسل
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    // الجوال: البوستر الكبير ينتقل لصفحة الفيلم بمكانه (نفس حركة بوستر الصفوف)
                                    if !isPad, let r = heroBox.rect, r.width > 1 { DetailsNav.open(f[i].vod, from: r, heroImage: f[i].image) }
                                    else { DetailsNav.open(f[i].vod, from: TouchPoint.recent.map { CGRect(origin: $0, size: .zero).pressPoint() }) }
                                }
                                .zoomSource(DetailsNav.Item.heroID(f[i].vod), zoomNS)
                                .accessibilityElement()
                                .accessibilityLabel(Text(verbatim: TMDB.title(f[i].vod)))
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { DetailsNav.open(f[i].vod) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()           // الصورة تكبر لفوق وقت السحب (القص من الجوانب وتحت تحت)
                .modifier(SideEdgeClear())      // الآيباد: بدون ظل/بلر النظام جنب القائمة الجانبية
                .scrollPosition(id: Binding(get: { Optional(cur) }, set: { if let v = $0 { page = v } }))
                .modifier(HeroSwipeFade(fade: heroFade))
                // العنوان والأزرار والشرح: ثابتين بمكانهم — يبهتون وأنت تسحب، ويتبدلون بالتلاشي (أسلوب Apple TV)
                HeroFadeLayer(fade: heroFade) {
                    heroText(x)
                        .id("txt:\(x.id)")
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.35).delay(0.2)),
                                                removal: .opacity.animation(.easeIn(duration: 0.18))))
                }
                .zIndex(10)          // دايما فوق الصور والتظليل والبلر (حتى الصورة الممتدة ورا القائمة الجانبية)
            }
            .frame(maxWidth: .infinity)
            .frame(height: hh)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { heroBox.rect = $0 }
            // قص من الجوانب وتحت بس — فوق مفتوح عشان الصورة لما تكبر وقت السحب تعبي الفراغ
            .clipShape(OpenTop())
            .accessibilityElement(children: .contain)
            // (كانت مجبورة ليلي = كتلة سودا تحت الصورة بالثيم الفاتح — الحين تذوب بلون الخلفية والكتابة بلون الثيم)
            // نقاط صغيرة (أسلوب Apple TV): المختارة كبسولة بيضاء أعرض
            .overlay(alignment: .bottom) {
                if f.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(0..<f.count, id: \.self) { i in
                            Capsule().fill(Color.primary.opacity(i == page ? 1 : 0.3))
                                .frame(width: i == page ? 16 : 5, height: 5)
                        }
                    }
                    .animation(.calm(.snappy(duration: 0.35)), value: page)
                    .padding(.bottom, 14)
                    .accessibilityHidden(true)
                }
            }
            // يتقلب لحاله كل ٧ ثواني (يوقف لو قلبته بيدك — العداد يبدأ من جديد)
            // وقبلها: أول ما يثبت = يتحمل تريلره ويطلع مكانه أول ما يبدأ يعرض (ويتقلب بعد ما يخلص). يرجع من جديد لو قلبت/فتحت صفحة/شغلت شي
            // (رقم العنصر نفسه كذلك: لو تبدل الترتيب — مثلا انضاف «تابع من حيث توقفت» — كان تريلر فيلم يطلع فوق فيلم ثاني)
            .task(id: "\(page)|\(x.id)|\(DetailsNav.shared.item == nil)|\(phase == .active)|\(heroTrailerOn)|\(pc.req == nil)|\(covered)") {
                if covered { trailerID = nil; trailerPlaying = false; trailerPage = -1; return }          // على طول بدون تلاشي — يرجع لما تسكر الإعدادات
                if trailerID != nil { withAnimation(.calm(.smooth(duration: 0.54))) { trailerID = nil; trailerPlaying = false; trailerPage = -1 } }
                if heroTrailerOn, DetailsNav.shared.item == nil, phase == .active, pc.req == nil {
                    try? await Task.sleep(for: .milliseconds(300))        // (بس لين يستقر التقليب)
                    if Task.isCancelled { return }
                    let at = min(page, f.count - 1)
                    let id = await trailerFor(f[at].vod)
                    if Task.isCancelled || at != min(page, f.count - 1) { return }
                    if !id.isEmpty { trailerPlaying = false; trailerPage = at; trailerID = id; return }
                }
                guard f.count > 1 else { return }
                // يتقلب بس والرئيسية قدامك (مو والصفحة مفتوحة فوقها ولا والتطبيق بالخلفية)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(7))
                    if Task.isCancelled { return }
                    if DetailsNav.shared.item == nil && phase == .active {
                        withAnimation(.calm(.smooth(duration: 0.5))) { page = (min(page, f.count - 1) + 1) % f.count }
                        return
                    }
                }
            }
            }
        }
    }

    /// كتابة الإعلان وأزراره (تذوب وتطلع بمكانها لما يتغير الإعلان)
    private func heroText(_ x: Feature) -> some View {
        ZStack(alignment: isPad ? .bottomLeading : .bottom) {
            Color.clear
            VStack(alignment: isPad ? .leading : .center, spacing: 7) {
                // الكتابة ما تاخذ اللمس: السحب عليها يقلب الإعلان (الأزرار بس تنضغط)
                VStack(alignment: isPad ? .leading : .center, spacing: 7) {
                    Text(x.kicker).font(.caption.weight(.medium)).foregroundStyle(.primary.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.5) }
                    // اسم الفيلم بتصميمه (شعار TMDB) — وإذا ما فيه = كتابة
                    TitleLogo(vod: x.vod, title: x.title, alignLeading: isPad) {
                        Text(x.title).font(.system(size: 40, weight: .heavy)).foregroundStyle(.primary)
                            .multilineTextAlignment(isPad ? .leading : .center).lineLimit(2).minimumScaleFactor(0.5)
                            .shadow(color: Theme.bg.opacity(0.5), radius: 10, y: 2)
                    }
                    if !x.meta.isEmpty {
                        Text(x.meta).font(.caption).foregroundStyle(.primary.opacity(0.7))
                    }
                    // القصة بصفحة الفيلم بس (الإعلان: التصنيف بس)
                }
                .allowsHitTesting(false)          // الضغط على الاسم يوصل للبوستر = يفتح صفحة الفيلم
                HStack(spacing: 10) {
                    // «تشغيل/متابعة»: يفتح المشغل على طول (الضغط على البوستر أو الاسم = صفحة الفيلم)
                    Button { DirectPlay.start(x.vod, key: x.autoplayKey ?? (x.vod.isSeries ? "series:\(x.vod.id)" : "movie:\(x.vod.id)")) } label: { heroPlayLabel(x) }
                        .buttonStyle(PressCard(scale: 0.95))
                    if let k = x.favKey { favButton(k) }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: isPad ? 460 : .infinity, alignment: isPad ? .leading : .center)
            .padding(.horizontal, isPad ? 44 : 24).padding(.bottom, isPad ? 48 : 36)
            .padding(.leading, isPad ? sideInset : 0)          // الآيباد: جنب القائمة الجانبية (فوق توهجها)
        }
        .frame(maxWidth: .infinity)
    }

    /// زر الإعلان: «تابع من حيث توقفت» = ▶ وخط التقدم والوقت الباقي داخل الزر (زي صفحة الفيلم)، غير كذا تشغيل/عرض
    @ViewBuilder private func heroPlayLabel(_ x: Feature) -> some View {
        // «متابعة» لو بديته، غير كذا «تشغيل» — بدون خط تقدم
        Label(x.progress != nil ? String(localized: "متابعة") : String(localized: "تشغيل"), systemImage: "play.fill")
            .font(.headline).foregroundStyle(.black)
            .padding(.horizontal, 30).frame(height: Btn.large)
            .background { HoloPill() }          // نفس لمعة أيقونة التطبيق
            .contentShape(Capsule())
    }

    /// الوقت الباقي: «١س ٥٠د» أو «٢٥د»
    static func leftText(_ s: Double) -> String {
        let m = Int(s / 60), h = m / 60
        return h > 0 ? String(localized: "\(h)س \(m % 60)د") : String(localized: "\(max(1, m))د")
    }

    private func favButton(_ k: String) -> some View {
        let fav = model.isFav(k)
        return Button { model.toggleFav(k) } label: {
            Image(systemName: fav ? "checkmark" : "plus").font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: Btn.large, height: Btn.large)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle()
        .sensoryFeedback(.selection, trigger: fav)
        .accessibilityLabel(fav ? String(localized: "إزالة من المفضلة") : String(localized: "أضف للمفضلة"))
    }

    // MARK: الرفوف

    /// صفحة الأفلام/المسلسلات (نفس الرئيسية): متابعة المشاهدة، الأكثر مشاهدة، «الكل ›»، وصف لكل تصنيف
    @ViewBuilder private var kindShelves: some View {
        let series = kind == .series
        let cont = model.continueWatching.filter { kindOK($0) }.prefix(15)
        if !cont.isEmpty {
            linkHeader(String(localized: "متابعة المشاهدة")) { HistoryView() }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { ForEach(Array(cont)) { h in ContinueTile(h: h) } }
                    .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
        let topK = top.filter { $0.isSeries == series }
        if topK.count >= 3 {
            header(String(localized: "الأكثر مشاهدة عندك"))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: ShelfSize.gap) {
                    ForEach(Array(topK.enumerated()), id: \.element.id) { i, v in RankedPoster(v: v, rank: i + 1) }
                }
                .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
        // «التصنيفات»: كبسولات (أولها الكل) — كل وحدة تفتح شبكة كاملة (بدل صف «كل الأفلام» اللي كان يكرر)
        if isPad {
            if !(series ? model.seriesList : model.movies).isEmpty {
                header(String(localized: "التصنيفات"))
                chipsRow(series)
            }
            ForEach(catRows, id: \.cat.id) { row in
                posterShelf(row.cat.name, row.items, grid: (series, row.cat.id))
            }
        } else if !(series ? model.seriesList : model.movies).isEmpty {
            // الآيفون: الكبسولات توقف تحت الساعة والصفوف تدخل تحتها
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                SwiftUI.Section {
                    ForEach(catRows, id: \.cat.id) { row in
                        posterShelf(row.cat.name, row.items, grid: (series, row.cat.id))
                    }
                } header: {
                    StickyChips(title: String(localized: "التصنيفات"), pinned: $chipsPinned) { chipsRow(series) }
                }
            }
        }
        if model.loading && (series ? model.seriesList : model.movies).isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
        }
    }

    /// كبسولات التصنيفات (أولها الكل)
    private func chipsRow(_ series: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                GridLink(series: series) {
                    catChip(series ? String(localized: "كل المسلسلات") : String(localized: "كل الأفلام"), main: true)
                }
                .buttonStyle(.plain)
                // «مضاف حديثا»: أيقونة مع الاسم، تفتح الشبكة من الأحدث إضافة
                if !isPad {
                    GridLink(series: series, cat: VodGridView.recentCat) {
                        catChip(VodGridView.recentTitle, main: false, icon: "sparkles")
                    }
                    .buttonStyle(.plain)
                }
                ForEach(catChips) { c in
                    GridLink(series: series, cat: c.id) { catChip(c.name, main: false) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// أول ١٢ تصنيف فيها محتوى، وأول ١٥ من كل واحد (مرور واحد على القائمة) —
    /// بدون اللي بالإعلان فوق (ما يتكرر نفس الفيلم بالإعلان وبأول صف)
    private func buildCatRows() async {
        guard kind != .all else { return }
        let series = kind == .series
        let cats = series ? model.seriesCats : model.movieCats
        let list = series ? model.seriesList : model.movies
        let inHero = Set(features.map(\.vod.id))
        // عشرات الآلاف: بالخلفية (كانت على الواجهة مع كل تحديث)
        let out = await Task.detached(priority: .userInitiated) { () -> (rows: [(cat: Category, items: [Vod])], chips: [Category]) in
            var byCat: [String: [Vod]] = [:]
            var has = Set<String>()
            for v in list {
                has.insert(v.categoryId)
                if !inHero.contains(v.id), (byCat[v.categoryId]?.count ?? 0) < 15 { byCat[v.categoryId, default: []].append(v) }
            }
            var rows: [(cat: Category, items: [Vod])] = []
            for c in cats where rows.count < 12 { if let l = byCat[c.id], !l.isEmpty { rows.append((cat: c, items: l)) } }
            return (rows: rows, chips: cats.filter { has.contains($0.id) })
        }.value
        guard !Task.isCancelled else { return }
        catRows = out.rows; catChips = out.chips
    }

    /// التريلر خلص (أو يوتيوب رفضه): يرجع البوستر ويتقلب للي بعده
    private func trailerEnded(count: Int) {
        withAnimation(.calm(.smooth(duration: 0.5))) {
            trailerPlaying = false
            trailerID = nil
            trailerPage = -1
            if count > 1 { page = (page + 1) % count }
        }
    }

    /// كود تريلر يوتيوب للفيلم/المسلسل (من الذاكرة، أو طلب واحد لتفاصيله)
    private func trailerFor(_ v: Vod) async -> String {
        let k = Self.infoKey(v)
        if let t = Self.trailerIDs[k] { return t }
        // التريلرات الرسمية من TMDB أول، وتريلر السيرفر آخر واحد — أكواد مفصولة بفاصلة (الممنوع تضمينه يتخطاه للي بعده)
        var info: [String: Any]?
        var raw = ""
        if let api = model.api {
            if v.isSeries {
                if let r = try? await api.seriesInfo(v.id) { info = r.info; raw = r.info.str("youtube_trailer") }
            } else if let i = try? await api.vodInfo(v.id) {
                info = i; raw = i.str("youtube_trailer").isEmpty ? i.str("trailer") : i.str("youtube_trailer")
            }
        }
        let id = await TMDB.trailerList(v, info: info, server: raw, teaserFirst: true, vertical: true)      // ورا البوستر الكبير: التيزر أول
        if !id.isEmpty { Self.trailerIDs[k] = id }          // فاضي بسبب النت = يجرب المرة الجاية (اللي ما له تريلر محفوظ بالجهاز أصلا)
        return id
    }

    /// كود يوتيوب من رابط أو كود مباشر
    static func youtubeID(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        if let r = t.range(of: #"(?:v=|youtu\.be/|embed/)([A-Za-z0-9_-]{6,})"#, options: .regularExpression) {
            return String(t[r]).components(separatedBy: CharacterSet(charactersIn: "=/")).last ?? ""
        }
        return t.contains("/") || t.contains(".") ? "" : t
    }

    /// الإعلان (الأفلام/المسلسلات): يجيب الصورة العريضة والتفاصيل لكل عنصر مرة وحدة
    private func loadHeroInfo() async {
        guard let api = model.api else { return }
        for f in features where !f.vod.id.isEmpty {
            let v = f.vod, k = Self.infoKey(v)
            if Self.heroInfo[k] != nil { continue }
            var i = HeroInfo()
            var raw: [String: Any] = [:]
            func stars(_ info: [String: Any]) -> String {
                let r = Double(info.str("rating")) ?? 0
                return r > 0 ? String(format: "★ %.1f", r) : ""
            }
            func genres(_ info: [String: Any]) -> String {
                info.str("genre").components(separatedBy: CharacterSet(charactersIn: ",/"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(2).joined(separator: "، ")
            }
            if v.isSeries {
                guard let r = try? await api.seriesInfo(v.id) else { continue }
                raw = r.info
                i.backdrop = DetailsView.firstBackdrop(r.info)
                i.poster = Self.bigPoster(r.info)
                i.plot = r.info.str("plot")
                if let o = await TMDB.overview(v) { i.plot = o }      // القصة بلغة التطبيق (TMDB)
                i.meta = [String(r.info.str("releaseDate").prefix(4)), genres(r.info), stars(r.info)].filter { !$0.isEmpty }.joined(separator: " · ")
            } else {
                guard let info = try? await api.vodInfo(v.id) else { continue }
                raw = info
                i.backdrop = DetailsView.firstBackdrop(info)
                i.poster = Self.bigPoster(info)
                i.plot = info.str("plot").isEmpty ? info.str("description") : info.str("plot")
                if let o = await TMDB.overview(v) { i.plot = o }      // القصة بلغة التطبيق (TMDB)
                i.meta = [String(info.str("releasedate").prefix(4)), genres(info), DetailsView.shortDuration(info.str("duration")), stars(info)]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
            _ = raw
            if Task.isCancelled { return }
            Self.heroInfo[k] = i
            withAnimation(.calm(.smooth(duration: 0.5))) { infoTick += 1 }
        }
    }

    private func catChip(_ t: String, main: Bool, icon: String? = nil) -> some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon).accessibilityHidden(true) }
            Text(t)
        }
        .font(.subheadline.weight(main ? .semibold : .regular))
        .foregroundStyle(main ? Theme.bg : Color.primary)
        .padding(.horizontal, 16).frame(height: 38)
        .background(main ? Color.primary : Theme.surface, in: Capsule())
        .touch44()
    }

    @ViewBuilder private var shelves: some View {
        let cont = Array(model.continueWatching.prefix(15))
        if !cont.isEmpty {
            linkHeader(String(localized: "متابعة المشاهدة")) { HistoryView() }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { ForEach(cont) { h in ContinueTile(h: h) } }
                    .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
        let live = liveRow
        if !live.isEmpty {
            header(String(localized: "مباشر الآن"))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { ForEach(live) { ch in liveCard(ch, all: live) } }
                    .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
        if top.count >= 3 {
            header(String(localized: "الأكثر مشاهدة عندك"))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: ShelfSize.gap) {
                    ForEach(Array(top.enumerated()), id: \.element.id) { i, v in RankedPoster(v: v, rank: i + 1) }
                }
                .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
        posterShelf(String(localized: "أفلام جديدة"), Array(model.movies.prefix(15)), grid: (false, ""))
        posterShelf(String(localized: "مسلسلات جديدة"), Array(model.seriesList.prefix(15)), grid: (true, ""))
        posterShelf(String(localized: "مفضلتك"), model.favoriteVods)
        if !model.loading && model.error == nil && cont.isEmpty && model.movies.isEmpty && model.seriesList.isEmpty && model.channels.isEmpty {
            ContentUnavailableView("لا يوجد محتوى بعد", systemImage: "play.rectangle", description: Text("حدث القوائم من الإعدادات"))
                .padding(.top, 40)
        }
    }

    /// ترتيب حقيقي من سجلك أنت: أكثر الأفلام والمسلسلات وقت مشاهدة (السيرفر ما يعطي ترتيب عام)
    private var topWatched: [Vod] {
        var secs: [String: Double] = [:]
        var sample: [String: HistoryItem] = [:]
        for h in model.history where h.type != "live" && h.meaningful {
            let k = h.type == "episode" ? "s:\(h.seriesId)" : "m:\(h.key)"
            secs[k, default: 0] += h.finished ? max(h.dur, h.pos) : h.pos
            if sample[k] == nil { sample[k] = h }
        }
        let best = secs.sorted { $0.value > $1.value }.prefix(10)
        let ids = Set(best.compactMap { e -> String? in sample[e.key].map { h in HistoryDestination.vod(h).id } })
        // البوستر والاسم الحقيقي من القائمة لو موجود (مرور واحد على القوائم)
        var real: [String: Vod] = [:]
        for v in model.movies where ids.contains(v.id) { real["m:\(v.id)"] = v }
        for v in model.seriesList where ids.contains(v.id) { real["s:\(v.id)"] = v }
        return best.compactMap { k, _ in
            guard let h = sample[k] else { return nil }
            let v = HistoryDestination.vod(h)
            return real["\(v.isSeries ? "s" : "m"):\(v.id)"] ?? v
        }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            .padding(.horizontal, ShelfSize.margin).padding(.top, 22).padding(.bottom, 10)
    }

    /// عنوان صف بسهم صغير (زي Apple TV: «متابعة المشاهدة ›») — يفتح الصفحة الكاملة
    private func linkHeader<D: View>(_ t: String, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink(destination: dest) {
            HStack(spacing: 4) {
                Text(t).font(.title2.weight(.semibold))
                Image(systemName: "chevron.forward").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, ShelfSize.margin).padding(.top, 14).padding(.bottom, 2)
    }

    @ViewBuilder private func posterShelf(_ title: String, _ items: [Vod]) -> some View {
        posterShelf(title, items) { EmptyView() }
    }

    /// صف بوسترات وعنوانه يفتح شبكة تصنيف (داخل مسار التنقل بالآيفون)
    @ViewBuilder private func posterShelf(_ title: String, _ items: [Vod], grid: (series: Bool, cat: String)) -> some View {
        if !items.isEmpty {
            GridLink(series: grid.series, cat: grid.cat) {
                HStack(spacing: 4) {
                    Text(title).font(.title2.weight(.semibold))
                    Image(systemName: "chevron.forward").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, ShelfSize.margin).padding(.top, 14).padding(.bottom, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: ShelfSize.gap) { ForEach(items) { v in RecentPoster(v: v) } }
                    .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    @ViewBuilder private func posterShelf<D: View>(_ title: String, _ items: [Vod], @ViewBuilder more: @escaping () -> D) -> some View {
        if !items.isEmpty {
            if D.self == EmptyView.self { header(title) } else { linkHeader(title, more) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: ShelfSize.gap) { ForEach(items) { v in RecentPoster(v: v) } }
                    .scrollTargetLayout().padding(.horizontal, ShelfSize.margin)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    /// المباشر بالرئيسية: المفضلة أول، بعدها آخر قنوات شفتها، وإذا قليلة نكمل من أول القنوات (حد 15)
    private var liveRow: [Channel] {
        guard !model.channels.isEmpty else { return [] }
        let fav = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
        let recentIds = model.history.lazy.filter { $0.type == "live" }.map { String($0.key.dropFirst(5)) }.prefix(15)
        var ids: [String] = []; var seen = Set<String>()
        for id in model.channels.lazy.filter({ fav.contains($0.id) }).map(\.id) where seen.insert(id).inserted { ids.append(id) }
        for id in recentIds where seen.insert(id).inserted { ids.append(id) }
        var byId: [String: Channel] = [:]
        let need = Set(ids)
        if !need.isEmpty { for c in model.channels where need.contains(c.id) { byId[c.id] = c } }
        var out = ids.compactMap { byId[$0] }
        if out.count < 8 { out += model.channels.lazy.filter { !seen.contains($0.id) }.prefix(8 - out.count) }
        return Array(out.prefix(15))
    }

    /// بطاقة قناة عريضة (16:9): الشعار بالنص، وتحتها الاسم والبرنامج الحالي
    private func liveCard(_ ch: Channel, all: [Channel]) -> some View {
        let on = pc.req?.key == "live:\(ch.id)"
        return Button { pc.watchChannel(ch, list: all, api: model.api) } label: {
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface)
                    .frame(width: 216, height: 122)
                    .overlay { Poster(url: ch.icon, radius: 0, contentMode: .fit, fallbacks: ch.alts ?? []).padding(26) }
                    .overlay(alignment: .topTrailing) {
                        Text("مباشر").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.red, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(8)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Color.primary : .clear, lineWidth: 2)
                    }
                HStack(spacing: 6) { Text(ch.title).font(.subheadline.weight(.semibold)).lineLimit(1); ChannelBadges(ch: ch) }
                ChannelNowLine(ch: ch)
            }
            .frame(width: 216, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ch.spoken)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}


// MARK: - تمدد الإعلان وحركته مع التمرير (أسلوب Apple TV)

/// مكان الإعلان ثابت بالصفحة وبطوله. السحب لتحت: صورة الإعلان نفسها تكبر من تحت لفوق وتعبي الفراغ (ParallaxPoster)،
/// والكتابة والأزرار بمكانها ونفس مقاسها.
/// الحركة كلها بـ visualEffect (تنحسب وقت الرسم من مكان الإعلان على الشاشة) = بدون أي تحديث حالة مع التمرير = بدون تقطيع
struct StretchHero<C: View>: View {
    let h: CGFloat
    let url: String
    @ViewBuilder let content: () -> C

    var body: some View {
        Color.clear
            .frame(height: h)
            .overlay(alignment: .bottom) {
                // الصورة نفسها (ParallaxPoster) هي اللي تكبر وقت السحب — بدون نسخة ثانية ورا.
                // قبل: نسخة ممدودة ورا تبان بداله وقت السحب ويتبادلون لما ترجع = الصورة تصغر وتكبر (فرق تكبير Ken Burns)
                content().frame(height: h)
                    .frame(height: h, alignment: .bottom)
            }
    }
}

/// قص من الجوانب وتحت بس — فوق مفتوح (الصورة تكبر لفوق وقت السحب لتحت وتعبي الفراغ).
/// قص بمسار (مو mask): الـ mask بطول ٢٠٠٠٠ كان يحتاج صورة مؤقتة أكبر من حد كرت الشاشة = الواجهة ما تنرسم
/// (اختفت الكتابة والبيانات وتغيرت حركة الفتح)
struct OpenTop: Shape {
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.minX, y: r.minY - 3000, width: r.width, height: r.height + 3000)) }
}

/// صورة الإعلان: وأنت تمرر لتحت تمشي بنص سرعة الصفحة وتغمق شوي — والتظليل ثابت فوقها (بدون حد)
struct ParallaxPoster: View {
    let url: String
    /// الأفلام/المسلسلات: الصورة تكبر ببطء وهي معروضة (أسلوب Apple TV)
    var kenBurns = false
    let h: CGFloat
    /// الصورة الأصلية (من القائمة): تحت الأكبر لين يتحمل — بدون رمادي وقت التبديل
    var fallback: String? = nil
    /// تريلر الإعلان (يوتيوب): فوق الصورة وتحت تظليلها — يطلع بتلاشي هادي أول ما يبدأ يعرض
    var trailer: String? = nil
    var trailerShown = false
    var onTrailerPlaying: () -> Void = {}
    var onTrailerHide: () -> Void = {}
    var onTrailerEnd: () -> Void = {}
    @State private var zoom = false
    /// نزلت بالصفحة وأكثر من نص الإعلان طلع فوق: التريلر يختفي وصوته يوقف
    @State private var scrolledAway = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hh = max(h, 1)
        return ZStack {
            if let fb = fallback, fb != url { Poster(url: fb, radius: 0) }
            // يتبدل (لما يوصل بوستر أحسن) بتلاشي خفيف وسريع
            Poster(url: url, radius: 0, placeholder: fallback == nil || fallback == url)
                .id(url).transition(.opacity)
        }
        .animation(.calm(.smooth(duration: 0.45)), value: url)
            .scaleEffect(kenBurns && zoom ? 1.1 : 1)
            .onAppear {
                guard kenBurns, !reduceMotion else { return }
                zoom = false
                withAnimation(.calm(.easeOut(duration: 9))) { zoom = true }
            }
            .onDisappear { zoom = false }
            .overlay {
                if let t = trailer {
                    HeroTrailer(videoID: t, onPlaying: onTrailerPlaying, onEnd: onTrailerEnd, onHide: onTrailerHide, muted: HeroSound.shared.muted || scrolledAway, cc: HeroCaptions.shared.on)
                        .id(t)          // فيديو ثاني = مشغل جديد (ما يكمل القديم بنفس المكان)
                        .opacity(trailerShown && !scrolledAway ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < $0.size.height * 0.5 } action: { v in
                if v != scrolledAway { withAnimation(.calm(.smooth(duration: 0.45))) { scrolledAway = v } }
            }
            .parallaxScroll(height: h)
            // بلر ذايب ورا الاسم (زي Apple TV): الاسم المكتوب بالبوستر نفسه يغبش وما يتلخبط مع الشعار
            .overlay {
                if isPad {
                    // الآيباد: جهة الكتابة غامقة وتذوب للجهة الثانية (زي Apple TV) — ووقت التيزر: رمادي وتحته بلر
                    PadSideShade(playing: trailer != nil && trailerShown).allowsHitTesting(false)
                } else { TitleBlur(from: 0.58, to: 0.88, strength: 0.75).allowsHitTesting(false) }
            }
            .overlay { HeroShade(gray: !isPad && trailer != nil && trailerShown).allowsHitTesting(false) }   // الآيباد: الرمادي عند العنوان بس
            .modifier(ExtendUnderSidebar())     // الآيباد: الصورة تمتد ورا القائمة الجانبية مغبشة (بدون فراغ أسود)
            // وقت السحب لتحت (وأنت فوق): الصورة وتظليلها يكبرون من تحت لفوق بنفس مسافة السحب ويعبون الفراغ،
            // ولما ترجع يصغرون بنفس الطريق (صورة وحدة = بدون تبديل ولا نطة)
            .visualEffect { c, p in
                let y = p.frame(in: .global).minY
                return c.scaleEffect(y > 0 ? 1 + y / hh : 1, anchor: .bottom)
            }
    }
}

extension View {
    /// تمرير لتحت: الصورة تنزل بنص المسافة (تمشي أبطأ) وتغمق لين ٣٥٪ — من مكانها على الشاشة وقت الرسم (بدون حالة)
    func parallaxScroll(height: CGFloat, hideOnPull: Bool = false) -> some View {
        let hh = max(height, 1)
        return visualEffect { c, p in
            let y = p.frame(in: .global).minY
            let up = min(0, y)
            return c.offset(y: -up * 0.5)
                .brightness(max(-0.35, up / hh * 0.35))
                .opacity(hideOnPull && y > 0.5 ? 0 : 1)
        }
    }
}

@Observable final class HeroFade { var v: CGFloat = 0 }

/// iOS 18+: كم الصورة بعيدة عن صفحة كاملة وهي تنسحب
private struct HeroSwipeFade: ViewModifier {
    let fade: HeroFade
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // الآيباد مع القائمة الجانبية: الإزاحة فيها حافة القائمة (المنطقة الآمنة) — نحسب الصفحة بدونها
            // (قبل: الإزاحة ما تنقسم على العرض = الكتابة تبقى باهتة كأنك بنص السحب)
            content.onScrollGeometryChange(for: CGFloat.self, of: { g in
                let w = g.containerSize.width - g.contentInsets.leading - g.contentInsets.trailing
                guard w > 0 else { return 0 }
                let x = (g.contentOffset.x + g.contentInsets.leading) / w
                return (abs(x - x.rounded()) * 20).rounded() / 20          // خطوات صغيرة (ما يحدث مع كل بكسل)
            }) { _, v in if v != fade.v { fade.v = v } }
            // وقف السحب = الكتابة واضحة كاملة (احتياط لو الحساب فوق ما طلع صفر بالضبط)
            .onScrollPhaseChange { _, ph in if ph == .idle, fade.v != 0 { fade.v = 0 } }
        } else {
            content
        }
    }
}

/// الكتابة فوق الصور: تبهت مع الانسحاب (تقرا [fade] لحالها — الصفحة ما تنرسم من جديد)
private struct HeroFadeLayer<C: View>: View {
    let fade: HeroFade
    @ViewBuilder let content: () -> C
    var body: some View {
        content().opacity(Double(max(CGFloat(0.12), CGFloat(1) - fade.v * CGFloat(2.4))))
    }
}

/// الآيفون (الأفلام/المسلسلات): عنوان التصنيفات وكبسولاتها. وصلت أعلى الشاشة = العنوان يختفي (مكانه ورا الساعة) والكبسولات تبقى تحته،
/// ووراها ضباب يتلاشى والصفوف تدخل تحته
private struct StickyChips<C: View>: View {
    let title: String
    @Binding var pinned: Bool
    @ViewBuilder let chips: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, ShelfSize.margin).padding(.bottom, 8)
                .frame(height: max(PhoneHomeTV.topInset + 4, 60), alignment: .bottom)
                .opacity(pinned ? 0 : 1)
            chips()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
        .background(alignment: .top) {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Theme.bg.opacity(0.55)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .padding(.bottom, -14)
            .opacity(pinned ? 1 : 0)
            .allowsHitTesting(false)
        }
        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < 1 } action: { v in
            if v != pinned { withAnimation(.calm(.smooth(duration: 0.2))) { pinned = v } }
        }
    }
}

/// ضباب يتلاشى أعلى الشاشة (ورا الساعة والجزيرة) لما تمرر — المحتوى ما يكون حاد تحتها
struct TopFade: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            LinearGradient(colors: [Theme.bg.opacity(0.7), Theme.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .frame(height: PhoneHomeTV.topInset + 30)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// تظليل الإعلان: ظل خفيف فوق (الساعة تبان) ويذوب بلون الخلفية من تحت — نفسه بالصفحة وبالطبقة الممدودة
struct HeroShade: View {
    @Environment(\.heroTint) private var tint
    private var end: Color { tint ?? Theme.bg }
    /// التريلر شغال: أسفل الإعلان بلون خلفية الفيلم نفسه (مو رمادي ثابت) — غير كذا الرمادي القديم
    private var grayEnd: Color { tint ?? Self.trailerGray }
    /// التريلر شغال (زي Apple TV): أسفل الإعلان يصير رمادي غامق بدل الأسود — يتبدل بهدوء
    var gray = false
    var body: some View {
        // ظل أخف: فوق شوي (للعنوان والأزرار)، والصورة واضحة لين قريب الكتابة تحت
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.15),
                                   .init(color: .clear, location: 0.62), .init(color: end.opacity(0.42), location: 0.86),
                                   .init(color: end, location: 1)], startPoint: .top, endPoint: .bottom)
                .opacity(gray ? 0 : 1)
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.15),
                                   .init(color: grayEnd.opacity(0), location: 0.56), .init(color: grayEnd.opacity(0.6), location: 0.8),
                                   .init(color: grayEnd, location: 0.97)], startPoint: .top, endPoint: .bottom)
                .opacity(gray ? 1 : 0)
        }
        .animation(.calm(.easeInOut(duration: 1.2)), value: gray)
    }
    static let trailerGray = Color(red: 0.11, green: 0.11, blue: 0.118)       // #1C1C1E
}


/// الآيباد: ظل جهة الكتابة. الصورة ثابتة = أسود يذوب للجهة الثانية.
/// التيزر شغال = رمادي (زي الآيفون) وتحته بلر يغبش الفيديو عند الكتابة بس (من الجنب ومن تحت) — يتبدل بهدوء
struct PadSideShade: View {
    var playing = false
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .black.opacity(0.55), location: 0.3),
                                   .init(color: .black.opacity(0.2), location: 0.5), .init(color: .clear, location: 0.66)], startPoint: .leading, endPoint: .trailing)
                .opacity(playing ? 0 : 1)
            // بس عند العنوان: جهته، ومن نص الإعلان لتحت (الباقي فيديو واضح بدون رمادي ولا بلر)
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [HeroShade.trailerGray.opacity(0.55), HeroShade.trailerGray.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.3),
                                         .init(color: .clear, location: 0.55)], startPoint: .leading, endPoint: .trailing))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black, location: 0.6)], startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, .dark)
            .opacity(playing ? 1 : 0)
        }
        .flipsForRightToLeftLayoutDirection(true)
        .animation(.calm(.easeInOut(duration: 1.2)), value: playing)
        .accessibilityHidden(true)
    }
}

/// الآيفون: صفحة الأفلام/المسلسلات بنفس تصميم الرئيسية (العنوان الكبير وصورة الحساب تفتح الإعدادات)
struct KindHome: View {
    let kind: PhoneHomeTV.Kind
    @State private var showSettings = false

    var body: some View {
        PhoneHomeTV(kind: kind, onProfile: { showSettings = true }, covered: showSettings)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    SettingsView(inSheet: true).toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("تم") { showSettings = false } }
                    }
                }
                .modifier(PlayerOverSheet())
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
    }
}

extension AnyTransition {
    /// تطلع من تحت الشاشة وتنزل لتحت (أسلوب Apple TV). بمقدار طول الشاشة كامل:
    /// ‎.move(edge: .bottom) يحركها بمقدار طولها بس — والأجزاء اللي ترسم برا حدودها (خلف الساعة/الشريط)
    /// كانت تبقى طالعة شريط تحت الشاشة لين يخلص النابض (بان بالمحاكي)
    @MainActor static var slideFromBottom: AnyTransition {
        let h = Screen.window.height
        return .offset(y: h + 60)
    }
}


/// بلر ذايب (زي Apple TV): يبدأ من [from] (نسبة من فوق) شفاف، ويكمل لين [to] — يغطي التريلر بعد (بلر حقيقي لكل اللي وراه)
struct TitleBlur: View {
    var from: CGFloat
    var to: CGFloat
    var strength: Double = 1
    var body: some View {
        Rectangle().fill(.ultraThinMaterial)
            .opacity(strength)
            .mask(LinearGradient(stops: [.init(color: .clear, location: from), .init(color: .black, location: to)],
                                 startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }
}

/// اسم الفيلم/المسلسل بتصميمه (شعار TMDB، صورة شفافة) — وإذا ما فيه = [fallback] (كتابة).
/// أول مرة: ينتظر الشعار (مكانه فاضي لحظة) عشان ما يطلع كتابة وبعدين يتبدل
struct TitleLogo<F: View>: View {
    let vod: Vod
    let title: String
    var maxW: CGFloat = 300
    var h: CGFloat = 96
    var alignLeading = false
    @ViewBuilder var fallback: () -> F
    @State private var logo: [String]?
    @State private var broken = false
    static var px: CGFloat { 300 * 3 }

    var body: some View {
        let l = logo ?? TMDB.cachedLogos(vod)
        Group {
            if let u = l?.first, !broken {
                Poster(url: u, radius: 0, contentMode: .fit, placeholder: false, fallbacks: Array((l ?? []).dropFirst()), onFail: { broken = true }, align: alignLeading ? .leading : .center)
                    .frame(width: maxW, height: h)
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
                    .accessibilityLabel(title)
                    .transition(.opacity)
            } else {
                fallback().opacity(l == nil ? 0 : 1)
            }
        }
        .task(id: "\(vod.isSeries)|\(vod.id)|\(TMDBChanges.shared.n)") {
            broken = false
            if let c = TMDB.cachedLogos(vod) { logo = c }          // يطلع على طول، والتأكد تحت (سجل قديم أو ناقص)
            // nil = الطلب فشل (نت/ازدحام/انلغى) مو «ما فيه شعار» — نعيد المحاولة بدل ما نعرض الاسم كتابة (كان يتغير مع كل فتحة)
            for n in 0..<4 {
                if Task.isCancelled { return }
                if let r = await TMDB.logos(vod) { if r != logo { withAnimation(.calm(.smooth(duration: 0.45))) { logo = r; broken = false } }; return }
                try? await Task.sleep(for: .seconds(1.2 * Double(n + 1)))
            }
            if !Task.isCancelled { withAnimation(.calm(.smooth(duration: 0.45))) { logo = logo ?? [] } }
        }
    }
}



/// الآيباد (iOS 26): بدون ظل/بلر حافة التمرير جنب القائمة الجانبية — الكتابة اللي جنبها تبقى واضحة
struct SideEdgeClear: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), isPad { content.scrollEdgeEffectHidden(true, for: .horizontal) } else { content }
    }
}

/// الآيباد (iOS 26): الصورة تمتد ورا القائمة الجانبية (نسخة مغبشة منها) بدل ما يبان مكانها فاضي
struct ExtendUnderSidebar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), isPad { content.backgroundExtensionEffect() } else { content }
    }
}
