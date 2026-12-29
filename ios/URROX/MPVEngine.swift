import UIKit
import Libmpv

// محرك MPV (مبني على FFmpeg): يشغّل كل الصيغ ويفتح ملفات سيرفرات IPTV بسرعة.
// مبني على مثال MPVKit الرسمي للآيفون (Metal عن طريق MoltenVK) — وتجنبنا أسباب الكراش المعروفة:
//  1) طبقة CAMetalLayer حقيقية ومقاسها مو صفر قبل ما يبدأ (طبقة بمقاس صفر = كراش)
//  2) كل الإعدادات قبل mpv_initialize، والإنشاء على الخيط الرئيسي
//  3) الأحداث تنقرا بالخلفية (طابور منفصل) وما نلمس الواجهة منها
//  4) مشغل واحد طول عمر التطبيق (ما ينهدم وينبني مع كل تشغيل)
// ملاحظة للتشغيل من Xcode: «Metal API Validation» لازم مقفل بالـ Scheme (وإلا Xcode نفسه يوقف التطبيق مع بعض الفيديوهات)
// — البناء من GitHub (IPA) ما يتأثر.

/// طبقة العرض: MoltenVK أحيانا يحط مقاسها 1×1 عشان يخلص العرض = وميض/شاشة سودا — نتجاهل هالمقاس
final class MPVMetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue } }
    }
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            // ما ننتظر الخيط الرئيسي من خيط العرض (الانتظار ممكن يعلّق التطبيق لو الرئيسي ينتظر MPV)
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
}

/// شاشة MPV (وحدة، تنتقل بين الشاشة الصغيرة وملء الشاشة)
/// MPV يحسب مكان الفيديو من مقاس الطبقة وقت ما يبدأ وما يتحدث لو كبرت أو صغرت
/// (هذا اللي كان يخلي الفيديو صغير فوق باليسار). الحل: طبقة العرض مقاسها ثابت دايم (الشاشة بالعرض)،
/// ونصغرها/نكبرها بالتحويل (scale) عشان تملى المكان اللي هي فيه — MPV ما يحس بأي تغيير
final class MPVView: UIView {
    let metal = MPVMetalLayer()
    /// المقاس الثابت (نقاط): الشاشة بالعرض
    static let fixed: CGSize = {
        let b = Screen.full
        return CGSize(width: max(b.width, b.height), height: min(b.width, b.height))
    }()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        clipsToBounds = true
        metal.contentsScale = Screen.nativeScale
        metal.framebufferOnly = true
        metal.backgroundColor = UIColor.black.cgColor
        metal.bounds = CGRect(origin: .zero, size: Self.fixed)
        metal.position = CGPoint(x: Self.fixed.width / 2, y: Self.fixed.height / 2)
        layer.addSublayer(metal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let f = Self.fixed
        let k = min(bounds.width / f.width, bounds.height / f.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metal.position = CGPoint(x: bounds.midX, y: bounds.midY)
        metal.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
        CATransaction.commit()
    }
}

/// تنبيه MPV (يجي من خيط داخلي في MPV): دالة عادية بدون أي ارتباط بالواجهة
private func mpvWakeup(_ ctx: UnsafeMutableRawPointer?) {
    guard let ctx else { return }
    Unmanaged<MPVEngine>.fromOpaque(ctx).takeUnretainedValue().drain()
}

@MainActor
final class MPVEngine {
    // حماية من الكراش: نعلّم قبل ما يبدأ MPV ونشيل العلامة أول ما يشتغل.
    // لو التطبيق طفى والعلامة موجودة = MPV طيّح التطبيق → المرة الجاية يرجع «تلقائي» ونحفظ السبب
    nonisolated static let pendingKey = "mpvPending"
    nonisolated static let crashKey = "mpvCrash"
    nonisolated static var logPath: String {
        (NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()) + "/mpv.log"
    }
    /// يتنادى أول ما يفتح التطبيق
    nonisolated static func recoverFromCrash() {
        let d = UserDefaults.standard
        // بقايا VLC القديم: نمسحها (أوقاته وذاكرته ما تنفع مع MPV)
        if d.object(forKey: "vlcSafe") != nil {
            ["vlcSafe", "engineTimes", "engineMemo"].forEach(d.removeObject(forKey:))
            if d.string(forKey: "enginePref") == "vlc" { d.set("mpv", forKey: "enginePref") }
        }
        guard let stage = d.string(forKey: pendingKey) else { return }
        d.removeObject(forKey: pendingKey)
        d.set("auto", forKey: "enginePref")
        // آخر سطور سجل MPV (توضح وين وقف)
        var tail = ""
        if let txt = try? String(contentsOfFile: logPath, encoding: .utf8) {
            tail = txt.split(separator: "\n").suffix(6).joined(separator: "\n")
        }
        d.set("طفى عند: \(stage)" + (tail.isEmpty ? "" : "\n" + LinkMask.scrub(tail)), forKey: crashKey)
        try? FileManager.default.removeItem(atPath: logPath)
    }
    private func mark(_ stage: String?) {
        if let stage { UserDefaults.standard.set(stage, forKey: Self.pendingKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.pendingKey) }
    }
    /// اشتغل (أو وقف بشكل طبيعي) — نشيل علامة الكراش
    func started() { mark(nil); UserDefaults.standard.removeObject(forKey: Self.crashKey) }

    static let shared = MPVEngine()
    let view = MPVView()
    nonisolated(unsafe) private var mpv: OpaquePointer?
    private let events = DispatchQueue(label: "urrox.mpv.events", qos: .userInitiated)

    /// انتهى الملف: true = خطأ (ما قدر يفتحه)، false = خلص عادي
    var onEnd: ((Bool) -> Void)?
    /// تفاصيل آخر فتح: كم أخذ فتح الملف، وكم أخذ لين أول صورة، وكم طلب للسيرفر
    private(set) var lastDetail = ""
    private var t0 = Date()
    private var loadedAt: Double?
    private var restarted = false

    private init() {}

    /// يتجهز مرة وحدة (أول تشغيل بـ MPV)
    private func setup() -> Bool {
        if mpv != nil { return true }
        mark("التجهيز")
        guard let m = mpv_create() else { mark(nil); return false }
        mpv = m
        try? FileManager.default.removeItem(atPath: Self.logPath)
        // (log-file يكتب كل شي ومعه رابط البث كامل مهما كان مستوى السجل = كلمة المرور بملف. الحين ناخذ التحذيرات بس وننقص منها الروابط)
        opt("msg-level", "all=warn")                 // السجل للأخطاء بس (أخف)
        // شيدرات العرض تنحفظ: أول تشغيل بس يجهزها، بعدها يفتح على طول
        let cache = (NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()) + "/mpv-shaders"
        try? FileManager.default.createDirectory(atPath: cache, withIntermediateDirectories: true)
        opt("gpu-shader-cache-dir", cache)
        // الشاشة: نفس طريقة مثال MPVKit الرسمي بالضبط (رقم الطبقة كـ int64)
        let wid = Int64(Int(bitPattern: Unmanaged.passUnretained(view.metal).toOpaque()))
        var w = wid
        mpv_set_option(m, "wid", MPV_FORMAT_INT64, &w)
        opt("vo", "gpu-next")
        opt("gpu-api", "vulkan")
        opt("hwdec", "videotoolbox")
        opt("ao", "audiounit")
        for (k, v) in MPVOptions.common { opt(k, v) }
        guard mpv_initialize(m) >= 0 else { mpv_terminate_destroy(m); mpv = nil; mark(nil); return false }
        mpv_request_log_messages(m, "warn")
        MPVStreamProtocol.register(m)            // urrox:// = التحميل المتوازي (أفلام وحلقات)
        // الحالة توصلنا من MPV بنفسه (على خيطه) — الواجهة ما تسأل وتنتظر أبدا.
        // (قبل: سؤال كل ربع ثانية من الخيط الرئيسي = يتعلق ثواني لما MPV مشغول بالفتح/تجهيز العرض)
        mpv_observe_property(m, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(m, 2, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(m, 3, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(m, 4, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(m, 5, "seeking", MPV_FORMAT_FLAG)
        mpv_observe_property(m, 6, "track-list/count", MPV_FORMAT_INT64)
        mpv_observe_property(m, 7, "eof-reached", MPV_FORMAT_FLAG)
        mpv_set_wakeup_callback(m, mpvWakeup, Unmanaged.passUnretained(self).toOpaque())
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set("vid", "no") }            // يمنع الشاشة السودا لما ترجع
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set("vid", "auto") }
        }
        return true
    }

    /// سطر تحذير بملف التشخيص (بدون أي رابط) — آخر سطوره تطلع لو MPV طيح التطبيق
    nonisolated private static func log(_ s: String) {
        let d = Data(LinkMask.scrub(s).utf8), u = URL(fileURLWithPath: logPath)
        if let h = try? FileHandle(forWritingTo: u) { defer { try? h.close() }; if (try? h.seekToEnd()) ?? 0 < 100_000 { h.write(d) } }
        else { try? d.write(to: u) }
    }

    /// الأحداث بالخلفية: نهتم بنهاية الملف بس (خلص أو خطأ)
    nonisolated fileprivate func drain() {
        events.async { [weak self] in
            guard let self else { return }
            while let m = self.mpv, let e = mpv_wait_event(m, 0), e.pointee.event_id != MPV_EVENT_NONE {
                let id = e.pointee.event_id
                if id == MPV_EVENT_PROPERTY_CHANGE, let d = e.pointee.data {
                    let p = d.assumingMemoryBound(to: mpv_event_property.self).pointee
                    self.state.apply(p, reply: e.pointee.reply_userdata)
                    // الصوت والترجمة تغيرت (الملف انفتح): نقراها هنا (خيط MPV — ما يعلق الواجهة)
                    if e.pointee.reply_userdata == 6 { self.state.setTracks(self.readTracks(m)) }
                    // keep-open=yes: MPV يوقف على آخر صورة وما يرسل END_FILE أبدا — كانت «الحلقة التالية» ما تشتغل لحالها.
                    // (لازم نكون فعلا بآخر الفيلم: انقطاع البث بالنص مو نهاية)
                    if e.pointee.reply_userdata == 7, self.state.reachedEnd(p) {
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.mark(nil); self.onEnd?(false) } }
                    }
                }
                if id == MPV_EVENT_START_FILE { self.state.begin(); StartTrace.note("mpv: start file") }
                if id == MPV_EVENT_LOG_MESSAGE, let d = e.pointee.data {
                    let l = d.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    Self.log("[\(String(cString: l.prefix))] \(String(cString: l.text))")
                }
                if id == MPV_EVENT_FILE_LOADED {
                    let now = Date()
                    StartTrace.note("mpv: file loaded (demuxer ready)")
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.loadedAt = now.timeIntervalSince(self.t0); self.loadedDate = now } }
                }
                if id == MPV_EVENT_PLAYBACK_RESTART {
                    let now = Date()
                    StartTrace.note("mpv: first frame")
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.firstFrame(now) } }
                }
                if e.pointee.event_id == MPV_EVENT_END_FILE, let d = e.pointee.data {
                    let reason = d.assumingMemoryBound(to: mpv_event_end_file.self).pointee.reason
                    let error = reason == MPV_END_FILE_REASON_ERROR
                    let eof = reason == MPV_END_FILE_REASON_EOF
                    if error { StartTrace.note("mpv: ended with error \(d.assumingMemoryBound(to: mpv_event_end_file.self).pointee.error)") }
                    if error || eof {
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.mark(nil); self.onEnd?(error) } }
                    }
                }
            }
        }
    }

    // MARK: التشغيل

    /// أوقات الفتح الفعلية (من خيط MPV نفسه — مو وقت ما وصل الخبر للواجهة)
    private(set) var loadDate: Date?
    private(set) var loadedDate: Date?
    private(set) var restartDate: Date?

    private func firstFrame(_ at: Date) {
        guard !restarted else { return }
        restarted = true
        restartDate = at
        showVideo(true)
        let total = at.timeIntervalSince(t0)
        lastDetail = String(format: "فتح الملف %.1f ث · أول صورة %.1f ث", loadedAt ?? 0, total)
    }

    /// يفتح الرابط من [start] ثانية. false = ما قدر يتجهز
    /// parallel: الأفلام والحلقات تتحمل بعدة اتصالات مع بعض (أسرع بكثير مع سيرفرات IPTV)
    func load(_ url: URL, start: Double, parallel: Bool = false) -> Bool {
        let cold = mpv == nil, s0 = Date()
        guard setup() else { return false }
        StartTrace.note(cold ? String(format: "mpv created in %.2fs", Date().timeIntervalSince(s0)) : "mpv ready")
        mark("فتح الفيديو")
        t0 = Date(); loadedAt = nil; restarted = false; lastDetail = ""
        state.reset()
        loadDate = t0; loadedDate = nil; restartDate = nil
        showVideo(false)                                  // آخر صورة من الفيلم اللي قبل ما تطلع — نخفي لين أول صورة جديدة
        set("pause", "no")
        set("vid", "auto")
        // مكان البداية كخيار عام قبل الفتح (صيغة loadfile تغيرت بين نسخ mpv — هذي تمشي مع الكل)
        set("start", start > 1 ? "\(Int(start))" : "none")
        command("loadfile", [parallel ? MPVStreamProtocol.wrap(url) : url.absoluteString, "replace"])
        return true
    }

    func stop() { mark(nil); showVideo(false); guard mpv != nil else { return }; command("stop", []) }
    private func showVideo(_ on: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        view.metal.opacity = on ? 1 : 0
        CATransaction.commit()
    }
    func pause(_ on: Bool) { set("pause", on ? "yes" : "no") }
    func seek(_ t: Double) { command("seek", [String(format: "%.2f", t), "absolute"]) }
    func setSpeed(_ r: Float) { set("speed", String(format: "%.2f", r)) }

    /// الحالة (آخر قيم وصلت من MPV — بدون انتظار)
    nonisolated let state = MPVState()
    var time: Double { state.time }
    var duration: Double { state.duration }
    var paused: Bool { state.paused }
    var waiting: Bool { state.waiting }

    // MARK: الصوت والترجمة
    struct Track: Sendable { let id: String; let name: String; let audio: Bool }
    func tracks() -> [Track] { state.tracks }
    /// تنادى من خيط أحداث MPV بس (القراءة هنا تنتظر MPV — مسموح على خيطه)
    nonisolated private func readTracks(_ m: OpaquePointer) -> [Track] {
        func str(_ name: String) -> String? {
            guard let c = mpv_get_property_string(m, name) else { return nil }
            defer { mpv_free(c) }
            return String(cString: c)
        }
        let n = Int(str("track-list/count") ?? "0") ?? 0
        guard n > 0 else { return [] }
        var out: [Track] = []
        for i in 0..<n {
            let type = str("track-list/\(i)/type") ?? ""
            guard type == "audio" || type == "sub" else { continue }
            let id = str("track-list/\(i)/id") ?? ""
            let title = str("track-list/\(i)/title") ?? ""
            let lang = str("track-list/\(i)/lang") ?? ""
            let name = [title, lang.uppercased()].filter { !$0.isEmpty }.joined(separator: " · ")
            out.append(Track(id: id, name: name.isEmpty ? "#\(id)" : name, audio: type == "audio"))
        }
        return out
    }
    func select(_ id: String?, audio: Bool) { set(audio ? "aid" : "sid", id ?? "no") }

    // MARK: أدوات
    /// خيار قبل التشغيل (نفس مثال MPVKit: set_option_string)
    private func opt(_ name: String, _ value: String) {
        guard let m = mpv else { return }
        mpv_set_option_string(m, name, value)
    }
    /// تغيير بدون انتظار (MPV ياخذ نسخة من القيمة على طول، وينفذ بالترتيب مع الأوامر)
    private func set(_ name: String, _ value: String) {
        guard let m = mpv else { return }
        let c = strdup(value)
        var p: UnsafeMutablePointer<CChar>? = c
        mpv_set_property_async(m, 0, name, MPV_FORMAT_STRING, &p)
        free(c)
    }
    private func command(_ name: String, _ args: [String]) {
        guard let m = mpv else { return }
        var cargs: [UnsafePointer<CChar>?] = ([name] + args).map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        mpv_command_async(m, 0, &cargs)
    }
}

/// آخر حالة وصلت من MPV (يكتبها خيط أحداث MPV، وتقراها الواجهة بدون انتظار)
final class MPVState: @unchecked Sendable {
    private let lock = NSLock()
    private var _time = 0.0, _duration = 0.0
    private var _paused = false, _cache = false, _seeking = false
    private var _tracks: [MPVEngine.Track] = []
    /// القيم المتأخرة من الملف السابق ما تنحسب على الجديد (كان ممكن موضع فيلم ينحفظ على فيلم ثاني)
    private var _open = true

    var time: Double { lock.withLock { _time } }
    var duration: Double { lock.withLock { _duration } }
    var paused: Bool { lock.withLock { _paused } }
    var waiting: Bool { lock.withLock { _cache || _seeking } }
    var tracks: [MPVEngine.Track] { lock.withLock { _tracks } }

    func begin() { lock.withLock { _open = true } }
    /// وصل آخر الملف فعلا؟
    func reachedEnd(_ p: mpv_event_property) -> Bool {
        guard p.format == MPV_FORMAT_FLAG, let d = p.data, d.load(as: Int32.self) != 0 else { return false }
        return lock.withLock { _open && _duration > 0 && _time >= _duration - 5 }
    }
    func reset() { lock.withLock { _open = false; _time = 0; _duration = 0; _cache = false; _seeking = false; _tracks = [] } }
    func setTracks(_ t: [MPVEngine.Track]) { lock.withLock { _tracks = t } }

    func apply(_ p: mpv_event_property, reply: UInt64) {
        let has = p.format != MPV_FORMAT_NONE && p.data != nil
        let dbl: Double = has && p.format == MPV_FORMAT_DOUBLE ? p.data!.load(as: Double.self) : 0
        let flg: Bool = has && p.format == MPV_FORMAT_FLAG ? p.data!.load(as: Int32.self) != 0 : false
        lock.withLock {
            switch reply {
            case 1, 2: guard _open else { return }
                if reply == 1 { _time = dbl.isFinite ? dbl : 0 } else { _duration = dbl.isFinite ? dbl : 0 }
            case 3: _paused = flg
            case 4: _cache = flg
            case 5: _seeking = flg
            default: break
            }
        }
    }
}
