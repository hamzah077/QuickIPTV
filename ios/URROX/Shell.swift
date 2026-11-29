import SwiftUI
import UIKit

/// الصفحات اللي شريطها مخفي (كبسولة البحث): سحبة الرجوع من الطرف تبقى شغّالة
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
    case home, live, movies, series, downloads, history, settings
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
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .live: return "dot.radiowaves.left.and.right"
        case .movies: return "film"
        case .series: return "tv"
        case .downloads: return "arrow.down.circle"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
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
        }
    }
}

// MARK: - آيفون: تبويبات زجاج عائمة (البحث والإعدادات فوق في كل صفحة)

struct PhoneShell: View {
    @Environment(PlayerController.self) private var pc
    @Environment(AppModel.self) private var model
    @State private var tab: AppSection = .home

    /// صفحة التشغيل/المشغّل الصغير ظاهر؟ (فيلم/مسلسل بصفحته، أو أي شي صغّرته)
    private var panelOn: Bool { pc.req != nil && (pc.watchVod != nil || pc.watchLive != nil || pc.mini) }

    var body: some View {
        ZStack {
            tabs
            // صفحة الفيلم/المسلسل: تطلع من النص بتلاشي وتكبير خفيف (بدل الانزلاق من الجنب)
            if let it = nav.item {
                DetailsOverlay(item: it)
                    .id(it.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.94)),
                        removal: .opacity.combined(with: .scale(scale: 0.97))))
                    .zIndex(2)
            }
            // (السحب كله داخل PanelHost: إصبعك يتحرك = هي بس اللي تنرسم، مو الأقسام كلها — بدون لاج)
            if panelOn {
                PanelHost(tab: $tab)
                    // تطلع من تحت، وتختفي (إغلاق/رجوع للمباشر) بتصغير خفيف وتلاشي — نفس الأندرويد
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .bottom), removal: .scale(scale: 0.85).combined(with: .opacity)))
                    .zIndex(5)
            }
            if pc.fullscreen { FullscreenPlayer().zIndex(10) }
        }
        .animation(PanelHost.spring, value: pc.watchVod?.id)
        .animation(PanelHost.spring, value: pc.watchLive == nil)
        // لفّيت الجوال أفقي وصفحة التشغيل مفتوحة = ملء الشاشة (زي يوتيوب) — رجّعته عمودي = يطلع من ملء الشاشة
        .onChange(of: vsize) { _, v in
            if v == .compact { landscapeFullscreen() }
            else if pc.fullscreen { pc.autoFullscreen = false; pc.fullscreen = false }
        }
        // وأنت بالعرض: تشغّل فيلم/حلقة/قناة (أو تكبّر المشغّل الصغير) = يفتح بملء الشاشة على طول
        .onChange(of: pc.req?.key) { _, _ in landscapeFullscreen() }
        .onChange(of: pc.mini) { _, _ in landscapeFullscreen() }
    }

    /// بالعرض ما فيه مكان لصفحة التشغيل: المشغّل يفتح بملء الشاشة
    private func landscapeFullscreen() {
        guard vsize == .compact, pc.req != nil, !pc.fullscreen, !pc.mini,
              pc.watchVod != nil || pc.watchLive != nil else { return }
        pc.autoFullscreen = true; pc.fullscreen = true
    }

    @Environment(\.verticalSizeClass) private var vsize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let nav = DetailsNav.shared

    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $tab) {
                Tab(AppSection.home.title, systemImage: AppSection.home.icon, value: AppSection.home) { NavigationStack { HomeView() } }
                Tab(AppSection.live.title, systemImage: AppSection.live.icon, value: AppSection.live) { NavigationStack { LiveView() } }
                Tab(AppSection.movies.title, systemImage: AppSection.movies.icon, value: AppSection.movies) { NavigationStack { VodGridView(series: false) } }
                Tab(AppSection.series.title, systemImage: AppSection.series.icon, value: AppSection.series) { NavigationStack { VodGridView(series: true) } }
                Tab(AppSection.settings.title, systemImage: AppSection.settings.icon, value: AppSection.settings) { NavigationStack { SettingsView() } }
            }
        } else {
            TabView(selection: $tab) {
                ForEach([AppSection.home, .live, .movies, .series, .settings], id: \.self) { s in
                    NavigationStack { s.screen }.tabItem { Label(s.title, systemImage: s.icon) }.tag(s)
                }
            }
        }
    }
}

extension Animation {
    /// "تقليل الحركة" مفعّل: تلاشي قصير بدل النابض/الانزلاق
    static func calm(_ a: Animation) -> Animation { PanelHost.reduceMotion ? .easeInOut(duration: 0.2) : a }
}

// MARK: - طبقة صفحة التشغيل والنافذة العائمة (حالة السحب هنا لحالها)

struct PanelHost: View {
    @Environment(PlayerController.self) private var pc
    @Binding var tab: AppSection
    /// أثناء سحب صفحة التشغيل: وين وصلت (0 صفحة كاملة … 1 نافذة عائمة)
    @State private var dragT: CGFloat?
    /// مكان النافذة العائمة (زاوية) ومخبّية على الحافة؟
    @State private var miniHidden = 0

    /// نابض ناعم: يبدأ بسرعة إصبعك ويهدى بدون ارتداد مزعج
    /// "تقليل الحركة" مفعّل في الجهاز: تلاشي قصير هادي بدل النابض والانزلاق
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    static var spring: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .interpolatingSpring(mass: 1, stiffness: 210, damping: 27) }
    /// نفس منحنى الأندرويد بالضبط: يبدأ بسرعة ويهدى بالتدريج، والمدة حسب المسافة الباقية
    static func ease(_ dist: CGFloat) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .timingCurve(0.2, 0, 0, 1, duration: 0.3 + 0.18 * Double(min(1, abs(dist))))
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
            withAnimation(.easeOut(duration: 0.22)) { pc.mini = false }
        } else {
            pc.autoFullscreen = false
            withAnimation { pc.fullscreen = true }
        }
    }
}

// MARK: - آيباد: قائمة جانبية زجاج

struct IPadShell: View {
    @Environment(PlayerController.self) private var pc
    @State private var sel: AppSection? = .home

    var body: some View {
        ZStack {
            NavigationSplitView {
                List(selection: $sel) {
                    ForEach(AppSection.allCases) { s in Label(s.title, systemImage: s.icon).tag(s) }
                    NavigationLink { SearchView() } label: { Label("بحث", systemImage: "magnifyingglass") }
                }
                .navigationTitle("URROX")
            } detail: {
                NavigationStack { (sel ?? .home).screen }
            }
            if pc.fullscreen { FullscreenPlayer().zIndex(10) }
        }
    }
}

// MARK: - تسجيل الدخول: الاسم ← المستخدم ← المرور ← السيرفر

struct LoginView: View {
    @Environment(AppModel.self) private var model
    var edit: Account? = nil
    @State private var name = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var server = ""
    @State private var busy = false
    @State private var err: String?
    @State private var showPass = false
    /// الخانة اللي تكتب فيها: الصفحة تتمرّر لها فوق الكيبورد، و"التالي" ينقلك للي بعدها
    enum Field: Hashable { case name, user, pass, server }
    @FocusState private var focus: Field?

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("URROX PLAYER").font(focus == nil ? .largeTitle.weight(.bold) : .title2.weight(.bold)).padding(.top, focus == nil ? 40 : 12)
                if focus == nil { Text("أضف حساب Xtream Codes للبدء").foregroundStyle(Theme.muted) }     // وقت الكتابة: مساحة أكثر
                field(String(localized: "الاسم"), String(localized: "أي اسم تبيه (يطلع في الترحيب)"), $name, icon: "person", content: .name)
                    .focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .user }.id(Field.name)
                field(String(localized: "اسم المستخدم"), String(localized: "اسم المستخدم"), $user, ltr: true, icon: "at", content: .username)
                    .focused($focus, equals: .user).submitLabel(.next).onSubmit { focus = .pass }.id(Field.user)
                field(String(localized: "كلمة المرور"), String(localized: "كلمة المرور"), $pass, secure: true, icon: "lock", content: .password)
                    .focused($focus, equals: .pass).submitLabel(.next).onSubmit { focus = .server }.id(Field.pass)
                field(String(localized: "عنوان السيرفر"), String(localized: "http://example.com:8080 أو الصق رابط الاشتراك"), $server, ltr: true, icon: "globe", content: .URL, keyboard: .URL)
                    .focused($focus, equals: .server)
                    .submitLabel(.go)
                    .onSubmit { focus = nil; Task { await submit() } }        // زر "انتقال" في الكيبورد يدخل مباشرة
                    .id(Field.server)
                if let err { Text(err).font(.footnote).foregroundStyle(Theme.red) }
                Button { focus = nil; Task { await submit() } } label: {
                    HStack { if busy { ProgressView() }; Text("دخول").font(.headline) }
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(Color.primary, in: Capsule()).foregroundStyle(Theme.bg)
                }
                .disabled(busy)
                .padding(.top, 6)
                .id("go")
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: focus) { _, f in
            guard let f else { return }
            // آخر خانة: نبيّن زر الدخول تحتها بعد
            Task { try? await Task.sleep(for: .milliseconds(250))
                withAnimation(.easeOut(duration: 0.25)) {
                    if f == .server { proxy.scrollTo("go", anchor: .bottom) } else { proxy.scrollTo(f, anchor: .bottom) }
                } }
        }
        .animation(.easeOut(duration: 0.2), value: focus == nil)
        }
        .onAppear { if let e = edit { name = e.name; user = e.username; pass = e.password; server = e.server } }
    }

    private func field(_ label: String, _ hint: String, _ v: Binding<String>, ltr: Bool = false, secure: Bool = false,
                       icon: String, content: UITextContentType? = nil, keyboard: UIKeyboardType = .default) -> some View {
        // نمط حقول iOS 26/27: كبسولة معبّأة بلون النظام بدون حدود، أيقونة بالبداية، وزر مسح (أو العين لكلمة المرور) بالنهاية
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
                        showPass.toggle(); focus = .pass         // التبديل يبدّل الخانة، نرجّع الكتابة فيها
                    } label: {
                        Image(systemName: showPass ? "eye.slash" : "eye").foregroundStyle(.secondary)
                            .frame(width: 30, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showPass ? String(localized: "إخفاء كلمة المرور") : String(localized: "إظهار كلمة المرور"))
                } else if !v.wrappedValue.isEmpty {
                    Button { v.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                            .frame(width: 30, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "مسح"))
                }
            }
            .environment(\.layoutDirection, ltr || secure ? .leftToRight : AppLang.direction)
            .padding(.leading, 16).padding(.trailing, 10).frame(height: 52)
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
        guard !user.isEmpty, !pass.isEmpty, !server.isEmpty else { err = String(localized: "عبّ كل الخانات"); return }
        busy = true; err = nil
        let a = Account(id: edit?.id ?? UUID().uuidString, name: name.isEmpty ? user : name, server: server, username: user, password: pass)
        do { try await model.addAccount(a) } catch { err = error.localizedDescription }
        busy = false
    }
}

// MARK: - الرئيسية

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @State private var q = ""

    var body: some View {
        Group {
            if !SearchNorm.tokens(q).isEmpty { SearchResults(q: q) }     // البحث في الرئيسية شامل
            else if isPad { home }
            else { HomeDashboard() }                                     // الجوال: كل شي بشاشة وحدة بدون تمرير
        }
        .modifier(TopBar(query: $q, prompt: String(localized: "ابحث في كل شي: قنوات، أفلام، مسلسلات"), home: true,
                         title: isPad ? nil : model.greeting, shuffle: isPad ? nil : { surprise() }))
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
                Text(model.greeting).font(.largeTitle.weight(.bold)).padding(.horizontal, 16).padding(.top, 8)
                if model.loading && model.movies.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                if let e = model.error { Text(e).foregroundStyle(Theme.muted).padding(.horizontal, 16) }

                let cont = model.continueWatching.prefix(15)
                if !cont.isEmpty {
                    SectionHeader(title: String(localized: "متابعة المشاهدة"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) { ForEach(Array(cont)) { h in ContinueCard(h: h) } }.padding(.horizontal, 16)
                    }
                }

                // المفضلة قليلة: نمر عليها هي بدل ما نفحص آلاف القنوات كل مرة تنرسم الصفحة
                let favIds = Set(model.favs.compactMap { $0.hasPrefix("live:") ? String($0.dropFirst(5)) : nil })
                let favCh = favIds.isEmpty ? [] : model.channels.filter { favIds.contains($0.id) }
                if !favCh.isEmpty {
                    SectionHeader(title: String(localized: "القنوات المفضلة"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(favCh) { ch in
                                NavigationLink { LiveView(start: ch) } label: {
                                    Poster(url: ch.icon, radius: 32, contentMode: .fit).frame(width: 64, height: 64).padding(6).background(Theme.surface, in: Circle())
                                }
                                .accessibilityLabel(ch.name)
                            }
                        }.padding(.horizontal, 16)
                    }
                }

                posterRow(String(localized: "أحدث الأفلام"), Array(model.movies.prefix(20)))
                posterRow(String(localized: "أحدث المسلسلات"), Array(model.seriesList.prefix(20)))
                let favV = model.favoriteVods
                posterRow(String(localized: "مفضلتك"), favV)
                if !model.loading && model.error == nil && model.movies.isEmpty && model.seriesList.isEmpty && model.channels.isEmpty {
                    ContentUnavailableView("ما فيه محتوى للحين", systemImage: "play.rectangle",
                                           description: Text("اسحب الصفحة لتحت عشان تحدّث القوائم"))
                        .padding(.top, 40)
                }
            }
            .padding(.bottom, 90)
        }
        .refreshable { await model.loadAll(force: true) }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private func posterRow(_ title: String, _ items: [Vod]) -> some View {
        if !items.isEmpty {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(items) { v in
                        DetailsLink(vod: v) { Poster(url: v.icon).frame(width: 110, height: 162) }
                            .accessibilityLabel(v.name)
                    }
                }.padding(.horizontal, 16)
            }
        }
    }
}

struct ContinueCard: View {
    let h: HistoryItem
    @Environment(AppModel.self) private var model

    var body: some View {
        DetailsLink(vod: HistoryDestination.vod(h), autoplayKey: h.key) {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .bottom) {
                    Poster(url: h.image, radius: 14).frame(width: 170, height: 96)
                    if h.dur > 0 { ProgressLine(value: h.pos / h.dur, height: 4).clipShape(Capsule()).padding(.horizontal, 6).padding(.bottom, 6) }
                }
                .frame(width: 170, height: 96)
                Text(h.title).font(.subheadline).lineLimit(1)
                Text(sub).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(width: 170, alignment: .leading)
            .contentShape(Rectangle())                       // الكرت كله ينضغط
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("يكمل من وين وقفت")
    }

    private var sub: String { h.continueText }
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

// MARK: - الرئيسية (الجوال): كل شي بشاشة وحدة بدون تمرير

struct HomeDashboard: View {
    @Environment(AppModel.self) private var model
    @Environment(Downloads.self) private var dl
    @Environment(\.verticalSizeClass) private var vsize
    @State private var recentKind = 0          // 0 الكل · 1 أفلام · 2 مسلسلات

    var body: some View {
        if vsize == .compact {
            // بالعرض ما تكفي الشاشة: نفس الأقسام مع تمرير
            ScrollView { content(heroHeight: 200).padding(.bottom, 24) }
        } else {
            content(heroHeight: nil)
        }
    }

    private func content(heroHeight: CGFloat?) -> some View {
        let cont = model.continueWatching
        return VStack(alignment: .leading, spacing: 0) {
            if let e = model.error, model.movies.isEmpty {
                Text(e).font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 16).padding(.bottom, 8)
            }
            hero(cont.first)
                .frame(minHeight: 100, maxHeight: heroHeight ?? 300)
                .frame(height: heroHeight)
                .padding(.horizontal, 16)
            if cont.count > 1 {
                label(String(localized: "بعدها تقدر تكمّل"))
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(cont.dropFirst().prefix(3))) { h in miniCard(h) }
                    ForEach(0..<max(0, 3 - (cont.count - 1)), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .padding(.horizontal, 16)
            }
            recentHeader
            recentRow.padding(.horizontal, 16)
            tiles.padding(.horizontal, 16).padding(.top, 12)
        }
        .padding(.bottom, 8)
        .frame(maxHeight: heroHeight == nil ? .infinity : nil, alignment: .top)
        .task { await model.refreshSub() }
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 7)
    }

    // MARK: كمّل من وين وقفت (أو أحدث إضافة لو ما فيه سجل)

    @ViewBuilder private func hero(_ h: HistoryItem?) -> some View {
        if let h {
            DetailsLink(vod: HistoryDestination.vod(h), autoplayKey: h.key) {
                heroCard(image: h.image, kicker: String(localized: "كمّل من وين وقفت"), title: h.title, sub: h.continueText,
                         progress: h.dur > 0 ? h.pos / h.dur : nil)
            }
            .buttonStyle(.plain)
            .accessibilityHint("يكمل من وين وقفت")
        } else if let v = recent.first {
            DetailsLink(vod: v) {
                heroCard(image: v.icon, kicker: String(localized: "أحدث إضافة"), title: v.name,
                         sub: v.isSeries ? String(localized: "مسلسل") : String(localized: "فيلم"), progress: nil)
            }
            .buttonStyle(.plain)
        } else {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface)
                .overlay { if model.loading { ProgressView() } }
        }
    }

    private func heroCard(image: String, kicker: String, title: String, sub: String, progress: Double?) -> some View {
        Poster(url: image, radius: 22)
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kicker).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                        Text(title).font(.headline).lineLimit(1)
                        if !sub.isEmpty { Text(sub).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                        if let progress { ProgressLine(value: progress, height: 3).clipShape(Capsule()).padding(.top, 6) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "play.fill").font(.title3)
                        .foregroundStyle(.black)
                        .frame(width: 48, height: 48)
                        .background(.white, in: Circle())
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(14)
                .background(.black.opacity(0.55))
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement(children: .combine)
    }

    private func miniCard(_ h: HistoryItem) -> some View {
        DetailsLink(vod: HistoryDestination.vod(h), autoplayKey: h.key) {
            VStack(alignment: .leading, spacing: 3) {
                Poster(url: h.image, radius: 10)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        if h.dur > 0 && !h.finished { ProgressLine(value: h.pos / h.dur, height: 3).clipShape(Capsule()).padding(.horizontal, 5).padding(.bottom, 5) }
                    }
                Text(h.title).font(.caption).lineLimit(1)
                Text(h.continueText).font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: مضاف حديثاً

    /// آخر 5 انضافوا للسيرفر (القوائم مرتّبة من الأحدث أصلاً)
    private var recent: [Vod] {
        switch recentKind {
        case 1: return Array(model.movies.prefix(5))
        case 2: return Array(model.seriesList.prefix(5))
        default: return Array((model.movies.prefix(5) + model.seriesList.prefix(5)).sorted { $0.added > $1.added }.prefix(5))
        }
    }

    private var recentHeader: some View {
        HStack {
            Text("مضاف حديثاً").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            HStack(spacing: 4) {
                kindChip(String(localized: "الكل"), 0)
                kindChip(String(localized: "الأفلام"), 1)
                kindChip(String(localized: "المسلسلات"), 2)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 7)
    }

    private func kindChip(_ t: String, _ k: Int) -> some View {
        Button { recentKind = k } label: {
            Text(t).font(.caption2.weight(.medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundStyle(recentKind == k ? Theme.bg : Color.primary)
                .background(recentKind == k ? Color.primary : Theme.surface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(recentKind == k ? .isSelected : [])
    }

    private var recentRow: some View {
        HStack(spacing: 6) {
            ForEach(recent) { v in
                DetailsLink(vod: v) {
                    Poster(url: v.icon, radius: 8)
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .overlay(alignment: .bottomTrailing) {
                            if v.added > 0 {
                                Text(Date(timeIntervalSince1970: TimeInterval(v.added)).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                                    .font(.system(size: 8, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(.black.opacity(0.65), in: Capsule())
                                    .padding(3)
                            }
                        }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(v.name)
            }
            ForEach(0..<max(0, 5 - recent.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
    }

    // MARK: البطاقات

    private var tiles: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                subTile
                tile("square.stack.3d.up", String(localized: "المحتوى"),
                     value: (model.movies.count + model.seriesList.count + model.channels.count).formatted(), unit: String(localized: "عنوان"),
                     detail: String(localized: "\(model.movies.count) فيلم · \(model.seriesList.count) مسلسل · \(model.channels.count) قناة"))
            }
            GridRow {
                Button { model.popupUpdate() } label: {
                    tile("arrow.clockwise", String(localized: "آخر تحديث"),
                         value: model.updating ? String(localized: "يتحدّث…") : (model.lastUpdated?.formatted(.relative(presentation: .named)) ?? "—"),
                         unit: "", detail: newThisWeek > 0 ? String(localized: "+\(newThisWeek) جديد هالأسبوع · اضغط للتحديث") : String(localized: "اضغط للتحديث"),
                         small: true)
                }
                .buttonStyle(.plain)
                NavigationLink { DownloadsView() } label: {
                    tile("arrow.down.circle", String(localized: "المحمّل"), value: done.count.formatted(), unit: String(localized: "جاهزة"),
                         detail: done.isEmpty ? String(localized: "حمّل وشوف بدون إنترنت")
                                              : String(localized: "بدون إنترنت · \(ByteCountFormatter.string(fromByteCount: done.reduce(0) { $0 + max($1.total, $1.received) }, countStyle: .file))"))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var done: [Downloads.Item] { dl.items.filter { $0.status == "done" } }

    /// كم فيلم/مسلسل انضاف آخر 7 أيام
    private var newThisWeek: Int {
        let since = Int(Date().timeIntervalSince1970) - 7 * 86_400
        return model.movies.prefix { $0.added >= since }.count + model.seriesList.prefix { $0.added >= since }.count
    }

    @ViewBuilder private var subTile: some View {
        if let s = model.sub {
            let days = s.exp.map { max(0, Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0) }
            let ok = s.active && (s.exp.map { $0 > .now } ?? true)
            tile("person.text.rectangle", String(localized: "اشتراكك"),
                 value: days.map { $0.formatted() } ?? "∞", unit: days == nil ? String(localized: "بدون انتهاء") : String(localized: "يوم باقي"),
                 detail: (ok ? String(localized: "فعّال") : String(localized: "منتهي")) + (s.maxCons > 0 ? " · " + String(localized: "اتصال \(s.activeCons) من \(s.maxCons)") : ""),
                 tint: !ok ? Color.red : ((days ?? 99) <= 7 ? Color.orange : Color.green))
        } else {
            tile("person.text.rectangle", String(localized: "اشتراكك"), value: "—", unit: "", detail: model.current?.name ?? "")
        }
    }

    private func tile(_ icon: String, _ title: String, value: String, unit: String, detail: String, small: Bool = false, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(Theme.muted).labelStyle(.titleAndIcon).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(small ? .subheadline.weight(.semibold) : .title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                if !unit.isEmpty { Text(unit).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            HStack(spacing: 4) {
                if let tint { Circle().fill(tint).frame(width: 6, height: 6) }
                Text(detail).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
