import SwiftUI
import AVFoundation
import UserNotifications

@main
struct URROXApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase
    /// متى راح للخلفية
    @State private var away: Date?

    init() { MPVEngine.recoverFromCrash() }       // MPV طيّح التطبيق المرة اللي فاتت؟ يرجع «تلقائي»

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(AppearanceMode())
                .environment(model)
                .environment(PlayerController.shared)
                .environment(Downloads.shared)
                .environment(\.layoutDirection, AppLang.direction)       // عربي = يمين لليسار، إنجليزي = يسار لليمين
                .tint(Color.primary)
                .scrollIndicators(.hidden)          // بدون شريط التمرير الرفيع على جنب (بكل الصفحات)
                .alert("مزامنة مباشرة", isPresented: Bindable(SyncService.shared).showIntro) {
                    Button("مزامنة الآن") { SyncService.shared.introSyncNow() }
                    Button("لاحقا", role: .cancel) {}
                } message: {
                    Text("صارت المزامنة مباشرة بين كل أجهزتك: أي حذف أو إضافة أو مشاهدة ينتقل فورا. زامن الآن عشان ينتقل سجل المشاهدة القديم للنظام الجديد.")
                }
                .task { await Guide.shared.load() }          // دليل البرامج (بالخلفية — يتحدث كل 12 ساعة)
                .task { SyncService.shared.model = model; SyncService.shared.startPolling(); SyncService.shared.kick(after: 0.5) }      // المزامنة: أول ما يفتح + مباشرة
        }
        // طلعت من التطبيق: السجل ينحفظ على طول (الحفظ العادي مؤجل ثانية)
        .onChange(of: phase) { _, p in
            SyncService.shared.foreground = (p == .active)
            if p == .background { away = Date() }
            // نص دقيقة وأكثر بالخلفية: السيرفر قفل اتصالاتنا والنظام ما يدري، فأول طلب كان يعلق لين تخلص مهلته
            if p == .active, let t = away { away = nil; if Date().timeIntervalSince(t) > 30 { model.reconnect() } else { model.retryMissing() } }
            // وين وقفت يوصل للأجهزة الثانية (نطلب من النظام ثواني تكفي الطلب — كان التطبيق يتجمد قبل ما يوصل)
            if p != .active { model.flushHistory(); if p == .background { Downloads.shared.background(); SyncService.shared.syncInBackground() } }
            else if p == .active { Downloads.shared.foreground(); model.unlockAccounts(); SyncService.shared.model = model; SyncService.shared.kick(after: 0.3) }   // نسحب آخر سجل
        }
    }
}

/// اتجاه الشاشة: المشغل بملء الشاشة يطلب أفقي، والباقي حر
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// الآيفون: يلف مع الجوال (عمودي وأفقي) — زر التكبير يقلبه أفقي لين تلف الجوال بنفسك
    static var orientationLock: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .phone ? .allButUpsideDown : .all

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // الصوت يكمل بصورة داخل صورة وبالخلفية
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        // تذكير البرامج يطلع والتطبيق مفتوح حتى بعد إعادة فتحه (كان يتعين بس وقت ما تضغط الجرس)
        UNUserNotificationCenter.current().delegate = ForegroundNotifications.shared
        #if DEBUG
        MainActor.assumeIsolated { QAHooks.install(); QAProbe.start() }
        #endif
        return true
    }

    /// التحميلات بالخلفية: النظام يصحي التطبيق لما تخلص
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated { if identifier == "com.urrox.player.downloads" { completionHandler() } else { Downloads.shared.bgCompletion[identifier] = completionHandler } }          // الأولى من النسخ القديمة
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientationLock
    }
}

enum Orientation {
    /// الاتجاه المسموح تغير. الآيفون: المشغل ممكن يكون معروض فوق نافذة، والنظام يسأل اللي فوق
    @MainActor
    private static func refresh(_ root: UIViewController?) {
        root?.setNeedsUpdateOfSupportedInterfaceOrientations()
        guard !isPad else { return }
        var top = root?.presentedViewController
        while let v = top { v.setNeedsUpdateOfSupportedInterfaceOrientations(); top = v.presentedViewController }
    }

    /// يلف الشاشة (iOS 16+) ويقفلها على الاتجاه المطلوب
    @MainActor
    static func set(_ mask: UIInterfaceOrientationMask) {
        // أي «افتح اللف لما…» قديم ينلغى: كان ممكن يفتح اللف وسط اللفة الجديدة ويرجعها
        waiter.map(NotificationCenter.default.removeObserver)
        waiter = nil
        AppDelegate.orientationLock = mask
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        refresh(scene.keyWindow?.rootViewController)
    }

    /// ينتظر لين تخلص لفة النظام فعلا (الاتجاه تغير، والنافذة أخذت مقاسها، وحركة اللف انتهت) — مو مدة ثابتة
    @MainActor
    static func settle(portrait: Bool, cap: Double = 1.2) async {
        let end = Date().addingTimeInterval(cap)
        var calm = 0
        while Date() < end, !Task.isCancelled {
            guard let scene = Screen.scene, let root = scene.keyWindow?.rootViewController else { return }
            let b = scene.keyWindow?.bounds.size ?? .zero
            let there = scene.effectiveGeometry.interfaceOrientation.isPortrait == portrait && (b.height >= b.width) == portrait
            // لقطتين ورا بعض بدون حركة: أول لقطة ممكن تكون قبل ما تبدأ
            calm = there && root.transitionCoordinator == nil ? calm + 1 : 0
            if calm >= 2 { return }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// يقفل الاتجاه بدون ما يلف الشاشة (حركتنا هي اللي تلف الفيديو)
    @MainActor
    static func lock(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.orientationLock = mask
        refresh((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController)
    }

    /// يفتح اللف بس لما الجوال يكون عمودي فعلا (عشان ما يرجع يدخل ملء الشاشة لحاله بعد التصغير)
    @MainActor
    static func unlockWhenPortrait() {
        // بعد زر قلب الشاشة: «اتجاه الجوال» ما ينوثق (يطلع عمودي وهو أفقي) — كان يفتح اللف على طول
        // ويرجع الصفحة أفقي لحظة بعد ما تطلع من الفيلم. نستنى لفة فعلية بدل
        if forced { forced = false; unlockOnTurn(toLandscape: false); return }
        unlockWhen { $0 == .portrait }
    }
    /// المستخدم لف الشاشة بالزر (مو بالجوال) خلال هالتشغيل
    @MainActor static var forced = false

    /// يفتح اللف بس لما الجوال يكون أفقي فعلا (ضغطت تكبير وأنت ماسكه عمودي: يبقى أفقي لين تلفه بنفسك)
    @MainActor
    static func unlockWhenLandscape() { unlockWhen { $0.isLandscape } }

    /// زر قلب الشاشة: يفتح اللف بس لما تلف الجوال بنفسك فعلا (حركة جديدة) لنفس الاتجاه —
    /// ما نصدق «اتجاه الجوال» وقت الضغط: بعد اللف الإجباري يطلع أحيانا بالاتجاه الجديد وهو مو صحيح = كان يرجع
    @MainActor
    static func unlockOnTurn(toLandscape: Bool) {
        unlockWhen(checkNow: false) { toLandscape ? $0.isLandscape : $0 == .portrait }
    }

    @MainActor
    private static func unlockWhen(checkNow: Bool = true, _ ok: @escaping (UIDeviceOrientation) -> Bool) {
        waiter.map(NotificationCenter.default.removeObserver)
        waiter = nil
        if checkNow && ok(UIDevice.current.orientation) { unlock(); return }
        waiter = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard ok(UIDevice.current.orientation) else { return }
                unlock()
                waiter.map(NotificationCenter.default.removeObserver)
                waiter = nil
            }
        }
    }
    @MainActor private static var waiter: NSObjectProtocol?

    @MainActor
    static func unlock() {
        AppDelegate.orientationLock = UIDevice.current.userInterfaceIdiom == .phone ? .allButUpsideDown : .all
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        refresh(scene.keyWindow?.rootViewController)
    }
}

/// البداية: تسجيل الدخول أو التطبيق
/// الكيبورد يختفي لما تضغط أي شي غير خانة الكتابة (الضغطة نفسها تشتغل عادي)
/// آخر مكان لمسته بالشاشة (إحداثيات النافذة = نفس إحداثيات SwiftUI العامة)
enum TouchPoint {
    nonisolated(unsafe) static var last: CGPoint?
    nonisolated(unsafe) static var at = Date.distantPast
    /// مكان آخر لمسة لو كانت قبل شوي (ثانية)
    static var recent: CGPoint? { Date().timeIntervalSince(at) < 1.2 ? last : nil }
}

/// يسكر الكيبورد من أي مكان (فتحت فيلم/حلقة/قناة من البحث = الكيبورد ينزل)
@MainActor enum Keyboard {
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()
    private var installed = Set<ObjectIdentifier>()

    @MainActor func install() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            // نوافذ التطبيق بس — نافذة الكيبورد لا (وإلا كل حرف تكتبه يسكر الكيبورد)
            for w in scene.windows where !installed.contains(ObjectIdentifier(w)) && w.windowLevel == .normal
                && !String(describing: type(of: w)).contains("Keyboard") && !String(describing: type(of: w)).contains("TextEffects") {
                installed.insert(ObjectIdentifier(w))
                let tap = UITapGestureRecognizer(target: self, action: #selector(hide(_:)))
                tap.cancelsTouchesInView = false          // الزر/البطاقة اللي ضغطتها تشتغل عادي
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false            // (الافتراضي يأخر رفع الإصبع — صفحة الملفات حق النظام ما كانت تستجيب للضغط)
                tap.delegate = self
                w.addGestureRecognizer(tap)
            }
        }
    }

    @objc private func hide(_ g: UITapGestureRecognizer) { g.view?.endEditing(true) }

    // ضغطة داخل خانة الكتابة (أو زر المسح اللي فيها) = ما نسكر
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if touch.window !== g.view { return false }        // ضغطة على الكيبورد نفسه = لا
        // صفحات النظام اللي تنعرض داخل التطبيق (اختيار الملفات، المشاركة…) = ما نلمسها أبدا
        if let top = (g.view as? UIWindow)?.rootViewController.flatMap({ vc -> UIViewController? in
            var t = vc; while let p = t.presentedViewController { t = p }; return t
        }), top is UIDocumentPickerViewController || top is UIActivityViewController
            || String(describing: type(of: top)).contains("DocumentPicker") || String(describing: type(of: top)).contains("Remote") {
            return false
        }
        var r = touch.view
        while let cur = r {
            if String(describing: type(of: cur)).contains("Remote") { return false }
            r = cur.superview
        }
        // مكان إصبعك (المشغل يكبر منه) — يتسجل أول ما تلمس، قبل ما ينفذ أي زر
        TouchPoint.last = touch.location(in: g.view); TouchPoint.at = Date()
        var v = touch.view
        while let cur = v {
            if cur is UITextField || cur is UITextView || cur is UISearchBar { return false }
            v = cur.superview
        }
        return true
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uiDemo") { DemoDetailsShell() }
            else if ProcessInfo.processInfo.arguments.contains("-uiDemoPlayer") { DemoPlayerShell() }
            else if DebugFlags.value("-vodURL") != nil { DemoVodShell() }
            else if let t = DebugFlags.value("-trailerDemo") { DemoTrailerShell(id: t) }
            else if let srv = DebugFlags.value("-loginTest") { DemoLoginShell(server: srv) }
            else { realRoot }
            #else
            realRoot
            #endif
        }
    }

    @ViewBuilder private var realRoot: some View {
        Group {
            if model.current == nil {
                LoginView()
            } else if let a = model.needsPassword {
                LoginView(edit: a)          // الحساب موجود وكلمة مروره مو بالجهاز: تكتبها مرة وحدة
            } else if model.updFull {
                UpdateFullView()            // أول دخول: نجهز القوائم بعداد
            } else if isPad {      // الشكل حسب الجهاز (مو حسب العرض): الآيفون الكبير بالعرض يبقى بشكل الآيفون
                IPadShell()                 // آيباد: قائمة جانبية زجاج
            } else {
                PhoneShell()                // آيفون: تبويبات زجاج عائمة
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        // تحديث من الإعدادات: نافذة منبثقة فوق التطبيق
        .overlay { if model.updPopup { UpdatePopup().transition(.opacity) } }
        .animation(.calm(.smooth(duration: 0.4)), value: model.updPopup)
        .animation(.calm(.smooth(duration: 0.45)), value: model.updFull)
        .task(id: model.currentId) { await model.loadAll() }
        .onAppear { KeyboardDismisser.shared.install() }
    }
}


/// المظهر: تلقائي (حسب الجوال — الافتراضي) · فاتح · ليلي — من الإعدادات
struct AppearanceMode: ViewModifier {
    @AppStorage("appearance") private var mode = "auto"
    func body(content: Content) -> some View {
        content.preferredColorScheme(mode == "light" ? .light : mode == "dark" ? .dark : nil)
    }
}


/// لغة التطبيق: العربي (الأساسي) أو الإنجليزي — حسب لغة الجوال أو اختيارك من الإعدادات
enum AppLang {
    static var isArabic: Bool { (Bundle.main.preferredLocalizations.first ?? "ar").hasPrefix("ar") }
    static var direction: LayoutDirection { isArabic ? .rightToLeft : .leftToRight }

    /// "auto" = لغة الجوال، "ar" أو "en" = ثابتة (تتطبق بعد ما تعيد فتح التطبيق)
    static func set(_ code: String) {
        if code == "auto" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
    }
}

/// آيباد؟ (الآيفون الكبير بالعرض يعتبره النظام "عريض" مثل الآيباد — بس نبغاه يبقى بشكل الآيفون)
let isPad = UIDevice.current.userInterfaceIdiom == .pad


#if DEBUG
/// خيارات التجارب على المحاكي: -v NAME (أكثر من وحدة)
/// للمحاكي: يكتب على طول (بدون تخزين مؤقت) عشان ما يضيع لو انقفل التطبيق
func dbg(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

enum DebugFlags {
    static func on(_ name: String) -> Bool {
        let a = ProcessInfo.processInfo.arguments
        return zip(a, a.dropFirst()).contains { $0.0 == "-v" && $0.1 == name }
    }
    static func value(_ key: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        return zip(a, a.dropFirst()).first { $0.0 == key }?.1
    }
}

/// تجربة سرعة التشغيل الحقيقية (نفس طريق زر «تشغيل»): -vodURL <رابط> -vodStart <ثواني> -vodType movie|episode
struct DemoVodShell: View {
    @Environment(PlayerController.self) private var pc
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if pc.fullscreen { FullscreenPlayer().zIndex(10) }
        }
        .task {
            UserDefaults.standard.set("auto", forKey: "enginePref")
            for round in 0..<2 {
                try? await Task.sleep(for: .seconds(2))
                guard let u = URL(string: DebugFlags.value("-vodURL") ?? "") else { return }
                let start = Double(DebugFlags.value("-vodStart") ?? "0") ?? 0
                let type = DebugFlags.value("-vodType") ?? "movie"
                dbg("DEMO round \(round) play")
                pc.play(PlayRequest(url: u, key: "\(type):demo", title: "Demo", sub: "", type: type, start: start))
                pc.inlineFrame = .zero
                pc.appleFull = true
                pc.autoFullscreen = true
                pc.fullscreen = true
                try? await Task.sleep(for: .seconds(18))
                dbg("DEMO round \(round) result: \(PlayerController.lastStart) | \(PlayerController.lastDetail) | failed=\(pc.failed ?? "-")")
                if let log = try? String(contentsOfFile: MPVEngine.logPath, encoding: .utf8) {
                    log.split(separator: "\n").suffix(60).forEach { dbg("MPVLOG \($0)") }
                }
                NotificationCenter.default.post(name: .init("demoExitPlayer"), object: nil)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// تجربة حركة فتح/إغلاق صفحة الفيلم على المحاكي (تشتغل بس مع -uiDemo بنسخة Debug)
struct DemoDetailsShell: View {
    @State private var nav = DetailsNav.shared
    private let rect = CGRect(x: 16, y: 330, width: 112, height: 160)
    private let vod = Vod(id: "1", name: "Supergirl - 4K", icon: "https://picsum.photos/id/1011/500/710",
                          categoryId: "1", ext: "mp4", rating: "8", isSeries: false, added: Int(Date().timeIntervalSince1970))
    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.bg.ignoresSafeArea()
            Poster(url: vod.icon, radius: 12)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .ignoresSafeArea()
            ZStack {
                if let it = nav.item {
                    DetailsOverlay(item: it)
                        .id(it.id)
                        .transition(it.source.map { .asymmetric(insertion: .identity, removal: ZoomFrom.transition($0)) } ?? .opacity)
                }
            }
            .ignoresSafeArea(.container, edges: .vertical)      // فوق وتحت بس (بالعرض: حواف الشاشة تبقى محمية)
            .zIndex(2)
        }
        .task {
            // بيانات تجريبية (بدل السيرفر) عشان كل أقسام الصفحة تبان
            let info: [String: Any] = ["plot": "Jake is an injured Navy SEAL who becomes a mentor for his shy, struggling nephew Marc. Using the principles of his military training, Jake teaches Marc how to be a warrior.",
                "genre": "Drama, Action, Adventure", "releasedate": "2026-02-06", "duration": "01:46:00", "rating": "7.4", "country": "United States",
                "mpaa_rating": "PG-13", "director": "McG", "cast": "Chris Pratt, Jude Hill, Linda Cardellini, Andrew Koji, Nick Offerman",
                "youtube_trailer": "dQw4w9WgXcQ", "video": ["width": 3840, "height": 1608, "codec_name": "hevc"] as [String: Any],
                "audio": ["codec_name": "eac3", "channels": 6, "tags": ["language": "eng"] as [String: Any]] as [String: Any]]
            let k = "movie:\(vod.id)"
            DetailsView.cache[DetailsView.scoped(k)] = (info.str("plot"), "", [:], 1)
            DetailsView.infoCache[DetailsView.scoped(k)] = ("دراما · أكشن", "2026", "1س 46د", "7.4")
            DetailsView.extraCache[DetailsView.scoped(k)] = DetailsExtra(info)
            DetailsView.trailers[DetailsView.scoped(k)] = "dQw4w9WgXcQ"
            try? await Task.sleep(for: .seconds(2.5))
            DetailsNav.open(vod, from: rect)
            for sec in ["", "related", "cast", "about", "info", "langs"] {
                try? await Task.sleep(for: .seconds(1.8))
                if !sec.isEmpty { NotificationCenter.default.post(name: .init("demoScrollDetails"), object: sec) }
            }
            try? await Task.sleep(for: .seconds(1.5))
            NotificationCenter.default.post(name: .init("demoCloseDetails"), object: nil)   // زر الرجوع الحقيقي
        }
    }
}

/// تجربة الدخول (-loginTest 111 -loginUser x -loginPass y): يفحص كل عنوان لحاله (الوقت والرد) ثم الدخول الحقيقي
struct DemoLoginShell: View {
    let server: String
    @State private var lines: [String] = []
    var body: some View {
        ScrollView { VStack(alignment: .leading) { ForEach(lines, id: \.self) { Text($0).font(.caption.monospaced()) } }.padding(.top, 60) }
            .task {
                let u = DebugFlags.value("-loginUser") ?? "test", p = DebugFlags.value("-loginPass") ?? "test"
                let hosts = ServerCodes.resolve(server)
                @MainActor func log(_ s: String) { dbg("DEMO login " + s); lines.append(s) }
                log("hosts=\(hosts.count)")
                for h in hosts {
                    var c = URLComponents(string: "\(h)/player_api.php")!
                    c.queryItems = [URLQueryItem(name: "username", value: u), URLQueryItem(name: "password", value: p)]
                    c.percentEncodedQuery = Xtream.plusSafe(c.percentEncodedQuery)
                    var r = URLRequest(url: c.url!); r.timeoutInterval = 8
                    r.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent")
                    let t0 = Date()
                    do {
                        let (d, resp) = try await URLSession.shared.data(for: r)
                        log("\(h) code=\((resp as? HTTPURLResponse)?.statusCode ?? -1) bytes=\(d.count) t=\(String(format: "%.1f", Date().timeIntervalSince(t0))) body=\(String(decoding: d.prefix(80), as: UTF8.self))")
                    } catch { log("\(h) ERR \((error as NSError).code) \(error.localizedDescription) t=\(String(format: "%.1f", Date().timeIntervalSince(t0)))") }
                }
                let a = Account(id: "t", name: "t", server: hosts.first ?? "", username: u, password: p, alts: hosts.count > 1 ? Array(hosts.dropFirst()) : nil)
                let t0 = Date()
                do { let ui = try await Xtream(a).login(); log("LOGIN OK status=\(ui["status"] ?? "") t=\(String(format: "%.1f", Date().timeIntervalSince(t0)))") }
                catch { log("LOGIN FAIL \(error.localizedDescription) t=\(String(format: "%.1f", Date().timeIntervalSince(t0)))") }
            }
    }
}

/// تجربة تريلر الإعلان (-trailerDemo كود_يوتيوب): بمقاس الإعلان، والبوستر الرمادي يختفي أول ما يبدأ
struct DemoTrailerShell: View {
    let id: String
    @State private var shown = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                Color.black
                ZStack {
                    HeroTrailer(videoID: id, onPlaying: { dbg("DEMO yt playing"); withAnimation(.calm(.smooth(duration: 0.6))) { shown = true } },
                                onEnd: { dbg("DEMO yt ended/failed") }, onHide: { dbg("DEMO yt hide"); shown = false }, cc: HeroCaptions.shared.on)
                    HeroCaptionText(topPadding: 90)
                    Color.gray.opacity(shown ? 0 : 0.35)
                }
                .frame(width: g.size.width, height: g.size.height * 0.74)
                .clipped()
                .task {
                    // -heroCCLate: الترجمة تنشغل بعد ما يبدأ التيزر (زي المستخدم لما يضغط CC)
                    guard DebugFlags.value("-heroCCLate") != nil else { return }
                    try? await Task.sleep(for: .seconds(10))
                    HeroCaptions.shared.on = true; dbg("DEMO cc toggled on late")
                }
            }
            .ignoresSafeArea()
        }
    }
}

/// تجربة حركة صفحة القناة (المباشر) والمشغل بملء الشاشة على المحاكي (-uiDemoPlayer)
struct DemoPlayerShell: View {
    @Environment(PlayerController.self) private var pc
    private let url = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")!
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 12) { ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: 12).fill(Theme.surface).frame(height: 70) } }
                .padding()
            if pc.req != nil && (pc.watchVod != nil || pc.watchLive != nil || pc.mini) {
                PanelHost(tab: .constant(.home))
                    .transition(pc.mini ? .opacity : .slideFromBottom)
                    .zIndex(5)
            }
            if pc.fullscreen { FullscreenPlayer().zIndex(10) }
        }
        .animation(PanelHost.spring, value: pc.watchLive == nil)
        .task {
            let ch = Channel(id: "1", num: 1, name: "Demo", icon: "", categoryId: "1", epgId: "")
            try? await Task.sleep(for: .seconds(2))
            // المباشر: صفحة القناة
            pc.play(PlayRequest(url: url, key: "live:1", title: "Demo", sub: "", type: "live"))
            withAnimation(.calm(.spring(duration: 0.46, bounce: 0))) { pc.watchLive = ch }
            try? await Task.sleep(for: .seconds(3))
            withAnimation(PanelHost.spring) { pc.stop() }
            try? await Task.sleep(for: .seconds(2))
            // المشغل بملء الشاشة (أسلوب Apple TV)
            pc.play(PlayRequest(url: url, key: "live:2", title: "Demo", sub: "", type: "live"))
            pc.inlineFrame = .zero
            pc.appleFull = true
            pc.autoFullscreen = true
            pc.fullscreen = true
            try? await Task.sleep(for: .seconds(3))
            NotificationCenter.default.post(name: .init("demoExitPlayer"), object: nil)
        }
    }
}
#endif
