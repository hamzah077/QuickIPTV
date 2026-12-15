import AVKit
import MediaPlayer
import SwiftUI

/// يمسك شريط الصوت الحقيقي (MPVolumeView) مخفي — نغير قيمته من شريطنا المرسوم
@MainActor final class SystemVolume {
    static let shared = SystemVolume()
    weak var host: MPVolumeView?
    /// الشريط الحقيقي يتبني متأخر داخل MPVolumeView — نلقاه وقت الحاجة
    func set(_ v: Float) {
        guard let h = host else { return }
        h.layoutIfNeeded()
        if let sl = h.subviews.compactMap({ $0 as? UISlider }).first {
            sl.setValue(v, animated: false)
            sl.sendActions(for: .valueChanged)
        }
    }
}

struct VolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        v.showsRouteButton = false
        SystemVolume.shared.host = v
        return v
    }
    func updateUIView(_ v: MPVolumeView, context: Context) { SystemVolume.shared.host = v }
}
