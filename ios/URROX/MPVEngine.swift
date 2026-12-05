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
        let b = UIScreen.main.bounds.size
        return CGSize(width: max(b.width, b.height), height: min(b.width, b.height))
    }()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        clipsToBounds = true
        metal.contentsScale = UIScreen.main.nativeScale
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
        d.set("طفى عند: \(stage)" + (tail.isEmpty ? "" : "\n" + tail), forKey: crashKey)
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
        opt("log-file", Self.logPath)
        opt("msg-level", "all=warn,cplayer=info,ffmpeg=v,stream=v")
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
        opt("video-rotate", "no")
        opt("ao", "audiounit")
        opt("audio-buffer", "0.5")              // بفر صوت أكبر شوي = ما يقطع
        opt("video-sync", "audio")
        opt("framedrop", "vo")                  // لو العرض تأخر يرمي صورة بدل ما يقطع الصوت
        opt("vd-lavc-threads", "0")
        opt("keep-open", "yes")                 // آخر الملف: يوقف على آخر صورة (ما يمسح المشغل)
        opt("idle", "yes")
        // بداية سريعة مع سيرفرات IPTV:
        //  - فحص الملف قصير (الافتراضي يقرا ٥ ميقا ويحلل ٥ ثواني قبل ما يبدأ = بطء)
        //  - القفز لمكانك على أقرب صورة كاملة (بدل ما يفك من قبلها للثانية بالضبط)
        //  - يعبي ثانيتين قبل ما يبدأ وبعد أي توقف (ما يقطع الصوت كل شوي)
        opt("demuxer-lavf-probesize", "1000000")
        opt("demuxer-lavf-analyzeduration", "1.5")
        opt("demuxer-lavf-o", "fflags=+fastseek")
        opt("hr-seek", "no")
        opt("cache", "yes")
        opt("cache-pause-initial", "yes")
        opt("cache-pause-wait", "1")
        opt("cache-secs", "60")
        opt("demuxer-readahead-secs", "60")
        opt("demuxer-max-bytes", "150MiB")
        opt("demuxer-max-back-bytes", "30MiB")
        opt("force-seekable", "yes")
        opt("network-timeout", "20")
        opt("user-agent", "IPTVSmartersPro")
        // اتصال واحد يتكرر استخدامه (بدل اتصال جديد مع كل قفزة بالملف — كل اتصال بسيرفرك ياخذ ~١.٣ ث)
        opt("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=4,multiple_requests=1,seekable=1")
        // MKV: لا يقرا أول الملف عشان يحسب وقت البداية، ولا يرجع لورا عشان الترجمة (قفزات = طلبات زيادة)
        opt("demuxer-mkv-probe-start-time", "no")
        opt("demuxer-mkv-subtitle-preroll", "no")
        opt("subs-match-os-language", "yes")
        opt("subs-fallback", "yes")
        opt("sub-auto", "no")                   // ما يدور على ملفات ترجمة بالسيرفر (طلبات زيادة قبل البداية)
        guard mpv_initialize(m) >= 0 else { mpv_terminate_destroy(m); mpv = nil; mark(nil); return false }
        MPVStreamProtocol.register(m)            // urrox:// = التحميل المتوازي (أفلام وحلقات)
        mpv_set_wakeup_callback(m, mpvWakeup, Unmanaged.passUnretained(self).toOpaque())
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set("vid", "no") }            // يمنع الشاشة السودا لما ترجع
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set("vid", "auto") }
        }
        return true
    }

    /// الأحداث بالخلفية: نهتم بنهاية الملف بس (خلص أو خطأ)
    nonisolated fileprivate func drain() {
        events.async { [weak self] in
            guard let self else { return }
            while let m = self.mpv, let e = mpv_wait_event(m, 0), e.pointee.event_id != MPV_EVENT_NONE {
                let id = e.pointee.event_id
                if id == MPV_EVENT_FILE_LOADED {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.loadedAt = Date().timeIntervalSince(self.t0) } }
                }
                if id == MPV_EVENT_PLAYBACK_RESTART {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.firstFrame() } }
                }
                if e.pointee.event_id == MPV_EVENT_END_FILE, let d = e.pointee.data {
                    let reason = d.assumingMemoryBound(to: mpv_event_end_file.self).pointee.reason
                    let error = reason == MPV_END_FILE_REASON_ERROR
                    let eof = reason == MPV_END_FILE_REASON_EOF
                    if error || eof {
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.mark(nil); self.onEnd?(error) } }
                    }
                }
            }
        }
    }

    // MARK: التشغيل

    private func firstFrame() {
        guard !restarted else { return }
        restarted = true
        showVideo(true)
        let total = Date().timeIntervalSince(t0)
        // كم مرة اتصل بالسيرفر (من سجل MPV): كل اتصال ~ وقت رد السيرفر
        var opens = 0
        if let txt = try? String(contentsOfFile: Self.logPath, encoding: .utf8) {
            let part = txt.components(separatedBy: "loadfile-mark").last ?? txt
            opens = part.components(separatedBy: "\n").filter { $0.contains("Opening '") || $0.contains("Opening http") || $0.contains("[stream] Opening") }.count
        }
        lastDetail = String(format: "فتح الملف %.1f ث · أول صورة %.1f ث · اتصالات %d", loadedAt ?? 0, total, opens)
    }

    /// يفتح الرابط من [start] ثانية. false = ما قدر يتجهز
    /// parallel: الأفلام والحلقات تتحمل بعدة اتصالات مع بعض (أسرع بكثير مع سيرفرات IPTV)
    func load(_ url: URL, start: Double, parallel: Bool = false) -> Bool {
        guard setup() else { return false }
        mark("فتح الفيديو")
        t0 = Date(); loadedAt = nil; restarted = false; lastDetail = ""
        showVideo(false)                                  // آخر صورة من الفيلم اللي قبل ما تطلع — نخفي لين أول صورة جديدة
        command("print-text", ["loadfile-mark"])         // علامة بالسجل: نعد الاتصالات من هنا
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

    var time: Double { double("time-pos") }
    var duration: Double { double("duration") }
    var paused: Bool { flag("pause") }
    var waiting: Bool { flag("paused-for-cache") || flag("seeking") }

    // MARK: الصوت والترجمة
    struct Track { let id: String; let name: String; let audio: Bool }
    func tracks() -> [Track] {
        let n = Int(double("track-list/count"))
        guard n > 0 else { return [] }
        var out: [Track] = []
        for i in 0..<n {
            let type = string("track-list/\(i)/type") ?? ""
            guard type == "audio" || type == "sub" else { continue }
            let id = string("track-list/\(i)/id") ?? ""
            let title = string("track-list/\(i)/title") ?? ""
            let lang = string("track-list/\(i)/lang") ?? ""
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
    private func set(_ name: String, _ value: String) {
        guard let m = mpv else { return }
        mpv_set_property_string(m, name, value)
    }
    private func double(_ name: String) -> Double {
        guard let m = mpv else { return 0 }
        var v = Double()
        return mpv_get_property(m, name, MPV_FORMAT_DOUBLE, &v) >= 0 && v.isFinite ? v : 0
    }
    private func flag(_ name: String) -> Bool {
        guard let m = mpv else { return false }
        var v = Int32()
        return mpv_get_property(m, name, MPV_FORMAT_FLAG, &v) >= 0 && v != 0
    }
    private func string(_ name: String) -> String? {
        guard let m = mpv, let c = mpv_get_property_string(m, name) else { return nil }
        defer { mpv_free(c) }
        return String(cString: c)
    }
    private func command(_ name: String, _ args: [String]) {
        guard let m = mpv else { return }
        var cargs: [UnsafePointer<CChar>?] = ([name] + args).map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        mpv_command_async(m, 0, &cargs)
    }
}
