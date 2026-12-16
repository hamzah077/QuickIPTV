import AVFoundation
import AVKit
import Observation
import UIKit

enum PlaybackEngine: String, CaseIterable, Identifiable {
    case automatic, avplayer, mpv
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .avplayer: return "AVPlayer"
        case .mpv: return "MPV"
        }
    }
}

@MainActor @Observable
final class PlaybackSession {
    let av = AVPlayer()
    private(set) var request: PlayRequest?
    private(set) var sessionID = UUID()
    private(set) var activeEngine: PlaybackEngine = .avplayer
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var playing = false
    private(set) var buffering = false
    private(set) var failure: String?
    private(set) var closing = false
    var muted = false
    private(set) var fillVideo = false
    private(set) var pipPossible = false
    private(set) var pipActive = false
    @ObservationIgnored private var pipController: AVPictureInPictureController?
    @ObservationIgnored private var pipObservation: NSKeyValueObservation?
    @ObservationIgnored private var pipEvents: PictureInPictureEvents?
    var rate: Float = 1
    @ObservationIgnored private weak var store: LibraryStore?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var idleAcknowledged = false
    @ObservationIgnored private var sessionStarted = Date.distantPast
    @ObservationIgnored private var reachedEnd = false

    @ObservationIgnored private var engineOpened = false

    var isLive: Bool { request?.type == "live" }
    var hasVideo: Bool { request != nil }

    func start(_ next: PlayRequest, store: LibraryStore, preferredEngine: PlaybackEngine? = nil) {
        guard request == nil, !closing, ConnGate.streamIdle,
              (next.url.isFileURL || !PersistentStream.rejected), store.beginMedia() else { return }
        self.store = store
        let preference = preferredEngine ?? PlaybackEngine(rawValue: UserDefaults.standard.string(forKey: "enginePref") ?? "") ?? .automatic
        if preference == .automatic {
            let format = next.url.pathExtension.lowercased()
            activeEngine = ["m3u8", "mp4", "mov", "m4v"].contains(format) ? .avplayer : .mpv
        } else { activeEngine = preference }
        // Avoid speculative engine races: one chosen engine, no automatic retry/failover.
        sessionID = UUID(); request = next; position = next.start; duration = 0; failure = nil
        buffering = true; playing = true; muted = false; rate = 1; fillVideo = false; reachedEnd = false
        sessionStarted = Date(); engineOpened = false
        UIApplication.shared.isIdleTimerDisabled = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if activeEngine == .mpv {
            let engine = MPVEngine.shared
            engine.onEnd = { [weak self] failed in
                guard let self, self.request != nil, !self.closing else { return }
                self.playing = false; self.buffering = false; self.reachedEnd = !failed
                if failed { self.failure = String(localized: "Playback stopped. Check your connection or engine settings.") }
            }
            let progressive = !next.url.isFileURL && next.type != "live" && ["mp4","mkv","avi","mov","m4v","webm"].contains(next.url.pathExtension.lowercased())
            guard engine.load(next.url, start: next.start, parallel: progressive) else {
                failure = String(localized: "Could not initialize MPV."); buffering = false; playing = false; return
            }
            engineOpened = true
            engine.mute(false); engine.setSpeed(1); engine.setFill(false)
        } else {
            av.isMuted = false
            let item = AVPlayerItem(url: next.url)
            av.replaceCurrentItem(with: item)
            if next.start > 0 { av.seek(to: CMTime(seconds: next.start, preferredTimescale: 600)) }
            av.play()
        }
        ticker?.cancel()
        ticker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, !self.closing, self.request != nil else { return }
                self.sample()
                ticks += 1
                if ticks % 40 == 0 { self.save() }
            }
        }
    }

    private func sample() {
        if activeEngine == .mpv {
            let engine = MPVEngine.shared
            if engine.restartDate != nil {
                if engine.time.isFinite { position = max(0, engine.time) }
                if engine.duration.isFinite { duration = max(0, engine.duration) }
                engine.started()
            }
            buffering = !reachedEnd && failure == nil && (engine.waiting || engine.restartDate == nil)
            playing = !engine.paused && failure == nil && !reachedEnd
        } else {
            let t = av.currentTime().seconds
            if t.isFinite { position = max(0, t) }
            let d = av.currentItem?.duration.seconds ?? 0
            if d.isFinite { duration = max(0, d) }
            if av.currentItem?.status == .failed {
                failure = String(localized: "Playback stopped. Check your connection or engine settings.")
            }
            buffering = failure == nil && av.timeControlStatus == .waitingToPlayAtSpecifiedRate
            playing = av.timeControlStatus == .playing || buffering
        }
        if failure == nil && buffering && Date().timeIntervalSince(sessionStarted) > 35 && position <= (request?.start ?? 0) {
            failure = String(localized: "Playback is taking too long. Close the player before retrying.")
            buffering = false
            if activeEngine == .mpv { MPVEngine.shared.pause(true) } else { av.pause() }
        }
    }

    func togglePlay() {
        guard !closing, failure == nil else { return }
        playing.toggle()
        if activeEngine == .mpv { MPVEngine.shared.pause(!playing) }
        else if playing { av.rate = rate } else { av.pause() }
    }
    func seek(_ time: Double) {
        guard !closing, !isLive, duration > 0 else { return }
        let target = min(duration, max(0, time))
        position = target
        if activeEngine == .mpv { MPVEngine.shared.seek(target) }
        else { av.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    }
    func attachPictureInPicture(to layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        let events = PictureInPictureEvents(session: self)
        controller.delegate = events
        // Explicit user action only; no surprise PiP when going to the Home Screen.
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        pipEvents = events
        pipController = controller
        pipObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, change in
            let possible = change.newValue ?? false
            Task { @MainActor [weak self] in self?.pipPossible = possible }
        }
    }
    func togglePictureInPicture() {
        guard !closing, activeEngine == .avplayer, let controller = pipController else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
        else if controller.isPictureInPicturePossible { controller.startPictureInPicture() }
    }
    fileprivate func pictureInPictureChanged(_ active: Bool) { pipActive = active }
    private func clearPictureInPicture() {
        pipController?.stopPictureInPicture()
        pipObservation?.invalidate(); pipObservation = nil
        pipController?.delegate = nil
        pipController = nil; pipEvents = nil
        pipPossible = false; pipActive = false
    }
    func toggleFill() {
        fillVideo.toggle()
        if activeEngine == .mpv { MPVEngine.shared.setFill(fillVideo) }
    }
    func toggleMute() {
        muted.toggle()
        if activeEngine == .mpv { MPVEngine.shared.mute(muted) } else { av.isMuted = muted }
    }
    func setRate(_ value: Float) {
        guard !isLive else { return }
        rate = value
        if activeEngine == .mpv { MPVEngine.shared.setSpeed(value) }
        else if playing { av.rate = value }
    }
    struct TrackChoice: Identifiable {
        let id: String
        let title: String
    }
    func trackChoices(audio: Bool) -> [TrackChoice] {
        if activeEngine == .mpv {
            return MPVEngine.shared.tracks().filter { $0.audio == audio }.map { TrackChoice(id: $0.id, title: $0.name) }
        }
        guard let group = av.currentItem?.asset.mediaSelectionGroup(forMediaCharacteristic: audio ? .audible : .legible) else { return [] }
        return group.options.enumerated().map { TrackChoice(id: String($0.offset), title: $0.element.displayName) }
    }
    func selectTrack(_ id: String?, audio: Bool) {
        if activeEngine == .mpv { MPVEngine.shared.select(id, audio: audio); return }
        guard let item = av.currentItem,
              let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: audio ? .audible : .legible) else { return }
        if let id, let index = Int(id), group.options.indices.contains(index) { item.select(group.options[index], in: group) }
        else if group.allowsEmptySelection { item.select(nil, in: group) }
    }

    func save() {
        if let request, failure == nil { store?.record(request, position: position, duration: duration) }
    }

    func stop() async {
        guard request != nil, !closing else { return }
        closing = true; ticker?.cancel(); ticker = nil
        clearPictureInPicture()
        save()
        if activeEngine == .mpv && engineOpened {
            let engine = MPVEngine.shared
            engine.onEnd = nil
            idleAcknowledged = false
            engine.onIdle = { [weak self] in self?.idleAcknowledged = true }
            // Stop the engine and cancel the streaming delegate, then wait for both to release.
            engine.stop()
            let released = await Task.detached(priority: .utility) { PersistentStream.quiesce(timeout: 4) }.value
            for _ in 0..<40 {
                if idleAcknowledged && ConnGate.streamIdle { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard (released || ConnGate.streamIdle), idleAcknowledged, ConnGate.streamIdle else {
                failure = String(localized: "The previous stream has not released yet. Please close the app before playing again.")
                // Fail closed; do not allow another stream until app restart.
                return
            }
            engine.onIdle = nil
        } else {
            av.pause()
            av.replaceCurrentItem(with: nil)
            ConnGate.avReleased()
            // AVFoundation does not expose completion of every transport connection.
            // Allow a conservative release interval, but do not claim a server-side guarantee.
            try? await Task.sleep(for: .seconds(1))
        }
        playing = false; buffering = false; request = nil; closing = false
        store?.endMedia()
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func replace(with next: PlayRequest, store: LibraryStore) async {
        await stop()
        guard request == nil, !closing else { return }
        start(next, store: store)
    }
}

@MainActor
private final class PictureInPictureEvents: NSObject, AVPictureInPictureControllerDelegate {
    weak var session: PlaybackSession?
    init(session: PlaybackSession) { self.session = session }
    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        session?.pictureInPictureChanged(true)
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        session?.pictureInPictureChanged(false)
    }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error) {
        session?.pictureInPictureChanged(false)
    }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // The original player remains mounted underneath PiP.
        completionHandler(session?.request != nil)
    }
}
