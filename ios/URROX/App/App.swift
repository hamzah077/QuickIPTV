import SwiftUI
import AVFoundation

@main
struct URROXApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    init() { MPVEngine.recoverFromCrash() }       // MPV طيّح التطبيق المرة اللي فاتت؟ يرجع «تلقائي»

    var body: some Scene {
        WindowGroup {
            AppRoot()
                .modifier(AppearanceMode())
                .environment(model)
                .environment(PlayerController.shared)
                .environment(Downloads.shared)
                .environment(\.layoutDirection, AppLang.direction)       // عربي = يمين لليسار، إنجليزي = يسار لليمين
                .tint(Color.primary)
                .scrollIndicators(.hidden)          // بدون شريط التمرير الرفيع على جنب (بكل الصفحات)
                .task { await Guide.shared.load() }          // دليل البرامج (بالخلفية — يتحدث كل 12 ساعة)
                .task { SyncService.shared.model = model; SyncService.shared.kick(after: 1) }      // المزامنة: أول ما يفتح
        }
        // طلعت من التطبيق: السجل ينحفظ على طول (الحفظ العادي مؤجل ثانية)
        .onChange(of: phase) { _, p in
            if p != .active { model.flushHistory(); SyncService.shared.kick(after: 0) }    // وين وقفت يوصل للأجهزة الثانية
            else { SyncService.shared.model = model; SyncService.shared.kick(after: 0.3) }   // نسحب آخر سجل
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
        return true
    }

    /// التحميلات بالخلفية: النظام يصحي التطبيق لما تخلص
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated { Downloads.shared.bgCompletion = completionHandler }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientationLock
    }
}

enum Orientation {
    /// يلف الشاشة (iOS 16+) ويقفلها على الاتجاه المطلوب
    @MainActor
    static func set(_ mask: UIInterfaceOrientationMask) {
        // أي «افتح اللف لما…» قديم ينلغى: كان ممكن يفتح اللف وسط اللفة الجديدة ويرجعها
        waiter.map(NotificationCenter.default.removeObserver)
        waiter = nil
        AppDelegate.orientationLock = mask
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    /// يقفل الاتجاه بدون ما يلف الشاشة (حركتنا هي اللي تلف الفيديو)
    @MainActor
    static func lock(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.orientationLock = mask
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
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
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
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

#endif
