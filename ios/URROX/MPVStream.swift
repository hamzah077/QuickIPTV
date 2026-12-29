import Foundation
import os
#if canImport(Libmpv)
import Libmpv
#endif

// بث الأفلام والحلقات داخل MPV كـ «urrox://…» — اتصال واحد مستمر بدل طلبات ١ ميقا المتكررة
//
// الأولوية: اشتراكات IPTV تسمح باتصال واحد، فكل شي هنا يمشي على هالأساس:
//  1) طلب HTTP واحد مفتوح «Range: bytes=X-» يمشي مع القراءة المتتابعة، والبيانات توصل تدريجيا (URLSessionDataDelegate)
//  2) بفر محدود: لو الجاهز قدام القراءة وصل الحد نوقف الاستلام مؤقتا (suspend) ونكمل لما MPV يستهلك
//  3) طلب واحد نشط بس بكل التطبيق (ConnGate): ما نفتح طلب جديد لين ينتهي إلغاء السابق، ولا مع تحميل شغال أو مشغل آبل
//  4) القفزة داخل الجاهز (النافذة أو أول الملف/فهرس MP4) = بدون أي طلب. القفزات المتقاربة تنجمع (تهدأ ٠٫٢٥ ث) قبل ما نفتح اتصال
//  5) أول الملف وآخره (فهرس moov) ينحفظون بالجهاز: تكمل نفس الفيلم = يفتح بدون شبكة. الفهرس بآخر الملف ينقرا باتصال واحد عند الحاجة بس
//  6) أخطاء الشبكة المؤقتة: إعادة محدودة بتأخير متضاعف. 429: نحترم Retry-After. رفض الحساب (401/403): نوقف على طول
//  7) السيرفر ما يدعم الطلب المفتوح؟ قطع أكبر ومتسلسلة (اتصال واحد). ما يدعم Range أبدا؟ نرجع للتشغيل العادي

// MARK: سجل البداية (وين راح الوقت من الضغطة لين أول صورة)

/// خط زمني واحد لكل ضغطة «تشغيل»، ما يبدأ من جديد مع إعادة المحاولة أو تبديل الطريق أو السيرفر.
/// يطلع بـ Console / Xcode (التصنيف startup). أرقام وأكواد بس: ما فيه روابط ولا أسماء سيرفرات ولا بيانات دخول
enum StartTrace {
    private static let logger = Logger(subsystem: "com.urrox.player", category: "startup")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var t0: TimeInterval = 0
    nonisolated(unsafe) private static var on = false
    nonisolated(unsafe) private static var round = 0

    static func begin(_ s: String) {
        let n = lock.withLock { () -> Int in t0 = ProcessInfo.processInfo.systemUptime; on = true; round += 1; return round }
        logger.notice("#\(n) +0.00 play \(s, privacy: .public)")
    }
    /// [late]: تفاصيل توصل بعد ما يبدأ الفيديو (أوقات DNS والاتصال ما يعطيها النظام إلا لما يقفل الطلب)
    static func note(_ s: String, late: Bool = false) {
        let v = lock.withLock { () -> (Int, Double)? in on || late ? (round, ProcessInfo.processInfo.systemUptime - t0) : nil }
        guard let v else { return }
        logger.notice("#\(v.0) +\(String(format: "%.2f", v.1), privacy: .public) \(s, privacy: .public)")
    }
    static func finish(_ s: String) { note(s); lock.withLock { on = false } }
}

// MARK: ذاكرة السيرفر (كم ياخذ لين يرد، وأي طريق مشى معه)

enum StreamMemo {
    private static let lock = NSLock()
    private static func dict(_ k: String) -> [String: Double] { (UserDefaults.standard.dictionary(forKey: k) as? [String: Double]) ?? [:] }
    private static func put(_ k: String, _ key: String, _ v: Double?) {
        lock.withLock { var d = dict(k); if d.count > 60 { d = [:] }; d[key] = v; UserDefaults.standard.set(d, forKey: k) }
    }
    static func host(_ u: URL) -> String { u.host?.lowercased() ?? "" }

    /// متوسط وقت أول رد (ثواني)
    static func ttfb(_ u: URL) -> Double? { dict("streamTTFB")[host(u)] }
    static func learnTTFB(_ u: URL, _ v: Double) { put("streamTTFB", host(u), ttfb(u).map { $0 * 0.6 + v * 0.4 } ?? v) }

    /// ملفات MP4 من هالسيرفر فهرسها بآخرها؟
    static func tailIndex(_ u: URL) -> Bool { dict("streamTail")[host(u)] == 1 }
    static func learnTail(_ u: URL, _ on: Bool) { if tailIndex(u) != on { put("streamTail", host(u), on ? 1 : nil) } }

    /// الطريق العادي (بدون بثنا) هو اللي مشى مع هالسيرفر؟ يتجرب من جديد بعد ٣ أيام
    static func plain(_ u: URL, _ type: String) -> Bool {
        guard let t = dict("streamPlain")[host(u) + "|" + type] else { return false }
        return Date().timeIntervalSince1970 - t < 3 * 86400
    }
    /// [sure]: السيرفر ما يدعم الأجزاء. غير كذا ممكن عطل عابر: ما نصدقه إلا لو تكرر مرتين ورا بعض
    static func plainWorked(_ u: URL, _ type: String, sure: Bool) {
        let k = host(u) + "|" + type, n = (dict("streamMiss")[k] ?? 0) + 1
        put("streamMiss", k, n)
        if sure || n >= 2 { put("streamPlain", k, Date().timeIntervalSince1970) }
    }
    static func streamWorked(_ u: URL, _ type: String) {
        let k = host(u) + "|" + type
        if dict("streamMiss")[k] != nil { put("streamMiss", k, nil) }
        if dict("streamPlain")[k] != nil { put("streamPlain", k, nil) }
    }
}

// MARK: بوابة الاتصال الواحد (على مستوى التطبيق)

/// طلب بث واحد نشط بالتطبيق كله. تحميلات الملفات ومشغل آبل يمرون من هنا (التحميلات تعلّمنا بعددها، وآبل بوقت تحريره)
enum ConnGate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var owner: ObjectIdentifier?
    nonisolated(unsafe) private static var ownerSince = Date.distantPast
    nonisolated(unsafe) private static var downloads = 0
    nonisolated(unsafe) private static var downloadsSince = Date.distantPast
    nonisolated(unsafe) private static var avFreed = Date.distantPast

    /// يمسك الاتصال لو فاضي. false = لسا فيه طلب ثاني ينتهي (المنادي يعيد المحاولة بعد شوي)
    static func tryAcquire(_ o: AnyObject) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let id = ObjectIdentifier(o), now = Date()
        // (لو السابق عالق أكثر من ٦ ثواني ما نعلّق التشغيل عليه)
        if let cur = owner, cur != id, now.timeIntervalSince(ownerSince) < 6 { return false }
        if downloads > 0, now.timeIntervalSince(downloadsSince) < 6 { return false }
        if now.timeIntervalSince(avFreed) < 0.5 { return false }          // مشغل آبل يقفل اتصاله بعد لحظة من تحرير العنصر
        owner = id; ownerSince = now
        return true
    }

    static func release(_ o: AnyObject) {
        lock.lock(); defer { lock.unlock() }
        if owner == ObjectIdentifier(o) { owner = nil }
    }

    /// ما فيه اتصال مشاهدة مفتوح (التحميل ينتظره يقفل قبل ما يفتح اتصاله)
    static var quiet: Bool {
        lock.lock(); defer { lock.unlock() }
        return owner == nil && Date().timeIntervalSince(avFreed) > 1
    }

    static var streamIdle: Bool { lock.lock(); defer { lock.unlock() }; return owner == nil }

    /// كم تحميل نشط على الشبكة (يحدّثه Downloads لما الاشتراك يسمح باتصال واحد بس)
    static func setDownloads(_ n: Int) {
        lock.lock(); defer { lock.unlock() }
        if n > 0, downloads == 0 { downloadsSince = Date() }
        downloads = n
    }

    /// مشغل آبل حرّر الفيديو (replaceCurrentItem(nil)): ننتظر نص ثانية قبل ما نفتح اتصال MPV
    static func avReleased() {
        lock.lock(); defer { lock.unlock() }
        avFreed = Date()
    }
}

// MARK: البث

final class PersistentStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// حجم قطعة الحفظ بالجهاز (أول الملف وآخره)
    nonisolated(unsafe) static var chunk = 1024 * 1024
    static let headChunks: Int64 = 3                       // أول ٣ ميقا
    static let tailBytes: Int64 = 5 * 1024 * 1024          // آخر ٥ ميقا لو ما عرفنا وين الفهرس

    static let windowMax = 18 * 1024 * 1024                // أقصى بفر بالذاكرة
    static let aheadMax: Int64 = 12 * 1024 * 1024                 // قدام القراءة: فوقها نوقف الاستلام
    static let aheadResume: Int64 = 6 * 1024 * 1024               // وتحتها نكمل
    static let backKeep: Int64 = 4 * 1024 * 1024                  // نحتفظ بشوي وراء القراءة (قفزة صغيرة لورا بدون طلب)
    static let skipMax: Int64 = 2 * 1024 * 1024            // قفزة صغيرة لقدام: ننتظر الاتصال الحالي بدل ما نفتح جديد
    static let settle: TimeInterval = 0.25                 // القفزات المتقاربة تنجمع
    static let fallbackChunk: Int64 = 8 * 1024 * 1024      // الطريقة الاحتياطية: قطع كبيرة متسلسلة
    static let maxAttempts = 4                             // إعادة المحاولة وقت المشاهدة: ١ ث، ٢، ٤، ٨

    // البداية (قبل أول صورة): سلم المشاهدة كان يمشي هنا بعد = ١٥–١٧ ثانية انتظار فاضي قبل ما نجرب طريق ثاني
    /// الفيديو بدأ يمشي؟ (قبلها: مهل البداية القصيرة. بعدها: ما نقطع اتصال شغال)
    nonisolated(unsafe) static var playing = false
    /// فترات إعادة المحاولة وقت الفتح (يحددها المشغل حسب الدور)
    nonisolated(unsafe) static var openDelays: [Double] = [0.5]
    /// فيه عنوان ثاني للسيرفر نجربه؟ (ما نعيد على عنوان ما يرد)
    nonisolated(unsafe) static var hasAlternate = false
    /// انفتح والقراءة انقطعت قبل أول صورة
    static let earlyDelays: [Double] = [0.5, 1, 2, 3]
    /// ليش ما انفتح: شكل الطلب ما يناسب السيرفر، خطأ من السيرفر، ما يرد، أو الملف مو موجود
    enum OpenFailure: String { case none, shape, server, unreachable, gone }
    nonisolated(unsafe) private(set) static var openFailure = OpenFailure.none

    // (قديمة — الاتصال صار واحد دايم؛ باقية عشان أدوات الاختبار القديمة تنبني)
    nonisolated(unsafe) static var maxParallel = 1
    nonisolated(unsafe) static var steadyParallel = 1
    nonisolated(unsafe) static var trace: ((String) -> Void)?

    /// آخر مرة رفض السيرفر الحساب (401/403) أو وصلنا حد الطلبات (429) — ما نجرب بدائل بعدها
    nonisolated(unsafe) private static var rejectedAt = Date.distantPast
    static var rejected: Bool { Date().timeIntervalSince(rejectedAt) < 60 }
    static func clearRejected() { rejectedAt = .distantPast }

    let url: URL
    private(set) var size: Int64 = -1
    private var pos: Int64 = 0

    // النافذة: بايتات متصلة من winStart (تمشي مع طلب واحد)
    private var win = Data()
    private var winStart: Int64 = 0
    private var winEnd: Int64 { winStart + Int64(win.count) }

    // أول الملف وآخره (قطع كاملة ١ ميقا) — تنحفظ بالجهاز
    private var chunks: [Int64: Data] = [:]
    private struct Asm { var idx: Int64; var data: Data }
    private var asm: Asm?
    private var tailFrom: Int64 = .max
    private var tailPlanned = false

    // الطلب الحالي
    private var task: URLSessionDataTask?
    private var cancelling = false
    private var suspended = false
    private var reqStart: Int64 = 0
    private var reqEndAsked: Int64?             // نهاية الطلب المغلق (الوضع الاحتياطي)
    private var reqLast: Int64 = -1             // آخر بايت وعد فيه السيرفر (Content-Range)
    private var usedFinal = false
    private var chunked = false                 // السيرفر ما يعطي طلب مفتوح: قطع متسلسلة
    private var finalURL: URL?

    private var openState = 0                   // 0 ما بدأ، 1 يفتح، 2 تمام، 3 فشل
    private var cancelled = false
    private var failed = false
    private var attempts = 0
    private var rateHits = 0
    private var retryAt = Date.distantPast
    private var reads = 0
    private var sinceSeek: Int64 = 0
    private var lastSeekAt = Date.distantPast
    private var openedAt = Date.distantPast
    // قياس الطلب الحالي
    private var reqNo = 0
    private var reqAt = Date.distantPast
    private var lastByteAt = Date.distantPast   // آخر شي وصل (رد، تحويل، بيانات)
    private var gotHeaders = false
    private var firstByteAt: Date?
    private var reqBytes: Int64 = 0
    /// سرعة آخر طلب (بايت/ث)
    private var rate = 0.0
    private var gateNoted = false

    private let cond = NSCondition()
    private let ua = "IPTVSmartersPro"
    private var session: URLSession!
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()

    init(url: URL) {
        self.url = url
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 1             // اتصال واحد بس — ما فيه maxParallel + 2
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.waitsForConnectivity = false
        session = URLSession(configuration: c, delegate: self, delegateQueue: queue)
        finalURL = Self.knownFinal(url)
    }

    // MARK: الرابط النهائي (السيرفر يحول الطلب لسيرفر ثاني — نحفظ وين حولنا)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var finals: [URL: (URL, Date)] = [:]
    private static func knownFinal(_ u: URL) -> URL? {
        lock.lock(); defer { lock.unlock() }
        guard let (f, d) = finals[u], Date().timeIntervalSince(d) < 600 else { return nil }
        return f
    }
    private static func setFinal(_ u: URL, _ f: URL?) {
        lock.lock(); defer { lock.unlock() }
        if let f, f != u { finals[u] = (f, Date()) } else { finals[u] = nil }
    }

    // MARK: التسجيل (عشان نقدر نلغي كل البث لما نحول لمشغل آبل)

    nonisolated(unsafe) private static var live: [ObjectIdentifier: PersistentStream] = [:]
    private static func register(_ s: PersistentStream) { lock.lock(); live[ObjectIdentifier(s)] = s; lock.unlock() }
    private static func unregister(_ s: PersistentStream) { lock.lock(); live[ObjectIdentifier(s)] = nil; lock.unlock() }

    /// يلغي أي بث شغال وينتظر (لحظة) لين ينتهي الطلب فعلا — قبل ما مشغل آبل يفتح اتصاله
    @discardableResult
    static func quiesce(timeout: TimeInterval = 0.6) -> Bool {
        lock.lock(); let all = Array(live.values); lock.unlock()
        all.forEach { $0.cancel() }
        let end = Date().addingTimeInterval(timeout)
        while !ConnGate.streamIdle, Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        return ConnGate.streamIdle
    }

    /// موقوف: ما نرسل أي طلب للسيرفر قبل ما تضغط تشغيل (صفحة الفيلم/الحلقة ما تتصل أبدا)
    static func prewarm(_ u: URL) {}

    /// MPV فتح الرابط
    static func take(_ u: URL) -> PersistentStream { PersistentStream(url: u) }

    // MARK: الفتح

    /// يرجع أول ما نعرف حجم الملف (أو من الجهاز). false = السيرفر ما يدعم الطلب بأجزاء أو رفض (MPV يجرب التشغيل العادي)
    func open() -> Bool {
        cond.lock(); defer { cond.unlock() }
        if openState == 0 {
            openState = 1
            openedAt = Date()
            Self.openFailure = .none
            Self.register(self)
            if loadDisk() {
                openState = 2          // محفوظ بالجهاز: يبدأ بدون شبكة، والطلب ينفتح لما نحتاجه
                Self.trace?("open from disk size=\(size) chunks=\(chunks.count)")
                StartTrace.note("opened from device cache (\(chunks.count) MB kept)")
            }
        }
        let deadline = Date().addingTimeInterval(45)
        while openState == 1 && !cancelled && Date() < deadline {
            watchdog()
            pump()
            cond.wait(until: Date().addingTimeInterval(0.1))
        }
        if openState == 1 { openState = 3; if !cancelled { Self.openFailure = .unreachable }; cancelTask() }
        let ok = openState == 2 && !cancelled && !failed
        StartTrace.note(ok ? "stream open ok size=\(size / 1_048_576)MB" : "stream open failed: \(Self.openFailure.rawValue)")
        if ok { pump() }
        return ok
    }

    // MARK: القراءة (تنادى من خيط MPV — تنتظر لين توصل البيانات)

    func read(_ buf: UnsafeMutablePointer<CChar>, _ n: Int) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        guard size > 0 else { return -1 }
        if pos >= size { return 0 }
        reads += 1
        while true {
            if cancelled || failed { return -1 }
            let len = copyOut(buf, n)
            if len > 0 {
                pos += Int64(len)
                sinceSeek += Int64(len)
                maybeResume()
                pump()
                return Int64(len)
            }
            // البيانات مو عندنا: الطلب الحالي يوصلها (قفزة صغيرة لقدام)؟ ننتظر. غير كذا نعيد فتحه بعد ما تهدأ القفزات
            watchdog()
            if failed { return -1 }
            if task != nil, !cancelling, (pos < winStart || pos > winEnd + Self.skipMax), quiet, !almostDone {
                StartTrace.note("jump to \(pos / 1_048_576)MB: closing request \(reqNo) at \(winEnd / 1024)KB")
                Self.trace?("reposition: cancel current request (pos \(pos), window \(winStart)-\(winEnd))")
                cancelTask()
            }
            pump()
            cond.wait(until: Date().addingTimeInterval(0.1))
        }
    }

    func seek(_ to: Int64) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        Self.trace?("seek \(to)")
        guard to >= 0, size < 0 || to <= size else { return -1 }
        if to != pos { sinceSeek = 0; lastSeekAt = Date() }
        pos = to
        maybeResume()
        // ما نفتح أي طلب هنا: لو المكان بالجاهز ما نحتاج شي، وغير كذا الطلب ينفتح لما MPV يقرا فعلا (وبعد ما تهدأ الضغطات)
        return to
    }

    func cancel() {
        cond.lock()
        cancelled = true
        cancelTask()
        cond.broadcast()
        cond.unlock()
    }

    func close() {
        cancel()
        saveDisk()
        session.invalidateAndCancel()
        ConnGate.release(self)
        Self.unregister(self)
    }

    // MARK: داخلي (كل الدوال هنا تنادى والقفل ماسكينه)

    private var quiet: Bool {
        Date().timeIntervalSince(lastSeekAt) >= Self.settle || Date().timeIntervalSince(openedAt) < 6
    }

    private func hasData(_ p: Int64) -> Bool {
        (p >= winStart && p < winEnd) || chunks[p / Int64(Self.chunk)] != nil
    }

    private func copyOut(_ buf: UnsafeMutablePointer<CChar>, _ n: Int) -> Int {
        if pos >= winStart && pos < winEnd {
            let off = Int(pos - winStart)
            let len = min(n, win.count - off)
            win.withUnsafeBytes { raw in _ = memcpy(buf, raw.baseAddress! + off, len) }
            return len
        }
        let idx = pos / Int64(Self.chunk)
        if let d = chunks[idx] {
            let off = Int(pos - idx * Int64(Self.chunk))
            guard off < d.count else { return 0 }
            let len = min(n, d.count - off)
            d.withUnsafeBytes { raw in _ = memcpy(buf, raw.baseAddress! + off, len) }
            return len
        }
        return 0
    }

    /// أبعد مكان ينقرا من p بدون شبكة (النافذة + أول الملف/آخره)
    private func coverEnd(_ p: Int64) -> Int64 {
        var e = p
        while e < size {
            if e >= winStart && e < winEnd { e = winEnd; continue }
            let idx = e / Int64(Self.chunk)
            if chunks[idx] != nil { e = min((idx + 1) * Int64(Self.chunk), size); continue }
            break
        }
        return e
    }

    /// الطلب الحالي باقي له لحظة ويكمل قطعة تنحفظ (أول الملف أو فهرسه)؟ نخليه يخلص بدل ما نقطعه:
    /// المرة الجاية تفتح من الجهاز، والاتصال يبقى صالح للطلب اللي بعده
    private var almostDone: Bool {
        guard gotHeaders, !suspended, rate > 0, Date().timeIntervalSince(lastByteAt) < 0.3 else { return false }
        let end: Int64
        if reqStart == 0, chunks[0] == nil { end = min(Int64(Self.chunk), size) }
        else if reqStart / Int64(Self.chunk) >= tailFrom { end = size }
        else { return false }
        return winEnd < end && Double(end - winEnd) / rate < 0.4
    }

    /// السيرفر ساكت وإحنا لسا ما بدأنا: ما ننتظر ٢٠ ثانية. طلب توصل منه بيانات ما ينلمس أبدا
    private func watchdog() {
        guard !Self.playing, task != nil, !cancelling, !suspended else { return }
        // السيرفر المعروف إنه بطيء ياخذ وقته، ومع كل محاولة نصبر أكثر
        let first = Self.ttfbLimit(StreamMemo.ttfb(url), attempt: attempts)
        let silent = Date().timeIntervalSince(lastByteAt)
        guard silent > (gotHeaders ? 10 : first) else { return }
        StartTrace.note(String(format: "request \(reqNo): silent for %.1fs, dropping it", silent))
        cancelTask()
        if usedFinal, !gotHeaders { forgetFinal() } else { failTransient("no data", .unreachable) }
    }
    static func ttfbLimit(_ known: Double?, attempt: Int) -> Double {
        let base = known.map { min(12, max(5, $0 * 4)) } ?? 8
        return min(19, base * (attempt == 0 ? 1 : 1.6))
    }

    /// السيرفر اللي حولنا له قبل ما عاد ينفع: نرجع للأصلي على طول (ما تنحسب محاولة)
    private func forgetFinal() {
        StartTrace.note("saved redirect is stale: back to the original address")
        finalURL = nil
        Self.setFinal(url, nil)
        retryAt = Date()
    }

    private func aligned(_ p: Int64) -> Int64 {
        let idx = p / Int64(Self.chunk)
        // نرجع لأول القطعة عشان تنحفظ كاملة، بس لو ما تأخر البداية
        if !Self.playing, Double(p - idx * Int64(Self.chunk)) / (rate > 0 ? rate : 2_000_000) > 0.3 { return p }
        return (idx < Self.headChunks || idx >= tailFrom) ? idx * Int64(Self.chunk) : p
    }

    private func cancelTask() {
        guard let t = task, !cancelling else { return }
        cancelling = true
        t.cancel()
    }

    private func maybeResume() {
        if suspended, let t = task, !cancelling, winEnd - pos < Self.aheadResume {
            suspended = false
            t.resume()
        }
    }

    /// يقرر لو لازم نفتح طلب جديد (فقط لو ما فيه طلب نشط، والسابق انتهى إلغاؤه)
    private func pump() {
        guard task == nil, !cancelled, !failed, Date() >= retryAt else { return }
        if size < 0 {
            if openState == 1 { startRequest(at: 0) }
            return
        }
        guard pos < size else { return }
        let ce = coverEnd(pos)
        guard ce < size else { return }
        let ahead = ce - pos
        let sequential = reads > 0 && sinceSeek >= 64 * 1024
        guard ahead == 0 || (ahead < Self.aheadResume && sequential) else { return }
        var start = ce
        if ce != winEnd {
            // نقطة جديدة (قفزة): ننتظر تهدأ الضغطات لو القارئ ينتظر
            if ahead == 0 { guard quiet else { return }; start = aligned(ce) }
        }
        startRequest(at: start)
    }

    private func startRequest(at start: Int64) {
        guard task == nil else { return }
        guard ConnGate.tryAcquire(self) else {
            if !gateNoted { gateNoted = true; StartTrace.note("waiting for the previous connection to close") }
            return
        }
        if start != winEnd { win = Data(); winStart = start }
        reqStart = start
        reqLast = -1
        var end: Int64?
        if chunked, size > 0 { end = min(start + Self.fallbackChunk, size) - 1 }
        // MP4 وهالسيرفر فهارسه بآخر الملف: أول ميقا بس (طلب يخلص لحاله)، والفهرس بعده على نفس الاتصال بدل ما نقطع ونتصل من جديد
        else if start == 0, size < 0, ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()), StreamMemo.tailIndex(url) { end = Int64(Self.chunk) - 1 }
        reqEndAsked = end
        usedFinal = finalURL != nil
        var q = URLRequest(url: finalURL ?? url)
        q.setValue(ua, forHTTPHeaderField: "User-Agent")
        q.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        q.setValue(Self.rangeHeader(start, end), forHTTPHeaderField: "Range")
        let t = session.dataTask(with: q)
        task = t
        suspended = false
        cancelling = false
        reqNo += 1; reqAt = Date(); lastByteAt = reqAt; gotHeaders = false; firstByteAt = nil; reqBytes = 0; gateNoted = false
        StartTrace.note("request \(reqNo): from \(start / 1024)KB\(end == nil ? "" : " (part)")\(usedFinal ? " via saved redirect" : "")")
        Self.trace?("request \(Self.rangeHeader(start, end))")
        t.resume()
    }

    private static func rangeHeader(_ a: Int64, _ b: Int64?) -> String {
        b.map { "bytes=\(a)-\($0)" } ?? "bytes=\(a)-"
    }

    private func failTransient(_ why: String, _ kind: OpenFailure = .server) {
        attempts += 1
        Self.trace?("transient: \(why) (attempt \(attempts))")
        if !Self.playing {
            let d = openState == 1 ? Self.openDelays : Self.earlyDelays
            // العنوان ما يرد وعندنا غيره: نروح له بدل ما نعيد على نفس العنوان
            guard attempts <= d.count, !(openState == 1 && kind == .unreachable && Self.hasAlternate) else {
                StartTrace.note("request \(reqNo): \(why), giving up (\(attempts) tries)")
                failed = true
                if openState == 1 { openState = 3; Self.openFailure = kind }
                return
            }
            let w = d[attempts - 1] + Double.random(in: 0..<0.2)
            StartTrace.note(String(format: "request \(reqNo): \(why), again in %.1fs", w))
            retryAt = Date().addingTimeInterval(w)
            return
        }
        if attempts > Self.maxAttempts {
            failed = true
            if openState == 1 { openState = 3 }
            return
        }
        retryAt = Date().addingTimeInterval(min(16, pow(2, Double(attempts - 1))) + Double.random(in: 0..<0.5))
    }

    private func failHard(_ why: String, reject: Bool, _ kind: OpenFailure = .shape) {
        Self.trace?("fail: \(why)")
        failed = true
        if openState == 1 { openState = 3; Self.openFailure = kind }
        if reject { Self.rejectedAt = Date() }
    }

    /// Retry-After: ثواني أو تاريخ HTTP
    private static func retryAfter(_ h: HTTPURLResponse) -> TimeInterval? {
        guard let v = h.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let s = Double(v) { return min(120, max(1, s)) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = f.date(from: v) { return min(120, max(1, d.timeIntervalSinceNow)) }
        return nil
    }

    /// "bytes a-b/total" (total = -1 لو "*")
    private static func contentRange(_ h: HTTPURLResponse) -> (a: Int64, b: Int64, total: Int64)? {
        guard var s = h.value(forHTTPHeaderField: "Content-Range") else { return nil }
        s = s.replacingOccurrences(of: "bytes", with: "").trimmingCharacters(in: .whitespaces)
        let p = s.split(separator: "/", maxSplits: 1).map { String($0) }
        guard p.count == 2 else { return nil }
        let r = p[0].split(separator: "-").map { String($0) }
        guard r.count == 2, let a = Int64(r[0]), let b = Int64(r[1]), b >= a else { return nil }
        return (a, b, Int64(p[1]) ?? -1)
    }

    // MARK: استلام البيانات تدريجيا

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        cond.lock(); defer { cond.broadcast(); cond.unlock() }
        guard t === task, !cancelling, !cancelled, let h = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        let code = h.statusCode
        let took = Date().timeIntervalSince(reqAt)
        lastByteAt = Date(); gotHeaders = true
        StartTrace.note(String(format: "request \(reqNo): http \(code) after %.2fs", took))
        if code == 206, !usedFinal { StreamMemo.learnTTFB(url, took) }
        Self.trace?("response \(code) \(h.value(forHTTPHeaderField: "Content-Range") ?? "")")
        // الرابط النهائي المحفوظ ما اشتغل؟ نرجع للأصلي (يحولنا من جديد) بدون ما نحسبها محاولة
        if code >= 400, usedFinal {
            forgetFinal()
            completionHandler(.cancel)
            return
        }
        switch code {
        case 206:
            guard let r = Self.contentRange(h), r.a == reqStart else { failHard("Content-Range غير صحيح", reject: false); completionHandler(.cancel); return }
            if r.total > 0 {
                if size > 0, size != r.total { failHard("حجم الملف تغيّر", reject: false); completionHandler(.cancel); return }
                if size < 0 { size = r.total }
            } else if size < 0 {
                failHard("السيرفر ما يعطي حجم الملف", reject: false); completionHandler(.cancel); return
            }
            // طلبنا مفتوح وجاء مقطوع؟ السيرفر ما يدعم الطلب المفتوح: نكمل بقطع أكبر ومتسلسلة
            if reqEndAsked == nil, r.b + 1 < size, !chunked { chunked = true; Self.trace?("server truncates open range -> chunked") }
            reqLast = r.b
            if let f = h.url, f != url { finalURL = f; Self.setFinal(url, f) }
            if openState == 1 { openState = 2 }
            completionHandler(.allow)
        case 200:
            // السيرفر تجاهل Range: ما نقدر نقفز ولا نكمل بأجزاء — MPV يشغله عادي
            failHard("السيرفر ما يدعم Range", reject: false)
            completionHandler(.cancel)
        case 416:
            if size > 0, reqStart >= size { Self.trace?("416 at EOF") } else { failHard("416", reject: false) }
            completionHandler(.cancel)
        case 401, 403, 407:
            failHard("رفض السيرفر الحساب (\(code))", reject: true)
            completionHandler(.cancel)
        case 429:
            rateHits += 1
            if rateHits > 3 { failHard("429 متكرر", reject: true) }
            else { retryAt = Date().addingTimeInterval(Self.retryAfter(h) ?? min(30, pow(2, Double(rateHits)))); Self.trace?("429: retry in \(retryAt.timeIntervalSinceNow)s") }
            completionHandler(.cancel)
        case 408, 500...599:
            failTransient("http \(code)")
            completionHandler(.cancel)
        default:
            failHard("http \(code)", reject: false, .gone)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive data: Data) {
        cond.lock(); defer { cond.unlock() }
        guard t === task, !cancelling, !cancelled else { return }
        attempts = 0; rateHits = 0               // وصلت بيانات = الاتصال سليم
        lastByteAt = Date(); reqBytes += Int64(data.count)
        if let f = firstByteAt {
            let dt = lastByteAt.timeIntervalSince(f)
            if dt > 0.05 { rate = Double(reqBytes) / dt }
        } else { firstByteAt = lastByteAt; StartTrace.note("request \(reqNo): first bytes") }
        if size > 0 { capture(winEnd, data) }
        win.append(data)
        trim()
        if !suspended, winEnd - pos >= Self.aheadMax {
            suspended = true
            t.suspend()                          // البفر وصل حده: نوقف الاستلام لين MPV يستهلك
        }
        cond.broadcast()
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        ConnGate.release(self)                   // (قبل القفل — ما نمسك قفلين)
        cond.lock(); defer { cond.broadcast(); cond.unlock() }
        guard t === task else { return }
        task = nil
        suspended = false
        let intentional = cancelling
        cancelling = false
        if intentional || cancelled { return }
        if let e = error as? URLError, e.code == .cancelled { return }      // انلغى من ردّ السيرفر (الحالة محدّثة فوق)
        if let error {
            let c = (error as? URLError)?.code
            // الوجهة المحفوظة (بعد التحويل) ماتت: كنا نعيد عليها هي نفسها كل مرة
            if usedFinal, !gotHeaders, c != .notConnectedToInternet { forgetFinal(); return }
            let dead: [URLError.Code] = [.cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .timedOut, .notConnectedToInternet]
            failTransient("error \((error as NSError).code)", c.map(dead.contains) == true ? .unreachable : .server)
        } else if reqLast >= 0, winEnd <= reqLast {
            failTransient("الرد انقطع بدري")
        }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var q = request
        q.setValue(ua, forHTTPHeaderField: "User-Agent")
        q.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let r = t.originalRequest?.value(forHTTPHeaderField: "Range") { q.setValue(r, forHTTPHeaderField: "Range") }
        cond.lock()
        if t === task { lastByteAt = Date(); StartTrace.note(String(format: "request \(reqNo): redirect \(response.statusCode) after %.2fs", lastByteAt.timeIntervalSince(reqAt))) }
        cond.unlock()
        completionHandler(q)
    }

    /// أوقات الشبكة الفعلية لكل خطوة (تحويل = خطوة لحالها)
    func urlSession(_ s: URLSession, task t: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
        func ms(_ a: Date?, _ b: Date?) -> String { if let a, let b { return "\(Int(b.timeIntervalSince(a) * 1000))" }; return "-" }
        for (i, x) in m.transactionMetrics.enumerated() where x.resourceFetchType == .networkLoad {
            let code = (x.response as? HTTPURLResponse)?.statusCode ?? 0
            StartTrace.note("network ms, hop \(i + 1): http=\(code) reused=\(x.isReusedConnection) dns=\(ms(x.domainLookupStartDate, x.domainLookupEndDate)) connect=\(ms(x.connectStartDate, x.connectEndDate)) ttfb=\(ms(x.requestStartDate, x.responseStartDate))", late: true)
        }
    }

    func urlSession(_ s: URLSession, didBecomeInvalidWithError error: Error?) {
        ConnGate.release(self)
    }

    // MARK: البفر

    private func trim() {
        guard win.count > Self.windowMax else { return }
        let want = Int(max(0, min(pos - Self.backKeep - winStart, Int64(win.count))))
        guard want >= 2 * 1024 * 1024 else { return }
        win.removeSubrange(win.startIndex..<(win.startIndex + want))
        winStart += Int64(want)
    }

    /// يجمع قطع أول الملف وآخره (كاملة ١ ميقا) من الطلب الجاري عشان تنحفظ بالجهاز
    private func capture(_ off: Int64, _ d: Data) {
        var o = off
        var used = 0
        let total = d.count
        while used < total {
            let idx = o / Int64(Self.chunk)
            let cStart = idx * Int64(Self.chunk)
            let cEnd = min(cStart + Int64(Self.chunk), size)
            let take = min(total - used, Int(cEnd - o))
            if take <= 0 { break }
            if (idx < Self.headChunks || idx >= tailFrom), chunks[idx] == nil {
                if o == cStart { asm = Asm(idx: idx, data: Data()) }
                if let a = asm, a.idx == idx, Int64(a.data.count) == o - cStart {
                    let lo = d.startIndex + used
                    asm!.data.append(d.subdata(in: lo..<(lo + take)))
                    if Int64(asm!.data.count) == cEnd - cStart {
                        let done = asm!.data
                        chunks[idx] = done
                        asm = nil
                        if idx == 0, !tailPlanned {
                            // الفهرس: لو بأول الملف ما نحتاج آخره. لو بآخره نحمل منه بس (مو ٥ ميقا ثابتة)
                            tailPlanned = true
                            let ts = Self.tailPlan(head: done, total: size) ?? Self.cuesPlan(head: done, total: size)
                            if done.count > 8, done[done.startIndex + 4] == 0x66, done[done.startIndex + 5] == 0x74 { StreamMemo.learnTail(url, ts != nil) }          // ftyp
                            tailFrom = ts.map { max(1, $0 / Int64(Self.chunk)) } ?? .max
                            Self.trace?("tailFrom=\(tailFrom)")
                        }
                    }
                }
            }
            o += Int64(take); used += take
        }
    }

    private func isEdge(_ i: Int64) -> Bool { i < Self.headChunks || (size > 0 && i >= tailFrom) }

    // MARK: الفهرس (MP4)

    /// يقرا صناديق MP4 من أول الملف: وين الفهرس (moov)؟ nil = بأول الملف أو الملف مو MP4 (ما نحتاج آخره)، وإلا وين يبدأ بالبايت.
    /// ما قدر يعرف (الرأس أطول من اللي نزل) = آخر ٥ ميقا
    static func tailPlan(head: Data, total: Int64) -> Int64? {
        let b = [UInt8](head)
        func u32(_ o: Int) -> Int64 { var v: Int64 = 0; for k in 0..<4 { v = (v << 8) + Int64(b[o + k]) }; return v }
        func type(_ o: Int) -> String { String(decoding: b[(o+4)..<(o+8)], as: UTF8.self) }
        guard b.count >= 16, type(0) == "ftyp" else { return nil }        // مو MP4 (مثل MKV): يشتغل بدون آخره
        var off = 0
        while off + 8 <= b.count {
            var sz = u32(off)
            if sz == 1 { guard off + 16 <= b.count else { break }; sz = (u32(off + 8) << 32) + u32(off + 12) }
            else if sz == 0 { sz = total - Int64(off) }
            let t = type(off)
            if t == "moov" { return nil }
            if t == "mdat" { let end = Int64(off) + sz; return end < total ? end : nil }
            guard sz >= 8 else { break }
            off += Int(sz)
        }
        return max(0, total - tailBytes)
    }

    /// MKV: وين فهرس القفز (Cues) من جدول أول الملف؟ يقراه المشغل لما تكمل من نص الفيلم. ينحفظ مع أول الملف
    /// = المرة الجاية يروح لمكانك بطلب واحد. nil = مو MKV، أو الفهرس بأول الملف، أو أكبر من ٨ ميقا
    static func cuesPlan(head: Data, total: Int64) -> Int64? {
        let b = [UInt8](head.prefix(64 * 1024))
        /// رقم العنصر (مع علامة الطول) وحجمه: (الرقم، بداية المحتوى، الحجم)
        func element(_ o: Int) -> (id: UInt32, body: Int, size: Int64)? {
            guard o < b.count, b[o] != 0 else { return nil }
            let il = b[o].leadingZeroBitCount + 1
            guard il <= 4, o + il < b.count else { return nil }
            var id: UInt32 = 0
            for k in 0..<il { id = (id << 8) | UInt32(b[o + k]) }
            let so = o + il
            guard b[so] != 0 else { return nil }
            let sl = b[so].leadingZeroBitCount + 1
            guard so + sl <= b.count else { return nil }
            var v = Int64(b[so]) & ((1 << (8 - sl)) - 1), unknown = v == (1 << (8 - sl)) - 1
            for k in 1..<max(sl, 1) { v = (v << 8) | Int64(b[so + k]); if b[so + k] != 0xFF { unknown = false } }
            return (id, so + sl, unknown ? .max : v)
        }
        guard let h = element(0), h.id == 0x1A45DFA3, h.size < 4096, let seg = element(h.body + Int(h.size)), seg.id == 0x18538067 else { return nil }
        var o = seg.body
        while let e = element(o), e.size < Int64(b.count) {
            let end = e.body + Int(e.size)
            if e.id == 0x114D9B74 {          // SeekHead
                var p = e.body
                while p < end, let k = element(p), k.size < 256 {
                    let ke = k.body + Int(k.size)
                    if k.id == 0x4DBB, ke <= b.count {
                        var q = k.body, cues = false, at: Int64?
                        while q < ke, let x = element(q), x.size <= 8, x.body + Int(x.size) <= b.count {
                            let v = b[x.body..<(x.body + Int(x.size))]
                            if x.id == 0x53AB { cues = v.elementsEqual([0x1C, 0x53, 0xBB, 0x6B]) }
                            if x.id == 0x53AC { at = v.reduce(Int64(0)) { ($0 << 8) | Int64($1) } }
                            q = x.body + Int(x.size)
                        }
                        if cues, let at, at >= 0, at < total {
                            let abs = Int64(seg.body) + at
                            return abs >= headChunks * Int64(chunk) && abs < total && total - abs <= 8 * 1024 * 1024 ? abs : nil
                        }
                    }
                    p = ke
                }
                return nil
            }
            if e.id == 0x1F43B675 { return nil }          // بدأ الفيديو قبل الجدول
            o = end
        }
        return nil
    }

    // MARK: الحفظ بالجهاز (أول الملف + آخره) — تكمل نفس الفيلم/الحلقة = يفتح بدون شبكة

    private static let diskDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("urrox-stream", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let maxDiskFiles = 20             // ~٢٠ فيلم/حلقة

    private var diskFile: URL {
        // الاسم من الرابط بدون اسم المستخدم/كلمة السر (آخر جزء: رقم الفيلم والصيغة)
        let key = url.pathComponents.suffix(1).joined() + "-" + String(url.absoluteString.hashValueStable, radix: 36)
        return Self.diskDir.appendingPathComponent(key + ".cache")
    }

    /// صيغة الملف: ["URX2"][الحجم 8][عدد القطع 4][حجم القطعة 4][وقت الرابط النهائي 8][طوله 4 + نصه]
    /// [لكل قطعة: رقمها 8 + طولها 4 + بياناتها]
    private static let magic = Data("URX2".utf8)
    private func loadDisk() -> Bool {
        guard let d = try? Data(contentsOf: diskFile, options: .mappedIfSafe), d.count > 24, d.prefix(4) == Self.magic else { return false }
        var o = 4
        func int<T: FixedWidthInteger>(_: T.Type) -> T? {
            guard o + MemoryLayout<T>.size <= d.count else { return nil }
            let v = d.subdata(in: o..<(o + MemoryLayout<T>.size)).withUnsafeBytes { $0.loadUnaligned(as: T.self) }
            o += MemoryLayout<T>.size
            return T(littleEndian: v)
        }
        guard let total = int(Int64.self), total > 0, let n = int(UInt32.self), let csz = int(UInt32.self), Int(csz) == Self.chunk,
              let ft = int(UInt64.self), let fl = int(UInt32.self), o + Int(fl) <= d.count else { return false }
        // الرابط النهائي (بعد التحويل) لو عمره أقل من ساعة: الطلبات تروح له مباشرة (لو انتهى نرجع للأصلي لحالنا)
        let fs = String(decoding: d.subdata(in: o..<(o + Int(fl))), as: UTF8.self)
        o += Int(fl)
        if finalURL == nil, !fs.isEmpty, Date().timeIntervalSince1970 - Double(ft) < 3600, let f = URL(string: fs) {
            finalURL = f
            Self.setFinal(url, f)
        }
        var got: [Int64: Data] = [:]
        for _ in 0..<n {
            guard let i = int(Int64.self), let len = int(UInt32.self), o + Int(len) <= d.count else { return false }
            got[i] = d.subdata(in: o..<(o + Int(len)))
            o += Int(len)
        }
        guard got[0] != nil else { return false }
        size = total
        tailFrom = got.keys.filter { $0 >= Self.headChunks }.min() ?? .max
        tailPlanned = true
        chunks = got
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: diskFile.path)
        return true
    }

    private func saveDisk() {
        cond.lock()
        let total = size
        let edge = chunks.filter { isEdge($0.key) }
        let fin = finalURL
        cond.unlock()
        guard total > 0, edge[0] != nil, edge.count >= 2 else { return }
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(Self.magic)
        put(total); put(UInt32(edge.count)); put(UInt32(Self.chunk))
        // الرابط بعد التحويل فيه كلمة مرور الحساب؟ ما ينكتب بالجهاز (يتجدد من السيرفر)
        let parts = url.pathComponents, secret = parts.count >= 4 ? parts[parts.count - 2] : ""
        let keep = fin.map { secret.isEmpty || !($0.absoluteString.removingPercentEncoding ?? $0.absoluteString).contains(secret) } ?? false
        let fs = Data((keep ? fin!.absoluteString : "").utf8)
        put(UInt64(Date().timeIntervalSince1970)); put(UInt32(fs.count)); d.append(fs)
        for (i, c) in edge.sorted(by: { $0.key < $1.key }) { put(i); put(UInt32(c.count)); d.append(c) }
        let file = diskFile
        DispatchQueue.global(qos: .utility).async {
            try? d.write(to: file, options: .atomic)
            // نخلي آخر ٢٠ بس
            let fm = FileManager.default
            let all = (try? fm.contentsOfDirectory(at: Self.diskDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            guard all.count > Self.maxDiskFiles else { return }
            let sorted = all.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
            sorted.prefix(all.count - Self.maxDiskFiles).forEach { try? fm.removeItem(at: $0) }
        }
    }
}

/// الاسم القديم (باقي عشان أدوات الاختبار)
typealias ParallelStream = PersistentStream

private extension String {
    /// رقم ثابت من النص (hashValue يتغير مع كل تشغيل للتطبيق)
    var hashValueStable: UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}

#if canImport(Libmpv)
// MARK: ربطه بـ MPV (بروتوكول urrox://)

enum MPVStreamProtocol {
    static let scheme = "urrox"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var links: [(id: String, url: URL)] = []
    /// الرابط اللي نعطيه MPV: urrox://رقم — الرابط الحقيقي (فيه بيانات الدخول) يبقى عندنا وما يطلع بأي سجل
    static func wrap(_ u: URL) -> String {
        let id = UUID().uuidString
        lock.withLock { links.append((id, u)); if links.count > 8 { links.removeFirst() } }
        return scheme + "://" + id
    }
    static func link(_ uri: String) -> URL? {
        let id = String(uri.dropFirst(scheme.count + 3))
        return lock.withLock { links.last { $0.id == id }?.url }
    }
    static func register(_ m: OpaquePointer) {
        _ = mpv_stream_cb_add_ro(m, scheme, nil, mpvStreamOpen)
    }
}

private func mpvStreamOpen(_ ud: UnsafeMutableRawPointer?, _ uri: UnsafeMutablePointer<CChar>?, _ info: UnsafeMutablePointer<mpv_stream_cb_info>?) -> Int32 {
    guard let uri, let info else { return MPV_ERROR_LOADING_FAILED.rawValue }
    guard let u = MPVStreamProtocol.link(String(cString: uri)) else { return MPV_ERROR_LOADING_FAILED.rawValue }
    let st = PersistentStream.take(u)
    guard st.open() else {
        st.close()
        PersistentStream.quiesce(timeout: 0.6)        // ما نخلي MPV يفتح التشغيل العادي وطلبنا لسا ما انتهى
        return MPV_ERROR_LOADING_FAILED.rawValue
    }
    info.pointee.cookie = Unmanaged.passRetained(st).toOpaque()
    info.pointee.read_fn = { c, buf, n in
        guard let c, let buf else { return -1 }
        return Unmanaged<PersistentStream>.fromOpaque(c).takeUnretainedValue().read(buf, Int(min(n, UInt64(Int32.max))))
    }
    info.pointee.seek_fn = { c, off in
        guard let c else { return Int64(MPV_ERROR_GENERIC.rawValue) }
        let r = Unmanaged<PersistentStream>.fromOpaque(c).takeUnretainedValue().seek(off)
        return r < 0 ? Int64(MPV_ERROR_GENERIC.rawValue) : r
    }
    info.pointee.size_fn = { c in
        guard let c else { return Int64(MPV_ERROR_UNSUPPORTED.rawValue) }
        return Unmanaged<PersistentStream>.fromOpaque(c).takeUnretainedValue().size
    }
    info.pointee.cancel_fn = { c in
        guard let c else { return }
        Unmanaged<PersistentStream>.fromOpaque(c).takeUnretainedValue().cancel()
    }
    info.pointee.close_fn = { c in
        guard let c else { return }
        let st = Unmanaged<PersistentStream>.fromOpaque(c)
        st.takeUnretainedValue().close()
        st.release()
    }
    return 0
}
#endif
