import SwiftUI
import AVKit

enum PlayerPanel: Equatable { case episodes, channels }

/// Glass playback controls: close + route/PiP/options on top, transport in the middle, title, scrubber and
/// context actions (episodes, next episode, channels, back to live, skip intro) at the bottom.
struct PlayerChrome: View {
    @Binding var panel: PlayerPanel?
    var onClose: () -> Void
    var onInteraction: () -> Void
    @Environment(PlayerController.self) private var pc
    @Environment(\.verticalSizeClass) private var vsize
    @State private var audioPick: String?
    @State private var subPick = "off"
    @State private var muted = false
    @State private var savedVolume: Float = 0.5

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottom
            }
            .padding(.horizontal, vsize == .compact ? 28 : 18)
            .padding(.vertical, 10)
            transport
        }
        .foregroundStyle(.white)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            GlassIconButton(systemImage: "xmark", label: "Close", action: onClose)
                .accessibilityIdentifier("player.close")
            Spacer()
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if PiP.shared.available && (pc.engine == .av || pc.canPipHandoff) {
                        GlassIconButton(systemImage: "pip.enter", label: "Picture in Picture") {
                            let handoff = pc.engine == .mpv
                            pc.pipButton()
                            // Hide the full-screen player only once the PiP window is really up (the layer must be on screen to start).
                            Task { @MainActor in
                                for _ in 0..<(handoff ? 100 : 30) {
                                    try? await Task.sleep(for: .milliseconds(100))
                                    if PiP.shared.active { pc.fullscreen = false; return }
                                }
                            }
                        }
                    }
                    AirPlayButton()
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel(Text("AirPlay"))
                    if pc.isLive && pc.channels.count > 1 {
                        GlassIconButton(systemImage: "list.bullet", label: "Channels") { panel = .channels }
                    }
                    optionsMenu
                }
            }
        }
    }

    private var optionsMenu: some View {
        let audio = pc.tracks(audio: true)
        let subs = pc.tracks(audio: false)
        return Menu {
            if audio.count > 1 {
                Picker(selection: Binding(get: { audioPick ?? audio.first?.id ?? "" }, set: { id in
                    audioPick = id
                    if let t = audio.first(where: { $0.id == id }) { pc.selectTrack(t, audio: true) }
                })) {
                    ForEach(audio) { Text($0.name).tag($0.id) }
                } label: { Label("Audio", systemImage: "waveform") }
                .pickerStyle(.menu)
            }
            if !subs.isEmpty {
                Picker(selection: Binding(get: { subPick }, set: { id in
                    subPick = id
                    pc.selectTrack(subs.first(where: { $0.id == id }), audio: false)
                })) {
                    Text("Off").tag("off")
                    ForEach(subs) { Text($0.name).tag($0.id) }
                } label: { Label("Subtitles", systemImage: "captions.bubble") }
                .pickerStyle(.menu)
            }
            if !pc.isLive {
                Picker(selection: Binding(get: { pc.rate }, set: { pc.setRate($0) })) {
                    ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { r in
                        Text(r == 1 ? String(localized: "Normal") : "\(r.formatted())×").tag(r)
                    }
                } label: { Label("Playback Speed", systemImage: "gauge.with.dots.needle.33percent") }
                .pickerStyle(.menu)
            }
            Toggle(isOn: Binding(get: { pc.fillsScreen }, set: { pc.fillsScreen = $0 })) {
                Label("Fill Screen", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            Toggle(isOn: Binding(get: { muted }, set: { setMuted($0) })) {
                Label("Mute", systemImage: "speaker.slash")
            }
            if UIDevice.current.userInterfaceIdiom == .phone {
                Button { rotate() } label: { Label("Rotate", systemImage: "rectangle.landscape.rotate") }
            }
            if let r = pc.req, !pc.isLive {
                ShareLink(item: VodMeta.cleanTitle(r.title)) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            if audio.count < 2 && subs.isEmpty {
                Text("No other audio or subtitle tracks")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(Text("Playback Options"))
        .accessibilityIdentifier("player.options")
        .simultaneousGesture(TapGesture().onEnded { onInteraction() })
    }

    private func setMuted(_ on: Bool) {
        let session = AVAudioSession.sharedInstance()
        if on { savedVolume = max(session.outputVolume, 0.1); SystemVolume.shared.set(0) }
        else { SystemVolume.shared.set(max(savedVolume, 0.1)) }
        muted = on
    }

    /// Portrait ↔ landscape on iPhone; stays until the device is turned to that orientation (legacy rule).
    private func rotate() {
        let toLandscape = vsize == .regular
        Orientation.set(toLandscape ? .landscapeRight : .portrait)
        Orientation.forced = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            Orientation.unlockOnTurn(toLandscape: toLandscape)
        }
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: vsize == .compact ? 64 : 44) {
            if pc.isLive && !pc.liveSeekable {
                transportButton("chevron.up", label: "Previous Channel", size: 52, enabled: pc.channels.count > 1) { stepChannel(-1) }
            } else {
                transportButton("gobackward.10", label: "Back 10 Seconds", size: 52) { seek(-10) }
            }
            Button { pc.togglePlay(); onInteraction() } label: {
                Image(systemName: pc.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 34, weight: .bold))
                    .frame(width: 84, height: 84)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel(pc.isPlaying ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("player.playPause")
            if pc.isLive && !pc.liveSeekable {
                transportButton("chevron.down", label: "Next Channel", size: 52, enabled: pc.channels.count > 1) { stepChannel(1) }
            } else {
                transportButton("goforward.10", label: "Forward 10 Seconds", size: 52) { seek(10) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .opacity(pc.buffering && !pc.isPlaying ? 0 : 1)
    }

    private func transportButton(_ sym: String, label: LocalizedStringKey, size: CGFloat, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { action(); onInteraction() } label: {
            Image(systemName: sym).font(.system(size: size * 0.46, weight: .semibold)).frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier("player." + sym)
    }

    private func seek(_ s: Double) {
        let from = pc.position
        pc.seek(by: s)
        if !pc.isLive { pc.learnFromSeek(from: from, to: pc.position) }
    }

    private func stepChannel(_ d: Int) {
        guard let k = pc.req?.key, let i = pc.channels.firstIndex(where: { "live:\($0.id)" == k }) else { return }
        let n = (i + d + pc.channels.count) % pc.channels.count
        pc.playChannel(pc.channels[n])
    }

    // MARK: Bottom

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                titleBlock
                Spacer(minLength: 12)
                skipButtons
            }
            if pc.isLive {
                LiveProgramLine()
            } else {
                PlayerScrubber(onInteraction: onInteraction)
            }
            actionChips
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if pc.isLive { LiveBadgeView() }
            Text(VodMeta.cleanTitle(pc.req?.title ?? "")).font(.headline).lineLimit(1)
            if let s = pc.req?.sub, !s.isEmpty {
                Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var skipButtons: some View {
        if pc.showSkipIntro {
            Button { pc.skipIntro() } label: { Text("Skip Intro").font(.subheadline.weight(.semibold)).padding(.horizontal, 6) }
                .buttonStyle(.glass)
        } else if pc.showNextUp && pc.hasNext {
            HStack(spacing: 8) {
                Button { pc.learnManualNext(); pc.next() } label: {
                    Label(pc.nextCountdown > 0 ? String(localized: "Next Episode in \(pc.nextCountdown)") : String(localized: "Next Episode"),
                          systemImage: "forward.end.fill")
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.numericText())
                }
                .buttonStyle(.glassProminent)
                .tint(.white.opacity(0.9))
                .foregroundStyle(.black)
                GlassIconButton(systemImage: "xmark", label: "Cancel Next Episode", size: 36) { pc.cancelAutoNext() }
            }
        }
    }

    private var actionChips: some View {
        HStack(spacing: 8) {
            if let q = pc.queue, q.list.count > 1 {
                chip("Episodes", "rectangle.stack") { panel = .episodes }
            }
            if pc.hasNext && !pc.showNextUp {
                chip("Next Episode", "forward.end") { pc.learnManualNext(); pc.next() }
            }
            if pc.isLive && pc.channels.count > 1 {
                chip("Channels", "list.bullet") { panel = .channels }
            }
            if pc.isLive && pc.liveSeekable && pc.liveBehind {
                chip("Back to Live", "dot.radiowaves.left.and.right") { pc.goLive() }
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(_ title: LocalizedStringKey, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); onInteraction() } label: {
            Label(title, systemImage: icon).font(.footnote.weight(.semibold)).padding(.horizontal, 4)
        }
        .buttonStyle(.glass)
    }
}

/// Scrubber: drag anywhere on the track, live time preview, elapsed / remaining under it.
struct PlayerScrubber: View {
    var onInteraction: () -> Void = {}
    @Environment(PlayerController.self) private var pc
    @State private var scrub: Double?

    var body: some View {
        let d = max(pc.duration, 0)
        let t = scrub ?? pc.position
        VStack(spacing: 6) {
            GeometryReader { g in
                let frac = d > 0 ? min(max(t / d, 0), 1) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: g.size.width * frac)
                }
                .frame(height: scrub == nil ? 5 : 9)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard d > 0 else { return }
                            scrub = min(max(v.location.x / g.size.width, 0), 1) * d
                            onInteraction()
                        }
                        .onEnded { _ in
                            if let s = scrub { pc.seek(to: s) }
                            scrub = nil
                        }
                )
            }
            .frame(height: 24)
            .animation(.snappy(duration: 0.2), value: scrub == nil)
            HStack {
                Text(fmtTime(t)).monospacedDigit()
                Spacer()
                Text(d > 0 ? "-" + fmtTime(max(0, d - t)) : "--:--").monospacedDigit()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.8))
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel(Text("Playback position"))
        .accessibilityIdentifier("player.scrubber")
        .accessibilityValue(Text("\(fmtTime(t)) of \(fmtTime(d))"))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: pc.seek(by: 10)
            case .decrement: pc.seek(by: -10)
            @unknown default: break
            }
        }
    }
}

/// Live: channel's current programme and its progress (EPG), next programme.
private struct LiveProgramLine: View {
    @Environment(PlayerController.self) private var pc
    @Environment(AppModel.self) private var model
    var body: some View {
        let ch = model.channels.first { "live:\($0.id)" == pc.req?.key }
        let nn = ch.map { LiveNowNext($0) }
        VStack(alignment: .leading, spacing: 6) {
            if let now = nn?.now {
                HStack {
                    Text(now.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(LiveNowNext.remaining(now.end)).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                ProgressCapsule(value: now.progress, height: 4, fill: Palette.live)
                if let next = nn?.next {
                    Text("Next: \(LiveNowNext.time(next.start)) \(next.title)").font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
