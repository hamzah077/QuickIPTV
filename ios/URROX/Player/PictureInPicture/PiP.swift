import AVKit
import SwiftUI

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
        Task { @MainActor in
            let pc = PlayerController.shared
            pc.pipEnded()
            // Closed from the PiP window (not restored into the app): playback ends.
            if !pc.fullscreen && !pc.inlineHost { pc.stop() }
        }
    }
    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in PlayerController.shared.pipFailed() }
    }
    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        Task { @MainActor in
            // Back from PiP: the full-screen player reappears with the same video.
            let pc = PlayerController.shared
            if !pc.inlineHost { pc.fullscreen = true }
            done(true)
        }
    }
}
