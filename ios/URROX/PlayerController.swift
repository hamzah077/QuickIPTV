import AVFoundation
import AVKit
import Observation
import SwiftUI

/// المحرك: مشغل آبل (HLS/MP4 — يدعم صورة داخل صورة و AirPlay) أو MPV (كل الصيغ الثانية)
enum Engine { case av, mpv }

/// مشغل واحد مشترك: الشاشة الصغيرة وملء الشاشة يعرضون نفس المشغل = التكبير والتصغير بدون إعادة تحميل
@MainActor
@Observable
final class PlayerController {
    static let shared = PlayerController()

    let player = AVPlayer()
    /// محرك MPV (يتجهز أول ما تختاره)
    var mpv: MPVEngine { MPVEngine.shared }
    @ObservationIgnored private var mpvTimer: Timer?
    @ObservationIgnored private var lastMpvT: Double = -1
    @ObservationIgnored private var mpvTracksLoaded = false
    /// المحرك اللي تختاره من الإعدادات: auto (تلقائي: آبل ثم MPV) | mpv
    static var enginePref: String {
        get { UserDefaults.standard.string(forKey: "enginePref") == "mpv" ? "mpv" : "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "enginePref") }
    }
    /// شاشة مشغل آبل (وحدة، تنتقل بين الشاشة الصغيرة وملء الشاشة)
    let avView: PlayerLayerView = { let v = PlayerLayerView(); v.backgroundColor = .black; v.isUserInteractionEnabled = false; return v }()
    private(set) var engine: Engine = .av
    /// المشغل شغال (فيلم/بث/ميني) = الشاشة ما تنطفي، ولما يقفل ترجع للوضع العادي
    private(set) var req: PlayRequest? { didSet { UIApplication.shared.isIdleTimerDisabled = req != nil } }
    var queue: SeriesQueue?                 // حلقات المسلسل (السابقة/التالية)
    var channels: [Channel] = []            // قنوات التصنيف (المباشر: التالية/السابقة)

    // الحالة للواجهة
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var buffering = false
    private(set) var failed: String?
    var fullscreen = false
    /// الآيفون: الإعدادات (نافذة فوق الشاشة الرئيسية) مفتوحة — المشغل لازم ينعرض منها عشان يطلع فوقها، مو من الشاشة اللي وراها
    var overSheet = false
    @ObservationIgnored var closeSheet: (() -> Void)?
    /// لوح Info / Continue Watching مفتوح (عمودي): الصورة تطلع لفوق وتفسح للقائمة (نفس الجديد)
    var cwTray = false
    /// ملء الشاشة: سحب الإغلاق لتحت — الفيديو يتبع إصبعك (نقاط)
    var dismissDy: CGFloat = 0
    /// سرعة إصبعك لحظة ما فلت (نقطة/ثانية): الإغلاق يكمل منها
    @ObservationIgnored var dismissV: CGFloat = 0
    /// المشغل الصغير تحت (الجوال): سحبت الصفحة لتحت أو طلعت من المباشر وهو شغال
    var mini = false
    /// صفحة التشغيل (الجوال): الفيلم/المسلسل اللي صفحته فوق كل شي وتنسحب لتحت وتصير المشغل الصغير
    var watchVod: Vod?
    /// صفحة القناة (الجوال): نفس صفحة التشغيل بس للمباشر
    var watchLive: Channel?
    /// زاوية النافذة العائمة: 0 فوق يسار، 1 فوق يمين، 2 تحت يسار، 3 تحت يمين
    var miniCorner = 3
    /// الصفحات اللي تعرض المشغل الحين (عشان التكبير من الصغير يرجع لها لو هي ظاهرة)
    @ObservationIgnored private var hosts: [String: Int] = [:]
    /// دخل ملء الشاشة لأنك لفيت الجوال (يطلع لما ترجعه عمودي)
    var autoFullscreen = false
    /// الآيفون (أسلوب Apple TV): التشغيل من صفحة الفيلم/المسلسل يفتح المشغل بملء الشاشة على طول،
    /// يمشي مع اتجاه الجوال (عمودي/أفقي)، و✕ يقفله ويرجعك للصفحة (بدون صفحة التشغيل ولا المشغل الصغير)
    var appleFull = false
    /// مكان المشغل الصغير بالشاشة (تبدأ منه حركة التكبير وترجع له)
    @ObservationIgnored var inlineFrame: CGRect = .zero

    var isLive: Bool { req?.type == "live" }
    var hasPrev: Bool { guard let q = queue, let r = req, let i = q.index(of: r.key) else { return false }; return i > 0 }
    var hasNext: Bool { guard let q = queue, let r = req, let i = q.index(of: r.key) else { return false }; return i < q.list.count - 1 }

    private var timeObs: Any?
    @ObservationIgnored private var waitTask: Task<Void, Never>?
    @ObservationIgnored private var avStartTask: Task<Void, Never>?
    private var endObs: NSObjectProtocol?
    private var statusObs: NSKeyValueObservation?
    private var waitObs: NSKeyValueObservation?
    private var lastSave = Date.distantPast

    // مسارات الصوت والترجمة: تنحمل مرة وحدة بالخلفية (السؤال المباشر عنها كان يعلق الواجهة لين يتحمل الملف)
    private(set) var audioTracks: [Track] = []
    private(set) var subTracks: [Track] = []
    @ObservationIgnored private var avGroups: [AVMediaCharacteristic: AVMediaSelectionGroup] = [:]

    private init() {
        avView.playerLayer.player = player
        avView.playerLayer.videoGravity = .resizeAspect
        PiP.shared.attach(avView.playerLayer)
        // لازم true: لو false، الـ AVPlayer إذا خلص البفر يوقف ويطلع تقطيع وما يكمل لحاله
        player.automaticallyWaitsToMinimizeStalling = true
        observeAudioSession()
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
        waitObs = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let st = p.timeControlStatus
            let noItem = p.reasonForWaitingToPlay == .noItemToPlay
            Task { @MainActor in
                guard let self, self.engine == .av else { return }
                self.isPlaying = st == .playing
                if st == .playing { self.markStarted() }
                self.waitTask?.cancel()
                if st == .waitingToPlayAtSpecifiedRate && !noItem {
                    // علامة التحميل تطلع بس إذا الانتظار طول (نص ثانية) — ما ترمش مع كل لحظة تعبئة
                    self.waitTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(500))
                        guard let self, !Task.isCancelled, self.engine == .av,
                              self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                        self.buffering = true
                    }
                } else {
                    self.buffering = false
                }
            }
        }
    }

    // MARK: مكالمة / سحب السماعة
    // مشغل آبل يتصرف لحاله. MPV يطلع الصوت بنفسه: كان يكمل على السماعة الخارجية لما تسحب سماعتك، ويبقى معلق بعد المكالمة

    @ObservationIgnored private var resumeAfterCall = false

    private func observeAudioSession() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let opt = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            MainActor.assumeIsolated { self?.interrupted(began: type == .began, resume: opt.contains(.shouldResume)) }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let why = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard why == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated {
                guard let self, self.engine == .mpv, self.req != nil, !self.mpv.paused else { return }
                self.togglePlay()
            }
        }
    }

    private func interrupted(began: Bool, resume: Bool) {
        guard req != nil else { return }
        if began {
            saveNow()
            resumeAfterCall = !userPaused
            if engine == .mpv, !mpv.paused { mpv.pause(true); isPlaying = false }
        } else if resumeAfterCall {
            resumeAfterCall = false
            guard resume else { userPaused = true; return }
            try? AVAudioSession.sharedInstance().setActive(true)
            if engine == .mpv { mpv.pause(false) } else { player.playImmediately(atRate: playRate) }
        }
    }

    // MARK: التشغيل

    /// صيغ يشغلها مشغل آبل؛ الباقي (MKV/AVI/TS…) على MPV
    private static func engineFor(_ u: URL) -> Engine {
        let ext = u.pathExtension.lowercased()
        return ["m3u8", "mp4", "m4v", "mov", "mp3", "m4a"].contains(ext) ? .av : .mpv
    }

    @ObservationIgnored private var hostSwitches = 0
    // محاولات البداية (من ضغطة «تشغيل» لين أول صورة)
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var firstOpen: Date?
    @ObservationIgnored private var viaStream = false
    @ObservationIgnored private var streamTried = false
    @ObservationIgnored private var plainTried = false
    @ObservationIgnored private var secondRound = false
    @ObservationIgnored private var streamWhy = PersistentStream.OpenFailure.none

    func play(_ r0: PlayRequest) {
        hostSwitches = 0
        pipHandoff = false
        Keyboard.hide()                     // جاي من البحث؟ الكيبورد ينزل
        var r = r0
        // محمل بالجهاز؟ نشغله منه (بدون إنترنت)
        if r.type != "live", !r.url.isFileURL, let local = Downloads.shared.localURL(r.key) { r.url = local }
        // العنوان اللي بث آخر مرة
        if !r.url.isFileURL, let api = AppModel.shared.api { r.url = api.preferred(r.url) }
        saveNow()
        failed = nil
        req = r
        NowPlaying.shared.begin(r)
        // السجل بعد ما تفتح الصفحة: الضغطة والحركة ما تنتظر الرئيسية (متابعة المشاهدة) تنرسم من جديد
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            AppModel.shared.addHistory(r)
        }
        resetSkip()
        position = r.start; duration = 0
        isPlaying = false; buffering = true               // تحميل البداية: علامة التحميل لين يبدأ فعلا
        waitTask?.cancel()
        // سيرفرك ما يمشي معه بث آبل (HLS)؟ من أول مرة فشل نشغل المباشر TS على MPV مباشرة — بدون انتظار
        if r.type == "live", Self.liveTs, r.url.pathExtension.lowercased() == "m3u8" {
            r.url = r.url.deletingPathExtension().appendingPathExtension("ts"); req = r
        }
        startAt = Date()
        tries = 0; firstOpen = nil; streamTried = false; plainTried = false; secondRound = false; streamWhy = .none
        PersistentStream.playing = false; PersistentStream.openDelays = [0.5]
        StartTrace.begin("\(r.type) \(r.url.pathExtension.lowercased()) resume=\(Int(r.start))s local=\(r.url.isFileURL)")
        PersistentStream.clearRejected()
        Downloads.shared.playback(remote: !r.url.isFileURL)       // اتصال واحد: التحميلات توقف لين تخلص المشاهدة
        stopMPV()
        // اخترت المحرك بنفسك من الإعدادات؟ (الملفات المحملة بالجهاز كذلك)
        if Self.enginePref != "auto" { playMPV(r); return }
        // الصيغة ما يشغلها مشغل آبل، أو جربناه قبل مع هالسيرفر وما مشى = MPV على طول
        if Self.engineFor(r.url) == .mpv { playMPV(r); return }
        if r.type != "live", !r.url.isFileURL {
            // الأفلام والحلقات من السيرفر: MPV باتصالنا الواحد. مشغل آبل بس لو القياس قال إنه أسرع هنا
            if Self.appleFaster(r) { startAV(r, fallbackAfter: 5) } else { playMPV(r) }
            return
        }
        if !r.url.isFileURL && Self.pick(r) == .mpv { playMPV(r); return }
        startAV(r)
    }

    /// يبدأ التشغيل بمشغل آبل. fallbackAfter: كم ثانية ننتظر قبل ما نحول لـ MPV لو ما بدأ
    private func startAV(_ r: PlayRequest, fallbackAfter: Double = 2.5) {
        engine = .av
        tries += 1; if firstOpen == nil { firstOpen = Date() }
        StartTrace.note("AVPlayer open (try \(tries))")
        // اتصال واحد: طلب MPV السابق لازم ينتهي قبل ما مشغل آبل يفتح (مشغل MPV نفسه ينتظر بخيطه — ما نوقف الواجهة عشانه)
        if !r.url.isFileURL, !ConnGate.streamIdle { PersistentStream.quiesce() }
        // نفس هوية التطبيقات المعروفة: بعض السيرفرات تبطئ أو تحول الطلبات اللي بدونها
        let asset = AVURLAsset(url: r.url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": "IPTVSmartersPro"]])
        let item = AVPlayerItem(asset: asset)
        // المباشر: النظام يحدد البفر حسب السيرفر (أثبت). الأفلام: بفر أكبر عشان ما يقطع على النت البطيء
        item.preferredForwardBufferDuration = 0          // النظام يحدد (يبدأ أسرع ويعبي على قد النت)
        userPaused = false
        clearTracks()
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let st = it.status
            Task { @MainActor in
                guard let self, self.engine == .av, self.player.currentItem === it else { return }
                // مشغل آبل ما قدر عليه؟ نحول لـ MPV تلقائيا
                if st == .failed, self.pipHandoff { self.pipFailed(); return }
                if st == .failed, var r = self.req {
                    // مشغل آبل ما قدر على البث؟ نجرب نفس القناة بصيغة TS على MPV (بعض السيرفرات HLS عندها خربان)
                    if r.type == "live", r.url.pathExtension.lowercased() == "m3u8" {
                        r.url = r.url.deletingPathExtension().appendingPathExtension("ts")
                        self.req = r
                        Self.liveTs = true
                    }
                    self.playMPV(r)
                }
                if st == .readyToPlay {
                    // جاهز؟ يبدأ على طول (بدون ما ينتظر يعبي بفر كبير). وإذا خلص البفر بعدين، ينتظر ويكمل لحاله
                    let d = it.duration.seconds
                    if d.isFinite, d > 0 { self.duration = d }
                    if !self.userPaused { self.player.playImmediately(atRate: self.playRate) }
                    await self.loadAVTracks(it)
                }
            }
        }
        if let e = endObs { NotificationCenter.default.removeObserver(e) }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended() }
        }
        seekTarget = nil
        player.replaceCurrentItem(with: item)
        if r.start > 0 {
            // نكمل من وين وقفت: سماح ثانيتين = يبدأ من أقرب نقطة جاهزة (أسرع بكثير من الثانية بالضبط)
            let tol = CMTime(seconds: 2, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: r.start, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol)
        }
        player.playImmediately(atRate: playRate)        // يبدأ أول ما يقدر، وإذا خلص البفر بعدين ينتظر ويكمل لحاله
        // مشغل آبل أحيانا يعلق دقيقة كاملة قبل ما يقول "فشل" (خصوصا بث HLS من سيرفرات IPTV)
        // = بداية بطيئة. لو ما بدأ خلال ثواني قليلة نحول على طول لـ MPV (يبدأ أسرع مع هالسيرفرات)
        avStartTask?.cancel()
        let started = item
        avStartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(fallbackAfter))        // آبل ما بدأ خلال ثانيتين ونص = MPV
            guard !Task.isCancelled, let self, self.engine == .av, self.player.currentItem === started,
                  self.player.timeControlStatus != .playing, !self.userPaused, var rr = self.req else { return }
            StartTrace.note("AVPlayer: no start in \(fallbackAfter)s, moving to mpv")
            if self.pipHandoff { self.pipFailed(); return }       // تحويل الصورة داخل صورة ما بدأ: نرجع لـ MPV من نفس المكان
            if rr.type == "live" { Self.learn(rr, .av, secs: 8) } else { Self.learnVod(rr, .av, 12) }          // آبل ما بدأ = بطيء مع هالسيرفر (المرات الجاية MPV أول)
            if rr.type == "live", rr.url.pathExtension.lowercased() == "m3u8" {
                rr.url = rr.url.deletingPathExtension().appendingPathExtension("ts")
                self.req = rr
                Self.liveTs = true
            }
            self.playMPV(rr)
        }
    }

    // MARK: MPV

    private func playMPV(_ r: PlayRequest, parallel: Bool? = nil) {
        // أفلام وحلقات من السيرفر: تحميل متوازي (لو السيرفر ما يدعمه نرجع للعادي تلقائيا)
        let vod = r.type != "live" && !r.url.isFileURL
        let par = parallel ?? (vod && !StreamMemo.plain(r.url, r.type))
        viaStream = par
        if par { streamTried = true } else { plainTried = true }
        PersistentStream.hasAlternate = canTryHost(r.url)
        tries += 1
        StartTrace.note("mpv open (try \(tries), \(par ? "single stream" : "plain"), server \(hostSwitches + 1))")
        avStartTask?.cancel()
        if pipHandoff { pipHandoff = false; PiP.shared.stop() }
        player.pause()
        if player.currentItem != nil { ConnGate.avReleased() }       // اتصال آبل يقفل بعد لحظة: MPV ينتظر نص ثانية
        player.replaceCurrentItem(with: nil)
        clearTracks()
        engine = .mpv
        userPaused = false
        Task.detached(priority: .userInitiated) { try? AVAudioSession.sharedInstance().setActive(true) }     // عشان أزرار شاشة القفل تتبع MPV
        lastMpvT = -1; mpvTracksLoaded = false
        lastTick = nil; maxTickGap = 0
        mpv.onEnd = { [weak self] error in
            guard let self, self.engine == .mpv else { return }
            if error {
                // السيرفر رفض الحساب أو وصلنا حد الاتصالات/الطلبات: ما نجرب اتصال ثاني ولا سيرفر بديل
                if PersistentStream.rejected {
                    self.buffering = false
                    self.failed = String(localized: "رفض السيرفر الاتصال (الحساب أو حد الاتصالات). جرب بعد شوي.")
                    return
                }
                if self.lastMpvT < 0 {
                    // ما بدأ: الطريق الجاي حسب سبب الفشل
                    if self.tryAnother(par) { return }
                } else if self.canTryHost(self.req?.url), var rr = self.req, let api = AppModel.shared.api, let nu = api.switchHost(from: rr.url) {
                    // الخادم خرب بالنص: نبدل لعنوان بديل (لو الحساب عنده) ونكمل من نفس المكان
                    self.hostSwitches += 1
                    if self.lastMpvT > 0 { rr.start = self.lastMpvT }
                    rr.url = nu; self.req = rr
                    self.playMPV(rr, parallel: false)
                    return
                }
                self.buffering = false
                self.failed = String(localized: "تعذر التشغيل. حاول مرة أخرى أو جرب محتوى آخر.")
            } else {
                self.ended()
            }
        }
        guard mpv.load(r.url, start: r.start, parallel: par) else {
            buffering = false
            failed = String(localized: "تعذر التشغيل. حاول مرة أخرى أو جرب محتوى آخر.")
            return
        }
        if firstOpen == nil { firstOpen = mpv.loadDate }
        if playRate != 1 { mpv.setSpeed(playRate) }
        mpvTimer?.invalidate()
        mpvTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.mpvTick() }
        }
    }

    /// باقي عنوان ما جربناه؟ (كل عنوان مرة: كان يلف عليهم أربع مرات)
    private func canTryHost(_ u: URL?) -> Bool {
        guard let u, !u.isFileURL, let api = AppModel.shared.api, api.canSwitch(from: u) else { return false }
        return hostSwitches < min(4, max(1, api.hosts.count - 1))
    }

    /// الفتح فشل قبل أول صورة: المحاولة الجاية (وحدة ورا الثانية، ما يصير طلبين مع بعض). false = خلصت البدائل
    private func tryAnother(_ par: Bool) -> Bool {
        guard var rr = req else { return false }
        let why = par ? PersistentStream.openFailure : .none
        if par { streamWhy = why }
        let vod = rr.type != "live" && !rr.url.isFileURL
        // السيرفر رد لكن ما يدعم طلبنا (أو الملف انفتح وما انقرا): الطريق العادي على نفس العنوان
        if par, !plainTried, why == .shape || why == .none { playMPV(rr, parallel: false); return true }
        // ما يرد أو عطلان: العنوان الثاني
        if canTryHost(rr.url), let nu = AppModel.shared.api?.switchHost(from: rr.url) {
            hostSwitches += 1
            streamTried = false; plainTried = false
            rr.url = nu; req = rr
            playMPV(rr)
            return true
        }
        if par, !plainTried { playMPV(rr, parallel: false); return true }
        // آخر فرصة: سيرفر مشغول (غالبا لسا يحسب الاتصال اللي قبله): نهدأ ونعيد بفواصل أطول
        if !par, vod, !secondRound, !streamTried || streamWhy == .server {
            secondRound = true
            PersistentStream.openDelays = [1.5, 2.5, 4]
            playMPV(rr, parallel: true)
            return true
        }
        return false
    }

    // MARK: صورة داخل صورة للأفلام والحلقات
    // MPV يرسم بـ Metal مباشرة وما يطلع صور يقدر مشغل آبل يعرضها بنافذة النظام، فلما تضغط الزر نكمل نفس الفيديو
    // بمشغل آبل من نفس المكان (mp4/m4v/mov/m3u8 بس)، ولما تقفل النافذة أو ترجع للتطبيق نرجع لـ MPV من وين وصلنا

    @ObservationIgnored private var pipHandoff = false
    @ObservationIgnored private var pipBase: Double = 0       // مكان البداية لو النافذة انقفلت قبل ما يتجهز الفيديو

    private static func avPlayable(_ u: URL) -> Bool { ["mp4", "m4v", "mov", "m3u8"].contains(u.pathExtension.lowercased()) }

    /// الزر يظهر مع MPV لو الصيغة يشغلها مشغل آبل
    var canPipHandoff: Bool {
        guard engine == .mpv, PiP.shared.available, let r = req, r.type != "live" else { return false }
        return Self.avPlayable(r.url)
    }

    /// زر صورة داخل صورة (يشتغل مع المحركين)
    func pipButton() {
        if engine == .av { PiP.shared.start(); return }
        guard canPipHandoff, var r = req else { return }
        r.start = max(position, 0)
        pipBase = r.start
        stopMPV()
        pipHandoff = true
        startAV(r, fallbackAfter: 10)
        PiP.shared.start(within: 10)
    }

    /// النافذة انقفلت (أو رجعت للتطبيق): نكمل بـ MPV من نفس المكان
    func pipEnded() {
        guard pipHandoff, engine == .av, var r = req else { return }
        pipHandoff = false
        let paused = player.timeControlStatus == .paused
        r.start = player.currentItem?.status == .readyToPlay && position > 1 ? position : pipBase
        playMPV(r)
        if paused { userPaused = true; mpv.pause(true) }
    }

    /// النافذة ما فتحت: نرجع لـ MPV بدون ما تحس
    func pipFailed() { pipEnded() }

    private func stopMPV() {
        mpvSeekTask?.cancel(); mpvSeekTask = nil; seekTarget = nil
        mpvTimer?.invalidate(); mpvTimer = nil
        // نلغي البث بدون ما ننتظر على الواجهة (كان ينام لين ٠٫٦ ث مع كل إغلاق وكل حلقة = تعليقة)
        if engine == .mpv { mpv.stop(); PersistentStream.quiesce(timeout: 0) }
    }

    /// أطول وقت بين نبضتين (الواجهة معلقة؟) — من بداية التشغيل لين يبدأ
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var maxTickGap: Double = 0

    private func mpvTick() {
        guard engine == .mpv else { return }
        let now = Date()
        if startAt != nil, let l = lastTick { maxTickGap = max(maxTickGap, now.timeIntervalSince(l)) }
        lastTick = now
        let t = mpv.time
        if t > 0, seekTarget == nil, t != position { position = t }
        let d = mpv.duration
        if d > 0, d != duration { duration = d }
        let playing = !mpv.paused && !mpv.waiting && t > 0
        if playing != isPlaying { isPlaying = playing }
        let wait = !mpv.paused && (t <= 0 || mpv.waiting)
        if wait != buffering { buffering = wait }
        if t > 0, t != lastMpvT, lastMpvT >= 0 || t > 0.05 {
            if lastMpvT < 0 { markStarted(); mpv.started() }
            lastMpvT = t
        }
        if lastMpvT >= 0 && !mpvTracksLoaded {
            mpvTracksLoaded = true
            let all = mpv.tracks()
            audioTracks = all.filter(\.audio).map { Track(id: $0.id, name: $0.name) }
            subTracks = all.filter { !$0.audio }.map { Track(id: $0.id, name: $0.name) }
        }
        if Date().timeIntervalSince(lastSave) > 10 { saveNow() }
        checkSkips()
        NowPlaying.shared.sync()
    }

    // MARK: سرعة الفتح

    /// المشغل اللي نجح مع هالسيرفر ونوع المحتوى (مباشر/فيلم/حلقة): المرة الجاية يبدأ فيه على طول
    /// (قبل: كل مرة يجرب مشغل آبل وينتظر 3.5–6 ثواني قبل ما يتحول للمحرك الثاني)
    private static func memoKey(_ r: PlayRequest) -> String { "\(r.url.host ?? "")|\(r.type)" }
    private static func memo(_ r: PlayRequest) -> Engine? {
        switch (UserDefaults.standard.dictionary(forKey: "engineMemo") as? [String: String])?[memoKey(r)] {
        case "mpv": .mpv
        case "av": .av
        default: nil
        }
    }
    private static func remember(_ r: PlayRequest, _ e: Engine) {
        var d = (UserDefaults.standard.dictionary(forKey: "engineMemo") as? [String: String]) ?? [:]
        d[memoKey(r)] = e == .mpv ? "mpv" : "av"
        UserDefaults.standard.set(d, forKey: "engineMemo")
    }


    /// عداد الفتح: من الضغط لين أول صورة
    @ObservationIgnored private var startAt: Date?
    /// آخر وقت فتح (يطلع بالإعدادات): مثلا "1.4 ث · MPV · مباشر"
    /// تفاصيل آخر فتح بـ MPV (وين راح الوقت)
    static var lastDetail: String {
        get { UserDefaults.standard.string(forKey: "lastDetail") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lastDetail") }
    }
    static var lastStart: String {
        get { UserDefaults.standard.string(forKey: "lastStart") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lastStart") }
    }
    private func markStarted() {
        guard let t0 = startAt, let r = req else { return }
        startAt = nil
        PersistentStream.playing = true
        let secs = Date().timeIntervalSince(t0)
        StartTrace.finish(String(format: "playing after %.2fs (\(engine == .mpv ? "mpv" : "AVPlayer"), \(tries) tries, longest ui stall %.2fs)", secs, maxTickGap))
        if !r.url.isFileURL {
            AppModel.shared.api?.streamed(r.url)
            if engine == .mpv, r.type != "live" {
                if viaStream { StreamMemo.streamWorked(r.url, r.type) }
                else if streamTried { StreamMemo.plainWorked(r.url, r.type, sure: streamWhy == .shape) }
            }
        }
        let kind = r.type == "live" ? String(localized: "مباشر") : r.type == "movie" ? String(localized: "فيلم") : String(localized: "حلقة")
        let eng = engine == .mpv ? "MPV" : "AVPlayer"
        Self.lastStart = String(localized: "\(String(format: "%.1f", secs)) ث") + " · \(eng) · \(kind)"
        if engine == .mpv {
            // وين راح الوقت (من الضغط): MPV بدأ يفتح · الملف انفتح · أول صورة · بدأ يمشي — وأطول تعليق للواجهة
            func at(_ d: Date?) -> String { d.map { String(format: "%.1f", $0.timeIntervalSince(t0)) } ?? "—" }
            Self.lastDetail = String(localized: "فتح MPV \(at(firstOpen)) · الملف \(at(mpv.loadedDate)) · أول صورة \(at(mpv.restartDate)) · بدأ \(String(format: "%.1f", secs)) · تعليق \(String(format: "%.1f", maxTickGap))")
            if tries > 1 { Self.lastDetail += " · ×\(tries)" }          // كم محاولة
            #if DEBUG
            dbg("TIMELINE \(Self.lastStart) | \(Self.lastDetail)")
            #endif
        } else { Self.lastDetail = "" }
        if !r.url.isFileURL && Self.enginePref == "auto" {
            Self.remember(r, engine)
            if r.type == "live" { Self.learn(r, engine, secs: secs) }
            else if tries == 1 { Self.learnVod(r, engine, secs) }          // المحاولات الفاشلة قبلها مو ذنب المحرك
        }
    }

    // MARK: يتعلم أي مشغل أسرع مع سيرفرك
    /// متوسط وقت البداية لكل مشغل (لكل سيرفر ونوع): المرات الجاية يبدأ بالأسرع
    private static func timeKey(_ r: PlayRequest, _ e: Engine) -> String { memoKey(r) + "|" + (e == .mpv ? "mpv" : "av") }
    private static func learn(_ r: PlayRequest, _ e: Engine, secs: Double) {
        var d = (UserDefaults.standard.dictionary(forKey: "engineTimes") as? [String: Double]) ?? [:]
        let k = timeKey(r, e)
        d[k] = d[k].map { $0 * 0.6 + secs * 0.4 } ?? secs
        UserDefaults.standard.set(d, forKey: "engineTimes")
    }
    /// الأسرع: لو الاثنين معروفين ناخذ الأقل، ولو آبل بس معروف وبطيء (أكثر من ثانيتين ونص) نجرب MPV
    private static func pick(_ r: PlayRequest) -> Engine? {
        let d = (UserDefaults.standard.dictionary(forKey: "engineTimes") as? [String: Double]) ?? [:]
        let av = d[timeKey(r, .av)], mp = d[timeKey(r, .mpv)]
        switch (av, mp) {
        case let (a?, m?): return m + 0.3 < a ? .mpv : .av
        case let (a?, nil): return a > 2.5 ? .mpv : .av
        case let (nil, m?): return m > 4 ? .av : .mpv
        default: return memo(r)
        }
    }

    // الأفلام والحلقات لحالها (القياسات القديمة كانت تحسب انتظار المحاولات الفاشلة على المحرك)
    private static func learnVod(_ r: PlayRequest, _ e: Engine, _ secs: Double) {
        var d = (UserDefaults.standard.dictionary(forKey: "vodTimes") as? [String: Double]) ?? [:]
        let k = timeKey(r, e) + "|" + r.url.pathExtension.lowercased()
        d[k] = d[k].map { $0 * 0.6 + secs * 0.4 } ?? secs
        UserDefaults.standard.set(d, forKey: "vodTimes")
    }
    /// ملف يشغله مشغل آبل، وMPV ثبت إنه بطيء معه هنا (أكثر من ٥ ث)، ومشغل آبل أسرع أو ما انجرب.
    /// مشغل آبل يفتح أحيانا طلبين متداخلين: اشتراك باتصال واحد (أو ما نعرف) = MPV دايم
    private static func appleFaster(_ r: PlayRequest) -> Bool {
        guard let id = AppModel.shared.current?.id, let i = AccountInfo.load(id), i.maxCons > 1 else { return false }
        let d = (UserDefaults.standard.dictionary(forKey: "vodTimes") as? [String: Double]) ?? [:], x = "|" + r.url.pathExtension.lowercased()
        guard let m = d[timeKey(r, .mpv) + x], m > 5 else { return false }
        return d[timeKey(r, .av) + x].map { $0 + 0.3 < m } ?? true
    }

    /// المباشر بصيغة TS على MPV (لو بث آبل تأخر أو فشل مرة مع هالسيرفر) — ينحفظ
    static var liveTs: Bool {
        get { UserDefaults.standard.bool(forKey: "liveTs") }
        set { UserDefaults.standard.set(newValue, forKey: "liveTs") }
    }

    static var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    func hostKey(_ r: PlayRequest) -> String { r.type == "episode" ? "series:\(r.seriesId)" : (r.type == "live" ? "live" : r.key) }
    func hostAppear(_ k: String) { hosts[k, default: 0] += 1 }
    func hostDisappear(_ k: String) { hosts[k] = max(0, (hosts[k] ?? 0) - 1) }
    func hostVisible(_ r: PlayRequest) -> Bool { (hosts[hostKey(r)] ?? 0) > 0 }

    /// طلعت من صفحة التشغيل وهو شغال: الجوال = يكمل في المشغل الصغير، الآيباد = يوقف
    func leftHost() {
        guard req != nil, !fullscreen, !PiP.shared.active, !mini else { return }
        if Self.phone { withAnimation(.calm(.spring(duration: 0.45, bounce: 0.05))) { mini = true } } else { stop() }
    }

    /// إغلاق المشغل المصغر (X): يتلاشى مكانه. mini يبقى لين يختفي (لو رجع false تكبر النافذة وهي تختفي)
    func closeMini() {
        Motion.run(.calm(.smooth(duration: 0.4)), cap: 0.7) { self.stop(keepMini: true) } then: { if self.req == nil { self.mini = false } }
    }

    func stop(keepMini: Bool = false) {
        saveNow()
        Downloads.shared.playback(remote: false)
        if pipHandoff { pipHandoff = false; PiP.shared.stop() }
        if !keepMini { mini = false }
        watchVod = nil
        watchLive = nil
        stopMPV()
        player.pause()
        if player.currentItem != nil { ConnGate.avReleased() }
        player.replaceCurrentItem(with: nil)
        req = nil
        NowPlaying.shared.end()
        fullscreen = false
        waitTask?.cancel(); avStartTask?.cancel()
        isPlaying = false; buffering = false
    }

    /// موقوف (من المستخدم أو من النظام)؟
    var paused: Bool { engine == .mpv ? mpv.paused : player.timeControlStatus == .paused }
    /// أمر من شاشة القفل/السماعة: الأمر المكرر ما يعكس الحالة
    func remote(play: Bool) {
        guard paused == play else { return }
        if play { try? AVAudioSession.sharedInstance().setActive(true) }
        resumeAfterCall = false
        togglePlay()
    }

    func togglePlay() {
        if engine == .mpv { let p = !mpv.paused; mpv.pause(p); userPaused = p; isPlaying = !p; return }
        if player.timeControlStatus == .paused { userPaused = false; player.playImmediately(atRate: playRate) }
        else { userPaused = true; player.pause() }
    }

    /// سرعة التشغيل (نفس الأندرويد: 0.5 … 2) — تبقى للحلقة اللي بعدها، والمباشر دايما عادي
    var rate: Float = 1
    /// السحب لفوق للتكبير: 0…1 وأنت تسحب (nil = ما فيه سحب)
    var fsDrag: CGFloat?
    /// شغل ينتظر لين يقفل المشغل فعلا (فتح صفحة العمل)
    @ObservationIgnored var afterExit: (@MainActor () -> Void)?
    func exited() {
        let f = afterExit; afterExit = nil
        if f != nil, overSheet { closeSheet?() }          // رايح لصفحة الفيلم: تنفتح ورا الإعدادات لو بقت مفتوحة
        f?()
    }
    /// سحب لفوق (زي يوتيوب): الفيديو يكبر شوي مع إصبعك، وتتركه = ملء الشاشة
    var fsPull: CGFloat = 0
    var playRate: Float { isLive ? 1 : rate }
    func setRate(_ r: Float) {
        rate = r
        if engine == .mpv { mpv.setSpeed(r) }
        else if player.timeControlStatus != .paused { player.rate = r }
    }

    /// المباشر: البث يدعم التأخير والتقديم؟
    var liveSeekable: Bool { engine == .av && player.currentItem?.seekableTimeRanges.isEmpty == false }
    /// المباشر: متأخر عن اللحظة الحالية (موقف أو رجعت أكثر من 20 ثانية) — زر "مباشر" يصير رمادي ↻
    var liveBehind: Bool {
        if !isPlaying { return true }
        guard engine == .av, let it = player.currentItem, let r = it.seekableTimeRanges.last?.timeRangeValue else { return false }
        return r.end.seconds - it.currentTime().seconds > 20
    }

    /// القناة اللي تشتغل الحين (المباشر)
    var liveChannel: Channel? {
        guard let r = req, r.type == "live" else { return nil }
        if let w = watchLive, "live:\(w.id)" == r.key { return w }
        return channels.first { "live:\($0.id)" == r.key }
    }
    /// العنوان للعرض: القناة باسمها الرسمي. الطلب نفسه يبقى باسم السيرفر (السجل والمزامنة)
    var shownTitle: String { liveChannel?.title ?? req?.title ?? "" }

    /// قائمة القنوات بملء الشاشة: تشغل القناة اللي اخترتها
    func playChannel(_ ch: Channel) {
        guard let api = AppModel.shared.api, let u = api.liveURL(ch.id) else { return }
        play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon))
    }

    /// وين رايح التقديم (الضغطات ورا بعض تنجمع على الهدف، مو على مكان الفيديو اللي لسه ما وصل)
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var mpvSeekTask: Task<Void, Never>?

    func seek(by s: Double) {
        seek(to: (seekTarget ?? position) + s)
    }

    func seek(to t0: Double) {
        let t = max(0, duration > 0 ? min(t0, duration - 1) : t0)
        position = t
        seekTarget = t
        if engine == .mpv {
            // الضغطات المتقاربة (±١٠ ورا بعض) تنجمع: قفزة وحدة للهدف الأخير بعد ما تهدأ، بدل اتصال جديد مع كل ضغطة
            mpvSeekTask?.cancel()
            mpvSeekTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self, self.engine == .mpv else { return }
                self.mpv.seek(t)
                try? await Task.sleep(for: .milliseconds(900))
                if self.seekTarget == t { self.seekTarget = nil }
            }
            return
        }
        // تقديم سريع: نلغي التقديم اللي قبله، ونسمح بثانية = يقفز لأقرب نقطة جاهزة بدل ما يفك الفيديو من أول
        player.currentItem?.cancelPendingSeeks()
        let tol = CMTime(seconds: 1, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol) { [weak self] done in
            Task { @MainActor in
                // (ما اكتمل وما بعده تقديم جديد: نفك الشريط — كان يعلق على الهدف والوقت ما يتحدث)
                guard let self, self.seekTarget == t else { return }
                self.seekTarget = nil
                guard done else { return }
                // بعد التقديم يكمل على طول من اللي جاهز (ما ينتظر يعبي بفر من جديد)
                if !self.userPaused { self.player.playImmediately(atRate: self.playRate) }
            }
        }
    }

    /// المستخدم وقف بنفسه؟ (عشان ما نشغل غصب عنه بعد التقديم أو التحميل)
    @ObservationIgnored private var userPaused = false

    /// المباشر: يرجع للحظة الحالية
    func goLive() {
        if engine == .mpv { if let r = req { playMPV(r) }; return }
        userPaused = false
        guard let it = player.currentItem, let r = it.seekableTimeRanges.last?.timeRangeValue else { player.playImmediately(atRate: 1); return }
        player.seek(to: r.end) { [weak self] _ in Task { @MainActor in self?.player.playImmediately(atRate: 1) } }
    }

    func next() {
        if isLive { stepChannel(1); return }
        guard let q = queue, let r = req, let i = q.index(of: r.key), let n = q.request(i + 1) else { return }
        play(n)
    }

    /// الحلقات داخل المشغل: تشغيل حلقة معينة من قائمة المسلسل
    func playEpisode(at i: Int) {
        guard let q = queue, let n = q.request(i) else { return }
        play(n)
    }

    func prev() {
        if isLive { stepChannel(-1); return }
        guard let q = queue, let r = req, let i = q.index(of: r.key), i > 0, let n = q.request(i - 1) else { return }
        play(n)
    }

    private func stepChannel(_ d: Int) {
        guard let r = req, let i = channels.firstIndex(where: { "live:\($0.id)" == r.key }), !channels.isEmpty,
              let api = AppModel.shared.api else { return }
        let ch = channels[(i + d + channels.count) % channels.count]
        if let u = api.liveURL(ch.id) { play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon)) }
    }

    private func ended() {
        saveNow()
        if hasNext { next() }                     // المسلسل: الحلقة التالية لحالها
    }

    private func tick(_ t: CMTime) {
        guard engine == .av else { return }
        let p = t.seconds
        if p.isFinite, seekTarget == nil { position = p }     // أثناء التقديم: نخلي الشريط على الهدف (ما يرجع ويقفز)
        if player.timeControlStatus == .playing { if buffering { buffering = false }; if !isPlaying { isPlaying = true } }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, d != duration { duration = d }
        if Date().timeIntervalSince(lastSave) > 10 { saveNow() }
        checkSkips()
        NowPlaying.shared.sync()
    }

    func saveNow() {
        lastSave = Date()
        guard let r = req, !isLive, duration > 0 else { return }
        AppModel.shared.saveProgress(r.key, pos: position, dur: duration)
    }

    // MARK: تخطي المقدمة / الحلقة التالية مع التتر (يتعلم لكل مسلسل)

    private(set) var showSkipIntro = false
    private(set) var showNextUp = false
    private(set) var nextCountdown = 0
    private var introSkipped = false
    private var autoCancelled = false
    private var countdownEnd: Date?

    private func resetSkip() {
        showSkipIntro = false; showNextUp = false; introSkipped = false; autoCancelled = false; countdownEnd = nil
    }

    private func checkSkips() {
        guard let r = req, r.type == "episode", !r.seriesId.isEmpty else { showSkipIntro = false; showNextUp = false; return }
        let m = AppModel.shared
        if let iv = m.intro(r.seriesId) { showSkipIntro = !introSkipped && position >= iv.0 && position < iv.1 - 3 } else { showSkipIntro = false }
        guard duration > 0, hasNext else { showNextUp = false; return }
        let left = duration - position
        let learned = m.credits(r.seriesId).flatMap { $0 < duration / 3 ? $0 : nil }
        showNextUp = left <= (learned ?? 30)
        // (تجهيز اتصال الحلقة الجاية انشال: اتصال ثاني والحلقة الحالية شغالة = السيرفر يرفض لو اشتراكك باتصال واحد)
        if showNextUp, learned != nil {
            if countdownEnd == nil { countdownEnd = Date().addingTimeInterval(10) }
            nextCountdown = max(0, Int(ceil(countdownEnd!.timeIntervalSinceNow)))
            if nextCountdown == 0 && !autoCancelled && isPlaying { next() }
        } else if showNextUp {
            nextCountdown = Int(ceil(left))
        } else { countdownEnd = nil }
    }

    func skipIntro() {
        guard let r = req, let iv = AppModel.shared.intro(r.seriesId) else { return }
        introSkipped = true; showSkipIntro = false
        seek(to: iv.1)
    }

    func cancelAutoNext() { autoCancelled = true }

    /// تعلم: تخطيت المقدمة بنفسك (قفزة لقدام بأول دقايق الحلقة)، أو ضغطت التالية وانت بالتتر
    func learnFromSeek(from: Double, to: Double) {
        guard let r = req, r.type == "episode", !r.seriesId.isEmpty else { return }
        let jump = to - from
        if from <= 480, to <= 600, (20...180).contains(jump) { AppModel.shared.learnIntro(r.seriesId, start: from, end: to) }
        else if duration > 0 {
            let left = duration - from
            if (10...360).contains(left), to >= duration - 20 { AppModel.shared.learnCredits(r.seriesId, left: left) }
        }
    }

    func learnManualNext() {
        guard let r = req, r.type == "episode", duration > 0 else { return }
        let left = duration - position
        if (10...360).contains(left) { AppModel.shared.learnCredits(r.seriesId, left: left) }
    }

    // MARK: الترجمة والصوت
    struct Track: Identifiable, Hashable { let id: String; let name: String }

    /// الترجمات أو الصوت المتاح (للمحركين)
    func tracks(audio: Bool) -> [Track] { audio ? audioTracks : subTracks }

    private func clearTracks() {
        audioTracks = []; subTracks = []; avGroups = [:]
    }

    private func loadAVTracks(_ item: AVPlayerItem) async {
        let asset = item.asset
        let a = try? await asset.loadMediaSelectionGroup(for: .audible)
        let l = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard player.currentItem === item else { return }
        avGroups = [:]
        if let a { avGroups[.audible] = a }
        if let l { avGroups[.legible] = l }
        audioTracks = (a?.options ?? []).enumerated().map { Track(id: "\($0.offset)", name: $0.element.displayName) }
        subTracks = (l?.options ?? []).enumerated().map { Track(id: "\($0.offset)", name: $0.element.displayName) }
    }

    func selectTrack(_ t: Track?, audio: Bool) {
        if engine == .mpv { mpv.select(t?.id, audio: audio); return }
        let c: AVMediaCharacteristic = audio ? .audible : .legible
        let all = options(c)
        select(t.flatMap { Int($0.id) }.flatMap { all.indices.contains($0) ? all[$0] : nil }, c)
    }

    func options(_ c: AVMediaCharacteristic) -> [AVMediaSelectionOption] { avGroups[c]?.options ?? [] }
    func select(_ o: AVMediaSelectionOption?, _ c: AVMediaCharacteristic) {
        guard let it = player.currentItem, let g = avGroups[c] else { return }
        it.select(o, in: g)
    }
}
