import AVFoundation
import MediaPlayer
import UIKit

/// شاشة القفل ومركز التحكم والسماعات: اسم العمل وصورته والوقت، وأزرار التشغيل (للمحركين — MPV ما له شي من النظام).
/// المعلومات تنرسل بس لما يتغير شي فعلي (تشغيل/إيقاف/مدة/قفزة): النظام يحسب الوقت لحاله بينها.
@MainActor final class NowPlaying {
    static let shared = NowPlaying()
    private var info: [String: Any] = [:]
    private var key = ""
    private var sent: (at: Date, pos: Double, dur: Double, rate: Double)?
    private var targets: [(MPRemoteCommand, Any)] = []
    private var artTask: Task<Void, Never>?

    private init() {}

    /// تشغيل جديد (أو الحلقة التالية): معلومات جديدة كاملة — ما يبقى شي من اللي قبله
    func begin(_ r: PlayRequest) {
        if targets.isEmpty { register() }
        artTask?.cancel(); sent = nil; key = r.key
        var title = r.title
        if r.type == "live", let c = AppModel.shared.channels.first(where: { "live:\($0.id)" == r.key }) { title = c.title }          // الاسم الرسمي
        info = [MPMediaItemPropertyTitle: title,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
                MPNowPlayingInfoPropertyIsLiveStream: r.type == "live"]
        if r.type == "episode" {
            // العنوان = الحلقة، وتحته اسم المسلسل
            let ep = r.season > 0 || r.epNum > 0 ? String(localized: "الموسم \(r.season) · الحلقة \(r.epNum)") : r.sub
            info[MPMediaItemPropertyTitle] = ep.isEmpty ? r.title : ep
            info[MPMediaItemPropertyArtist] = r.title
        } else if !r.sub.isEmpty { info[MPMediaItemPropertyArtist] = r.sub }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard let u = CachedImage.imageURL(r.image) else { return }
        let k = r.key
        artTask = Task { [weak self] in
            guard let img = await ImageStore.shared.load(u, px: 600), !Task.isCancelled, let self, self.key == k else { return }
            self.info[MPMediaItemPropertyArtwork] = Self.artwork(img)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
        }
    }

    /// (برا الخيط الرئيسي: النظام يطلب الصورة من خيطه)
    nonisolated private static func artwork(_ i: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: i.size) { _ in i } }

    /// تنادى مع نبض المشغل — ترسل بس لو تغير شي
    func sync(force: Bool = false) {
        let pc = PlayerController.shared
        guard pc.req != nil, !key.isEmpty else { return }
        let rate = pc.isPlaying ? Double(pc.playRate) : 0, pos = pc.position, dur = pc.isLive ? 0 : pc.duration
        if !force, let s = sent, s.rate == rate, abs(s.dur - dur) < 0.5, abs(s.pos + Date().timeIntervalSince(s.at) * s.rate - pos) < 1.5 { return }
        sent = (Date(), pos, dur, rate)
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = pos
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(pc.playRate)
        info[MPMediaItemPropertyPlaybackDuration] = dur > 0 ? dur : nil
        let c = MPNowPlayingInfoCenter.default()
        c.nowPlayingInfo = info
        c.playbackState = pc.isPlaying ? .playing : .paused
        enable()
    }

    /// المباشر بدون رجوع: أزرار التقديم والشريط مقفلة
    private func enable() {
        let pc = PlayerController.shared, c = MPRemoteCommandCenter.shared()
        let seek = !pc.isLive && pc.duration > 0
        c.skipForwardCommand.isEnabled = seek; c.skipBackwardCommand.isEnabled = seek
        c.changePlaybackPositionCommand.isEnabled = seek
        c.nextTrackCommand.isEnabled = !pc.isLive && pc.hasNext
        c.previousTrackCommand.isEnabled = !pc.isLive && pc.hasPrev
    }

    /// قفلت المشغل: ما يبقى شي بشاشة القفل ولا أزرار تشتغل على ولا شي
    func end() {
        artTask?.cancel(); artTask = nil
        key = ""; info = [:]; sent = nil
        for (c, t) in targets { c.removeTarget(t); c.isEnabled = false }
        targets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func register() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ f: @escaping @MainActor (PlayerController, MPRemoteCommandEvent) -> Bool) {
            cmd.isEnabled = true
            targets.append((cmd, cmd.addTarget { e in
                MainActor.assumeIsolated {
                    let pc = PlayerController.shared
                    guard pc.req != nil else { return .noActionableNowPlayingItem }
                    let ok = f(pc, e)
                    NowPlaying.shared.sync(force: true)
                    return ok ? .success : .commandFailed
                }
            }))
        }
        on(c.playCommand) { pc, _ in pc.remote(play: true); return true }
        on(c.pauseCommand) { pc, _ in pc.remote(play: false); return true }
        on(c.togglePlayPauseCommand) { pc, _ in pc.remote(play: pc.paused); return true }
        c.skipForwardCommand.preferredIntervals = [10]; c.skipBackwardCommand.preferredIntervals = [10]
        on(c.skipForwardCommand) { pc, _ in guard !pc.isLive, pc.duration > 0 else { return false }; pc.seek(by: 10); return true }
        on(c.skipBackwardCommand) { pc, _ in guard !pc.isLive, pc.duration > 0 else { return false }; pc.seek(by: -10); return true }
        on(c.changePlaybackPositionCommand) { pc, e in
            guard !pc.isLive, pc.duration > 0, let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return false }
            pc.seek(to: min(max(0, t), pc.duration)); return true
        }
        on(c.nextTrackCommand) { pc, _ in guard !pc.isLive, pc.hasNext else { return false }; pc.next(); return true }
        on(c.previousTrackCommand) { pc, _ in guard !pc.isLive, pc.hasPrev else { return false }; pc.prev(); return true }
        enable()
    }

    #if DEBUG
    /// للاختبار: وش طالع بشاشة القفل الحين وكم مستقبل مسجل
    var probe: [String: Any] {
        let i = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:], c = MPRemoteCommandCenter.shared()
        return ["title": i[MPMediaItemPropertyTitle] as? String ?? "", "artist": i[MPMediaItemPropertyArtist] as? String ?? "", "dur": i[MPMediaItemPropertyPlaybackDuration] as? Double ?? 0,
                "pos": i[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double ?? -1, "rate": i[MPNowPlayingInfoPropertyPlaybackRate] as? Double ?? -1,
                "art": i[MPMediaItemPropertyArtwork] != nil, "targets": targets.count, "seekOn": c.changePlaybackPositionCommand.isEnabled, "nextOn": c.nextTrackCommand.isEnabled]
    }
    #endif
}
