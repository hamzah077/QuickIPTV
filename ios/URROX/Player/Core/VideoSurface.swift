import AVKit
import SwiftUI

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
