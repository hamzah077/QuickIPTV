import SwiftUI
import AVKit

enum PlayerPanel: Equatable { case episodes, channels, options }

/// Glass playback controls (layout from the reference recording):
/// top — close · [PiP | AirPlay | Share] glass group · mute; centre — −10 · play/pause · +10;
/// bottom — episode line, bold title ›, "…" options, thin scrubber with times, context chips.
/// Continue Watching: portrait → picture + transport move up and a list rises (same player);
/// landscape → a horizontal shelf above the chips.
struct PlayerChrome: View {
    @Binding var panel: PlayerPanel?
    @Binding var trayOpen: Bool
    var onClose: () -> Void
    var onInteraction: () -> Void
    var onPick: (HistoryItem) -> Void
    var onDetails: (HistoryItem) -> Void
    var onOpenDetails: () -> Void
    @Environment(PlayerController.self) private var pc
    @Environment(\.verticalSizeClass) private var vsize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns
    @State private var area: CGSize = .zero
    @State private var insets = EdgeInsets()

    private var fullHeight: CGFloat { area.height + insets.top + insets.bottom }
    private var portrait: Bool { area.height > area.width }
    private var trayPortrait: Bool { trayOpen && portrait }
    private var trayLandscape: Bool { trayOpen && !portrait }
    private var hPad: CGFloat { vsize == .compact ? 28 : 18 }

    var body: some View {
        ZStack(alignment: .top) {
            background
            if trayPortrait {
                VStack(alignment: .leading, spacing: 10) {
                    chips.matchedGeometryEffect(id: "chips", in: ns).padding(.horizontal, hPad)
                    ContinueWatchingList(onPick: onPick, onDetails: onDetails)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .padding(.top, max(0, PlayerCWLayout.chipsTop * fullHeight - insets.top))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Spacer(minLength: 0)
                    if trayLandscape {
                        ContinueWatchingShelf(height: PlayerCWLayout.shelfHeight * fullHeight, onPick: onPick)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        HStack(alignment: .bottom) {
                            titleBlock
                            Spacer(minLength: 12)
                            skipButtons
                            GlassIconButton(systemImage: "ellipsis", label: "Playback Options", size: 40) { panel = .options }
                                .accessibilityIdentifier("player.options")
                        }
                        .transition(.opacity)
                        Group {
                            if pc.isLive { LiveProgramLine() } else { PlayerScrubber(onInteraction: onInteraction) }
                        }
                        .transition(.opacity)
                    }
                    chips.matchedGeometryEffect(id: "chips", in: ns)
                }
                .padding(.horizontal, hPad)
                .padding(.bottom, 10)
            }
            topBar
                .padding(.horizontal, hPad)
                .padding(.top, 10)
            transport
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(y: trayPortrait ? PlayerCWLayout.videoCenter * fullHeight - (insets.top + area.height / 2) : 0)
                .opacity(trayLandscape ? 0 : 1)
                .allowsHitTesting(!trayLandscape)
        }
        .foregroundStyle(.white)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .opacity(trayPortrait ? 0 : 1)
            // Landscape shelf: the lower part darkens so the thumbnails read over the picture.
            LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.85), location: 0.62)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(trayLandscape ? 1 : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            GlassIconButton(systemImage: "xmark", label: "Close", action: onClose)
                .accessibilityIdentifier("player.close")
            Spacer()
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 0) {
                    if PiP.shared.available && (pc.engine == .av || pc.canPipHandoff) {
                        groupButton("pip.enter", label: "Picture in Picture") { startPiP() }
                    }
                    AirPlayButton()
                        .frame(width: 44, height: 44)
                        .accessibilityLabel(Text("AirPlay"))
                    if let r = pc.req, !pc.isLive {
                        ShareLink(item: VodMeta.cleanTitle(r.title)) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text("Share"))
                    }
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            GlassIconButton(systemImage: pc.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            label: pc.muted ? "Unmute" : "Mute") { pc.muted.toggle(); onInteraction() }
                .accessibilityIdentifier("player.mute")
        }
    }

    private func groupButton(_ sym: String, label: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: sym).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func startPiP() {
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
                    .font(.system(size: 40, weight: .bold))
                    .frame(width: 84, height: 84)
                    .contentShape(.circle)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pc.isPlaying ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("player.playPause")
            if pc.isLive && !pc.liveSeekable {
                transportButton("chevron.down", label: "Next Channel", size: 52, enabled: pc.channels.count > 1) { stepChannel(1) }
            } else {
                transportButton("goforward.10", label: "Forward 10 Seconds", size: 52) { seek(10) }
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 8)
        .environment(\.layoutDirection, .leftToRight)
        .opacity(pc.buffering && !pc.isPlaying ? 0 : 1)
    }

    private func transportButton(_ sym: String, label: LocalizedStringKey, size: CGFloat, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { action(); onInteraction() } label: {
            Image(systemName: sym).font(.system(size: size * 0.5, weight: .semibold)).frame(width: size, height: size).contentShape(.rect)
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

    /// Episode line small, show title bold with "›" (opens its details).
    private var titleBlock: some View {
        let sub = pc.req?.sub ?? ""
        return VStack(alignment: .leading, spacing: 2) {
            if pc.isLive { LiveBadgeView() }
            if !sub.isEmpty {
                Text(sub).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            Button(action: onOpenDetails) {
                HStack(spacing: 4) {
                    Text(VodMeta.cleanTitle(pc.req?.title ?? "")).font(.title3.weight(.bold)).lineLimit(1)
                    if !pc.isLive {
                        Image(systemName: "chevron.forward").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(pc.isLive)
            .accessibilityHint(pc.isLive ? Text("") : Text("Opens details"))
        }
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

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if !pc.isLive {
                    chip("Continue Watching", selected: trayOpen, id: "player.chip.cw") {
                        withAnimation(reduceMotion ? Motion.fade : Motion.playerTray) { trayOpen.toggle() }
                    }
                }
                if let q = pc.queue, q.list.count > 1 {
                    chip("Episodes", id: "player.chip.episodes") { panel = .episodes }
                }
                if pc.hasNext && !pc.showNextUp {
                    chip("Next Episode", id: "player.chip.next") { pc.learnManualNext(); pc.next() }
                }
                if pc.isLive && pc.channels.count > 1 {
                    chip("Channels", id: "player.chip.channels") { panel = .channels }
                }
                if pc.isLive && pc.liveSeekable && pc.liveBehind {
                    chip("Back to Live", id: "player.chip.live") { pc.goLive() }
                }
                chip("Info", id: "player.chip.info") { panel = .options }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func chip(_ title: LocalizedStringKey, selected: Bool = false, id: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); onInteraction() } label: {
            Text(title).font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal, 14).frame(height: 34)
                .background { if selected { Capsule().fill(.white) } }
                .glassEffect(selected ? .identity : .regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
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
