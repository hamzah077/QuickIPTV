import UIKit
import Libmpv

// محرك MPV (مبني على FFmpeg): يفتح ملفات سيرفرات IPTV أسرع بكثير من VLC 3.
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
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.sync { super.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
}

/// شاشة MPV (وحدة، تنتقل بين الشاشة الصغيرة وملء الشاشة مثل شاشة آبل وVLC)
final class MPVView: UIView {
    let metal = MPVMetalLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        metal.contentsScale = UIScreen.main.nativeScale
        metal.framebufferOnly = true
        metal.backgroundColor = UIColor.black.cgColor
        // مقاس مبدئي بحجم الشاشة (مو صفر) — يتعدل مع أول ترتيب
        metal.frame = UIScreen.main.bounds
        layer.addSublayer(metal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metal.frame = bounds
        CATransaction.commit()
    }
}

@MainActor
final class MPVEngine {
    static let shared = MPVEngine()
    let view = MPVView()
    nonisolated(unsafe) private var mpv: OpaquePointer?
    private let events = DispatchQueue(label: "urrox.mpv.events", qos: .userInitiated)

    /// انتهى الملف: true = خطأ (ما قدر يفتحه)، false = خلص عادي
    var onEnd: ((Bool) -> Void)?

    private init() {}

    /// يتجهز مرة وحدة (أول تشغيل بـ MPV)
    private func setup() -> Bool {
        if mpv != nil { return true }
        guard let m = mpv_create() else { return false }
        mpv = m
        mpv_request_log_messages(m, "no")
        var layer: CAMetalLayer = view.metal
        mpv_set_option(m, "wid", MPV_FORMAT_INT64, &layer)
        set("vo", "gpu-next")
        set("gpu-api", "vulkan")
        set("gpu-context", "moltenvk")
        set("hwdec", "videotoolbox")
        set("video-rotate", "no")
        set("keep-open", "yes")                 // آخر الملف: يوقف على آخر صورة (ما يمسح المشغل)
        set("idle", "yes")
        // بداية سريعة مع سيرفرات IPTV: بفر صغير يبدأ فيه، ويكمل يعبي ورا
        set("cache", "yes")
        set("cache-pause-initial", "no")
        set("cache-pause-wait", "1")
        set("demuxer-readahead-secs", "20")
        set("demuxer-max-bytes", "64MiB")
        set("network-timeout", "20")
        set("user-agent", "IPTVSmartersPro")
        set("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=4")
        set("subs-match-os-language", "yes")
        set("subs-fallback", "yes")
        set("sub-auto", "no")                   // ما يدور على ملفات ترجمة بالسيرفر (طلبات زيادة قبل البداية)
        guard mpv_initialize(m) >= 0 else { mpv_terminate_destroy(m); mpv = nil; return false }
        mpv_set_wakeup_callback(m, { ctx in
            guard let ctx else { return }
            let me = Unmanaged<MPVEngine>.fromOpaque(ctx).takeUnretainedValue()
            me.drain()
        }, Unmanaged.passUnretained(self).toOpaque())
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set("vid", "no") }            // يمنع الشاشة السودا لما ترجع
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set("vid", "auto") }
        }
        return true
    }

    /// الأحداث بالخلفية: نهتم بنهاية الملف بس (خلص أو خطأ)
    nonisolated private func drain() {
        events.async { [weak self] in
            guard let self else { return }
            while let m = self.mpv, let e = mpv_wait_event(m, 0), e.pointee.event_id != MPV_EVENT_NONE {
                if e.pointee.event_id == MPV_EVENT_END_FILE, let d = e.pointee.data {
                    let reason = d.assumingMemoryBound(to: mpv_event_end_file.self).pointee.reason
                    let error = reason == MPV_END_FILE_REASON_ERROR
                    let eof = reason == MPV_END_FILE_REASON_EOF
                    if error || eof {
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.onEnd?(error) } }
                    }
                }
            }
        }
    }

    // MARK: التشغيل

    /// يفتح الرابط من [start] ثانية. false = ما قدر يتجهز (نرجع لـ VLC)
    func load(_ url: URL, start: Double) -> Bool {
        guard setup() else { return false }
        set("pause", "no")
        set("vid", "auto")
        // مكان البداية كخيار عام قبل الفتح (صيغة loadfile تغيرت بين نسخ mpv — هذي تمشي مع الكل)
        set("start", start > 1 ? "\(Int(start))" : "none")
        command("loadfile", [url.absoluteString, "replace"])
        return true
    }

    func stop() { guard mpv != nil else { return }; command("stop", []) }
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
