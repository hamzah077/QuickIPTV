import AVKit
import Combine
import MediaPlayer
import SwiftUI

// MARK: - سطح الفيديو (AVPlayerLayer) + صورة داخل صورة

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// سطح الفيديو حسب المحرك. active = هذي الشاشة اللي تعرض الحين (الصغيرة أو ملء الشاشة)
/// شاشة الفيديو وحدة بس وتنتقل بين الصغيرة وملء الشاشة — ما تنعاد تتجهز = بدون شاشة سودا وحركة التكبير ناعمة
struct VideoSurface: View {
    @Environment(PlayerController.self) private var pc
    var active: Bool = true
    var body: some View {
        switch pc.engine {
        case .av: HostedSurface(view: pc.avView, active: active)
        case .mpv: HostedSurface(view: pc.mpv.view, active: active)
        }
    }
}

/// حاوية تستضيف شاشة الفيديو المشتركة لما تكون هي الشاشة المعروضة
struct HostedSurface: UIViewRepresentable {
    let view: UIView
    let active: Bool
    func makeUIView(context: Context) -> UIView {
        let c = StillLayoutView(); c.backgroundColor = .black; c.clipsToBounds = true
        return c
    }
    func updateUIView(_ c: UIView, context: Context) {
        if active && view.superview !== c {
            view.removeFromSuperview()
            view.frame = c.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            c.addSubview(view)
        }
    }
}

/// حاوية الفيديو: وقت التكبير/التصغير SwiftUI يغير مقاسها كل فريم — طبقة الفيديو كانت تتحرك بحركتها الخاصة
/// (ربع ثانية متأخرة ورا الإطار = لقلقة). هنا مقاسها يتطبق فورا مع الإطار نفسه
final class StillLayoutView: UIView {
    override func layoutSubviews() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        super.layoutSubviews()
        CATransaction.commit()
    }
}

/// صورة داخل صورة (الفيديو يكمل فوق التطبيقات الثانية)
@MainActor
final class PiP: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = PiP()
    private var ctrl: AVPictureInPictureController?
    private var waitTask: Task<Void, Never>?

    func attach(_ layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        ctrl = AVPictureInPictureController(playerLayer: layer)
        ctrl?.canStartPictureInPictureAutomaticallyFromInline = true
        ctrl?.delegate = self
    }

    var available: Bool { ctrl != nil }
    var active: Bool { ctrl?.isPictureInPictureActive ?? false }
    func start() { ctrl?.startPictureInPicture() }
    func stop() { waitTask?.cancel(); ctrl?.stopPictureInPicture() }

    /// يبدأ أول ما يصير ممكن (بعد التحويل من MPV الفيديو لسه يتجهز). ما صار خلال المهلة = نرجع لـ MPV
    func start(within secs: Double) {
        guard let c = ctrl else { PlayerController.shared.pipFailed(); return }
        waitTask?.cancel()
        waitTask = Task { @MainActor in
            let end = Date().addingTimeInterval(secs)
            while !Task.isCancelled, Date() < end {
                if c.isPictureInPicturePossible { c.startPictureInPicture(); return }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled { PlayerController.shared.pipFailed() }
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in PlayerController.shared.pipEnded() }
    }
    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in PlayerController.shared.pipFailed() }
    }
    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        done(true)
    }
}

/// زر AirPlay
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .white
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

// MARK: - الأزرار (نمط يوتيوب بزجاج Liquid Glass)

struct PlayerOverlay: View {
    @Environment(\.verticalSizeClass) private var vsize
    @Environment(PlayerController.self) private var pc
    var compact: Bool                       // المشغل الصغير فوق الصفحة
    /// سحب المشغل لتحت (الجوال): المسافة، وهل خلص السحب
    var onDragDown: ((CGFloat, Bool) -> Void)? = nil
    /// ملء الشاشة: سحب لتحت (لو غير ✕)
    var onDismissDrag: (() -> Void)? = nil
    var onFullscreen: () -> Void

    @State private var visible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrub: Double?        // وقت السحب
    @State private var tapSide: Int = 0      // -1 يسار، 1 يمين
    @State private var tapAccum = 0
    @State private var tapReset: Task<Void, Never>?
    @State private var lastTap: (side: Int, at: Date, wasVisible: Bool)?    // نكشف الضغطتين بأنفسنا
    /// القوائم (نفس الأندرويد): الإعدادات ← السرعة / الصوت / الترجمة، وزر الترجمة لحاله
    enum PMenu: Identifiable { case main, speed, audio, subs; var id: Self { self } }
    @State private var menu: PMenu?
    @State private var showChannels = false
    /// أسلوب Apple TV (أفلام وحلقات): شريحتا Info و Continue Watching تحت الاسم
    enum VTab: Hashable { case info, recent, episodes }
    @State private var vtab: VTab?
    @State private var panelDrag: CGFloat = 0
    @State private var rowsIn = false
    @State private var listAtTop = true
    @State private var infoPlot = ""
    @State private var infoEp: TMDBEpisode?
    /// الحلقات داخل المشغل (أسلوب Apple TV): لوح زجاج من تحت والفيديو يكمل وراه
    @State private var showEpisodes = false
    @State private var epSeason = 0
    /// ضغطة مطولة على قناة ← ربط دليل البرامج
    @State private var linking: Channel?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var draggingDown = false
    @State private var draggingUp = false
    /// ملء الشاشة: السحب لتحت من أي مكان = إغلاق (الصوت من زره فوق بس)
    @State private var dismissing = false
    /// الإصبع على الفيديو؟ (يرجع false لحاله لو النظام قطع السحبة)
    @GestureState private var touching = false
    /// زر الصوت (أسلوب Apple TV): يكتم صوت الجهاز ويرجعه لمستواه
    @State private var muted = false
    @State private var volOpen = false
    @State private var vol: Float = AVAudioSession.sharedInstance().outputVolume
    @State private var volTask: Task<Void, Never>?
    @State private var savedVol: Float = 0.5
    /// أزرار الصوت بالجوال والأزرار مخفية: الشريط يبان لحاله ثانيتين (الآيفون بس)
    @State private var volHUD = false
    /// آخر تغيير من شريطنا (مو من أزرار الجوال)، وآخر سحبة عليه
    @State private var volMine = Date.distantPast
    @State private var volDrag = Date.distantPast

    /// الشريط من ضمن الأزرار هنا؟ (الفيلم/الحلقة بملء الشاشة، وصفحة القناة). غيرها يطلع بس مع أزرار الجوال
    private var volNative: Bool { compact ? pc.isLive && PlayerController.phone : isVod }
    private var volShown: Bool { volHUD || (visible && volNative) }
    /// ما له مكان بين الأزرار: الكبسولة اللي فوق يمين تفسح له لين يختفي تماما
    private var volTakesCorner: Bool { volOpen && !volNative }

    var body: some View {
        ZStack {
            // اللمس: ضغطة = إظهار/إخفاء، ضغطتين يمين/يسار = ±10 (ورا بعض تتجمع)
            HStack(spacing: 0) {
                tapZone(-1).accessibilityHidden(true)
                tapZone(1)
                    .accessibilityElement()
                    .accessibilityLabel(visible ? String(localized: "إخفاء أزرار التشغيل") : String(localized: "إظهار أزرار التشغيل"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { visible.toggle(); if visible { scheduleHide() } }
            }
            .environment(\.layoutDirection, .leftToRight)
            // (المسافة بالنسبة للشاشة — المشغل نفسه يتحرك ويصغر وأنت تسحب، فلو قسناها بالنسبة له تتذبذب)
            // المشغل الصغير: السحب يبدأ يتبع إصبعك من أول حركة (نفس الأندرويد)
            // ملء الشاشة كذلك بإحداثيات الشاشة: النظام نفسه يلف الواجهة (ما عدنا نلف الفيديو بأنفسنا).
            // (قبل: بإحداثيات المشغل، وهو يتحرك مع إصبعك = القياس يتذبذب، يهتز ويقفل بسحبة ناقصة)
            .gesture(DragGesture(minimumDistance: compact ? 10 : 30, coordinateSpace: .global)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { d in
                if !compact { fsDragChanged(d); return }
                let dx = d.translation.width, dy = d.translation.height
                // سحب لفوق = الفيديو يكبر ويلف مع إصبعك لين يملى الشاشة (نفس زر التكبير)
                if !draggingDown && !draggingUp && PlayerController.phone && dy < 0 && -dy > abs(dx) { draggingUp = true }
                if draggingUp {
                    // زي يوتيوب: الفيديو يكبر شوي مع إصبعك (بمقاومة، يثقل كل ما سحبت أكثر)
                    let up = max(0, -dy)
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { pc.fsPull = min(1, up / (up + 160)) }
                    return
                }
                // المشغل فوق الصفحة: سحب لتحت = الصفحة تتبع إصبعك وتصغر (زي يوتيوب)
                guard let f = onDragDown else { return }
                if !draggingDown && dy > 0 && dy > abs(dx) { draggingDown = true }
                if draggingDown { f(max(0, dy), false) }
            }
            .onEnded { d in
                let dx = d.translation.width, dy = d.translation.height
                if !compact, dismissing {
                    dismissing = false
                    if dy > 110 || d.predictedEndTranslation.height > 260 {
                        pc.dismissV = d.velocity.height
                        (onDismissDrag ?? onFullscreen)()
                        // عمودي: يكمل نازل من مكانه (كان يرجع لفوق وهو ينزل = حركتين عكس بعض). الأفقي يلف أول، فيرجع لمكانه
                        if !(pc.appleFull && vsize == .regular) { withAnimation(.calm(.smooth(duration: SheetPlayer.shared.isUp ? 0.25 : 0.55))) { pc.dismissDy = 0 } }
                    } else {
                        withAnimation(.calm(.spring(duration: 0.5, bounce: 0.12))) { pc.dismissDy = 0 }
                    }
                    return
                }
                if draggingUp {
                    // زي يوتيوب: سحبة واضحة لفوق (أو سريعة) = ملء الشاشة، خفيفة = يرجع مكانه
                    draggingUp = false
                    let fast = d.predictedEndTranslation.height < -220
                    if -dy > 60 || fast {
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { pc.fsPull = 0 }
                        pc.autoFullscreen = false
                        pc.fullscreen = true                         // نفس حركة زر التكبير (يكبر ويلف)
                    } else {
                        withAnimation(.calm(.spring(duration: 0.45, bounce: 0.3))) { pc.fsPull = 0 }
                    }
                    return
                }
                if draggingDown, let f = onDragDown { draggingDown = false; f(max(0, dy), true); return }
                if !compact && (dy > 80 || d.predictedEndTranslation.height > 220) && abs(dx) < 80 { (onDismissDrag ?? onFullscreen)(); return }          // سحب لتحت (أو سحبة سريعة) = تصغير
                // سحب يمين/يسار = القناة التالية/السابقة (المباشر بس) — الحلقات تتغير بالأزرار فقط
                guard abs(dx) > 90, abs(dy) < 60, pc.isLive else { return }
                if dx < 0 { pc.next() } else { pc.prev() }
            })

            .onChange(of: touching) { _, t in
                // السحبة انقطعت بدون نهاية: الفيديو كان يبقى نازل بنص الشاشة
                guard !t, dismissing else { return }
                dismissing = false
                withAnimation(.calm(.spring(duration: 0.5, bounce: 0.12))) { pc.dismissDy = 0 }
            }

            // قوس التقديم/التأخير
            if tapSide != 0 { seekArc }

            if visible { (compact ? (pc.isLive && PlayerController.phone ? AnyView(liveControls) : AnyView(controls)) : AnyView(fsControls)).transition(.opacity.combined(with: .scale(scale: 1.03))) }

            // تخطي المقدمة / الحلقة التالية (منفصلة عن الأزرار)
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    if pc.showSkipIntro {
                        floatButton(String(localized: "تخطي المقدمة"), icon: "forward.end.fill") { pc.skipIntro() }
                    } else if pc.showNextUp {
                        floatButton(String(localized: "الحلقة التالية"), icon: "forward.end.fill", count: pc.nextCountdown) { pc.learnManualNext(); pc.next() }
                    }
                }
                .padding(.trailing, 14)
                .padding(.bottom, visible ? (compact ? 64 : 96) : 18)
            }
            .environment(\.layoutDirection, .leftToRight)

            // الخط الأحمر لما الأزرار مخفية
            if !visible && !pc.isLive && pc.duration > 0 {
                VStack { Spacer(); PlaybackLine(height: 3) }
            }

            if pc.buffering && pc.failed == nil { ProgressView().controlSize(.large).tint(.white) }
            if let f = pc.failed {
                Text(f).font(.footnote).multilineTextAlignment(.center).padding(12).glass(14).padding(20)
            }
        }
        .overlay { volumeLayer }
        .modifier(VolumeWatch { volumeChanged($0) })
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 9)
                    .glass(14).padding(.top, compact ? 10 : 40).transition(.opacity)
            }
        }
        // قائمة القنوات بملء الشاشة (تطلع من الجنب — نفس الأندرويد)
        .overlay {
            if showEpisodes, let q = pc.queue {
                VStack(spacing: 0) { Spacer(minLength: 0); episodesPanel(q) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if showChannels {
                HStack(spacing: 0) { Spacer(minLength: 0); channelsPanel }
                    .environment(\.layoutDirection, .leftToRight)       // على يمين الشاشة
                    // تنسحب من اليمين (بالعربي: البداية = اليمين)
                    .transition(.move(edge: AppLang.direction == .rightToLeft ? .leading : .trailing))
            }
        }
        .animation(.calm(.smooth(duration: 0.4)), value: visible)
        .animation(.calm(.spring(duration: 0.45, bounce: 0.08)), value: showChannels)
        .animation(.calm(.spring(duration: 0.45, bounce: 0.08)), value: showEpisodes)
        .sheet(item: $linking) { EpgLinkSheet(ch: $0) }
        .animation(.calm(.smooth(duration: 0.4)), value: toast)
        .onAppear { scheduleHide() }
        .onChange(of: visible) { _, v in if !v { vtab = nil }; volumeFollows(v) }
        .onChange(of: vtab) { _, t in
            withAnimation(.calm(.spring(duration: 0.3, bounce: 0.06))) { pc.cwTray = t != nil && vsize == .regular && !compact }
        }
        .onDisappear { pc.cwTray = false; volTask?.cancel() }
        // ملء الشاشة: القائمة داخل المشغل (ملفوفة معه بالعرض) — نوافذ النظام تطلع عمودي لأن الجوال نفسه عمودي
        .overlay {
            if menu == .main && !compact { optionsPanel.transition(.opacity) }          // لوح زجاج: الصوت والترجمة والسرعة كبسولات
            else if menu != nil && !compact { menuPanel.transition(.opacity) }
        }
        .animation(.calm(.easeOut(duration: 0.18)), value: menu)
        .confirmationDialog(menuTitle, isPresented: Binding(get: { menu != nil && compact }, set: { if !$0 { menu = nil } }), titleVisibility: .visible) {
            menuButtons
        }
        .environment(\.colorScheme, .dark)          // المشغل فوق الفيديو: دايما ليلي (حتى لو التطبيق فاتح)
    }

    // MARK: الطبقات

    private var controls: some View {
        ZStack {
            // تغميق خفيف فوق وتحت بس (الزجاج الشفاف يحتاج خلفية هادية) — الوسط يبقى واضح
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .black.opacity(0.12), location: 0.3),
                                   .init(color: .black.opacity(0.12), location: 0.6), .init(color: .black.opacity(0.55), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                // فوق: تصغير + العنوان … ترجمة · إعدادات · صورة داخل صورة · AirPlay
                HStack(spacing: 10) {
                    if !compact {
                        iconButton("chevron.down") { onFullscreen() }.playerGlass(22)
                    } else if let f = onDragDown, PlayerController.phone {
                        iconButton("chevron.down") { f(10_000, true) }.playerGlass(22)          // صفحة التشغيل: تصغير للمشغل الصغير
                    }
                    // ملء الشاشة (فيلم/حلقة): الاسم بالشريط اللي تحت (أسلوب Apple TV) — فوق بس بالصغير والمباشر
                    if compact || pc.isLive {
                        Text(titleLine).font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold)).lineLimit(1)
                    }
                    Spacer()
                    // نفس الأندرويد: زر الترجمة لحاله، وزر الإعدادات (السرعة، الصوت، الترجمة) — كلها بكبسولة زجاج وحدة
                    HStack(spacing: 2) {
                        if !pc.isLive {
                            iconButton("captions.bubble") { if compact { openMenu(.subs) } else { menu = .main } }
                            iconButton("gearshape") { menu = .main }
                        }
                        if !compact, PiP.shared.available, pc.engine == .av || pc.canPipHandoff { iconButton("pip.enter") { pc.pipButton() } }
                        AirPlayButton().frame(width: 44, height: 44)
                            .accessibilityLabel("AirPlay")
                    }
                    .padding(.horizontal, 6).playerGlass(23)
                    .opacity(volTakesCorner ? 0 : 1).allowsHitTesting(!volTakesCorner)          // شريط الصوت ياخذ مكانها لحظة
                    .animation(.calm(.easeOut(duration: 0.12)), value: volTakesCorner)
                }
                .padding(.horizontal, compact ? 8 : 20)
                .padding(.top, compact ? 6 : 14)
                .environment(\.layoutDirection, .leftToRight)

                Spacer()
                // الوسط: السابقة · تشغيل · التالية (فيلم/مباشر بدون حلقات: تأخير · تشغيل · تقديم)
                HStack(spacing: compact ? 34 : 64) {
                    // نفس الأندرويد: المسلسل = الحلقة السابقة/التالية، الفيلم والمباشر = تأخير/تقديم 10 ثواني
                    if pc.queue != nil && !pc.isLive {
                        roundButton("backward.end.fill", size: compact ? 44 : 56) { pc.prev() }.opacity(pc.hasPrev ? 1 : 0.35)
                    } else {
                        // المباشر بدون رجوع/تقديم: ما نعرض الزر (مكانه فاضي عشان التشغيل يبقى بالنص)
                        roundButton("gobackward.10", size: compact ? 44 : 56) { seekTen(-1) }
                            .opacity(pc.isLive && !pc.liveSeekable ? 0 : 1).disabled(pc.isLive && !pc.liveSeekable)
                    }
                    roundButton(pc.isPlaying ? "pause.fill" : "play.fill", size: compact ? 62 : 78) { pc.togglePlay(); scheduleHide() }
                    if pc.queue != nil && !pc.isLive {
                        roundButton("forward.end.fill", size: compact ? 44 : 56) { pc.learnManualNext(); pc.next() }.opacity(pc.hasNext ? 1 : 0.35)
                    } else {
                        // المباشر بدون رجوع/تقديم: ما نعرض الزر (مكانه فاضي عشان التشغيل يبقى بالنص)
                        roundButton("goforward.10", size: compact ? 44 : 56) { seekTen(1) }
                            .opacity(pc.isLive && !pc.liveSeekable ? 0 : 1).disabled(pc.isLive && !pc.liveSeekable)
                    }
                }
                .glassGroup()   // iOS 26: أزرار التحكم تنرسم زجاج وحدة (بدون ما تندمج ببعض)
                .environment(\.layoutDirection, .leftToRight)
                Spacer()

                // تحت: ملء الشاشة = كبسولة بسطر واحد (الوقت · شريط التقدم · المتبقي · تصغير)
                if compact { bottomCompact } else { bottomCapsule }
            }
            .foregroundStyle(.white)
        }
    }

    // MARK: صفحة القناة (الآيفون)

    /// الزوايا الأربع: تصغير و«مباشر» فوق، الصوت وملء الشاشة تحت — والتشغيل بالنص
    private var liveControls: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.4), location: 0), .init(color: .black.opacity(0.08), location: 0.35),
                                   .init(color: .black.opacity(0.08), location: 0.6), .init(color: .black.opacity(0.45), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            HStack(spacing: 34) {
                if pc.liveSeekable { roundButton("gobackward.10", size: 44) { seekTen(-1) } }
                roundButton(pc.isPlaying ? "pause.fill" : "play.fill", size: 56) { pc.togglePlay(); scheduleHide() }
                if pc.liveSeekable { roundButton("goforward.10", size: 44) { seekTen(1) } }
            }
            .glassGroup()
            .environment(\.layoutDirection, .leftToRight)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if let f = onDragDown { iconButton("chevron.down") { f(10_000, true) }.playerGlass(22) }
                    AirPlayButton().frame(width: 44, height: 44).playerGlass(22).accessibilityLabel("AirPlay")
                    Spacer(minLength: 0)
                    // متأخر عن البث: رمادي، والضغط يرجعك للحظة الحالية
                    Button { pc.goLive(); scheduleHide() } label: {
                        LiveBadge().saturation(pc.liveBehind ? 0 : 1).touch44()
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)          // الزاوية الثانية: شريط الصوت (volumeLayer)
                    iconButton("arrow.up.left.and.arrow.down.right") { onFullscreen() }.playerGlass(22)
                }
                .frame(height: 46)
            }
            .padding(10)
        }
        .foregroundStyle(.white)
        .environment(\.layoutDirection, AppLang.direction)
    }

    // MARK: ملء الشاشة — أسلوب Apple TV

    /// فوق: ✕ دائري + كبسولة (صورة داخل صورة · AirPlay) — وبالجهة الثانية كبسولة (الترجمة · الإعدادات)
    /// الوسط: −10 · تشغيل كبير · +10 — تحت: الاسم الصغير والكبير و«⋯»، شريط التقدم، وكبسولات (الحلقات · التالية · الصوت والترجمة)
    private var fsControls: some View {
        ZStack {
            // تغميق خفيف فوق وتحت بس (الفيديو بالنص يبقى واضح)
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.1), location: 0.25),
                                   .init(color: .black.opacity(0.1), location: 0.6), .init(color: .black.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    // ✕: زر عادي بزجاج غير تفاعلي (الزجاج التفاعلي كان ياكل اللمسة)
                    Button { onFullscreen() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                            .frame(width: 46, height: 46)
                    }
                    .buttonStyle(GlassPress(radius: 23, clear: true))
                    .accessibilityLabel(String(localized: "إغلاق"))
                    HStack(spacing: 2) {
                        if PiP.shared.available, pc.engine == .av || pc.canPipHandoff { iconButton("pip.enter") { pc.pipButton() } }
                        AirPlayButton().frame(width: 44, height: 44)
                            .accessibilityLabel("AirPlay")
                        // الأفلام والحلقات (زي Apple TV): صورة داخل صورة · AirPlay · مشاركة، والإعدادات «⋯» تحت جنب الاسم
                        if isVod { iconButton("square.and.arrow.up") { shareCurrent() } }
                        // الآيفون: زر يقلب الشاشة أفقي، ونفسه يرجعها عمودي (عمودي وشريط الصوت مفتوح: يفسح له، العرض ما يكفي الاثنين)
                        if isVod, PlayerController.phone, !(vsize == .regular && volOpen) {
                            iconButton(vsize == .regular ? "rotate.right" : "rotate.left") { toggleRotation() }.transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 6).playerGlass(23)
                    .animation(.calm(.smooth(duration: 0.28)), value: volOpen)
                    if isVod { Spacer(minLength: 46) }          // مكان شريط الصوت (volumeLayer)
                    if !isVod {
                    Spacer()
                        HStack(spacing: 2) {
                            if PlayerController.phone {
                                iconButton(vsize == .regular ? "rotate.right" : "rotate.left") { toggleRotation() }
                            }
                            iconButton("captions.bubble") { openMenu(.subs) }
                            iconButton("gearshape") { menu = .main }
                        }
                        .padding(.horizontal, 6).playerGlass(23)
                        .opacity(volTakesCorner ? 0 : 1).allowsHitTesting(!volTakesCorner)          // شريط الصوت ياخذ مكانها لحظة
                    .animation(.calm(.easeOut(duration: 0.12)), value: volTakesCorner)
                    }
                }
                // عمودي: تحت الجزيرة/النوتش (المشغل يغطي الشاشة كلها بدون حواف آمنة)
                .padding(.horizontal, 22).padding(.top, vsize == .regular ? Self.safe.top + 6 : 14)
                .environment(\.layoutDirection, .leftToRight)

                if isVod, vtab != nil { vodPanel } else {
                Spacer()
                if pc.isLive { liveBottom } else { appleBottom }
                }
            }
            // أزرار التشغيل بنص الشاشة بالضبط (أفقي وعمودي)، مستقلة عن ارتفاع الشريط العلوي والسفلي
            .overlay {
                if !(isVod && vtab != nil) {
                    HStack(spacing: vsize == .regular ? 36 : 70) {
                        roundButton("gobackward.10", size: 60) { seekTen(-1) }
                            .opacity(pc.isLive && !pc.liveSeekable ? 0 : 1).disabled(pc.isLive && !pc.liveSeekable)
                        roundButton(pc.isPlaying ? "pause.fill" : "play.fill", size: 90) { pc.togglePlay(); scheduleHide() }
                        roundButton("goforward.10", size: 60) { seekTen(1) }
                            .opacity(pc.isLive && !pc.liveSeekable ? 0 : 1).disabled(pc.isLive && !pc.liveSeekable)
                    }
                    .glassGroup(spacing: 30)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }
            .foregroundStyle(.white)
        }
    }

    private var appleBottom: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if let r = pc.req, !r.sub.isEmpty {
                        Text(r.sub).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    }
                    Text(pc.req?.title ?? "").font(.title2.weight(.bold)).lineLimit(1)
                }
                Spacer(minLength: 8)
                if vsize == .regular {
                    // عمودي (زي Apple TV): «⋯» دائرة تفتح الإعدادات
                    Button { menu = .main; scheduleHide() } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(GlassPress(clear: true))
                    .accessibilityLabel(String(localized: "الإعدادات"))
                } else {
                    // أفقي: السرعة · الصوت · الترجمة (كبسولة زجاج)
                    HStack(spacing: 2) {
                        iconButton("gauge.with.dots.needle.67percent") { openMenu(.speed) }
                        iconButton("waveform") { openMenu(.audio) }
                        iconButton("captions.bubble") { openMenu(.subs) }
                    }
                    .padding(.horizontal, 6).playerGlass(23)
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
            if pc.duration > 0 {
                // الوقت بعرض منفصل: يتحدث كل نص ثانية بدون ما ينعاد رسم الأزرار (كان يقطع الضغطات)
                PlaybackTimes(scrub: $scrub, apple: true, onBegin: { hideTask?.cancel() }, onEnd: { scheduleHide() })
                    .environment(\.layoutDirection, .leftToRight)          // الوقت يمشي من اليسار لليمين دايما
            } else {
                PlaybackTime(scrub: scrub)
            }
            HStack(spacing: 8) {
                if isVod {
                    vodChip("Info", .info)
                    vodChip("Continue Watching", .recent)
                }
                if pc.queue != nil {
                    vodChip(String(localized: "الحلقات"), .episodes)
                    if pc.hasNext { applePill(String(localized: "الحلقة التالية")) { pc.learnManualNext(); pc.next() } }
                }
                if !isVod { applePill(String(localized: "الصوت والترجمة")) { menu = .main } }
                Spacer(minLength: 0)
            }
            .glassGroup(spacing: 8)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, vsize == .regular ? max(18, Self.safe.bottom + 8) : 18)
    }

    /// المباشر بملء الشاشة (نفس تصميم الأفلام): البرنامج الحالي صغير واسم القناة كبير و«● مباشر»،
    /// تحتها تقدم البرنامج (من وقت بدايته لنهايته) وكبسولات (القنوات · الصوت والترجمة)
    private var liveBottom: some View {
        let ch = pc.channels.first { "live:\($0.id)" == pc.req?.key }
        let now = ch.flatMap { Guide.shared.programs(for: $0) }?.first { $0.isNow }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if let now {
                        Text(now.title).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text(pc.shownTitle).font(.title2.weight(.bold)).lineLimit(1)
                        if let c = pc.liveChannel { ChannelBadges(ch: c) }
                    }
                }
                Spacer(minLength: 8)
                let behind = pc.liveBehind
                Button { pc.goLive(); scheduleHide() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(behind ? Color(white: 0.75) : Theme.red).frame(width: 7, height: 7)
                        Text(behind ? String(localized: "رجوع للمباشر") : String(localized: "مباشر")).font(.subheadline.weight(.bold))
                    }
                    .padding(.horizontal, 14).frame(height: 44)
                }
                .buttonStyle(GlassPress(radius: 20, clear: true))
            }
            if let now {
                TimelineView(.periodic(from: .now, by: 30)) { t in
                    let total = now.end.timeIntervalSince(now.start)
                    let p = total > 0 ? min(1, max(0, t.date.timeIntervalSince(now.start) / total)) : 0
                    HStack(spacing: 12) {
                        Text(now.start.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                        GeometryReader { g in
                            Capsule().fill(.white.opacity(0.25))
                                .overlay(alignment: .leading) { Capsule().fill(Theme.red).frame(width: g.size.width * p) }
                        }
                        .frame(height: 4)
                        Text(now.end.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
            // كبسولة وحدة: «القنوات» وجنبها صور ثلاث قنوات (الحالية واللي حولها) — الصوت والترجمة من ⚙︎ فوق
            if !pc.channels.isEmpty {
                HStack(spacing: 8) {
                    Button { showChannels = true; visible = false; scheduleHide() } label: {
                        HStack(spacing: 8) {
                            channelStack
                            Text("القنوات").font(.subheadline.weight(.semibold))
                        }
                        .padding(.leading, 8).padding(.trailing, 16).frame(height: 44)
                    }
                    .buttonStyle(GlassPress(radius: 22, clear: true))
                    .accessibilityLabel(String(localized: "القنوات"))
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.bottom, vsize == .regular ? max(18, Self.safe.bottom + 8) : 18)
    }

    /// صور ثلاث قنوات فوق بعض (زوايا منحنية شوي): الحالية بالنص واللي قبلها وبعدها
    private var channelStack: some View {
        let list = pc.channels
        let i = list.firstIndex { "live:\($0.id)" == pc.req?.key } ?? 0
        let picks: [Channel] = list.isEmpty ? [] : [list[(i + list.count - 1) % list.count], list[i], list[(i + 1) % list.count]]
        let uniq = picks.reduce(into: [Channel]()) { r, c in if !r.contains(where: { $0.id == c.id }) { r.append(c) } }
        return HStack(spacing: -10) {
            ForEach(Array(uniq.enumerated()), id: \.element.id) { n, c in
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.92))
                    .frame(width: 34, height: 26)
                    .overlay { Poster(url: c.icon, radius: 0, contentMode: .fit, fallbacks: c.alts ?? []).padding(3) }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.black.opacity(0.35), lineWidth: 1) }
                    .zIndex(c.id == list[i].id ? 1 : 0)
                    .scaleEffect(c.id == list[i].id ? 1 : 0.86)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    /// الحواف الآمنة للشاشة (الجزيرة فوق وخط الرجوع تحت)
    static var safe: UIEdgeInsets {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets ?? .zero
    }

    // MARK: أسلوب Apple TV للأفلام والحلقات (بدون InSight)

    private var isVod: Bool { pc.req.map { $0.type != "live" } ?? false }

    /// العمل الحالي كـ Vod (فيلم، أو المسلسل للحلقة)
    private var curVod: Vod? {
        guard let r = pc.req, r.type != "live" else { return nil }
        return r.type == "episode"
            ? Vod(id: r.seriesId, name: r.title, icon: r.image, categoryId: "", ext: "", rating: "", isSeries: true, added: 0)
            : Vod(id: String(r.key.dropFirst(6)), name: r.title, icon: r.image, categoryId: "",
                  ext: (r.url.absoluteString as NSString).pathExtension, rating: "", isSeries: false, added: 0)
    }

    private func vodChip(_ t: String, _ tab: VTab) -> some View {
        let on = vtab == tab
        return Button {
            hideTask?.cancel()
            withAnimation(.calm(.spring(duration: 0.3, bounce: 0.06))) { vtab = on ? nil : tab }
            if on { scheduleHide() }
        } label: {
            Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44)
                .foregroundStyle(on ? Color.black : .white)
                .background(on ? Color.white : .clear, in: Capsule())
        }
        .buttonStyle(GlassPress(radius: 22, clear: true))
    }

    /// المشاركة: الاسم + رابط صفحته بـ TMDB
    private func shareCurrent() {
        guard let v = curVod else { return }
        let title = pc.req?.title ?? v.name
        Task { @MainActor in
            var items: [Any] = [title]
            if let u = await TMDB.webURL(v) { items.append(u) }
            guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.rootViewController else { return }
            var top = root
            while let p = top.presentedViewController { top = p }
            let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = top.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
            top.present(vc, animated: true)
        }
    }

    /// مواضع لوح المتابعة عمودي (نسب من طول الشاشة، مقاسة من تسجيل المرجع): مركز الصورة والأزرار ٠٫٢٧، وأول الشرائح ٠٫٤٤
    private var trayPads: (top: CGFloat, bottom: CGFloat) {
        let H = Screen.window.height
        let start = Self.safe.top + 6 + 46 + 14            // تحت الشريط العلوي + حشوة اللوح
        let top = max(16, 0.27 * H - start - 36)           // نص ارتفاع الأزرار (٧٢)
        let bottom = max(14, 0.44 * H - start - top - 72 - 14)
        return (top, bottom)
    }

    /// لوح Info / Continue Watching: الشرائح فوق ومحتواها تحتها (الفيديو يكمل وراه)
    @ViewBuilder private var vodPanel: some View {
        if vsize != .regular && (vtab == .recent || vtab == .episodes) { landscapeShelf } else { vodPanelStack }
    }

    @ViewBuilder private var vodPanelStack: some View {
        VStack(alignment: .leading, spacing: 14) {
            if vsize == .regular {
                // عمودي (زي Apple TV): أزرار التشغيل تبقى فوق والقائمة تطلع من تحت
                HStack(spacing: 36) {
                    roundButton("gobackward.10", size: 52) { seekTen(-1) }
                    roundButton(pc.isPlaying ? "pause.fill" : "play.fill", size: 72) { pc.togglePlay() }
                    roundButton("goforward.10", size: 52) { seekTen(1) }
                }
                .glassGroup(spacing: 30)
                .frame(maxWidth: .infinity)
                .padding(.top, trayPads.top).padding(.bottom, trayPads.bottom)
                .environment(\.layoutDirection, .leftToRight)
            }
            // الأزرار مثبتة فوق، والقائمة تتمرر من تحتها (زي Apple TV)
            ZStack(alignment: .top) {
                Group {
                    if vtab == .info { infoContent.padding(.top, 54) } else { recentContent }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                HStack(spacing: 8) {
                    vodChip("Info", .info)
                    vodChip("Continue Watching", .recent)
                    if pc.queue != nil { vodChip(String(localized: "الحلقات"), .episodes) }
                    if vtab == .episodes { seasonMenu }
                    Spacer(minLength: 0)
                }
                .glassGroup(spacing: 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: vsize == .regular ? .infinity : nil)
            if vtab == .info && vsize != .regular { Spacer(minLength: 0) }
        }
        .padding(.horizontal, vsize == .regular ? 24 : 26).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .offset(y: panelDrag)
        .opacity(1 - Double(min(panelDrag, 300)) / 700)
        // سحب لتحت = يقفل اللوحة (زي Apple TV) — القائمة لازم تكون بأولها
        .simultaneousGesture(DragGesture(minimumDistance: 14)
            .onChanged { d in
                guard d.translation.height > 0, abs(d.translation.height) > abs(d.translation.width), listAtTop || vtab == .info else { return }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { panelDrag = d.translation.height * 0.9 }
            }
            .onEnded { d in
                let close = panelDrag > 80 || (panelDrag > 20 && d.predictedEndTranslation.height > 260)
                if close {
                    withAnimation(.calm(.spring(duration: 0.3, bounce: 0.06))) { vtab = nil; panelDrag = 0 }
                    scheduleHide()
                } else {
                    withAnimation(.calm(.smooth(duration: 0.45))) { panelDrag = 0 }
                }
            })
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .onAppear { rowsIn = false; DispatchQueue.main.async { rowsIn = true } }
        .task(id: pc.req?.key) { await loadInfo() }
    }

    private func loadInfo() async {
        infoPlot = ""; infoEp = nil
        guard let r = pc.req, let v = curVod else { return }
        if r.type == "episode", r.season > 0, let e = await TMDB.season(v, r.season)[r.epNum] { infoEp = e; infoPlot = e.overview }
        if infoPlot.isEmpty { infoPlot = await TMDB.overview(v) ?? "" }
    }

    private var infoContent: some View {
        let r = pc.req
        return HStack(alignment: .top, spacing: 16) {
            Poster(url: infoEp?.still.isEmpty == false ? infoEp!.still : (r?.image ?? ""), radius: 10)
                .frame(width: 150, height: 96)
            VStack(alignment: .leading, spacing: 6) {
                Text(r?.title ?? "").font(.headline).lineLimit(1)
                if let s = r?.sub, !s.isEmpty { Text(s).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                if !infoPlot.isEmpty { Text(infoPlot).font(.footnote).foregroundStyle(.white.opacity(0.85)).lineLimit(3) }
                if pc.duration > 0 { Text(fmtTime(pc.duration)).font(.caption).foregroundStyle(.white.opacity(0.65)) }
            }
            Spacer(minLength: 8)
            VStack(spacing: 8) {
                Button { pc.seek(to: 0); vtab = nil; scheduleHide() } label: {
                    Label(String(localized: "من البداية"), systemImage: "play.fill").font(.footnote.weight(.semibold))
                        .frame(width: 150, height: 44)
                }
                .buttonStyle(GlassPress(radius: 14, clear: true))
                Button {
                    guard let v = curVod else { return }
                    pc.afterExit = { DetailsNav.show(v) }
                    onFullscreen()
                } label: {
                    Label(String(localized: "إلى صفحة العمل"), systemImage: "info.circle").font(.footnote.weight(.semibold))
                        .frame(width: 150, height: 44)
                }
                .buttonStyle(GlassPress(radius: 14, clear: true))
            }
            .glassGroup(spacing: 8)
        }
    }

    /// صف «Continue Watching»: الحلقة التالية (للمسلسل) ثم اللي توقفت فيه من سجلك
    private struct RecentRow: Identifiable {
        let id: String; let title: String; let sub: String; let image: String
        let progress: Double
        let play: () -> Void; let details: () -> Void; let history: HistoryItem?
    }

    private func leftText(_ left: Double) -> String {
        let m = Int((max(left, 0) / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(max(m, 1))m"
    }

    private func openEpisodes() {
        epSeason = pc.req?.season ?? 0
        hideTask?.cancel()
        withAnimation(.calm(.spring(duration: 0.3, bounce: 0.06))) { vtab = .episodes }
    }

    private var epSeasons: [Int] { Array(Set((pc.queue?.list ?? []).map(\.season))).sorted() }
    private var epSeasonNow: Int { epSeasons.contains(epSeason) ? epSeason : (epSeasons.first ?? 0) }

    /// زر الموسم (لو فيه أكثر من موسم) جنب تبويب الحلقات
    @ViewBuilder private var seasonMenu: some View {
        if epSeasons.count > 1 {
            Menu {
                ForEach(epSeasons, id: \.self) { n in
                    Button { epSeason = n } label: { Text(verbatim: "\(String(localized: "الموسم")) \(n)") }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: "\(String(localized: "الموسم")) \(epSeasonNow)").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 44).contentShape(Capsule())
            }
            .buttonStyle(GlassPress(radius: 20, clear: true))
        }
    }

    /// حلقات الموسم بنفس شكل صفوف Continue Watching (الصورة + شريط التقدم + الاسم + «م، ح · المدة»)
    private var episodeRows: [RecentRow] {
        guard let q = pc.queue else { return [] }
        let curKey = pc.req?.key
        let hist = AppModel.shared.history
        return q.list.indices.filter { q.list[$0].season == epSeasonNow }.map { i in
            let e = q.list[i]
            let key = "ep:\(e.id)"
            let h = hist.first { $0.key == key }
            let isCur = key == curKey
            let name = e.title.isEmpty ? String(localized: "الحلقة \(e.num)") : "\(String(localized: "الحلقة")) \(e.num) · \(e.title)"
            var sub = String(localized: "م\(e.season) ح\(e.num)")
            if !e.duration.isEmpty { sub += " · \(e.duration)" }
            if isCur { sub += " · " + String(localized: "تعرض الآن") }
            return RecentRow(id: key, title: name, sub: sub, image: e.image.isEmpty ? q.image : e.image,
                             progress: isCur ? 0 : (h.map { $0.dur > 0 && $0.pos > 30 ? min($0.pos / $0.dur, 1) : 0 } ?? 0),
                             play: { vtab = nil; pc.playEpisode(at: i) },
                             details: { openDetails(curVod) }, history: nil)
        }
    }

    private var recentRows: [RecentRow] {
        var rows: [RecentRow] = []
        if let r = pc.req, r.type == "episode", pc.hasNext {
            rows.append(RecentRow(id: "next", title: r.title, sub: String(localized: "التالية · م\(r.season)، ح\(r.epNum + 1)"), image: r.image,
                                  progress: 0, play: { vtab = nil; pc.learnManualNext(); pc.next() },
                                  details: { openDetails(curVod) }, history: nil))
        }
        let cur = pc.req?.key
        for h in AppModel.shared.history.filter({ $0.type != "live" && $0.key != cur && $0.meaningful && !$0.finished }).sorted(by: { $0.ts > $1.ts }).prefix(12) {
            let left = leftText(h.dur - h.pos)
            let sub = h.type == "episode"
                ? String(localized: "متابعة · م\(h.season)، ح\(h.epNum) · باقي \(left)")
                : String(localized: "متابعة · باقي \(left)")
            rows.append(RecentRow(id: h.key, title: h.title, sub: sub, image: h.image,
                                  progress: h.dur > 0 ? min(h.pos / h.dur, 1) : 0, play: {
                guard let u = AppModel.shared.playURL(h) else { openDetails(vodFor(h)); return }
                vtab = nil
                pc.play(PlayRequest(url: u, key: h.key, title: h.title, sub: h.sub, type: h.type, image: h.image,
                                    seriesId: h.seriesId, season: h.season, epNum: h.epNum, start: h.pos))
            }, details: { openDetails(vodFor(h)) }, history: h))
        }
        return rows
    }

    private func vodFor(_ h: HistoryItem) -> Vod {
        h.type == "episode"
            ? Vod(id: h.seriesId, name: h.title, icon: h.image, categoryId: "", ext: "", rating: "", isSeries: true, added: 0)
            : Vod(id: String(h.key.dropFirst(6)), name: h.title, icon: h.image, categoryId: "",
                  ext: (h.url as NSString).pathExtension, rating: "", isSeries: false, added: 0)
    }

    /// «إلى صفحة العمل» من صف المتابعة: يقفل المشغل ويفتح صفحة الفلم/المسلسل
    private func openDetails(_ v: Vod?) {
        guard let v else { return }
        vtab = nil
        pc.afterExit = { DetailsNav.show(v) }          // بعد ما يقفل المشغل ويخلص اللف (كان بعد ٠٫٤ ث: بالعرض تنفتح وسط اللفة)
        onFullscreen()
    }

    private func rowMenu(_ r: RecentRow) -> some View {
        Menu {
            Button { r.play() } label: { Label(String(localized: "تشغيل"), systemImage: "play.fill") }
            Button { r.details() } label: { Label(String(localized: "إلى صفحة العمل"), systemImage: "info.circle") }
            if let h = r.history {
                Button(role: .destructive) { AppModel.shared.removeHistory(h); vtab = .recent } label: { Label(String(localized: "إزالة من المتابعة"), systemImage: "xmark.circle") }
            }
        } label: { Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
        .accessibilityLabel(String(localized: "المزيد"))
    }

    private func cwBar(_ v: Double) -> some View {
        Capsule().fill(.white.opacity(0.35)).frame(height: 3)
            .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white).frame(width: g.size.width * v) } }
    }

    @ViewBuilder private var recentContent: some View {
        let rows = vtab == .episodes ? episodeRows : recentRows
        if rows.isEmpty {
            Text(String(localized: "ما فيه شي تكمله")).font(.footnote).foregroundStyle(.white.opacity(0.7))
        } else {
            // عمودي (نفس المشغل الجديد): صورة ١٢٤×٧٠ بشريط تقدم، الاسم (سطرين)، «متابعة · …»، «···» (تشغيل / صفحة العمل / إزالة)
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        HStack(spacing: 12) {
                            Button { r.play() } label: {
                                HStack(spacing: 14) {
                                    Poster(url: r.image, radius: 10).frame(width: 124, height: 70)
                                        .overlay(alignment: .bottom) {
                                            if r.progress > 0 { cwBar(r.progress).padding(.horizontal, 8).padding(.bottom, 6) }
                                        }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: r.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        Text(verbatim: r.sub).font(.footnote).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            rowMenu(r)
                        }
                        .padding(.vertical, 10)
                        .opacity(rowsIn ? 1 : 0).offset(y: rowsIn ? 0 : 22)
                        .animation(.calm(.smooth(duration: 0.45).delay(min(Double(i), 9) * 0.04)), value: rowsIn)
                        Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 138)
                    }
                }
                .padding(.bottom, 24)
            }
            .modifier(AtTopReader(atTop: $listAtTop))
            .contentMargins(.top, 54, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07)], startPoint: .top, endPoint: .bottom))
        }
    }

    /// أفقي (نفس المشغل الجديد): الأزرار الوسط تختفي، والخلفية تغمق من تحت، ورف بطاقات ١٦:٩ (ارتفاعه ٠٫٣٦ من الشاشة) فوق الشرائح
    private var landscapeShelf: some View {
        let rows = vtab == .episodes ? episodeRows : recentRows
        let shelfH = 0.36 * Screen.window.height
        let thumbH = max(80, shelfH - 56)
        let pad = max(28, max(Self.safe.left, Self.safe.right) + 8)
        return VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    if rows.isEmpty {
                        Text(String(localized: "ما فيه شي تكمله")).font(.subheadline.weight(.semibold)).frame(height: thumbH)
                    }
                    ForEach(rows) { r in
                        Button { r.play() } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Poster(url: r.image, radius: 12).frame(width: thumbH * 16 / 9, height: thumbH)
                                    .overlay(alignment: .bottom) {
                                        if r.progress > 0 { cwBar(r.progress).padding(.horizontal, 10).padding(.bottom, 8) }
                                    }
                                Text(verbatim: r.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text(verbatim: r.sub).font(.caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                            }
                            .frame(width: thumbH * 16 / 9, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { r.details() } label: { Label(String(localized: "إلى صفحة العمل"), systemImage: "info.circle") }
                            if let h = r.history {
                                Button(role: .destructive) { AppModel.shared.removeHistory(h) } label: { Label(String(localized: "إزالة من المتابعة"), systemImage: "xmark.circle") }
                            }
                        }
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(height: shelfH)
            HStack(spacing: 8) {
                vodChip("Info", .info)
                vodChip("Continue Watching", .recent)
                if pc.queue != nil { vodChip(String(localized: "الحلقات"), .episodes) }
                if vtab == .episodes { seasonMenu }
                Spacer(minLength: 0)
            }
            .glassGroup(spacing: 8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, pad).padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.85), location: 0.62)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .offset(y: panelDrag)
        .opacity(1 - Double(min(panelDrag, 300)) / 700)
        // سحب لتحت = يقفل الرف (زي العمودي)
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { d in
                guard d.translation.height > 0, abs(d.translation.height) > abs(d.translation.width) else { return }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { panelDrag = d.translation.height * 0.9 }
            }
            .onEnded { d in
                if panelDrag > 60 || (panelDrag > 15 && d.predictedEndTranslation.height > 160) {
                    withAnimation(.calm(.spring(duration: 0.3, bounce: 0.06))) { vtab = nil; panelDrag = 0 }
                    scheduleHide()
                } else {
                    withAnimation(.calm(.smooth(duration: 0.45))) { panelDrag = 0 }
                }
            })
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .onAppear { rowsIn = false; DispatchQueue.main.async { rowsIn = true } }
    }

    /// زر الصوت (زي Apple TV): دائرة زجاج — مكتوم/شغال، وتتمدد شريط. ينرسم مرة وحدة بس (volumeLayer)
    private var muteButton: some View {
        let land = vsize != .regular                       // أفقي: كبسولة مفتوحة دايم · عمودي: تتمدد بالضغط
        let open = land || volOpen
        return HStack(spacing: 0) {
            if open {
                // شريط تعبئة رفيع بدون مقبض (مثل كبسولة صوت النظام): السحب عليه يغير الصوت
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.3))
                        Capsule().fill(.white).frame(width: max(5, g.size.width * CGFloat(vol)))
                    }
                    .frame(height: 5).frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                        let x = Float(min(max(d.location.x / max(g.size.width, 1), 0), 1))
                        vol = x; muted = x <= 0.001; volMine = Date(); volDrag = Date()
                        SystemVolume.shared.set(x); scheduleHide(); armVolume()
                    })
                }
                .frame(width: land ? 120 : 84, height: 46).padding(.leading, 16)
                .transition(.opacity)
            }
            Button {
                if open { toggleMute() } else { withAnimation(.calm(.smooth(duration: 0.28))) { volOpen = true } }
                scheduleHide(); armVolume()
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .contentTransition(.symbolEffect(.replace))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .playerGlass(23)
        .accessibilityLabel(muted ? String(localized: "إلغاء الكتم") : String(localized: "مستوى الصوت"))
    }

    /// شريط الصوت الوحيد بالمشغل: دايم بمكانه ونفس العنصر، واللي يتغير شفافيته بس.
    /// (كان نسختين: وحدة مع الأزرار ووحدة لحالها، فتطلع الثنتين فوق بعض وقت الإظهار والإخفاء)
    private var volumeLayer: some View {
        let corner = compact && pc.isLive
        let on = volShown
        // بين الأزرار: نفس حركتها بالضبط. مكان الكبسولة: يستناها تختفي أول
        let fade: Animation? = .calm(volHUD && visible && !volNative ? .smooth(duration: 0.25).delay(0.1) : .smooth(duration: 0.4))
        return muteButton
            .foregroundStyle(.white)
            .environment(\.layoutDirection, .leftToRight)
            .animation(fade) { $0.opacity(on ? 1 : 0) }
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
            .padding(.horizontal, corner ? 10 : compact ? 8 : 22)
            .padding(.top, corner ? 0 : compact ? 6 : vsize == .regular ? Self.safe.top + 6 : 14)
            .padding(.bottom, corner ? 10 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner ? .bottomLeading : .topTrailing)
            .environment(\.layoutDirection, corner ? AppLang.direction : .leftToRight)
    }

    /// صوت الجهاز تغير (أول قيمة توصل مع الاشتراك = نفس اللي عندنا، ما تطلع الشريط)
    private func volumeChanged(_ v: Float) {
        let now = Date(), moved = abs(v - vol) > 0.005
        // وأنت تسحب: صدى القيم القديمة ما يرجع الشريط ورا إصبعك
        if now.timeIntervalSince(volDrag) > 0.25 {
            if moved { withAnimation(.calm(.smooth(duration: 0.15))) { vol = v } }
            if muted != (v <= 0.001) { muted = v <= 0.001 }
        }
        guard moved, PlayerController.phone, now.timeIntervalSince(volMine) > 0.6, UIApplication.shared.applicationState == .active,
              compact != pc.fullscreen else { return }          // المشغل الصغير تحت ملء الشاشة (أو العكس): واحد بس يرد
        if visible, volNative {
            // الأزرار ظاهرة: نفس الشريط يتحدث (عمودي: يتمدد مكانه)
            if !volOpen { withAnimation(.calm(.smooth(duration: 0.28))) { volOpen = true } }
        } else {
            volOpen = true          // مفتوح من قبل ما يبان: ما يتمدد وهو يظهر
            volHUD = true
        }
        if visible { scheduleHide() }
        armVolume()
    }

    /// مؤقت واحد للشريط: بين الأزرار ينضم بعد ٣ ثواني، ولحاله يختفي بعد ثانيتين
    private func armVolume() {
        volTask?.cancel()
        volTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(volHUD ? 2 : 3))
            guard !Task.isCancelled else { return }
            if visible, volNative { volHUD = false; withAnimation(.calm(.smooth(duration: 0.28))) { volOpen = false }; return }
            volHUD = false
            await foldVolume()
        }
    }

    /// ينضم بعد ما يختفي تماما (ما يصغر ولا يتحرك وهو يتلاشى)
    private func foldVolume() async {
        try? await Task.sleep(for: .milliseconds(450))
        if !Task.isCancelled, !volShown { volOpen = false }
    }

    /// الأزرار طلعت أو اختفت: الشريط معها بنفس اللحظة
    private func volumeFollows(_ on: Bool) {
        if on {
            // كان لحاله وطلعت الأزرار: يبقى مكانه مثل ما هو ويصير منها
            if volNative { volHUD = false; if volOpen { armVolume() } }
        } else {
            volTask?.cancel()
            volHUD = false
            volTask = Task { @MainActor in await foldVolume() }
        }
    }

    private func toggleMute() {
        volMine = Date()
        if muted {
            SystemVolume.shared.set(max(savedVol, 0.1))
        } else {
            savedVol = max(AVAudioSession.sharedInstance().outputVolume, 0.1)
            SystemVolume.shared.set(0)
        }
    }

    private func applePill(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); scheduleHide() } label: {
            Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44)
        }
        .buttonStyle(GlassPress(radius: 22, clear: true))
    }

    /// المشغل الصغير/العمودي: نفس الشكل القديم
    private var bottomCompact: some View {
                VStack(spacing: compact ? 4 : 10) {
            HStack {
                if pc.isLive {
                    // ● مباشر (أحمر) = على اللحظة الحالية، ↻ مباشر (رمادي) = متأخر — تضغطه يرجعك للحظة الحالية
                    let behind = pc.liveBehind
                    Button { pc.goLive() } label: {
                        liveWord(behind)
                            .font(.caption.weight(.bold))      // كلمة "مباشر" بالأبيض والنقطة بس حمراء
                            .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .barPill(compact: compact)
                } else {
                    PlaybackTime(scrub: scrub)
                }
                Spacer()
                if pc.isLive && !compact && !pc.channels.isEmpty {
                    Button { showChannels = true; visible = false } label: {
                        Label("القنوات", systemImage: "list.bullet").font(.caption.weight(.bold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .barPill(compact: compact)
                }
                iconButton(compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") { onFullscreen() }
            }
            // المشغل الصغير: الخط الأحمر على حافة الفيديو نفسها (نفس الأندرويد)
            if !pc.isLive && pc.duration > 0 { scrubber.padding(.horizontal, compact ? -10 : 0).offset(y: compact ? 10 : 0) }
        }
        .padding(.horizontal, compact ? 10 : 20)
        .padding(.bottom, compact ? 4 : 14)
        .background { if !compact { Color.clear.playerGlass(22).padding(.horizontal, 8) } }
        .padding(.bottom, compact ? 0 : 8)
        .environment(\.layoutDirection, .leftToRight)
    }

    /// «● مباشر» (النقطة حمراء) أو «↻ مباشر» رمادي لو متأخر
    private func liveWord(_ behind: Bool) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: behind ? "↻" : "●").foregroundStyle(behind ? Color(white: 0.79) : Theme.red)
            Text("مباشر").foregroundStyle(behind ? Color(white: 0.79) : .white)
        }
        .accessibilityElement(children: .combine)
    }

    /// ملء الشاشة: لوح زجاج تحت — الاسم فوق (فيلم/حلقة) وتحته الوقت وشريط التقدم (أسلوب Apple TV)
    private var bottomCapsule: some View {
        VStack(alignment: .leading, spacing: 2) {
        if !pc.isLive {
            // (الشريط من اليسار لليمين: الأزرار يسار والاسم يمين)
            HStack(spacing: 8) {
                if pc.queue != nil {
                    Button { openEpisodes() } label: {
                        Label("الحلقات", systemImage: "list.bullet").font(.caption.weight(.bold))
                            .padding(.horizontal, 10).frame(height: 34)
                    }
                    .barPill(compact: false)
                    if pc.hasNext {
                        Button { pc.learnManualNext(); pc.next() } label: {
                            Label("التالية", systemImage: "forward.end.fill").font(.caption.weight(.bold))
                                .padding(.horizontal, 10).frame(height: 34)
                        }
                        .barPill(compact: false)
                    }
                }
                Spacer(minLength: 8)
                Text(titleLine).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .environment(\.layoutDirection, .rightToLeft)
            }
            .padding(.top, 10)
            .padding(.trailing, 14)
        }
        HStack(spacing: 12) {
            if pc.isLive {
                let behind = pc.liveBehind
                Button { pc.goLive() } label: {
                    liveWord(behind)
                        .font(.caption.weight(.bold))      // كلمة "مباشر" بالأبيض والنقطة بس حمراء
                        .padding(.horizontal, 6).frame(height: 44)
                }
                .buttonStyle(.plain)
                // البرنامج الحالي (والتالي بالتناوب) من دليل البرامج — داخل نفس الشريط
                LiveNowInline().frame(maxWidth: .infinity)
                if !pc.channels.isEmpty {
                    Button { showChannels = true; visible = false } label: {
                        Label("القنوات", systemImage: "list.bullet").font(.caption.weight(.bold))
                            .padding(.horizontal, 6).frame(height: 44)
                    }
                    .buttonStyle(.plain)
                }
            } else if pc.duration > 0 {
                PlaybackTimes(scrub: $scrub, apple: !compact, onBegin: { hideTask?.cancel() }, onEnd: { scheduleHide() })
            } else {
                PlaybackTime(scrub: scrub)
                Spacer()
            }
            iconButton("arrow.down.right.and.arrow.up.left") { onFullscreen() }
        }
        .frame(height: 56)
        }
        .padding(.leading, 22).padding(.trailing, 8)
        .playerGlass(pc.isLive ? 28 : 24)
        .padding(.horizontal, 40)
        .padding(.bottom, 16)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var titleLine: String {
        guard let r = pc.req else { return "" }
        return [pc.shownTitle, r.sub].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var scrubber: some View {
        PlaybackScrubber(scrub: $scrub, apple: !compact, onBegin: { hideTask?.cancel() }, onEnd: { scheduleHide() })
    }

    // MARK: عناصر صغيرة

    /// سحب بملء الشاشة: أول حركة واضحة لتحت = الفيديو يتبع إصبعك
    private func fsDragChanged(_ d: DragGesture.Value) {
        let dx = d.translation.width, dy = d.translation.height
        if !dismissing {
            guard dy > abs(dx), !showEpisodes, !showChannels, menu == nil else { return }
            dismissing = true
        }
        var t = Transaction(); t.disablesAnimations = true; t.tracksVelocity = true
        // (السحبة تنحسب بعد ٣٠ نقطة: فوق التحميلات يبدأ من مكانه بدل ما ينط ٣٠ مرة وحدة)
        withTransaction(t) { pc.dismissDy = max(0, SheetPlayer.shared.isUp ? dy - 30 : dy) }
    }

    private func tapZone(_ side: Int) -> some View {
        // ضغطة وحدة بس: الأزرار تطلع على طول (قبل: النظام ينتظر ثلث ثانية يتأكد إنها مو ضغطتين)
        // ضغطة ثانية سريعة بنفس الجهة = تقديم/تأخير 10 ثواني، والأزرار ترجع مثل ما كانت
        Color.clear.contentShape(Rectangle())
            .onTapGesture {
                if showChannels { showChannels = false; return }                   // قائمة القنوات مفتوحة: ضغطة برا = تقفلها
                if showEpisodes { showEpisodes = false; return }                   // الحلقات مفتوحة: ضغطة برا = تقفلها
                if tapSide == side && tapAccum > 0 { doubleTap(side); return }      // ضغطات ورا بعض = +10 كل وحدة
                let now = Date()
                if !pc.isLive, let l = lastTap, l.side == side, now.timeIntervalSince(l.at) < 0.3 {
                    lastTap = nil
                    visible = l.wasVisible                                          // نرجع الأزرار لحالتها قبل الضغطة الأولى
                    if visible { scheduleHide() }
                    doubleTap(side)
                    return
                }
                lastTap = (side, now, visible)
                if pc.showNextUp { pc.cancelAutoNext() }
                visible.toggle()
                if visible { scheduleHide() }
            }
    }

    private func doubleTap(_ side: Int) {
        // المباشر: ضغطتين = إظهار/إخفاء الأزرار (التأخير والتقديم بالأزرار) — نفس الأندرويد
        if pc.isLive { visible.toggle(); if visible { scheduleHide() }; return }
        if side != tapSide { tapAccum = 0 }
        tapSide = side
        tapAccum += 10
        let from = pc.position
        pc.seek(by: Double(side * 10))
        pc.learnFromSeek(from: from, to: pc.position)
        tapReset?.cancel()
        tapReset = Task { try? await Task.sleep(for: .milliseconds(800)); if !Task.isCancelled { tapSide = 0; tapAccum = 0 } }
    }

    private var seekArc: some View {
        GeometryReader { g in
            let w = g.size.width * 0.4
            HStack(spacing: 0) {
                if tapSide > 0 { Spacer() }
                VStack(spacing: 4) {
                    Image(systemName: tapSide > 0 ? "forward.fill" : "backward.fill")
                    Text("\(tapAccum) ثانية").font(.caption.weight(.bold))
                }
                .frame(width: w, height: g.size.height)
                .background(.white.opacity(0.14), in: UnevenRoundedRectangle(
                    topLeadingRadius: tapSide > 0 ? g.size.height : 0, bottomLeadingRadius: tapSide > 0 ? g.size.height : 0,
                    bottomTrailingRadius: tapSide > 0 ? 0 : g.size.height, topTrailingRadius: tapSide > 0 ? 0 : g.size.height))
                if tapSide < 0 { Spacer() }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func roundButton(_ sym: String, size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button { action(); scheduleHide() } label: {
            Image(systemName: sym).font(.system(size: size * 0.42, weight: .semibold)).frame(width: size, height: size)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(GlassPress(clear: true))
        .accessibilityIdentifier(sym)
        .accessibilityLabel(Self.label(sym))
    }

    /// الشكل 36، بس منطقة اللمس 44 (نصيحة آبل)
    private func iconButton(_ sym: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); scheduleHide() } label: {
            Image(systemName: sym).font(.system(size: 17, weight: .semibold)).frame(width: 36, height: 36)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressDim())
        .accessibilityIdentifier(sym)
        .accessibilityLabel(Self.label(sym))
    }

    /// قارئ الشاشة يقرا اسم الزر بالعربي بدل اسم الأيقونة
    static func label(_ sym: String) -> String {
        switch sym {
        case "chevron.down": String(localized: "تصغير")
        case "captions.bubble": String(localized: "الترجمة")
        case "rotate.right": String(localized: "عرض أفقي")
        case "rotate.left": String(localized: "عرض عمودي")
        case "gearshape": String(localized: "الإعدادات")
        case "ellipsis": String(localized: "المزيد")
        case "square.and.arrow.up": String(localized: "مشاركة")
        case "pip.enter": String(localized: "صورة داخل صورة")
        case "arrow.up.left.and.arrow.down.right": String(localized: "ملء الشاشة")
        case "arrow.down.right.and.arrow.up.left": String(localized: "خروج من ملء الشاشة")
        case "backward.end.fill": String(localized: "الحلقة السابقة")
        case "forward.end.fill": String(localized: "الحلقة التالية")
        case "gobackward.10": String(localized: "رجوع 10 ثواني")
        case "goforward.10": String(localized: "تقديم 10 ثواني")
        case "play.fill": String(localized: "تشغيل")
        case "pause.fill": String(localized: "إيقاف مؤقت")
        case "gauge.with.dots.needle.67percent": String(localized: "سرعة التشغيل")
        case "waveform": String(localized: "الصوت")
        default: sym
        }
    }

    /// الحلقات داخل المشغل: المواسم كبسولات، والحلقات بطاقات عريضة (الحالية عليها إطار و"يعرض الآن")
    /// الحلقات داخل المشغل (أسلوب Apple TV): شريط تحت فوق الفيديو بتغميق — «الموسم N ⇅» وبطاقات الحلقات بالعرض
    /// (صورة، «الحلقة N»، الاسم، الوصف، وخط التقدم) — الحالية عليها «تعرض الآن»
    private func episodesPanel(_ q: SeriesQueue) -> some View {
        let seasons = Array(Set(q.list.map(\.season))).sorted()
        let season = seasons.contains(epSeason) ? epSeason : (seasons.first ?? 0)
        let idx = q.list.indices.filter { q.list[$0].season == season }
        let curKey = pc.req?.key
        let hist = AppModel.shared.history
        // الأفقي: بطاقات أصغر (يبان ٤ والفيديو فوقها) — العمودي: كبيرة مع القصة
        let land = vsize != .regular
        let cardW: CGFloat = land ? 168 : 220
        // بعيد عن الجزيرة والحواف (بالأفقي تكون يمين/يسار)
        let side = max(22, max(Self.safe.left, Self.safe.right) + (land ? 8 : 0))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if seasons.count > 1 {
                    Menu {
                        ForEach(seasons, id: \.self) { n in
                            Button { epSeason = n } label: { Text(verbatim: "\(String(localized: "الموسم")) \(n)") }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: "\(String(localized: "الموسم")) \(season)").font(.title3.weight(.bold))
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                        }
                        .foregroundStyle(.white).contentShape(Rectangle())
                    }
                } else {
                    Text("الحلقات").font(.title3.weight(.bold)).foregroundStyle(.white)
                }
                Spacer()
                Button { showEpisodes = false } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(GlassPress(radius: 22))
                .accessibilityLabel(String(localized: "إغلاق"))
            }
            .padding(.horizontal, side)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(idx, id: \.self) { i in
                            let e = q.list[i]
                            let isCur = curKey == "ep:\(e.id)"
                            let h = hist.first { $0.key == "ep:\(e.id)" }
                            Button { pc.playEpisode(at: i); showEpisodes = false } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Poster(url: e.image.isEmpty ? q.image : e.image, radius: 12)
                                        .frame(width: cardW, height: cardW * 9 / 16)
                                        .overlay(alignment: .bottom) {
                                            if let h, h.dur > 0, h.pos > 30, !isCur {
                                                Capsule().fill(.white.opacity(0.3)).frame(height: 4)
                                                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: (cardW - 16) * min(1, h.pos / h.dur)) }
                                                    .padding(.horizontal, 8).padding(.bottom, 8)
                                                    .environment(\.layoutDirection, .leftToRight)
                                            }
                                        }
                                        .overlay {
                                            if isCur {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.35))
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white, lineWidth: 2)
                                                    Label("تعرض الآن", systemImage: "waveform").font(.caption.weight(.bold)).foregroundStyle(.white)
                                                }
                                            }
                                        }
                                    Text(verbatim: "\(String(localized: "الحلقة")) \(e.num)").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                                    Text(e.title.isEmpty ? String(localized: "الحلقة \(e.num)") : e.title)
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                    if land {
                                        EmptyView()          // الأفقي: بدون القصة (المساحة للفيديو)
                                    } else if !e.plot.isEmpty {
                                        Text(e.plot).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    } else if !e.duration.isEmpty {
                                        Text(verbatim: e.duration).font(.caption).foregroundStyle(.white.opacity(0.65))
                                    }
                                }
                                .frame(width: cardW, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressCard())
                            .id(i)
                        }
                    }
                    .padding(.horizontal, side)
                }
                .onAppear {
                    if let k = curKey, let c = q.index(of: k) { proxy.scrollTo(c, anchor: .center) }
                }
            }
        }
        .padding(.top, land ? 10 : 18)
        .padding(.bottom, vsize == .regular ? max(16, Self.safe.bottom + 6) : 12)
        .background {
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.75), .black.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                .padding(.top, -60)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .environment(\.layoutDirection, AppLang.direction)
    }

    private func floatButton(_ t: String, icon: String, count: Int? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let count { Text("\(count)").font(.caption.weight(.bold)).frame(width: 24, height: 24).overlay(Circle().stroke(.black, lineWidth: 2)) }
                Text(t).font(.subheadline.weight(.bold))
                Image(systemName: icon)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 14).frame(height: 44)
            .background(.white, in: Capsule())          // (أسلوب Apple TV: كبسولة بيضاء)
        }
        .buttonStyle(.plain)
        .environment(\.layoutDirection, AppLang.direction)
    }

    private func fmtSpeed(_ r: Float) -> String { r == 1 ? String(localized: "عادي") : "\(r.formatted())x" }

    private var menuTitle: String {
        switch menu {
        case .speed: String(localized: "سرعة التشغيل"); case .audio: String(localized: "الصوت")
        case .subs: String(localized: "الترجمة"); default: String(localized: "الإعدادات")
        }
    }

    /// الصوت/الترجمة: لو ما فيه خيارات نقول لك بدل قائمة فاضية (نفس الأندرويد)
    private func openMenu(_ m: PMenu) {
        if m == .audio && pc.tracks(audio: true).count < 2 { showToast(String(localized: "لا يوجد أكثر من مسار صوتي")); return }
        if m == .subs && pc.tracks(audio: false).isEmpty { showToast(String(localized: "لا توجد ترجمة")); return }
        menu = m
    }

    @ViewBuilder private var menuButtons: some View {
        switch menu {
        case .speed:
            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { r in
                Button((pc.rate == r ? "✓ " : "") + fmtSpeed(r)) { pc.setRate(r) }
            }
        case .audio:
            ForEach(pc.tracks(audio: true)) { t in Button(t.name) { pc.selectTrack(t, audio: true) } }
        case .subs:
            Button("إيقاف") { pc.selectTrack(nil, audio: false) }
            ForEach(pc.tracks(audio: false)) { t in Button(t.name) { pc.selectTrack(t, audio: false) } }
        default:
            Button("سرعة التشغيل  (\(fmtSpeed(pc.rate)))") { reopen(.speed) }
            Button("الصوت") { reopen(.audio) }
            Button("الترجمة") { reopen(.subs) }
        }
        Button("إلغاء", role: .cancel) {}
    }

    struct MenuRow: Identifiable { let id: String; let title: String; var on = false; let act: () -> Void }

    /// صفوف القائمة (نفس خيارات نافذة النظام)
    private var menuRows: [MenuRow] {
        switch menu {
        case .speed:
            return [Float(0.5), 0.75, 1, 1.25, 1.5, 2].map { r in
                MenuRow(id: "\(r)", title: fmtSpeed(r), on: pc.rate == r) { pc.setRate(r); menu = nil }
            }
        case .audio:
            return pc.tracks(audio: true).map { t in MenuRow(id: "a\(t.id)", title: t.name) { pc.selectTrack(t, audio: true); menu = nil } }
        case .subs:
            var rows = [MenuRow(id: "off", title: String(localized: "إيقاف")) { pc.selectTrack(nil, audio: false); menu = nil }]
            rows += pc.tracks(audio: false).map { t in MenuRow(id: "s\(t.id)", title: t.name) { pc.selectTrack(t, audio: false); menu = nil } }
            return rows
        default:
            var rows = [MenuRow(id: "speed", title: String(localized: "سرعة التشغيل  (\(fmtSpeed(pc.rate)))")) { openMenu(.speed) },
                        MenuRow(id: "audio", title: String(localized: "الصوت")) { openMenu(.audio) },
                        MenuRow(id: "subs", title: String(localized: "الترجمة")) { openMenu(.subs) }]
            if isVod {
                rows.append(MenuRow(id: "share", title: String(localized: "مشاركة")) { menu = nil; shareCurrent() })
                if PlayerController.phone {
                    rows.append(MenuRow(id: "rotate", title: vsize == .regular ? String(localized: "عرض أفقي") : String(localized: "عرض عمودي")) { menu = nil; toggleRotation() })
                }
            }
            return rows
        }
    }

    // MARK: لوح الصوت والترجمة والسرعة (ملء الشاشة — أسلوب Apple TV)

    @State private var pickedAudio: String?
    @State private var pickedSub = "off"

    private struct OptItem: Identifiable { let id: String; let title: String; let on: Bool; let act: () -> Void }

    private var optionsPanel: some View {
        let audio = pc.tracks(audio: true)
        let subs = pc.tracks(audio: false)
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { menu = nil }
            VStack(alignment: .leading, spacing: 4) {
                if !audio.isEmpty {
                    optGroup(String(localized: "الصوت"), audio.enumerated().map { i, t in
                        OptItem(id: "a\(t.id)", title: t.name, on: pickedAudio == t.id || (pickedAudio == nil && i == 0)) {
                            pc.selectTrack(t, audio: true); pickedAudio = t.id
                        }
                    })
                }
                if !subs.isEmpty {
                    optGroup(String(localized: "الترجمة"), [OptItem(id: "off", title: String(localized: "إيقاف"), on: pickedSub == "off") {
                        pc.selectTrack(nil, audio: false); pickedSub = "off"
                    }] + subs.map { t in
                        OptItem(id: "s\(t.id)", title: t.name, on: pickedSub == t.id) { pc.selectTrack(t, audio: false); pickedSub = t.id }
                    })
                }
                optGroup(String(localized: "السرعة"), [Float(0.5), 0.75, 1, 1.25, 1.5, 2].map { r in
                    OptItem(id: "r\(r)", title: fmtSpeed(r), on: pc.rate == r) { pc.setRate(r) }
                })
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(width: 320, alignment: .leading)
            .glass(22)
            .padding(.top, 62).padding(.horizontal, 20)
        }
        .foregroundStyle(.white)
        .environment(\.layoutDirection, AppLang.direction)
    }

    private func optGroup(_ title: String, _ items: [OptItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                .padding(.top, 6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { it in
                        Button { it.act(); menu = nil } label: {
                            Text(verbatim: it.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                .foregroundStyle(it.on ? Color.black : Color.white)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background(it.on ? Color.white : Color.white.opacity(0.16), in: Capsule())
                                .touch44()
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(it.on ? .isSelected : [])
                    }
                }
            }
        }
    }

    /// قائمة الإعدادات بملء الشاشة: لوحة زجاج بالنص داخل المشغل
    private var menuPanel: some View {
        ZStack {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { menu = nil }
            VStack(spacing: 0) {
                Text(menuTitle).font(.headline).padding(.vertical, 12)
                Divider().overlay { Color.white.opacity(0.15) }
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(menuRows) { r in
                            Button { r.act() } label: {
                                HStack {
                                    Text(r.title).font(.body)
                                    Spacer()
                                    if r.on { Image(systemName: "checkmark").font(.body.weight(.semibold)) }
                                }
                                .padding(.horizontal, 16).frame(height: 46)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .scrollBounceBehavior(.basedOnSize)
                Divider().overlay { Color.white.opacity(0.15) }
                Button { menu = nil } label: {
                    Text("إلغاء").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .frame(width: 320)
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
            .glass(24)
            .environment(\.layoutDirection, AppLang.direction)
        }
    }

    /// من قائمة الإعدادات لقائمة فرعية (بعد ما تتقفل الأولى)
    private func reopen(_ m: PMenu) {
        Task { try? await Task.sleep(for: .milliseconds(350)); openMenu(m) }
    }

    private func showToast(_ t: String) {
        toast = t
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { toast = nil } }
    }

    /// ±10 ثواني (المباشر: لو البث ما يدعم، نقول لك)
    private func seekTen(_ dir: Double) {
        if pc.isLive && !pc.liveSeekable { showToast(String(localized: "هذا البث لا يدعم التقديم والتأخير")); return }
        let from = pc.position
        pc.seek(by: dir * 10)
        if !pc.isLive { pc.learnFromSeek(from: from, to: pc.position) }
    }

    /// قائمة القنوات بملء الشاشة: القناة الشغالة مميزة، تضغط قناة = تشتغل
    private var channelsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("القنوات  ·  \(pc.channels.count)").font(.headline)
                Spacer()
                Button { showChannels = false } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("إغلاق القنوات")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(pc.channels) { ch in
                            let on = pc.req?.key == "live:\(ch.id)"
                            Button { pc.playChannel(ch) } label: {
                                HStack(spacing: 10) {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.92))
                                        .frame(width: 52, height: 36)
                                        .overlay { Poster(url: ch.icon, radius: 0, contentMode: .fit, fallbacks: ch.alts ?? []).padding(4) }
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    Text("\(ch.num > 0 ? "\(ch.num). " : "")\(ch.title)").lineLimit(1)
                                    ChannelBadges(ch: ch)
                                    Spacer()
                                    if on { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.muted) }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(on ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button { linking = ch } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") } }
                            .id(ch.id)
                        }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 12)
                }
                .onAppear { if let k = pc.req?.key { proxy.scrollTo(String(k.dropFirst(5)), anchor: .center) } }
            }
        }
        .foregroundStyle(.white)
        .frame(width: 340)
        .frame(maxHeight: .infinity)
        .background { Color.black.opacity(0.82) }
        .environment(\.layoutDirection, AppLang.direction)
    }

    /// عمودي ← أفقي على اليمين، وأفقي ← عمودي. يبقى على الاتجاه اللي اخترته لين تلف الجوال بنفسك لنفس الاتجاه، بعدها يرجع يلف معك
    private func toggleRotation() {
        let toLandscape = vsize == .regular
        Orientation.set(toLandscape ? .landscapeRight : .portrait)
        Orientation.forced = true
        // نفتح اللف بعد ما تخلص اللفة (ثانية): وقت اللفة الجوال يرسل إن اتجاهه تغير = كان ينفتح على طول
        // ويرجع للاتجاه اللي ماسكه فيه (عمودي يرجع أفقي) — الحين يبقى لين تلف الجوال بنفسك لنفس الاتجاه
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            Orientation.unlockOnTurn(toLandscape: toLandscape)
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            // قارئ الشاشة أو التحكم بالأزرار: الأزرار تبقى (كانت تختفي من تحت المؤشر)
            guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
            if !Task.isCancelled && pc.isPlaying && scrub == nil { visible = false }
        }
    }
}

// MARK: - المشغل الصغير (فوق صفحة الفيلم/المسلسل وصفحة المباشر)

struct InlinePlayer: View {
    @Environment(PlayerController.self) private var pc
    /// سحب لتحت (الجوال): 0 مكانه … 1 النافذة العائمة
    @State private var t: CGFloat = 0
    @State private var from: CGRect = .zero
    @State private var to: CGRect = .zero

    var body: some View {
        // نفس حركة الأفلام: الفيديو يصغر مع إصبعك لمكان النافذة العائمة بالضبط وزواياه تتقعر من أول ما تسحب
        let s = from.width > 0 ? 1 + (to.width / from.width - 1) * t : 1
        let r = min(14, t * 120) / max(0.01, s)
        ZStack {
            Color.black
            VideoSurface(active: !pc.fullscreen && !pc.mini)
            PlayerOverlay(compact: true, onDragDown: PlayerController.phone ? { dy, ended in dragDown(dy, ended) } : nil) {
                pc.autoFullscreen = false; pc.fullscreen = true
            }
            .opacity(Double(max(0, 1 - t * 4)))
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        .scaleEffect(1 + pc.fsPull * 0.12)              // سحب لفوق: يكبر شوي مع إصبعك (زي يوتيوب)
        .scaleEffect(s, anchor: .topLeading)
        .offset(x: (to.minX - from.minX) * t, y: (to.minY - from.minY) * t)
        .zIndex(t > 0 ? 10 : 0)
        .opacity(pc.fullscreen ? 0 : 1)                 // وقت ملء الشاشة الفيديو "يخرج" من هنا
        .background(GeometryReader { g in
            Color.clear
                .onAppear { pc.inlineFrame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, f in if !pc.fullscreen { pc.inlineFrame = f } }
        })
    }
}

extension InlinePlayer {
    /// سحبته لتحت: يتبع إصبعك لين النافذة العائمة. تركته بعد ثلث المسافة = يكمل ويصير النافذة، وإلا يرجع مكانه.
    fileprivate func dragDown(_ dy: CGFloat, _ ended: Bool) {
        if from == .zero || (t == 0 && !ended) {
            from = pc.inlineFrame
            to = WatchPanel.floatRect(corner: pc.miniCorner)
        }
        let range = max(150, to.minY - from.minY)
        let v = min(1, max(0, dy / range))
        guard ended else {
            var tr = Transaction(); tr.disablesAnimations = true
            withTransaction(tr) { t = v }
            return
        }
        if v > 0.3 {
            Motion.run(PanelHost.ease(1 - v), cap: 0.9) { t = 1 } then: {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { pc.mini = true; t = 0; from = .zero }     // النافذة العائمة تطلع بنفس المكان بالضبط
            }
        } else {
            withAnimation(PanelHost.ease(v)) { t = 0 } completion: { from = .zero }
        }
    }
}

// MARK: - ملء الشاشة: يكبر من مكان المشغل الصغير ويلف ربع لفة (زي يوتيوب) — مرسوم داخل التطبيق = سلس 100٪

/// الآيفون: على نافذة الإعدادات (التحميلات والسجل داخلها). المشغل يطلع فوقها، ولما يقفل ترجع لها زي ما كانت
struct PlayerOverSheet: ViewModifier {
    @Environment(PlayerController.self) private var pc
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .onChange(of: pc.fullscreen) { _, on in
                if on { SheetPlayer.shared.open() } else { SheetPlayer.shared.close() }
            }
            .onAppear { pc.overSheet = true; pc.closeSheet = { dismiss() } }
            .onDisappear {
                guard !SheetPlayer.shared.isUp else { return }          // المشغل هو اللي غطاها، مو انقفلت
                pc.overSheet = false; pc.closeSheet = nil
            }
    }
}

/// المشغل فوق نافذة: عرض النظام بدون حركة أبدا، وحركة وحدة بس من عندنا على الشاشة كاملة.
/// (قبل: fullScreenCover ينشال بنفس لحظة ما يوقف الفيديو، وحركة SwiftUI تنحسب فريم فريم على نفس الخيط اللي يقفل المشغل
/// ويعيد رسم التحميلات = تقطيع وقفزة). هنا الحركة عند النظام (ما توقفها شغلة الواجهة)، والفيديو يبقى لين تخلص فعلا، وبعدها نوقف وننظف
@MainActor @Observable final class SheetPlayer {
    static let shared = SheetPlayer()
    /// وصل مكانه: الأزرار تطلع
    private(set) var ready = false
    @ObservationIgnored private var vc: SheetPlayerVC?
    @ObservationIgnored private var closing = false
    @ObservationIgnored private var motion: UIViewPropertyAnimator?
    var isUp: Bool { vc != nil }

    func open() {
        if vc != nil {
            guard closing else { return }
            remove()          // انفتح ثاني وهو لسا ينزل: نشيل القديم أول
        }
        let pc = PlayerController.shared
        var top = Screen.scene?.keyWindow?.rootViewController
        while let n = top?.presentedViewController, !n.isBeingDismissed { top = n }
        let c = SheetPlayerVC(AnyView(
            FullscreenPlayer(hosted: true)
                .modifier(AppearanceMode())
                .environment(AppModel.shared).environment(pc).environment(Downloads.shared)
                .environment(\.layoutDirection, AppLang.direction)
                .tint(Color.primary)
                .scrollIndicators(.hidden)
        ))
        c.modalPresentationStyle = .overFullScreen          // الصفحة تبقى مكانها تحته وتبان وأنت تسحب
        c.modalPresentationCapturesStatusBarAppearance = true
        // تحت الشاشة من قبل ما ينعرض (ما يومض مكانه)
        c.loadViewIfNeeded()
        if PanelHost.reduceMotion { c.host.view.alpha = 0 } else { c.host.view.transform = CGAffineTransform(translationX: 0, y: Screen.window.height + 20) }
        // الطلوع بعد ما يركب على الشاشة فعلا: حركة تبدأ قبلها يعتبرها النظام خالصة = كان يطلع مرة وحدة بدون حركة
        top?.present(c, animated: false) { [weak self] in DispatchQueue.main.async { self?.enter(c) } }
        guard c.presentingViewController != nil else { pc.overSheet = false; return }          // ما انعرض: يطلع من الشاشة الرئيسية بدل ما يشتغل صوت بس
        vc = c; closing = false; ready = false
        // احتياط: النظام ما بلغنا إنه انعرض
        Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(400)); self?.enter(c) }
    }

    private func enter(_ c: SheetPlayerVC) {
        guard vc === c, !closing, !c.entered else { return }
        c.entered = true
        c.view.layoutIfNeeded()
        let v = c.host.view!
        move(0.42, 0) { v.transform = .identity; v.alpha = 1 } then: { [weak self] in self?.ready = true }
    }

    /// [then] بعد ما يختفي بالكامل: هنا يوقف التشغيل. بدونها = التشغيل وقف من نفسه وننزل المشغل بس
    func close(velocity: CGFloat = 0, then: (() -> Void)? = nil) {
        guard let c = vc, !closing else { return }
        closing = true; ready = false
        let landscape = Screen.scene?.effectiveGeometry.interfaceOrientation.isLandscape == true
        guard landscape else { slide(c, velocity, then); return }
        // بالعرض: يلف أول والأسود مغطي (الصفحة ما تبان وهي تتقلب)، وبعدها ينزل
        UIView.animate(withDuration: 0.15) { c.view.backgroundColor = .black }
        Orientation.set(.portrait)
        Task { @MainActor in
            await Orientation.settle(portrait: true)
            guard self.vc === c else { return }
            c.view.backgroundColor = .clear
            self.slide(c, 0, then)
        }
    }

    private func slide(_ c: SheetPlayerVC, _ velocity: CGFloat, _ then: (() -> Void)?) {
        halt()          // لسا يطلع؟ ينزل من مكانه الحالي
        let v = c.host.view!, h = c.view.bounds.height + 20
        c.barVisible = true
        let calm = PanelHost.reduceMotion
        // يكمل بسرعة إصبعك: السرعة منسوبة للمسافة اللي بيمشيها
        move(0.42, min(12, max(0, velocity) / max(1, h - v.transform.ty))) {
            if calm { v.alpha = 0 } else { v.transform = CGAffineTransform(translationX: 0, y: h) }
            c.setNeedsStatusBarAppearanceUpdate()
        } then: { [weak self] in self?.finish(c, then) }
    }

    private func finish(_ c: SheetPlayerVC, _ then: (() -> Void)?) {
        guard vc === c else { return }
        remove()
        let pc = PlayerController.shared
        then?()
        pc.fullscreen = false; pc.autoFullscreen = false; pc.appleFull = false
        Orientation.set(.portrait); Orientation.unlockWhenPortrait()
        pc.exited()
    }

    private func remove() {
        halt()
        vc?.presentingViewController?.dismiss(animated: false)          // من اللي عرضه: لو فوق المشغل لوح ثاني يروح معه
        vc = nil; closing = false; ready = false
    }

    private func halt() {
        if let m = motion, m.state == .active { m.stopAnimation(true) }          // (اللي خلص ما ينوقف مرة ثانية)
        motion = nil
    }

    /// نابض هادي بدون ارتداد (نفس إحساس المشغل بالرئيسية)
    private func move(_ secs: Double, _ v: CGFloat, _ body: @escaping () -> Void, then: @escaping () -> Void) {
        // ممكن ننادى من وسط تحديث SwiftUI والحركات مقفلة: تنفتح لحركتنا بس
        let was = UIView.areAnimationsEnabled; UIView.setAnimationsEnabled(true)
        let a = PanelHost.reduceMotion ? UIViewPropertyAnimator(duration: 0.2, curve: .easeInOut)
            : UIViewPropertyAnimator(duration: secs, timingParameters: UISpringTimingParameters(dampingRatio: 1, initialVelocity: CGVector(dx: v, dy: v)))
        a.addAnimations(body)
        a.addCompletion { _ in then() }
        motion = a
        a.startAnimation()
        UIView.setAnimationsEnabled(was)
    }
}

/// حاوية شفافة ثابتة، والمشغل داخلها هو اللي يتحرك
final class SheetPlayerVC: UIViewController {
    let host: UIHostingController<AnyView>
    var barVisible = false
    /// بدأ يطلع
    var entered = false

    init(_ root: AnyView) { host = UIHostingController(rootView: root); super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(host)
        let v = host.view!
        v.backgroundColor = .clear
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }

    override var prefersStatusBarHidden: Bool { !barVisible }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var childForHomeIndicatorAutoHidden: UIViewController? { host }
    override var childForScreenEdgesDeferringSystemGestures: UIViewController? { host }
}

struct FullscreenPlayer: View {
    @Environment(PlayerController.self) private var pc
    @Environment(\.layoutDirection) private var layoutDirection
    /// داخل SheetPlayer (التحميلات): الطلوع والنزول عليه، وهنا المشغل مكانه بدون أي حركة
    private let hosted: Bool
    @State private var shown: Bool
    init(hosted: Bool = false) { self.hosted = hosted; _shown = State(initialValue: hosted) }
    /// التكبير خلص: الأزرار تطلع
    @State private var settled = false
    @State private var angle: Double = 90
    @State private var exiting = false

    var body: some View {
        #if DEBUG
        let _ = QAProbe.count("FullscreenPlayer")
        #endif
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            // الواجهة نفسها تلف أفقي (لفة النظام) — ما نلف الفيديو بأنفسنا
            let rot = false
            let fw = rot ? H : W, fh = rot ? W : H
            // ما فيه مكان ضغطة (مثلا حلقة من القائمة): أسلوب Apple TV يكبر من نص الشاشة
            let f = pc.inlineFrame.width > 0 ? pc.inlineFrame
                : (pc.appleFull ? CGRect(x: W / 2, y: H / 2, width: 0, height: 0).pressPoint()
                                : CGRect(x: 0, y: (H - W * 9 / 16) / 2, width: W, height: W * 9 / 16))
            // 0 = مكانه بالصفحة، 1 = يملى الشاشة — وأنت تسحب لفوق يتبع إصبعك
            let p = pc.fsDrag ?? (shown ? 1 : 0)
            // أسلوب Apple TV (الأفلام والحلقات والمباشر): المشغل بملء الشاشة يطلع من تحت، ويقفل بالنزول لتحت
            let slide = pc.appleFull && pc.fsDrag == nil
            let cw = slide ? fw : f.width + (fw - f.width) * p, ch = slide ? fh : f.height + (fh - f.height) * p
            ZStack {
                Color.black.opacity(slide ? 0 : min(1, p * 1.3))
                ZStack {
                    Color.black
                    VideoSurface(active: true)
                        .offset(y: pc.cwTray ? -0.23 * H : 0)          // لوح المتابعة مفتوح: الصورة تطلع لـ ٠٫٢٧ من الشاشة
                    // الأزرار بعد ما يخلص التكبير (قبل: تنرتب من جديد مع كل فريم وهو يكبر = تقطيع)
                    if shown && settled && pc.fsDrag == nil {
                        // المباشر من صفحة القناة: السحب لتحت يرجعك للصفحة بحركة وحدة (✕ يقفل)
                        PlayerOverlay(compact: false, onDismissDrag: { exit(toPage: pc.isLive && pc.watchLive != nil) }) { exit() }
                            .transition(.opacity)
                    }
                }
                .frame(width: cw, height: ch)
                // أسلوب Apple TV: يطلع من زر التشغيل بزواياه (كبسولة) ويرجع له ويذوب فيه
                .modifier(DismissFollow(pc: pc, H: H, corner: slide ? 0 : (pc.appleFull ? (1 - p) * min(f.height / 2, 26) : 0)))
                .opacity(slide ? 1 : (pc.appleFull ? 0.2 + 0.8 * min(1, p * 2) : 1))
                // اتجاه الصفحة (عربي يمين لليسار / إنجليزي يسار لليمين) يعكس اللفة — نثبتها يمين بالاثنين
                .rotationEffect(.degrees(rot ? angle * p * (layoutDirection == .rightToLeft ? 1 : -1) : 0))
                .position(x: slide ? W / 2 : f.midX + (W / 2 - f.midX) * p,
                          y: (slide ? H / 2 + (1 - p) * (H + 20) : f.midY + (H / 2 - f.midY) * p))
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // الواجهة صارت أفقي فعلا: شريط الخروج تحت — سحبة أولى تطلعه والثانية تطلعك من التطبيق
        // (أسلوب Apple TV ما نأجلها: تأجيلها يأخر اللمس قرب الحافة = الكبسولات تحت ما تستجيب أحيانا)
        .defersSystemGestures(on: pc.appleFull ? Edge.Set() : .bottom)
        // لفيت الجوال للجهة الثانية وهو بملء الشاشة: الفيديو يلف معك (التطبيق نفسه يبقى عمودي)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("demoExitPlayer"))) { _ in exit() }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            let o = UIDevice.current.orientation
            guard shown, o == .landscapeLeft || o == .landscapeRight else { return }
            let a: Double = o == .landscapeRight ? -90 : 90
            if a != angle { withAnimation(.calm(.smooth(duration: 0.5))) { angle = a } }
        }
        .onDisappear { pc.dismissDy = 0 }
        .onChange(of: SheetPlayer.shared.ready, initial: true) { _, r in
            if hosted, r, !exiting { withAnimation(.calm(.smooth(duration: 0.25))) { settled = true } }
        }
        .onAppear {
            pc.dismissDy = 0
            // اتجاه اللفة حسب مسكة الجوال
            angle = UIDevice.current.orientation == .landscapeLeft ? 90 : -90      // الافتراضي: يلف لليمين
            // الجوال: الواجهة كلها تلف أفقي (شريط الخروج تحت، وقوائم النظام بالعرض)
            // أسلوب Apple TV (من صفحة الفيلم): المشغل يمشي مع اتجاه الجوال — عمودي يبقى عمودي، وتلفه يصير أفقي
            // المباشر كذلك (نفس تصميم المشغل): يمشي مع اتجاه الجوال، و✕ يقفله
            if PlayerController.phone && pc.isLive { pc.appleFull = true }
            if PlayerController.phone && pc.appleFull { Orientation.unlock() }
            // ماسك الجوال عمودي؟ نقلبه أفقي ويبقى لين تلف الجوال بنفسك — بعدها يلف معك عادي
            else if PlayerController.phone && !pc.autoFullscreen {
                let o = UIDevice.current.orientation
                if !o.isLandscape { Orientation.set(.landscapeRight); Orientation.unlockWhenLandscape() }
            }
            if hosted { return }
            // جاي من السحب لفوق: الحركة يقودها إصبعك (shown يصير جاهز بدون حركة)
            if pc.fsDrag != nil { shown = true; settled = true }
            else {
                // نابض هادي بدون ارتداد (أنعم): يبدأ سريع ويهدى بالتدريج
                Motion.run(.calm(.spring(duration: 0.32, bounce: 0)), cap: 0.6) { shown = true } then: {
                    guard !exiting else { return }          // قفلته وهو يفتح: الأزرار كانت تطلع وهو نازل
                    withAnimation(.calm(.smooth(duration: 0.25))) { settled = true }
                }
            }
        }
    }

    /// سحبة الإغلاق: يقرا المسافة لحاله — المشغل وأزراره ما تنبني من جديد مع كل حركة إصبع
    private struct DismissFollow: ViewModifier {
        let pc: PlayerController
        let H: CGFloat, corner: CGFloat
        func body(content: Content) -> some View {
            content
                .clipShape(RoundedRectangle(cornerRadius: max(corner, min(pc.dismissDy / 5, 36)), style: .continuous))
                .scaleEffect(1 - min(pc.dismissDy / max(H, 1), 1) * 0.14)
                .offset(y: pc.dismissDy)
        }
    }

    /// الخروج من ملء الشاشة (السهم فوق أو السحب لتحت).
    /// الآيفون والواجهة أفقي: نرجعها عمودي أول والفيديو ماليها (لفة النظام الناعمة)، وبعد ما تخلص اللفة
    /// يصغر الفيديو لمكانه بالصفحة — قبل كان يصغر وهو أفقي لمكان محسوب للعمودي وبعدين يلف = لقلقة
    private func exit(toPage: Bool = false) {
        guard !exiting else { return }
        exiting = true
        if hosted {
            withAnimation(.calm(.easeOut(duration: 0.12))) { settled = false }
            pc.saveNow()          // «باقي ٤٥ د» بالتحميلات تتحدث وهي لسا مغطاة، مو بعد ما ترجع لها
            let v = pc.dismissV; pc.dismissV = 0
            SheetPlayer.shared.close(velocity: v) { [pc] in if !toPage { pc.stop() } }
            return
        }
        // يرجع لصفحة القناة (يصغر لمكان الفيديو فيها ويكمل التشغيل) — مرحلة وحدة، بدل ما يقفل ويسكر الصفحة بعدها
        if toPage { pc.appleFull = false }
        withAnimation(.calm(.easeOut(duration: 0.12))) { settled = false }          // الأزرار تختفي أول، بعدين يصغر
        // أسلوب Apple TV (من صفحة الفيلم/المسلسل أو المباشر): ✕ يقفل على طول — يوقف ويحفظ ويرجعك للصفحة
        if pc.appleFull {
            // يتصغر لصورة الفلم ويذوب فيها (نفس حركة الفتح بالعكس)، وبعد الحركة يوقف ويقفل — الإنهاء بوقت ثابت
            // وهو أفقي: يرجع عمودي أول (لفة النظام)، بعدين يصغر لمكان الصورة (مكانها محسوب على العمودي)
            let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
            let wasLandscape = PlayerController.phone && scene?.effectiveGeometry.interfaceOrientation.isLandscape == true
            if wasLandscape { Orientation.set(.portrait) }
            Task { @MainActor in
                if wasLandscape { await Orientation.settle(portrait: true) }
                // بعد سحبة: يكمل بسرعة إصبعك (بدون نتشة لحظة ما تفلت)
                let v = min(8, max(0, pc.dismissV / max(Screen.window.height, 1))); pc.dismissV = 0
                Motion.run(.calm(v > 0.2 ? .interpolatingSpring(duration: 0.28, bounce: 0, initialVelocity: v) : .spring(duration: 0.28, bounce: 0)), cap: 0.6) { shown = false } then: {
                    var t = Transaction(); t.disablesAnimations = true
                    pc.stop()
                    withTransaction(t) { pc.fullscreen = false }
                    pc.autoFullscreen = false
                    pc.appleFull = false
                    exiting = false
                    if PlayerController.phone { Orientation.set(.portrait); Orientation.unlockWhenPortrait() } else { Orientation.unlock() }
                    pc.exited()
                }
            }
            return
        }
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        if PlayerController.phone, scene?.effectiveGeometry.interfaceOrientation.isLandscape == true {
            Orientation.set(.portrait)
            Task { @MainActor in
                await Orientation.settle(portrait: true)
                shrink()
            }
        } else {
            shrink()
        }
    }

    private func shrink() {
        // أسلوب Apple TV: ✕ يقفل التشغيل ويرجعك للصفحة (الفيلم من صفحته، والمباشر كذلك) — بدون مشغل صغير
        let apple = pc.appleFull
        pc.dismissV = 0
        // الإنهاء على نهاية الحركة، ومعه سقف: لو انقطعت الحركة ينقفل على أي حال (كان ✕ ما يسوي شي)
        Motion.run(.calm(.spring(duration: 0.28, bounce: 0)), until: .removed, cap: 0.45) { shown = false } then: {
            guard pc.fullscreen else { exiting = false; pc.exited(); return }
            pc.fullscreen = false
            pc.autoFullscreen = false
            pc.appleFull = false
            exiting = false
            if apple {
                pc.stop()
            } else if PlayerController.phone, let r = pc.req, pc.watchVod == nil, pc.watchLive == nil, !pc.hostVisible(r), !pc.mini {
                // ما فيه صفحة تعرضه (مثل التشغيل من التحميلات)؟ يكمل في المشغل الصغير تحت
                pc.mini = true
            }
            if PlayerController.phone {
                // الواجهة صارت عمودي — ترجع تلف مع الجوال لما تمسكه عمودي
                Orientation.set(.portrait); Orientation.unlockWhenPortrait()
            } else {
                Orientation.unlock()
            }
            pc.exited()
        }
    }
}


// MARK: - أجزاء صغيرة تقرا وقت التشغيل (يتغير كل نص ثانية) — عشان ما ينعاد رسم المشغل كله ولا الصفحة معه

/// الخط الأحمر الرفيع (لما الأزرار مخفية، وتحت النافذة العائمة)
struct PlaybackLine: View {
    @Environment(PlayerController.self) private var pc
    var height: CGFloat = 3
    var body: some View { ProgressLine(value: pc.duration > 0 ? pc.position / pc.duration : 0, height: height) }
}

/// "0:00 / 1:00:00"
struct PlaybackTime: View {
    @Environment(PlayerController.self) private var pc
    let scrub: Double?
    var body: some View { Text("\(fmtTime(scrub ?? pc.position)) / \(fmtTime(pc.duration))").font(.caption.monospacedDigit()) }
}

/// شريط التقديم (تسحبه وتطلع فقاعة الوقت)
struct PlaybackScrubber: View {
    @Environment(PlayerController.self) private var pc
    @Binding var scrub: Double?
    /// ملء الشاشة (أسلوب Apple TV): خط أبيض رفيع بدون دائرة (تطلع وأنت تسحب بس)
    var apple: Bool = false
    var onBegin: () -> Void
    var onEnd: () -> Void

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let v = (scrub ?? pc.position) / max(pc.duration, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: scrub == nil ? 4 : 7)
                Capsule().fill(apple ? Color.white : Theme.red).frame(width: w * v, height: scrub == nil ? (apple ? 5 : 4) : 8)
                if !apple || scrub != nil {
                    Circle().fill(.white).frame(width: scrub == nil ? 14 : 20).offset(x: w * v - (scrub == nil ? 7 : 10))
                }
                if let s = scrub {
                    Text(fmtTime(s)).font(.caption.weight(.semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(.white, in: Capsule())
                        .offset(x: min(max(0, w * v - 28), w - 56), y: -26)
                }
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in onBegin(); scrub = max(0, min(1, d.location.x / w)) * pc.duration }
                .onEnded { _ in
                    if let s = scrub { pc.learnFromSeek(from: pc.position, to: s); pc.seek(to: s) }
                    scrub = nil; onEnd()
                })
            .accessibilityElement()
            .accessibilityLabel("شريط التقديم")
            .accessibilityValue("\(fmtTime(pc.position)) من \(fmtTime(pc.duration))")
            .accessibilityAdjustableAction { dir in
                if dir == .increment { pc.seek(by: 10) } else if dir == .decrement { pc.seek(by: -10) }
            }
        }
        .frame(height: 24)
    }
}

/// المباشر (ملء الشاشة) داخل شريط «مباشر»: الآن والتالي تحت بعض + شريط تقدم البرنامج الحالي
/// (ما يطلع شي لو القناة مو بالدليل)
struct LiveNowInline: View {
    @Environment(PlayerController.self) private var pc

    var body: some View {
        let ch = pc.channels.first { "live:\($0.id)" == pc.req?.key }
        let progs = ch.flatMap { Guide.shared.programs(for: $0) } ?? []
        TimelineView(.periodic(from: .now, by: 30)) { t in
            if let now = progs.first(where: { $0.isNow }) {
                let next = progs.first { $0.start >= now.end }
                let total = now.end.timeIntervalSince(now.start)
                let p = total > 0 ? min(1, max(0, t.date.timeIntervalSince(now.start) / total)) : 0
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("الآن: \(now.title)").font(.caption.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(now.start.formatted(date: .omitted, time: .shortened)) – \(now.end.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                    }
                    GeometryReader { g in
                        Capsule().fill(.white.opacity(0.22))
                            .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: g.size.width * p) }
                    }
                    .frame(height: 2)
                    .environment(\.layoutDirection, .leftToRight)
                    if let next {
                        HStack(spacing: 8) {
                            Text("التالي: \(next.title)").font(.caption2).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(next.start.formatted(date: .omitted, time: .shortened)).font(.caption2.monospacedDigit())
                        }
                        .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .environment(\.layoutDirection, AppLang.direction)
                .accessibilityElement(children: .combine)
            } else {
                Spacer(minLength: 0)
            }
        }
    }
}

extension View {
    /// زر "مباشر"/"القنوات" بالمشغل — الآيباد: داخل شريط الزجاج بدون زجاج ثاني (ويتجاوب باللمس بالمشغل الصغير)،
    /// الآيفون: زي ما كان
    @ViewBuilder
    fileprivate func barPill(compact: Bool) -> some View {
        if isPad { self.buttonStyle(.plain).glass(interactive: true, when: compact) } else { self.playerGlass() }
    }
}


/// الوقت الحالي · شريط التقديم · الوقت الباقي — عرض لحاله يقرا وقت التشغيل
/// (عشان تحديث الوقت ما يعيد رسم أزرار المشغل كلها وهي تنضغط)
struct PlaybackTimes: View {
    @Environment(PlayerController.self) private var pc
    @Binding var scrub: Double?
    var apple: Bool
    var onBegin: () -> Void
    var onEnd: () -> Void

    var body: some View {
        let cur = scrub ?? pc.position
        HStack(spacing: 12) {
            Text(fmtTime(cur)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(apple ? 0.75 : 1)).fixedSize()
            PlaybackScrubber(scrub: $scrub, apple: apple, onBegin: onBegin, onEnd: onEnd)
            Text("-" + fmtTime(max(0, pc.duration - cur))).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(apple ? 0.75 : 1)).fixedSize()
        }
    }
}


// MARK: - شريط مستوى الصوت (أسلوب Apple TV) — شريط تعبئة بدون مقبض، يغير مستوى الجهاز الفعلي

/// شريط النظام الحقيقي (MPVolumeView): واحد بس بالتطبيق كله. فايدتين: نغير الصوت منه، ووجوده بالنافذة
/// يخلي النظام ما يطلع مؤشره (الطريقة العلنية الوحيدة). مركب بالنافذة نفسها طول ما فيه مشغل ظاهر:
/// داخل صفحات SwiftUI كان ينشال وينضاف مع كل إظهار وإخفاء، والنظام يطلع مؤشره بهاللحظة
@MainActor final class SystemVolume {
    static let shared = SystemVolume()
    private lazy var view: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        v.alpha = 0.02          // «مخفي» تماما = النظام ما يحسبه
        v.isUserInteractionEnabled = false
        v.accessibilityElementsHidden = true
        return v
    }()
    /// المشغلات الظاهرة الحين
    private let anchors = NSHashTable<UIView>.weakObjects()

    fileprivate func moved(_ a: UIView) {
        if a.window != nil { anchors.add(a) } else { anchors.remove(a) }
        // بعد ما يخلص النظام من تركيب الصفحة. مشغل راح والثاني جاي (الصغير ← ملء الشاشة): ما ينشال إلا لو ما بقى أحد
        Task { @MainActor in
            guard let w = self.anchors.allObjects.compactMap({ $0.window }).first else { self.view.removeFromSuperview(); return }
            if self.view.superview !== w { w.insertSubview(self.view, at: 0) }          // ورا كل شي
        }
    }

    /// الشريط الحقيقي يتبني متأخر داخل MPVolumeView — نلقاه وقت الحاجة
    func set(_ v: Float) {
        guard view.window != nil else { return }
        view.layoutIfNeeded()
        if let sl = view.subviews.compactMap({ $0 as? UISlider }).first {
            sl.setValue(v, animated: false)
            sl.sendActions(for: .valueChanged)
        }
    }
}

/// يتابع صوت الجهاز (أزرار الجوال) ويركب شريط النظام المخفي طول ما المشغل ظاهر
private struct VolumeWatch: ViewModifier {
    let changed: (Float) -> Void
    @State private var volumes = AVAudioSession.sharedInstance().publisher(for: \.outputVolume).receive(on: DispatchQueue.main)

    init(_ changed: @escaping (Float) -> Void) { self.changed = changed }

    func body(content: Content) -> some View {
        content
            .background { VolumeAnchor().frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true) }
            .onReceive(volumes) { changed($0) }
    }
}

/// علامة فاضية: تقول وين نافذة المشغل
private struct VolumeAnchor: UIViewRepresentable {
    final class Spot: UIView {
        override func didMoveToWindow() { super.didMoveToWindow(); SystemVolume.shared.moved(self) }
    }
    func makeUIView(context: Context) -> Spot { let v = Spot(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Spot, context: Context) {}
}

/// يعرف لو القائمة بأولها (للسحب لتحت = قفل اللوحة) — iOS 18+، وقبلها تبقى «بأولها» دايم
private struct AtTopReader: ViewModifier {
    @Binding var atTop: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y <= $0.contentInsets.top + 1 } action: { _, v in atTop = v }
        } else { content }
    }
}
