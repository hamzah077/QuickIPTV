import SwiftUI
import UIKit

// إغلاق صفحة الفيلم/المسلسل (الجوال): صاحب واحد للحركة من أول الإصبع لين البوستر.
//
// الفتح يبقى zoom النظام. بعد ما يخلص نشيل الـ zoom من الصفحة (Underlay.arm)، فالنظام ما عنده حركة ولا سحبة إغلاق ثانية.
// (قبل: الصفحة كلها تتقلص لبطاقة وتطير للبوستر، وبعدها النظام يرجّع نفس الصفحة بحركة zoom ثانية = البوستر يكبر فجأة ويصغر.
//  والشاشة اللي تحت كانت منزوعة من الواجهة = سواد وقت السحب)

/// يرجّع الشاشة السابقة الفعلية تحت الصفحة وقت الإغلاق (نفسها، بنفس مكان التمرير)، ويمنع حركة النظام
@MainActor final class Underlay {
    weak var probe: UIView?
    private(set) var placed = false
    private weak var prev: UIViewController?
    private var color: UIColor?
    /// صفحات إغلاقها من عندنا: سحبة النظام من الطرف ما تشتغل معها
    private static let owned = NSHashTable<UIViewController>.weakObjects()
    static func owns(_ vc: UIViewController?) -> Bool { vc.map { owned.contains($0) } ?? false }
    /// هامش الشاشة السابقة فوق وقت الفتح (شريط التنقل ممكن يكون ظاهر فيها ومخفي هنا)
    static var topAtOpen: CGFloat?
    private var top: CGFloat?
    static func currentTop() -> CGFloat? {
        var vc = Screen.scene?.windows.first { $0.isKeyWindow }?.rootViewController
        // النزول لآخر مسار ظاهر
        while let x = vc {
            if let n = x as? UINavigationController { return n.topViewController?.view.safeAreaInsets.top }
            vc = (x as? UITabBarController)?.selectedViewController ?? x.children.first { $0.viewIfLoaded?.window != nil }
        }
        return nil
    }

    private var page: UIViewController? {
        var r: UIResponder? = probe
        while let x = r, !(x is UIViewController) { r = x.next }
        var vc = r as? UIViewController
        while let x = vc, !(x.parent is UINavigationController) { vc = x.parent }
        return vc
    }
    /// النظام لسا يفتح الصفحة
    var opening: UIViewControllerTransitionCoordinator? { page?.transitionCoordinator }

    /// خلص الفتح: من هنا الإغلاق كله لنا
    func arm() {
        guard let page, let nav = page.navigationController else { return }
        if top == nil { top = Self.topAtOpen; Self.topAtOpen = nil }
        page.preferredTransition = nil
        Self.owned.add(page)
        if #available(iOS 26.0, *), nav.topViewController === page { nav.interactiveContentPopGestureRecognizer?.isEnabled = false }
    }
    func release(_ nav: UINavigationController?) {
        if #available(iOS 26.0, *), let nav, !Self.owns(nav.topViewController) { nav.interactiveContentPopGestureRecognizer?.isEnabled = true }
    }

    func begin() -> Bool {
        if placed { return true }
        guard let page, page.transitionCoordinator == nil, let nav = page.navigationController, let i = nav.viewControllers.firstIndex(of: page), i > 0,
              let host = page.view.superview else { return false }
        arm()
        let p = nav.viewControllers[i - 1]
        prev = p; color = page.view.backgroundColor
        UIView.performWithoutAnimation {
            p.view.frame = page.view.frame
            host.insertSubview(p.view, belowSubview: page.view)
            p.view.layoutIfNeeded()
            if let top, top - p.view.safeAreaInsets.top > 1 { p.additionalSafeAreaInsets.top += top - p.view.safeAreaInsets.top; p.view.layoutIfNeeded() }
            page.view.backgroundColor = .clear; page.view.isOpaque = false
        }
        placed = true
        return true
    }
    /// رجعت الصفحة لمكانها (سحبة ملغية)
    func cancel() {
        guard placed else { return }
        placed = false
        page?.view.backgroundColor = color
        prev?.additionalSafeAreaInsets.top = 0
        prev?.view.removeFromSuperview()
    }
    /// [pop]: يشيل الصفحة من المسار بدون حركة — النظام يثبت الشاشة السابقة بمكانها
    func finish(_ pop: () -> Void) {
        let nav = page?.navigationController, p = prev
        placed = false
        UIView.performWithoutAnimation { pop() }
        Task { @MainActor in p?.additionalSafeAreaInsets.top = 0; self.release(nav) }
    }

    struct Probe: UIViewRepresentable {
        let under: Underlay
        func makeUIView(context: Context) -> V { let v = V(); v.under = under; v.isUserInteractionEnabled = false; under.probe = v; return v }
        func updateUIView(_ v: V, context: Context) {}
        final class V: UIView {
            weak var under: Underlay?
            private weak var nav: UINavigationController?
            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard window != nil else { under?.release(nav); return }
                // بعد حركة الفتح بالضبط: ما نلمس شي والنظام يحرك
                Task { @MainActor [weak self] in
                    guard let self, let u = self.under else { return }
                    self.nav = u.page?.navigationController
                    if let c = u.opening { c.animate(alongsideTransition: nil) { _ in Task { @MainActor in u.arm() } } } else { u.arm() }
                }
            }
        }
    }
}

/// سحبة الإغلاق وزر الرجوع. حالة السحب هنا لحالها: الإصبع يتحرك = تنحسب الإزاحة بس، والصفحة ما تنبني من جديد
struct PullCard: ViewModifier {
    /// زر الرجوع داخل الصفحة ينادي نفس الإغلاق
    @MainActor final class Control {
        var action: (() -> Void)?; func close() { action?() }
        /// آخر قيمة ظاهرة فعلا (لو مسكت الصفحة وهي راجعة نكمل منها)
        var live: CGSize = .zero
        /// كل سحبة لها رقم: نهاية حركة قديمة ما تلمس الجديدة
        var gen = 0
        #if DEBUG
        var pull: ((CGFloat) -> Void)?
        static weak var current: Control?
        #endif
    }

    let item: DetailsNav.Item
    let control: Control
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @State private var under = Underlay()
    /// مكان الصفحة على الشاشة وهي مستقرة
    @State private var frame: CGRect = .zero
    /// الشاشة السابقة تحتها والبوستر جاهز
    @State private var active = false
    @State private var pulling = false
    @State private var sideways = false
    @State private var flying = false
    @State private var pull: CGSize = .zero
    @State private var base: CGSize = .zero
    @State private var touch: CGPoint = .zero
    /// ٠ = مكان ما فلتها، ١ = البوستر بالضبط
    @State private var t: CGFloat = 0
    @State private var clear: CGFloat = 0
    @State private var out: CGFloat = 0
    @State private var target: CGRect = .zero
    /// الإصبع على الشاشة؟ (يرجع false لحاله حتى لو النظام قطع السحبة بدون onEnded)
    @GestureState private var touching = false

    func body(content: Content) -> some View {
        content
            .background { Underlay.Probe(under: under).accessibilityHidden(true) }
            .modifier(PullFrame(pull: pull, t: t, clear: clear, out: out, active: active, flat: reduceMotion, touch: touch, target: target, frame: frame, vod: item.vod, control: control))
            .allowsHitTesting(!flying)
            .onAppear {
                control.action = { close() }
                DetailsNav.shared.closer = control
                #if DEBUG
                Control.current = control
                control.pull = { y in
                    if y > 0 { touch = CGPoint(x: frame.width / 2, y: 200); if start() { pull = CGSize(width: 0, height: y) } } else { settle() }
                }
                #endif
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                if !active, abs(r.width - Screen.window.width) < 2, r != frame { frame = r }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .updating($touching) { _, s, _ in s = true }
                    .onChanged { d in
                        guard !flying else { return }
                        let m = d.translation
                        if !pulling {
                            let W = Screen.window.width, rtl = direction == .rightToLeft
                            // من طرف الرجوع لداخل الشاشة
                            let edge = (rtl ? W - d.startLocation.x : d.startLocation.x) < 32, inward = rtl ? -m.width : m.width
                            let side = edge && inward > 20 && abs(m.width) > abs(m.height) * 1.5
                            // لتحت: من البوستر فوق بس، والصفحة بأولها (مو متمررة)، وسحبة واضحة مستقيمة (٣٠ نقطة)
                            let down = m.height > 30 && abs(m.height) > abs(m.width) * 2 && d.startLocation.y < W * 1.5 - 60 && DetailsNav.shared.atTop
                            guard side || down, start() else { return }
                            pulling = true; sideways = side && !down; touch = d.startLocation
                            base = CGSize(width: control.live.width - m.width, height: control.live.height - m.height)
                            if !sideways { DetailsNav.shared.closing = true }
                        }
                        // يتبع الإصبع مباشرة، وسرعته تنحفظ: لو رجعت الصفحة تكمل من نفس السرعة
                        var tr = Transaction(); tr.tracksVelocity = true
                        withTransaction(tr) { pull = CGSize(width: base.width + m.width, height: max(0, base.height + m.height)) }
                    }
                    .onEnded { d in
                        guard !flying, pulling else { return }
                        pulling = false
                        let rtl = direction == .rightToLeft, go: Bool
                        if sideways {
                            let x = rtl ? -pull.width : pull.width, px = rtl ? -d.predictedEndTranslation.width : d.predictedEndTranslation.width
                            go = x > 120 || (x > 40 && px > 320)
                        } else {
                            // تقفل بس لو سحبت مسافة واضحة، أو سحبة سريعة بعد مسافة معقولة
                            go = pull.height > 170 || (pull.height > 70 && d.predictedEndTranslation.height > 520)
                        }
                        if go { close(d.velocity) } else { settle() }
                    }
            )
            // النظام قطع السحبة (مكالمة، مركز التحكم، إصبع ثاني): ترجع لمكانها
            .onChange(of: touching) { _, on in
                guard !on, pulling, !flying else { return }
                pulling = false; settle()
            }
            .sensoryFeedback(.impact(weight: .light), trigger: pull.height > 120)
    }

    #if DEBUG
    /// الاختبار يبطئ الحركة عشان يصورها
    static let slow: Double = { let v = UserDefaults.standard.double(forKey: "qaSlow"); return v > 0 ? v : 1 }()
    #else
    static let slow = 1.0
    #endif

    private var source: FrameBox? { DetailsNav.shared.sources[item.id]?.box }

    private func start() -> Bool {
        control.gen += 1
        if active { return true }
        guard under.begin() else { return false }
        active = true
        source?.hidden = true          // البوستر الأصلي «طلع» من مكانه: ما يبان مرتين
        return true
    }

    /// سحبة ملغية: ترجع كاملة، وبعدها بس نشيل الشاشة اللي تحت
    private func settle() {
        let g = control.gen
        withAnimation(.calm(.spring(duration: 0.38 * Self.slow, bounce: 0))) { pull = .zero } completion: {
            guard g == control.gen, !flying else { return }
            active = false; under.cancel(); source?.hidden = false; control.live = .zero
            DetailsNav.shared.closing = false
        }
    }

    /// مكان البوستر الحين (الشاشة تحت حية، فلو تغير مكانه ناخذ الجديد)
    private func landing() -> CGRect? {
        let screen = CGRect(origin: .zero, size: Screen.window)
        func ok(_ r: CGRect?) -> CGRect? { r.flatMap { $0.width > 1 && $0.height > 1 && $0.intersects(screen) ? $0 : nil } }
        guard let r = ok(source?.rect) ?? ok(item.source) else { return nil }
        return CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height, r.width * 1.5))          // البوستر بس (بدون اسم الفيلم تحته)
    }

    /// الإغلاق كله من هنا: الزر، السحبة لتحت، ومن الطرف
    private func close(_ v: CGSize = .zero) {
        guard !flying else { return }
        // ضغط رجوع والصفحة لسا تنفتح: ننتظر الفتح يخلص (حركتين فوق بعض = قفزة)
        if let c = under.opening { c.animate(alongsideTransition: nil) { _ in Task { @MainActor in close() } }; return }
        let ready = active
        guard start() else { DetailsNav.close(ifLast: item); return }
        flying = true
        Task { @MainActor in
            // زر الرجوع: لحظة للشاشة اللي تحت ترتب نفسها قبل ما تبان
            if !ready { try? await Task.sleep(for: .milliseconds(34)) }
            fly(v)
        }
    }

    private func fly(_ v: CGSize) {
        let k = Self.slow, cur = PullFrame.rect(pull: pull, touch: touch, frame: frame, flat: reduceMotion), to = reduceMotion ? nil : landing()
        // بدون بوستر يرجع له (أو «تقليل الحركة»): يتلاشى بمكانه
        guard let to else {
            target = reduceMotion ? cur : cur.insetBy(dx: cur.width * 0.06, dy: cur.height * 0.06)
            withAnimation(.easeOut(duration: 0.22 * k)) { t = 1; clear = 1; out = 1; source?.hidden = false } completion: { done() }
            return
        }
        target = to
        let d = CGSize(width: to.midX - cur.midX, height: to.midY - cur.midY), len = max(hypot(d.width, d.height), 60)
        let v0 = min(2, max(-2, (v.width * d.width + v.height * d.height) / (len * len))) / k
        withAnimation(.interpolatingSpring(Spring(duration: 0.36 * k, bounce: 0), initialVelocity: v0)) { t = 1 }
        withAnimation(.easeOut(duration: 0.2 * k)) { clear = 1 }
        // وصل: البوستر الأصلي يطلع تحته، ثم طبقتنا تذوب فوقه بنفس المكان والمقاس
        withAnimation(.easeOut(duration: 0.1 * k).delay(0.26 * k)) { source?.hidden = false }
        withAnimation(.easeOut(duration: 0.12 * k).delay(0.34 * k)) { out = 1 } completion: { done() }
    }

    private func done() {
        DetailsNav.shared.closing = false
        DetailsNav.shared.sources[item.id] = nil
        under.finish { DetailsNav.close(ifLast: item, animated: false) }
    }
}

/// حساب كل فريم: البوستر طبقة لحالها (واضحة من أول لحظة ورا الصفحة)، والصفحة بأزرارها تذوب فوقه وما تتقلص لبطاقة
struct PullFrame: ViewModifier, Animatable {
    var pull: CGSize
    var t: CGFloat
    var clear: CGFloat
    var out: CGFloat
    let active: Bool, flat: Bool
    let touch: CGPoint
    let target: CGRect, frame: CGRect
    let vod: Vod
    let control: PullCard.Control

    var animatableData: AnimatablePair<CGSize.AnimatableData, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { AnimatablePair(pull.animatableData, AnimatablePair(t, AnimatablePair(clear, out))) }
        set { pull.animatableData = newValue.first; t = newValue.second.first; clear = newValue.second.second.first; out = newValue.second.second.second }
    }

    static func artHeight(_ W: CGFloat) -> CGFloat { min(W * 1.5, max(Screen.window.height, 1)) }

    /// مكان البوستر وقت السحب: النقطة اللي تحت إصبعك تبقى تحت إصبعك
    static func rect(pull: CGSize, touch: CGPoint, frame: CGRect, flat: Bool) -> CGRect {
        let W = max(frame.width, 1), s = flat ? 1 : 1 - 0.3 * min(1, hypot(pull.width, pull.height) / 520)
        return CGRect(x: frame.minX + (touch.x - frame.minX) * (1 - s) + pull.width, y: touch.y * (1 - s) + pull.height, width: W * s, height: artHeight(W) * s)
    }

    func body(content: Content) -> some View {
        let W = max(frame.width, 1), artH = Self.artHeight(W), winH = max(Screen.window.height, 1)
        let a = Self.rect(pull: pull, touch: touch, frame: frame, flat: flat), k = min(t, 1), dist = hypot(pull.width, pull.height)
        let r = CGRect(x: a.minX + (target.minX - a.minX) * k, y: a.minY + (target.minY - a.minY) * k, width: a.width + (target.width - a.width) * k, height: a.height + (target.height - a.height) * k)
        let s = max(r.width / W, 0.01), crop = min(max(r.height / s, 1), artH)
        let radius = min(28, dist * 0.4) * (1 - k) + 12 * max(0, k)
        // الأزرار والكتابة تذوب مع السحب، واللي تحت البوستر يذوب أسرع
        let page = (1 - smooth(dist / 190)) * (1 - clear), rest = (1 - smooth(dist / 100)) * (1 - smooth(clear * 1.6))
        #if DEBUG
        let _ = active ? DismissTrace.add(r, page: page, art: 1 - out, t: t) : ()
        #endif
        let _ = (control.live = pull)
        content
            .mask(alignment: .top) {
                if active {
                    VStack(spacing: 0) {
                        Rectangle().frame(height: artH)
                        Rectangle().opacity(rest)
                    }
                    .frame(height: winH)
                    .clipShape(RoundedRectangle(cornerRadius: radius / s, style: .continuous))
                    .offset(y: -frame.minY)
                } else {
                    // مستقرة: بدون قص (يتمدد برا الشاشة)
                    Rectangle().frame(height: max(frame.height, 1) + 2000).offset(y: -1000)
                }
            }
            .scaleEffect(active ? s : 1, anchor: UnitPoint(x: 0.5, y: -frame.minY / max(frame.height, 1)))
            .offset(x: active ? r.midX - frame.midX : 0, y: active ? r.minY - s * (artH - crop) / 2 : 0)
            .opacity(active ? page : 1)
            .background(alignment: .top) {
                if active {
                    FlyArt(vod: vod, W: W, H: artH, mix: smooth((k - 0.2) / 0.6))
                        .mask { RoundedRectangle(cornerRadius: radius / s, style: .continuous).frame(width: W, height: crop) }
                        .shadow(color: .black.opacity(0.4 * min(1, dist / 60 + clear) * max(0, 1 - k)), radius: 24)
                        .scaleEffect(s, anchor: .top)
                        .offset(x: r.midX - frame.midX, y: r.minY - s * (artH - crop) / 2 - frame.minY)
                        .opacity(1 - out)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
    private func smooth(_ x: CGFloat) -> CGFloat { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
}

/// بوستر الصفحة (TMDB بدون اسم)، ويتحول بالطريق لبوستر الرف نفسه (بوستر السيرفر) = يوصل وهو نفس الصورة
/// المقاس ثابت والحركة تكبير/تصغير بس: الصورة ما تنطلب ولا تنفك من جديد مع كل فريم
private struct FlyArt: View {
    let vod: Vod
    let W: CGFloat, H: CGFloat
    let mix: CGFloat
    var body: some View {
        let tm = TMDB.cachedPoster(vod) ?? ""
        ZStack {
            Color(white: 0.12)
            Poster(url: VodPoster.url(vod), radius: 0, placeholder: false)
            if !tm.isEmpty { Poster(url: TMDB.preview(tm), radius: 0, placeholder: false).opacity(1 - mix) }
        }
        .frame(width: W, height: H)
    }
}

#if DEBUG
/// كل فريم بالإغلاق (أرقام): حركة وحدة؟ فيه قفزة؟ وصل للمكان بالضبط؟
@MainActor enum DismissTrace {
    struct F { let at: Double, r: CGRect, page: CGFloat, art: CGFloat, t: CGFloat }
    static var f: [F] = []
    static var pops = 0
    static func add(_ r: CGRect, page: CGFloat, art: CGFloat, t: CGFloat) { guard QAProbe.on else { return }; f.append(F(at: CACurrentMediaTime(), r: r, page: page, art: art, t: t)); if f.count > 4000 { f.removeFirst(1000) } }
    static func reset() { f = []; pops = 0 }
    /// فريمات | الطيران مللي | أكبر عرض بالطيران ناقص عرض البداية | مرات كبر فيها العرض | أكبر قفزة بين فريمين (نسبة من الطريق) | فرق النهاية | pops | الهدف | عينات
    static func summary() -> String {
        let fly = Array(f.drop { $0.t == 0 }); guard let a = fly.first, let z = fly.last(where: { $0.art > 0.02 }) ?? fly.last else { return "none|\(f.count)|\(pops)" }
        var up = 0, jump = 0.0; let way = max(1, abs(z.r.width - a.r.width) + abs(z.r.midY - a.r.midY) + abs(z.r.midX - a.r.midX))
        for (x, y) in zip(fly, fly.dropFirst()) { if y.r.width > x.r.width + 0.5 { up += 1 }; jump = max(jump, Double((abs(y.r.width - x.r.width) + abs(y.r.midY - x.r.midY) + abs(y.r.midX - x.r.midX)) / way)) }
        let e = fly.last!.r, s = stride(from: 0, to: fly.count, by: max(1, fly.count / 10)).map { i in "\(Int((fly[i].at - a.at) * 1000)):\(Int(fly[i].r.minX)),\(Int(fly[i].r.minY)),\(Int(fly[i].r.width)),p\(Int(fly[i].page * 100)),a\(Int(fly[i].art * 100))" }
        return "\(fly.count)|\(Int((fly.last!.at - a.at) * 1000))|\(String(format: "%.1f", (fly.map(\.r.width).max() ?? 0) - a.r.width))|\(up)|\(String(format: "%.2f", jump))|\(String(format: "%.1f,%.1f,%.1f,%.1f", e.minX, e.minY, e.width, e.height))|\(pops)|\(s.joined(separator: " "))"
    }
}
#endif
