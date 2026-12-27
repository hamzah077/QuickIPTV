import Foundation
import Network
import Observation
import os
import SwiftUI
import UIKit

/// التحميلات: تكمل بالخلفية (حتى لو قفلت التطبيق)، توقيف/استكمال، والتشغيل من الجهاز بدون إنترنت.
///
/// التطبيق مفتوح: طلب واحد بنفس رؤوس المشغل (User-Agent وRange مفتوح)، ينكتب على الملف مباشرة. يبدأ فورا، وأي رفض أو انقطاع يبان.
/// بالخلفية: الباقي من الملف يستلمه النظام (جلسة خلفية)، ولما يخلص ينضاف على الملف.
/// (قبل: كله من جلسة الخلفية. النظام يعيد المحاولة بصمت لو ما قدر يتصل، فيبقى التحميل ٠٪ للأبد بدون أي رسالة)
@MainActor
@Observable
final class Downloads: NSObject {
    static let shared = Downloads()

    struct Item: Codable, Identifiable, Hashable {
        var key: String
        var title: String
        var sub: String
        var image: String
        var url: String             // الرابط الأصلي
        var file: String = ""       // اسم الملف بالجهاز (بعد ما يخلص)
        var type: String
        var seriesId: String = ""
        var season: Int = 0
        var epNum: Int = 0
        var status: String = "running"      // running | paused | done | failed
        var received: Int64 = 0
        var total: Int64 = 0
        /// ليش فشل (يطلع بالقائمة)
        var why: String? = nil
        /// حساب التحميل (nil = من نسخة قديمة، ينعرف من الرابط)
        var acc: String? = nil
        /// هوية التحميل: «movie:123» بحسابين = فيلمين مختلفين. التحميلات القديمة هويتها المفتاح نفسه (وملفاتها بنفس الاسم)
        var uid: String? = nil
        var id: String { uid ?? key }
        var frac: Double { total > 0 ? Double(received) / Double(total) : 0 }
        /// السيرفر ما يرسل حجم الملف (كثير من سيرفرات IPTV) — النسبة ما تنحسب، نعرض كم نزل بدلها
        var sizeUnknown: Bool { total <= 0 }
        /// النص تحت التحميل: "45٪" لو الحجم معروف، أو "120 ميغابايت" لو مو معروف
        var progressText: String {
            sizeUnknown ? ByteCountFormatter.string(fromByteCount: received, countStyle: .file) : String(localized: "\(Int(frac * 100))٪")
        }
    }

    private(set) var items: [Item] = Downloads.adopt(Persist.load("downloads") ?? [])
    @ObservationIgnored private var lastUI: [String: Date] = [:]

    // MARK: السرعة (صفحة التحميلات بالآيفون): متوسط آخر ١٠ ثواني من اللي وصل فعلا — واحد بس يحمّل بنفس الوقت
    // السيرفر يرسل دفعات بينها ثواني سكوت (والنظام يبلغنا كل كم ثانية): الرقم يبقى طول ما هو يحمّل، ولو سكت فعلا ينزل لين ٠
    private(set) var speed: (key: String, bps: Double)?
    @ObservationIgnored private var speedAt: (key: String, l: [(t: Date, got: Int64)]) = ("", [])
    @ObservationIgnored private var speedTick: Task<Void, Never>?

    private func measure(_ key: String, _ got: Int64) {
        if speedAt.key != key { clearSpeed(); speedAt.key = key }
        if let last = speedAt.l.last, got < last.got { speedAt.l = [] }          // بدأ من جديد: نحسب من هنا والرقم القديم يبقى لين يتحدث
        speedAt.l.append((t: Date(), got: got))
        guard speedTick == nil else { return }
        speedTick = Task { @MainActor [weak self] in
            var seen = Date()
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                let now = Date()
                guard self.byId(self.speedAt.key)?.status == "running" else { self.clearSpeed(); return }
                // التطبيق كان واقف بالخلفية: وقت الوقفة ما ينحسب
                if now.timeIntervalSince(seen) > 5, let last = self.speedAt.l.last { self.speedAt.l = [(t: now, got: last.got)] }
                seen = now
                self.average(now)
            }
        }
    }
    private func average(_ now: Date) {
        // تبقى قراءة وحدة أقدم من النافذة (بداية الحساب)
        while speedAt.l.count > 1, now.timeIntervalSince(speedAt.l[1].t) >= 10 { speedAt.l.removeFirst() }
        guard let a = speedAt.l.first, let z = speedAt.l.last, speedAt.l.count > 1 || speed != nil else { return }          // أول دفعة: ننتظر الثانية بدل «٠»
        let dt = now.timeIntervalSince(a.t)
        if dt >= 0.9 { speed = (key: speedAt.key, bps: Double(z.got - a.got) / dt) }
    }
    private func clearSpeed() { speedTick?.cancel(); speedTick = nil; speedAt = ("", []); if speed != nil { speed = nil } }

    /// «٦٫٢ ميغابايت/ث» للي ينزل الحين بس (nil = واقف أو لسا ما انحسبت)
    func speedText(_ it: Item) -> String? {
        guard it.status == "running", let s = speed, s.key == it.id else { return nil }
        let n = (s.bps / 1_000_000).formatted(.number.precision(.fractionLength(1)))
        return String(localized: "\(n) ميغابايت/ث")
    }
    /// وحدة لكل جلسة خلفية
    @ObservationIgnored var bgCompletion: [String: () -> Void] = [:]

    // MARK: التشخيص (Console / Xcode): أرقام وأكواد بس — ما فيه روابط ولا بيانات دخول
    nonisolated private static let logger = Logger(subsystem: "com.urrox.player", category: "downloads")
    nonisolated fileprivate static func log(_ s: String) {
        logger.notice("\(s, privacy: .public)")
        #if DEBUG
        traceLock.withLock { trace.append(s); if trace.count > 80 { trace.removeFirst() } }
        #endif
    }
    #if DEBUG
    nonisolated private static let traceLock = NSLock()
    nonisolated(unsafe) private static var trace: [String] = []
    nonisolated static func takeTrace() -> String { traceLock.withLock { let t = trace; trace = []; return t.joined(separator: " / ") } }
    #endif

    // MARK: اتصال واحد
    // الاشتراك يسمح باتصال واحد: ما نحمّل وإحنا نشاهد، ولا نحمّل ملفين مع بعض. اللي ينتظر يبدأ لحاله أول ما يفضى الاتصال
    @ObservationIgnored private var watching = false
    /// تنتظر دورها (محفوظة: لو انقفل التطبيق تكمل بالفتحة الجاية بدل ما تبقى متوقفة)
    @ObservationIgnored private var queued: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dlQueued") ?? []) {
        didSet { if queued != oldValue { UserDefaults.standard.set(Array(queued), forKey: "dlQueued") } }
    }
    /// إعادة تلقائية محدودة
    @ObservationIgnored private var retries: [String: Int] = [:]
    /// بين محاولة ومحاولة (محفوظة: لو انقفل التطبيق تكمل بالفتحة الجاية)
    private(set) var retrying: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dlRetry") ?? []) {
        didSet { if retrying != oldValue { UserDefaults.standard.set(Array(retrying), forKey: "dlRetry") } }
    }
    /// وقفت لأن النت مقطوع: تكمل أول ما يرجع
    @ObservationIgnored private var netWait: Set<String> = []
    @ObservationIgnored private var net: NWPathMonitor?
    @ObservationIgnored private var netDown = false
    @ObservationIgnored private var lastSaved = Date.distantPast

    // MARK: شبكة التحميل (الإعدادات ← التحميل عبر)
    /// واي فاي فقط (الافتراضي بالآيفون). يخص التحميل بس: المشاهدة وتحديث القوائم ما يتأثرون
    var wifiOnly: Bool = Downloads.savedWifiOnly {
        didSet {
            guard wifiOnly != oldValue else { return }
            UserDefaults.standard.set(wifiOnly, forKey: "dlWifiOnly")
            networkRuleChanged(wasBlocked: oldValue && wifiUp != true)
        }
    }
    private static var savedWifiOnly: Bool {
        // الآيباد ما عنده هالخيار: يبقى مثل ما كان
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        return UserDefaults.standard.object(forKey: "dlWifiOnly") as? Bool ?? true
    }
    /// فيه طريق للنت بدون بيانات الجوال؟ nil = لسا ما وصل الخبر
    @ObservationIgnored private var wifiUp: Bool?
    @ObservationIgnored private let wifiMonitor = NWPathMonitor(prohibitedInterfaceTypes: [.cellular])
    private var wifiBlocked: Bool { wifiOnly && wifiUp != true }
    /// ينتظر الواي فاي (للأزرار)
    func waitsWifi(_ it: Item) -> Bool { wifiOnly && it.why == Self.wifiText && (it.status == "paused" || it.status == "running") }
    private static var wifiText: String { String(localized: "بانتظار اتصال الواي فاي") }

    private func watchWifi() {
        wifiMonitor.pathUpdateHandler = { p in
            let ok = p.status == .satisfied
            MainActor.assumeIsolated { self.wifiChanged(ok) }
        }
        wifiMonitor.start(queue: .main)
    }
    private func wifiChanged(_ ok: Bool) {
        guard ok != wifiUp else { return }
        wifiUp = ok
        // قبل ما نعرف مهام النظام الشغالة ما نحكم (كنا بنلغيها)
        guard wifiOnly, attached else { return }
        Self.log("wifi \(ok ? "up" : "down") running=\(live.count) queued=\(queued.count)")
        if ok { wifiBack() } else { wifiLost() }
    }
    /// راح الواي فاي: نقفل الاتصال واللي نزل يبقى، والكل ينتظر. (اللي وقفته بيدك ما ينلمس)
    private func wifiLost() {
        for it in items where it.status != "done" {
            let k = it.id
            // عند النظام: طلبه ممنوع من بيانات الجوال، فيوقف لحاله ويكمل لحاله. إلغاؤه يضيع اللي نزله
            if tails[k] != nil { update(k) { $0.why = Self.wifiText } }
            else if active(k) || it.status == "running" || retrying.contains(k) || netWait.contains(k) { halt(k); wait(k, Self.wifiText) }
        }
        refreshWhy()
        if UIApplication.shared.applicationState == .background { handWaitingToSystem() }
    }
    private func wifiBack() {
        for (k, t) in tails { tailSeen[k] = (Date(), t.countOfBytesReceived); update(k) { $0.why = nil } }
        pump(); refreshWhy(); watchTails()
    }
    /// سبب الانتظار الظاهر = السبب الفعلي الحين
    private func refreshWhy() {
        for k in queued { if let w = waitReason(k), byId(k)?.why != w { update(k) { $0.why = w } } }
    }
    /// غيرت الخيار: يتطبق الحين على الشغال واللي ينتظر
    private func networkRuleChanged(wasBlocked: Bool) {
        Self.log("network rule: \(wifiOnly ? "wifi only" : "any")")
        guard attached else { return }
        // الطلب المفتوح مكتوب فيه الخيار القديم وما يتعدل: ينفتح من جديد من آخر بايت (closed ← begin).
        // حتى المباشر: لو بدأ على بيانات الجوال يبقى عليها ولو اتصل الواي فاي بعده
        if wifiOnly || wasBlocked { for k in Set(tails.keys).union(wifiOnly ? Array(streams.keys) : []) { update(k) { $0.why = nil }; halt(k) } }
        if wifiBlocked { wifiLost() } else { pump(); refreshWhy() }
    }
    /// التطبيق بالخلفية والواي فاي مقطوع: أول واحد ينتظر نعطيه للنظام، يبدأه أول ما يرجع الواي فاي حتى والتطبيق واقف
    private func handWaitingToSystem() {
        guard attached, wifiBlocked, !blocked, tails.isEmpty else { return }
        if let k = items.reversed().map(\.id).first(where: { queued.contains($0) }) { resume(k) }
    }

    private var singleConnection: Bool {
        guard let id = AppModel.shared.current?.id, let i = AccountInfo.load(id) else { return true }   // ما نعرف؟ نحتاط
        return i.maxCons <= 1
    }
    /// فيه مشاهدة من السيرفر فعلا؟ (من المشغل نفسه، مو علامة ممكن تعلق)
    private var blocked: Bool {
        guard watching, singleConnection else { return false }
        return PlayerController.shared.req.map { !$0.url.isFileURL } ?? false
    }
    /// ليش ما يبدأ الحين؟ (nil = يبدأ). [system]: الطلب للنظام، وهو ينتظر الواي فاي بنفسه
    private func waitReason(_ key: String, system: Bool = false) -> String? {
        if wifiBlocked, !system { return Self.wifiText }
        if blocked { return String(localized: "يبدأ بعد المشاهدة") }
        if singleConnection, items.contains(where: { $0.id != key && active($0.id) }) || live.keys.contains(where: { $0 != key }) {          // ملف ثاني يحمّل، أو اتصاله لسا ما قفل
            return String(localized: "بالانتظار") }
        return nil
    }

    private func syncGate() { ConnGate.setDownloads(blocked ? live.count : 0) }

    /// المشغل يبدأ (remote) أو يوقف/يشغل ملف من الجهاز (false)
    func playback(remote: Bool) {
        watching = remote
        if remote {
            guard singleConnection else { return }
            for it in items where active(it.id) || it.status == "running" { halt(it.id); wait(it.id, String(localized: "يبدأ بعد المشاهدة")) }
            syncGate()
        } else {
            syncGate()
            guard !queued.isEmpty else { return }
            // ما نكمل فورا: لو رحت لفيلم ثاني خلال ثواني ما نفتح ونقفل
            Task { @MainActor in try? await Task.sleep(for: .seconds(3)); self.pump() }
        }
    }

    private func wait(_ key: String, _ why: String) {
        retrying.remove(key); netWait.remove(key); queued.insert(key); Self.log("\(key) waiting (watching=\(watching) active=\(live.count))")
        update(key) { $0.status = "paused"; $0.why = why }
    }

    /// يشغل اللي ينتظر (الأقدم أول). اتصال واحد = واحد بس
    private func pump() {
        guard attached, !blocked else { return }
        for k in items.reversed().map(\.id) where queued.contains(k) {
            if waitReason(k) != nil { return }
            resume(k)
        }
        queued = queued.filter { byId($0) != nil }; retrying = retrying.filter { byId($0) != nil }
    }

    nonisolated private static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    /// الأفلام المحملة ما تدخل نسخة iCloud الاحتياطية (جيجات، وتنعاد من السيرفر)
    nonisolated private static func skipBackup(_ u: URL) {
        var u = u, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }

    // MARK: الاتصالات

    /// التطبيق مفتوح
    @ObservationIgnored private var streams: [String: URLSessionDataTask] = [:]
    /// عند النظام (بالخلفية)
    @ObservationIgnored private var tails: [String: URLSessionDownloadTask] = [:]
    /// آخر مرة وصل شي من مهمة النظام، وكم وصل
    @ObservationIgnored private var tailSeen: [String: (Date, Int64)] = [:]
    /// اتصالات لسا ما قفلت على الشبكة (حتى الملغية): ما نفتح غيرها لنفس الملف
    @ObservationIgnored private var live: [String: Set<String>] = [:]
    /// يجهز الملف قبل ما يطلب
    @ObservationIgnored private var preparing: Set<String> = []
    /// عرفنا المهام اللي شغالة من قبل ما ينفتح التطبيق
    @ObservationIgnored private var attached = false
    @ObservationIgnored private var bgWait: Task<Void, Never>?
    @ObservationIgnored private var tailWatch: Task<Void, Never>?
    @ObservationIgnored private var bgTime: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private lazy var writer = StreamWriter()
    nonisolated private static let fileQ = DispatchQueue(label: "dl.files", qos: .utility)

    private func active(_ key: String) -> Bool { streams[key] != nil || tails[key] != nil || preparing.contains(key) }

    @ObservationIgnored private lazy var system: URLSession = {
        var c = URLSessionConfiguration.background(withIdentifier: "com.urrox.player.downloads.rest")
        #if DEBUG
        // المحاكي بدون توقيع يرفض جلسات الخلفية (NSURLErrorDomain -1)
        if ProcessInfo.processInfo.arguments.contains("-qaProbe"), !ProcessInfo.processInfo.arguments.contains("-qaBackground") { c = .default }
        #endif
        c.isDiscretionary = false
        c.urlCache = nil
        c.sessionSendsLaunchEvents = true
        c.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    override init() {
        super.init()
        watchWifi()
        // النسخ القديمة: التحميل كله كان عند النظام (وممكن عالق على ٠٪). نلغيه ونبدأه بالطريقة الجديدة
        let old = URLSession(configuration: .background(withIdentifier: "com.urrox.player.downloads"))
        old.getAllTasks { all in all.forEach { $0.cancel() }; old.invalidateAndCancel(); if !all.isEmpty { Self.log("old session: cancelled \(all.count)") } }
        system.getAllTasks { all in
            Task { @MainActor in
                for t in all {
                    guard let (k, _) = Self.taskID(t.taskDescription), let dt = t as? URLSessionDownloadTask, t.state != .completed, t.state != .canceling else { continue }
                    guard self.byId(k)?.status == "running", self.tails[k] == nil else { if self.tails[k] !== dt { dt.cancel() }; continue }
                    // من إصدار سابق (يسمح ببيانات الجوال) والخيار واي فاي فقط: نقفله ويبدأ من جديد بالمنع
                    if self.wifiOnly, dt.originalRequest?.allowsCellularAccess != false { self.live[k, default: []].insert("b\(dt.taskIdentifier)"); dt.cancel(); continue }
                    self.tails[k] = dt; self.tailSeen[k] = (Date(), dt.countOfBytesReceived); self.live[k, default: []].insert("b\(dt.taskIdentifier)")
                }
                self.attached = true
                // سبب محفوظ من قبل («بانتظار الواي فاي») واللي شغال ما عاد ينتظر
                if self.wifiOnly { if self.wifiUp == false { self.wifiLost() } else if self.wifiUp == true { for k in self.tails.keys { self.update(k) { $0.why = nil } } } }
                Self.log("ready: system tasks=\(self.tails.count) running=\(self.items.filter { $0.status == "running" }.count) queued=\(self.queued.count)")
                // انقطع بنصه والتطبيق مقفل: يكمل من اللي على الجهاز (كان يبقى يدور على ٠٪)
                for it in self.items where it.status == "running" && !self.active(it.id) { self.begin(it.id) }
                // كان ينتظر إعادة المحاولة وانقفل التطبيق: كان يبقى «متوقف» للأبد
                for k in self.retrying where self.byId(k)?.status == "paused" { self.resume(k) }
                self.pump(); self.watchTails()
            }
        }
    }

    private func save() { Persist.save("downloads", items) }

    /// تحميل هالعمل بالحساب الحالي
    func item(_ key: String) -> Item? {
        items.first { $0.key == key && mine($0) }
    }
    /// بهوية التحميل نفسها (كل الأوامر والمهام تستخدمها)
    private func byId(_ id: String) -> Item? { items.first { $0.id == id } }
    /// من حساب ثاني؟ (نفس رقم الفيلم عند مزود ثاني = فيلم ثاني: كان يشتغل بداله وزر التحميل يطلع «محمل»)
    func mine(_ it: Item) -> Bool {
        guard let me = AppModel.shared.current else { return true }
        guard let a = it.acc else { return true }          // قديم وما عرفنا حسابه: مثل قبل
        if a == me.id { return true }
        // حسابه انحذف وانضاف من جديد (رقم جديد): نفس السيرفر = له
        return !AppModel.shared.accounts.contains { $0.id == a } && Self.host(it.url).map { h in me.servers.contains { Self.host($0) == h } } == true
    }
    nonisolated private static func host(_ u: String) -> String? { URL(string: u)?.host?.lowercased() }
    /// أول فتحة بعد التحديث: نعرف حساب التحميلات القديمة من الرابط المحفوظ (/urrox-acc:الرقم/)
    private static func adopt(_ l: [Item]) -> [Item] {
        l.map { var i = $0
            if i.acc == nil, let r = i.url.range(of: #"(?<=/urrox-acc:)[^/]+"#, options: .regularExpression) { i.acc = String(i.url[r]) }
            return i }
    }
    /// رابط السيرفر الحقيقي. حسابه انحذف؟ بيانات الحساب الحالي ما تروح إلا لو السيرفر سيرفره
    private func link(_ it: Item) -> String {
        LinkMask.show(it.url, AppModel.shared.accounts, fallback: mine(it) ? AppModel.shared.current : nil)
    }

    /// الملف بالجهاز لو التحميل خلص
    func localURL(_ key: String) -> URL? { item(key).flatMap { file($0) } }
    func file(_ it: Item) -> URL? {
        guard it.status == "done", !it.file.isEmpty else { return nil }
        let u = Self.dir.appendingPathComponent(it.file)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    // MARK: أوامر المستخدم

    func start(_ r: PlayRequest) {
        if let it = item(r.key) {
            // فشل قبل: يكمل على اللي نزل (وبالرابط الجديد)، مو من الصفر
            if it.status == "failed" { retries[it.id] = nil; update(it.id) { $0.url = LinkMask.hide(r.url.absoluteString, AppModel.shared.accounts) } }
            if it.status == "failed" || it.status == "paused" { resume(it.id) }
            // «محمل» والملف مو موجود (انمسح من برا): من جديد بدل ما يبقى الزر ما يسوي شي
            else if it.status == "done", file(it) == nil { update(it.id) { $0.status = "failed"; $0.file = ""; $0.received = 0; $0.total = 0 }; resume(it.id) }
            return
        }
        let acc = AppModel.shared.current?.id, uid = acc.map { "\(r.key)@\($0.prefix(8))" } ?? r.key
        Self.log("\(uid) start")
        Self.dropParts(uid); try? FileManager.default.removeItem(at: Self.oldResume(uid))
        retries[uid] = nil
        // الرابط ينحفظ بدون اسم المستخدم وكلمة المرور
        items.insert(Item(key: r.key, title: r.title, sub: r.sub, image: r.image, url: LinkMask.hide(r.url.absoluteString, AppModel.shared.accounts), type: r.type,
                          seriesId: r.seriesId, season: r.season, epNum: r.epNum, acc: acc, uid: uid), at: 0)
        save()
        begin(uid)
    }

    // [key] بالأوامر = هوية التحميل (Item.id)
    func resume(_ key: String) {
        guard let it = byId(key), it.status != "done", !active(key) else { return }          // شغال أصلا؟ ما نفتح طلب ثاني
        Self.log("\(key) resume from \(it.received)")
        queued.remove(key); netWait.remove(key); retrying.remove(key)
        try? FileManager.default.removeItem(at: Self.oldResume(key))
        update(key) { $0.status = "running"; $0.why = nil }
        begin(key)
    }

    func pause(_ key: String) {
        guard let it = byId(key), it.status == "running" || active(key) || retrying.contains(key) || queued.contains(key) else { return }
        Self.log("\(key) pause")
        retries[key] = nil; queued.remove(key); netWait.remove(key); retrying.remove(key)
        halt(key)
        update(key) { $0.status = "paused"; $0.why = nil }
        pump()
    }

    func remove(_ key: String) {
        Self.log("\(key) remove")
        queued.remove(key); netWait.remove(key); retries[key] = nil; retrying.remove(key)
        halt(key); Self.dropParts(key)
        if let it = byId(key), !it.file.isEmpty { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(it.file)) }
        try? FileManager.default.removeItem(at: Self.oldResume(key))
        items.removeAll { $0.id == key }
        save()
        pump()
    }

    /// يقفل اتصال الملف (اللي نزل يبقى على الجهاز)
    private func halt(_ key: String) {
        let a = streams[key], b = tails[key]
        streams[key] = nil; tails[key] = nil; tailSeen[key] = nil
        a?.cancel(); b?.cancel()
        if speedAt.key == key { clearSpeed() }
    }

    private func update(_ key: String, _ f: (inout Item) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == key }) else { return }
        f(&items[i])
        save()
    }

    // MARK: الملفات

    /// أقل من ٥٠٠ ميقا فاضية: ما نبدأ (التحميل يفشل بآخره والجهاز يمتلي)
    nonisolated private static func hasSpace(for need: Int64 = 0) -> Bool {
        let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 else { return true }
        return n > need + 500 * 1024 * 1024
    }
    nonisolated private static func safe(_ key: String) -> String { key.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_") }
    /// ملف استكمال النظام من النسخ القديمة (فيه الرابط الكامل): يتنظف
    nonisolated private static func oldResume(_ key: String) -> URL { dir.appendingPathComponent(safe(key) + ".resume") }
    nonisolated private static func partFile(_ key: String) -> URL { dir.appendingPathComponent(safe(key) + ".part") }
    /// اللي نزله النظام بالخلفية، والرقم = مكانه بالملف
    nonisolated private static func tailFile(_ key: String, _ from: Int64) -> URL { dir.appendingPathComponent("\(safe(key)).seg\(from)") }
    nonisolated private static func size(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
    nonisolated private static func partNames(_ key: String) -> [String] {
        let pre = safe(key)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0 == pre + ".part" || $0.hasPrefix(pre + ".seg") }
    }
    nonisolated private static func dropParts(_ key: String) { fileQ.async { for f in partNames(key) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) } } }
    nonisolated private static func taskID(_ d: String?) -> (String, Int64)? {
        guard let d, let h = d.lastIndex(of: "#"), let i = Int64(d[d.index(after: h)...]) else { return nil }
        return (String(d[..<h]), i)
    }

    /// يجهز الملف ويضيف اللي نزل بالخلفية. يرجع الموجود. (انقفل التطبيق بنص الإضافة؟ نقص الزايد ونعيدها — ما تنحذف إلا بعد ما تنضاف)
    nonisolated private static func merge(_ key: String) throws -> Int64 {
        let p = partFile(key), fm = FileManager.default, pre = safe(key) + ".seg"
        for name in partNames(key).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where name.hasPrefix(pre) {
            let t = dir.appendingPathComponent(name)
            guard let from = Int64(name.dropFirst(pre.count)), from <= size(p) else { try? fm.removeItem(at: t); continue }
            if from == 0 { try? fm.removeItem(at: p); try fm.moveItem(at: t, to: p); continue }
            let out = try FileHandle(forWritingTo: p), f = try FileHandle(forReadingFrom: t); defer { try? out.close(); try? f.close() }
            try out.truncate(atOffset: UInt64(from)); try out.seekToEnd()
            while let d = try autoreleasepool(invoking: { try f.read(upToCount: 4 << 20) }), !d.isEmpty { try out.write(contentsOf: d) }
            try out.synchronize(); try? fm.removeItem(at: t)
        }
        if !fm.fileExists(atPath: p.path) {
            guard fm.createFile(atPath: p.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            skipBackup(p)
        }
        return size(p)
    }

    // MARK: التحميل

    private func begin(_ key: String) {
        guard attached, let it = byId(key), it.status == "running", live[key] == nil, !active(key) else { return }
        if let why = waitReason(key, system: UIApplication.shared.applicationState == .background) { wait(key, why); return }
        guard Self.hasSpace(for: max(0, it.total - it.received)) else { fail(key, String(localized: "المساحة بالجهاز لا تكفي")); return }
        let link = self.link(it)
        // بيانات الحساب لسا ما جهزت (الجوال توه انفتح ومقفل): نعيد بدل ما نحكم عليه بالفشل
        if link.contains("urrox-acc:") { Self.log("\(key) account not ready"); retry(key, String(localized: "رابط التحميل غير صالح"), max: 4); return }
        guard let u = URL(string: link), u.host != nil, u.scheme?.hasPrefix("http") == true else {
            Self.log("\(key) bad link"); fail(key, String(localized: "رابط التحميل غير صالح")); return
        }
        preparing.insert(key)
        let single = singleConnection
        Task { @MainActor in
            // المشغل توه مقفل: السيرفر لازم يشوف اتصاله انقفل قبل ما نفتح ثاني (وإلا يرفض)
            let t0 = Date(); while single, !ConnGate.quiet, Date().timeIntervalSince(t0) < 8 { try? await Task.sleep(for: .milliseconds(100)) }
            let r: Result<Int64, Error> = await withCheckedContinuation { c in Self.fileQ.async { c.resume(returning: Result { try Self.merge(key) }) } }
            self.preparing.remove(key)
            guard let it = self.byId(key) else { Self.dropParts(key); self.pump(); return }
            guard it.status == "running" else { self.pump(); return }          // وقفته قبل ما يجهز
            let back = UIApplication.shared.applicationState == .background
            if let why = self.waitReason(key, system: back) { self.wait(key, why); return }          // بدأت المشاهدة أو راح الواي فاي بهاللحظة
            guard case .success(let have) = r else { Self.log("\(key) file error"); self.fail(key, String(localized: "تعذر حفظ الملف")); return }
            self.update(key) { $0.received = have }
            if it.total > 0, have == it.total { self.complete(key); return }
            if it.total > 0, have > it.total { self.restart(key); return }
            var q = URLRequest(url: u)          // نفس رؤوس المشغل بالضبط
            q.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent"); q.setValue("identity", forHTTPHeaderField: "Accept-Encoding"); q.setValue("bytes=\(have)-", forHTTPHeaderField: "Range")
            q.allowsCellularAccess = !self.wifiOnly          // المنع بالطلب نفسه: يمشي حتى والتطبيق واقف والنظام هو اللي يحمّل
            Self.log("\(key) request from=\(have) total=\(it.total) \(back ? "system" : "direct") waited=\(Int(Date().timeIntervalSince(t0) * 1000))ms")
            if back {
                let t = self.system.downloadTask(with: q); t.taskDescription = "\(key)#\(have)"
                self.tails[key] = t; self.tailSeen[key] = (Date(), 0); self.live[key, default: []].insert("b\(t.taskIdentifier)"); t.resume()
                if self.wifiBlocked { self.update(key) { $0.why = Self.wifiText } }
                self.endBgTime()
            } else {
                let t = self.writer.open(q, key: key, file: Self.partFile(key), from: have, total: it.total)
                self.streams[key] = t; self.live[key, default: []].insert("f\(t.taskIdentifier)"); t.resume()
            }
            self.syncGate()
        }
    }

    /// الملف على السيرفر تغير، أو اللي عندنا ما يركب عليه: من أول
    private func restart(_ key: String) {
        Self.log("\(key) restart from zero")
        halt(key); Self.dropParts(key)
        update(key) { $0.received = 0; $0.total = 0 }
        retry(key, String(localized: "الملف وصل ناقصا"), max: 2)
    }

    private func complete(_ key: String) {
        guard let it = byId(key) else { return }
        guard let m = Self.moveFile(Self.partFile(key), key: key, url: it.url), m.1 > 0 else { fail(key, String(localized: "تعذر حفظ الملف")); return }
        Self.log("\(key) done \(m.1)")
        retries[key] = nil
        update(key) { $0.status = "done"; $0.file = m.0; $0.received = m.1; $0.total = m.1; $0.why = nil }
        pump()
    }

    private func fail(_ key: String, _ why: String) {
        Self.log("\(key) failed")
        retrying.remove(key)
        halt(key); update(key) { $0.status = "failed"; $0.why = why }
        pump()
    }

    /// نعيد لحالنا بعدد محدود وتأخير يزيد، وسبب التوقف ظاهر. بعدها يوقف برسالة وزر إعادة
    private func retry(_ key: String, _ why: String, max: Int) {
        guard byId(key)?.status == "running" else { return }
        if wifiBlocked { wait(key, Self.wifiText); return }          // مو عطل: ما فيه واي فاي
        let n = retries[key] ?? 0
        guard n < max else { retries[key] = nil; fail(key, why); return }
        retries[key] = n + 1; retrying.insert(key)
        update(key) { $0.status = "paused"; $0.why = why }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds([2, 5, 15, 30, 60][min(n, 4)]))
            guard self.byId(key)?.status == "paused", !self.active(key), self.retries[key] == n + 1, !self.queued.contains(key) else { return }
            self.resume(key)
        }
        pump()
    }

    fileprivate func progress(_ key: String, _ got: Int64, _ total: Int64) {
        guard streams[key] != nil || tails[key] != nil else { return }
        if let l = lastUI[key], Date().timeIntervalSince(l) < 0.5, got > 0 { return }       // ما نحدث الواجهة أكثر من مرتين بالثانية
        guard let i = items.firstIndex(where: { $0.id == key }) else { return }
        if got > items[i].received { retries[key] = nil; if items[i].why != nil { items[i].why = nil } }          // ينزل = ما عاد ينتظر
        lastUI[key] = Date()
        items[i].received = got
        if !isPad { measure(key, got) }
        if total != 0, items[i].total != total {          // الحجم أول ما نعرفه (-1 = السيرفر ما يرسله)
            items[i].total = total; save()
            // الباقي أكبر من المساحة: نوقف الحين مو بعد ما يمتلي الجهاز
            if total > got, !Self.hasSpace(for: total - got) { fail(key, String(localized: "المساحة بالجهاز لا تكفي")); return }
        }
        // التقدم ينحفظ كل ١٠ ثواني (كان يضيع لو انقفل التطبيق)
        if Date().timeIntervalSince(lastSaved) > 10 { lastSaved = Date(); save() }
    }

    /// اتصال قفل فعلا على الشبكة
    private func closed(_ key: String, _ id: String) {
        live[key]?.remove(id)
        if live[key]?.isEmpty == true { live[key] = nil }
        syncGate()
        // قفل القديم ولسا المفروض يحمّل (استكمال سريع، أو تسليم بين التطبيق والنظام): الحين نفتح الجديد، مو معه
        if live[key] == nil, byId(key)?.status == "running", !active(key) { begin(key) }
        pump()          // اللي ينتظر هذا الاتصال
    }

    /// كيف انتهى الاتصال المباشر (والملف مقفول على القرص)
    fileprivate func streamClosed(_ key: String, _ t: URLSessionTask, _ e: StreamWriter.End) {
        let mine = streams[key]?.taskIdentifier == t.taskIdentifier
        Self.log("\(key) closed http=\(e.code) got=\(e.got - e.from) total=\(e.total) err=\(e.error.map { "\($0.domain) \($0.code)" } ?? "-")\(mine ? "" : " (cancelled)")")
        defer { closed(key, "f\(t.taskIdentifier)"); endBgTime() }
        guard mine else {
            if byId(key) == nil { Self.dropParts(key) } else if byId(key)?.status == "paused" { update(key) { $0.received = e.got } }
            return
        }
        streams[key] = nil
        update(key) { if e.code == 200 || e.code == 206 { $0.received = e.got; $0.total = e.total } }
        switch e.kind {
        case .refused:
            if e.code == 416 { restart(key); return }
            // حد الاتصالات أو ضغط على السيرفر يرجع لحاله؛ الملف غير موجود ما يرجع
            retry(key, String(localized: "رفض الخادم التحميل (\(e.code))"), max: e.code == 404 || e.code == 410 ? 0 : 3)
        case .notVideo: retry(key, String(localized: "الخادم ما أرسل ملف فيديو"), max: 2)
        case .changed: restart(key)
        case .file: fail(key, e.error.map(Self.isFull) == true ? String(localized: "المساحة بالجهاز لا تكفي") : String(localized: "تعذر حفظ الملف"))
        case .network:
            // النظام رفض لأن المتاح بيانات الجوال بس (ممكن قبل ما يوصل خبر الشبكة، أو مع VPN): ننتظر التغيير الجاي
            if wifiOnly, e.error?.code == NSURLErrorDataNotAllowed { wifiUp = false; wait(key, Self.wifiText); return }
            waitForNet(key, e.error)
            retry(key, e.error?.code == NSURLErrorTimedOut ? String(localized: "الخادم ما يرد") : String(localized: "انقطع الاتصال"), max: 5)
        case .end:
            if e.total <= 0 ? e.got > 0 : e.got >= e.total { complete(key) }
            // السيرفر يعطي الملف قطع: نكمل اللي بعدها على طول
            else if e.got > e.from { Self.log("\(key) continues at \(e.got)") }
            else { retry(key, String(localized: "انقطع الاتصال"), max: 5) }
        }
    }

    /// النت مقطوع: أول ما يرجع نكمل بدون ما ننتظر دور المحاولة
    private func waitForNet(_ key: String, _ e: NSError?) {
        guard e?.code == NSURLErrorNotConnectedToInternet || e?.code == NSURLErrorDataNotAllowed || e?.code == NSURLErrorNetworkConnectionLost || e?.code == NSURLErrorTimedOut else { return }
        netWait.insert(key)
        guard net == nil else { return }
        let m = NWPathMonitor(); net = m
        m.pathUpdateHandler = { p in
            let ok = p.status == .satisfied
            MainActor.assumeIsolated {
                if !ok { self.netDown = true; return }
                guard self.netDown else { return }; self.netDown = false
                Self.log("network is back: \(self.netWait.count)")
                let l = self.netWait; self.netWait = []
                for k in l where self.byId(k)?.status == "paused" || self.byId(k)?.status == "failed" { self.retries[k] = nil; self.resume(k) }
            }
        }
        m.start(queue: .main)
    }

    nonisolated fileprivate static func isFull(_ e: NSError) -> Bool { (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC)) || (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError) || (e.domain == NSURLErrorDomain && e.code == NSURLErrorCannotWriteToFile) }

    // MARK: الخلفية

    /// التطبيق راح للخلفية أو انقفلت الشاشة: نكمل على نفس الاتصال ثواني (يمكن يرجع بسرعة)، وبعدها نسلم الباقي للنظام
    func background() {
        handWaitingToSystem()
        guard !streams.isEmpty || !preparing.isEmpty, bgTime == .invalid else { return }
        bgTime = UIApplication.shared.beginBackgroundTask(withName: "dl") { MainActor.assumeIsolated { self.handOff(); self.endBgTime(force: true) } }
        bgWait = Task { @MainActor in try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { self.handOff() } }
    }
    private func handOff() {
        for k in Array(streams.keys) { Self.log("\(k) hand over to system"); let t = streams[k]; streams[k] = nil; t?.cancel() }          // يقفل ثم يبدأ عند النظام (closed)
    }
    private func endBgTime(force: Bool = false) {
        guard bgTime != .invalid, force || streams.isEmpty else { return }
        let id = bgTime; bgTime = .invalid
        // نعطي النظام لحظة يستلم المهمة الجديدة
        if force { UIApplication.shared.endBackgroundTask(id) } else { Task { @MainActor in try? await Task.sleep(for: .seconds(3)); UIApplication.shared.endBackgroundTask(id) } }
    }
    func foreground() {
        bgWait?.cancel(); bgWait = nil; endBgTime(force: true)
        let ok = wifiMonitor.currentPath.status == .satisfied; if wifiUp != nil { wifiChanged(ok) }          // تبدلت الشبكة وإحنا واقفين
        // كنا موقوفين بالخلفية وما وصلنا خبر من النظام: نبدأ العد من الحين، مو من وقت ما رحنا
        for (k, t) in tails { tailSeen[k] = (Date(), t.countOfBytesReceived) }
        watchTails()
        // «يحمّل» وما فيه أي اتصال (انتهت مهلة الخلفية وإحنا بنص التسليم): يبدأ من جديد
        if attached { for it in items where it.status == "running" && !active(it.id) && live[it.id] == nil { begin(it.id) } }
        pump()
    }

    /// مهمة النظام والتطبيق مفتوح: لو ما نزلت شي يذكر، أو سكتت ٢٠ ثانية، نرجعها لاتصالنا المباشر (النظام يعيد المحاولة بصمت وما يقول)
    private func watchTails() {
        guard !tails.isEmpty, !wifiBlocked, UIApplication.shared.applicationState != .background else { return }          // ينتظر الواي فاي = مو عالق
        for (k, t) in tails {
            let got = t.countOfBytesReceived, seen = tailSeen[k] ?? (Date(), 0)
            if got > seen.1 { tailSeen[k] = (Date(), got) }
            let quiet = Date().timeIntervalSince(tailSeen[k]?.0 ?? Date())
            // تتحرك = نخليها (كنا نلغي أي شي أقل من ١٦ ميقا ونرمي اللي نزل). ساكتة ٢٠ ثانية وإحنا نشوف = عالقة
            guard quiet > 20 else { continue }
            Self.log("\(k) back from system got=\(got) quiet=\(Int(quiet))s")
            tails[k] = nil; tailSeen[k] = nil; t.cancel()
        }
        tailWatch?.cancel()          // مراقب واحد (كل رجوع للتطبيق كان يضيف واحد)
        guard !tails.isEmpty else { return }
        tailWatch = Task { @MainActor in try? await Task.sleep(for: .seconds(10)); if !Task.isCancelled { self.watchTails() } }
    }

    nonisolated fileprivate static func moveFile(_ tmp: URL, key: String, url: String) -> (String, Int64)? {
        var ext = (URL(string: url)?.pathExtension ?? "").lowercased()
        if ext.isEmpty || ext.count > 5 { ext = "mp4" }
        let name = safe(key) + "." + ext
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { return nil }
        skipBackup(dest)
        return (name, size(dest))
    }

    #if DEBUG
    /// للاختبار: كأن الواي فاي راح أو رجع
    func qaWifi(_ up: Bool) { wifiMonitor.pathUpdateHandler = nil; wifiChanged(up) }
    func partSize(_ key: String) -> Int64 { Self.size(Self.partFile(key)) }
    #endif
}

/// مهمة النظام (الباقي من الملف بالخلفية)
extension Downloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        guard let (k, from) = Downloads.taskID(t.taskDescription) else { return }
        let whole = (t.response as? HTTPURLResponse)?.statusCode == 200
        MainActor.assumeIsolated { self.tailSeen[k] = (Date(), w); self.progress(k, (whole ? 0 : from) + w, 0) }
    }

    /// الملف لازم ينتقل قبل ما ترجع الدالة
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        guard let (k, asked) = Downloads.taskID(t.taskDescription) else { return }
        let h = t.response as? HTTPURLResponse, code = h?.statusCode ?? 0, id = t.taskIdentifier
        MainActor.assumeIsolated {
            if self.tails[k]?.taskIdentifier == id { self.tails[k] = nil; self.tailSeen[k] = nil }
            guard let it = self.byId(k), it.status != "done" else { return }
            let r = StreamWriter.read(h, from: asked, total: it.total), got = Downloads.size(loc)
            Downloads.log("\(k) system finished http=\(code) from=\(asked) got=\(got) total=\(r.total)")
            guard r.kind == .end else {
                if r.kind == .refused, code != 416 { self.retry(k, String(localized: "رفض الخادم التحميل (\(code))"), max: 3) } else { self.restart(k) }
                return
            }
            let d = Downloads.tailFile(k, r.from); try? FileManager.default.removeItem(at: d)
            guard (try? FileManager.default.moveItem(at: loc, to: d)) != nil else { self.fail(k, String(localized: "تعذر حفظ الملف")); return }
            Downloads.skipBackup(d)
            // الحجم: من السيرفر، ولو ما يرسله فاللي وصل هو الملف كله
            self.update(k) { $0.total = r.total > 0 ? r.total : r.from + got }
        }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let (k, _) = Downloads.taskID(t.taskDescription) else { return }
        let id = t.taskIdentifier, e = error.map { $0 as NSError }
        MainActor.assumeIsolated {
            if let e, self.tails[k]?.taskIdentifier == id {
                Downloads.log("\(k) system error \(e.domain) \(e.code)")
                self.tails[k] = nil; self.tailSeen[k] = nil
                if Downloads.isFull(e) { self.fail(k, String(localized: "المساحة بالجهاز لا تكفي")) } else { self.waitForNet(k, e); self.retry(k, String(localized: "انقطع الاتصال"), max: 5) }
            }
            self.closed(k, "b\(id)")
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        let id = s.configuration.identifier ?? ""
        // بعد ما ينضاف آخر جزء (ما نخلي النظام يوقفنا بنصه)
        Task { @MainActor in
            for _ in 0..<100 where !self.preparing.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            self.bgCompletion.removeValue(forKey: id)?()
        }
    }
}

/// يكتب الاتصال على الملف مباشرة (على طابوره، مو على الواجهة)
private final class StreamWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Kind { case end, refused, notVideo, changed, file, network }
    struct End { var kind: Kind, code: Int, from: Int64, got: Int64, total: Int64, error: NSError? }
    private struct Job { let key: String, file: URL, asked: Int64; var from: Int64, total: Int64, got: Int64; var out: FileHandle?; var code = 0; var bad: Kind?; var err: NSError?; var told = Date.distantPast; let t0 = Date(); var first = true }

    private let q: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .utility; return q }()
    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false          // ما فيه نت؟ يبان على طول بدل ما ينتظر بصمت
        c.timeoutIntervalForRequest = 30          // ٣٠ ثانية بدون أي بايت = خطأ ظاهر
        c.timeoutIntervalForResource = 7 * 86400
        return URLSession(configuration: c, delegate: self, delegateQueue: q)
    }()

    func open(_ r: URLRequest, key: String, file: URL, from: Int64, total: Int64) -> URLSessionDataTask {
        let t = session.dataTask(with: r)
        lock.withLock { jobs[t.taskIdentifier] = Job(key: key, file: file, asked: from, from: from, total: total, got: from) }
        return t
    }

    /// يفهم الرد: من وين يبدأ وكم الحجم كامل (-1 = السيرفر ما يقول)
    static func read(_ h: HTTPURLResponse?, from: Int64, total: Int64) -> (kind: Kind, from: Int64, total: Int64) {
        guard let h else { return (.network, from, total) }
        let mime = (h.mimeType ?? "").lowercased()
        if h.statusCode == 200 || h.statusCode == 206, mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml") { return (.notVideo, from, total) }
        switch h.statusCode {
        case 206:
            let p = (h.value(forHTTPHeaderField: "Content-Range") ?? "").replacingOccurrences(of: "bytes", with: "").trimmingCharacters(in: .whitespaces).split(separator: "/")
            guard let a = p.first?.split(separator: "-").first.flatMap({ Int64($0) }), a == from else { return (.changed, from, total) }
            let all = p.count > 1 ? Int64(p[1]) ?? -1 : -1
            if total > 0, all > 0, all != total { return (.changed, from, total) }
            return (.end, from, all > 0 ? all : (total > 0 ? total : -1))
        case 200:          // تجاهل Range: الملف كامل من أوله
            let n = h.value(forHTTPHeaderField: "Content-Encoding") == nil ? h.expectedContentLength : -1
            return (.end, 0, n > 0 ? n : -1)
        default: return (.refused, from, total)
        }
    }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler done: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        var tell: (String, Int64, Int64)?
        let ok: Bool = lock.withLock {
            guard var j = jobs[t.taskIdentifier] else { return false }
            let h = r as? HTTPURLResponse, x = Self.read(h, from: j.asked, total: j.total); j.code = h?.statusCode ?? 0
            Downloads.log("\(j.key) response http=\(j.code) type=\(h?.mimeType ?? "-") total=\(x.total) range=\(h?.value(forHTTPHeaderField: "Content-Range") != nil) redirected=\(t.currentRequest?.url?.host != t.originalRequest?.url?.host) after=\(Int(Date().timeIntervalSince(j.t0) * 1000))ms")
            if x.kind != .end { j.bad = x.kind } else {
                j.from = x.from; j.got = x.from; j.total = x.total
                do { let o = try FileHandle(forWritingTo: j.file); try o.truncate(atOffset: UInt64(x.from)); try o.seekToEnd(); j.out = o; tell = (j.key, j.got, j.total) } catch { j.err = error as NSError; j.bad = .file }
            }
            jobs[t.taskIdentifier] = j
            return j.out != nil
        }
        done(ok ? .allow : .cancel)
        if let tell { Task { @MainActor in Downloads.shared.progress(tell.0, tell.1, tell.2) } }
    }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        var tell: (String, Int64, Int64)?
        lock.withLock {
            guard var j = jobs[t.taskIdentifier], let o = j.out else { return }
            if j.first { j.first = false; Downloads.log("\(j.key) first bytes after=\(Int(Date().timeIntervalSince(j.t0) * 1000))ms") }
            do { try o.write(contentsOf: d); j.got += Int64(d.count) } catch { j.err = error as NSError; j.bad = .file; try? o.close(); j.out = nil; t.cancel() }
            if Date().timeIntervalSince(j.told) > 0.5 { j.told = Date(); tell = (j.key, j.got, j.total) }
            jobs[t.taskIdentifier] = j
        }
        if let tell { Task { @MainActor in Downloads.shared.progress(tell.0, tell.1, tell.2) } }
    }

    /// السيرفر يحول لسيرفر ثاني: نفس الرؤوس لازم توصل (نفس المشغل)
    func urlSession(_ s: URLSession, task t: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var q = request
        q.allowsCellularAccess = t.originalRequest?.allowsCellularAccess ?? true
        for h in ["User-Agent", "Accept-Encoding", "Range"] { if let v = t.originalRequest?.value(forHTTPHeaderField: h) { q.setValue(v, forHTTPHeaderField: h) } }
        completionHandler(q)
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let j = lock.withLock({ jobs.removeValue(forKey: t.taskIdentifier) }) else { return }
        try? j.out?.close()
        let err = j.err ?? e.map { $0 as NSError }
        let end = End(kind: j.bad ?? (err == nil ? .end : .network), code: j.code, from: j.from, got: j.got, total: j.total, error: err), key = j.key
        Task { @MainActor in Downloads.shared.streamClosed(key, t, end) }
    }
}

// MARK: - زر التحميل (فيلم/حلقة)

struct DownloadButton: View {
    @Environment(Downloads.self) private var dl
    let req: () -> PlayRequest?
    let key: String
    var size: CGFloat = 50

    var body: some View {
        let it = dl.item(key), wifi = it.map { dl.waitsWifi($0) } ?? false
        Button {
            if wifi, let it { dl.pause(it.id); return }          // ينتظر الواي فاي: الضغطة توقفه بيدك
            switch it?.status {
            case "running": if let it { dl.pause(it.id) }
            case "paused": if let it { dl.resume(it.id) }
            case "done": if let it, dl.file(it) == nil, let r = req() { dl.start(r) }          // الملف انمسح: ينزل من جديد
            default: if let r = req() { dl.start(r) }
            }
        } label: {
            ZStack {
                if wifi { Image(systemName: "wifi.exclamationmark") } else { switch it?.status {
                case "running":
                    if it?.sizeUnknown == true {
                        ProgressView().frame(width: size * 0.5)            // الحجم مو معروف: دائرة تدور بدل النسبة
                    } else {
                        Circle().stroke(.primary.opacity(0.25), lineWidth: 3).frame(width: size * 0.5)
                        Circle().trim(from: 0, to: it?.frac ?? 0).stroke(.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: size * 0.5)
                    }
                    Image(systemName: "pause.fill").font(.system(size: size * 0.18))
                case "paused": Image(systemName: "arrow.down.circle")
                case "done": Image(systemName: "checkmark.circle.fill")
                default: Image(systemName: "arrow.down.to.line")
                } }
            }
            .font(.system(size: size * 0.4))
            .frame(width: max(size, 44), height: max(size, 44))
            .contentShape(Rectangle())          // قبل: ينضغط رسم الأيقونة بس (١٣×١٨ نقطة)
        }
        .buttonStyle(.plain)
        // قارئ الشاشة: حالة التحميل بالعربي (قبل: يقرا اسم الأيقونة بالإنجليزي)
        .accessibilityLabel(wifi ? it?.why ?? "" : Self.label(it?.status, frac: it?.frac ?? 0))
    }

    static func label(_ status: String?, frac: Double) -> String {
        switch status {
        case "running": return String(localized: "جار التحميل، اضغط للإيقاف")
        case "paused": return String(localized: "التحميل متوقف، اضغط للإكمال")
        case "done": return String(localized: "محمل")
        default: return String(localized: "تحميل")
        }
    }
}

// MARK: - صفحة التحميلات

struct DownloadsView: View {
    @Environment(Downloads.self) private var dl
    @Environment(PlayerController.self) private var pc

    var body: some View {
        List {
            if dl.items.isEmpty {
                ContentUnavailableView("لا توجد تحميلات", systemImage: "arrow.down.circle",
                                       description: Text("اضغط زر التحميل في صفحة أي فيلم أو حلقة لمشاهدته دون إنترنت"))
                    .listRowBackground(Color.clear)
            }
            ForEach(dl.items) { it in
                let seen = watched(it)
                Button { play(it) } label: {
                    HStack(spacing: 12) {
                        Poster(url: it.image, radius: 8).frame(width: 96, height: 54)
                            .overlay(alignment: .bottom) { if let seen { seenBar(seen.pos / seen.dur) } }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(it.title).lineLimit(1)
                            if !it.sub.isEmpty { Text(it.sub).font(.caption).foregroundStyle(Theme.muted) }
                            switch it.status {
                            case "done":
                                HStack(spacing: 0) {
                                    Text("جاهز · \(ByteCountFormatter.string(fromByteCount: it.total, countStyle: .file))").foregroundStyle(.green.opacity(0.8)).layoutPriority(1)
                                    if let seen { Text(verbatim: " · " + LiveNowNext.remaining(Date().addingTimeInterval(seen.dur - seen.pos))).foregroundStyle(Theme.muted) }
                                }
                                .font(.caption).lineLimit(1)
                            case "failed": Text(verbatim: it.why.map { $0 + " · " + String(localized: "إعادة المحاولة") } ?? String(localized: "فشل — اضغط إعادة المحاولة")).font(.caption).foregroundStyle(Theme.red)
                            default:
                                if !it.sizeUnknown { ProgressView(value: it.frac).tint(Color.primary) }
                                if !isPad, let w = it.why, it.received == 0 || it.status == "running" {
                                    Text(verbatim: it.received > 0 ? "\(w) · \(it.progressText)" : w).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)          // ينتظر: السبب بدل «٠٪»
                                } else { Text(verbatim: it.status == "paused" ? (it.why.map { "\($0) · \(dl.retrying.contains(it.id) ? String(localized: "نعيد المحاولة") : it.progressText)" } ?? String(localized: "متوقف · \(it.progressText)")) : running(it)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted) }
                            }
                        }
                        Spacer()
                        if it.status != "done" {
                            // ينتظر (السبب مكتوب) = الزر يوقفه بيدك، وبعدها ما يكمل لحاله
                            let on = it.status == "running" || (!isPad && it.status == "paused" && it.why != nil)
                            Button { on ? dl.pause(it.id) : dl.resume(it.id) } label: {
                                Image(systemName: on ? "pause.circle" : "arrow.clockwise.circle").font(.title2)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .accessibilityLabel(on ? String(localized: "إيقاف التحميل مؤقتا") : String(localized: "إكمال التحميل"))
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions { Button("حذف", role: .destructive) { dl.remove(it.id) }.tint(.red) }     // أحمر (لون التطبيق العام كان يخليه أبيض)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("التحميلات")
    }

    /// الآيفون: بديت تشوف المحمل وبيكمل من مكانك (نفس شرط الاستكمال بـ play) — nil = يبدأ من أوله
    private func watched(_ it: Downloads.Item) -> HistoryItem? {
        guard !isPad, it.status == "done", dl.mine(it), AppModel.shared.resumePoint(it.key) > 0 else { return nil }
        return AppModel.shared.history.first { $0.key == it.key }
    }

    /// وين وقفت: خط أبيض صغير تحت على الصورة
    private func seenBar(_ p: Double) -> some View {
        Capsule().fill(.white.opacity(0.4))
            .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white).frame(width: max(4, g.size.width * min(1, p))) } }
            .frame(height: 4)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .padding(.horizontal, 6).padding(.bottom, 5)
            .accessibilityHidden(true)          // «باقي ٤٥ د» مكتوبة جنبها
    }

    /// «٤٥٪ · ٦٫٢ ميغابايت/ث»
    private func running(_ it: Downloads.Item) -> String {
        guard !isPad, let s = dl.speedText(it) else { return it.progressText }
        return it.progressText + " · " + s
    }

    private func play(_ it: Downloads.Item) {
        if it.status == "failed" { dl.resume(it.id); return }          // السطر يقول «اضغط إعادة المحاولة» وما كان يسوي شي
        guard it.status == "done", let u = dl.file(it) else { return }
        pc.queue = nil
        pc.watchVod = nil; pc.watchLive = nil; pc.mini = false
        // تحميل من حساب ثاني: يشتغل عادي بس ما ينكتب بسجل هالحساب (رقمه هنا فيلم ثاني)
        pc.play(PlayRequest(url: u, key: dl.mine(it) ? it.key : it.key + "@dl", title: it.title, sub: it.sub, type: it.type, image: it.image,
                            seriesId: it.seriesId, season: it.season, epNum: it.epNum, start: dl.mine(it) ? AppModel.shared.resumePoint(it.key) : 0))
        // الآيفون: نفس مشغل صفحة الفيلم — يطلع من تحت فوق كل شي، يمشي مع لفة الجوال، و✕ أو السحب لتحت يرجعك هنا
        if !isPad { pc.inlineFrame = .zero; pc.appleFull = true; pc.autoFullscreen = true; pc.fullscreen = true; return }
        withAnimation(.calm(.default)) { pc.fullscreen = true }
    }
}
