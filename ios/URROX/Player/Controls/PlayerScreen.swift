import SwiftUI
import AVFoundation

// 0.5s: black, the picture, nothing else. A tap brings glass controls; they fade away on their own.
// User: watching in bed or on the couch, phone sideways — controls must be reachable with a thumb, gestures forgiving.

/// The full-screen player shown above the whole app (no floating mini-player; native PiP instead).
struct PlayerScreen: View {
    @Environment(PlayerController.self) private var pc
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chrome = true
    @State private var hideTask: Task<Void, Never>?
    @State private var panel: PlayerPanel?
    // double-tap seek
    @State private var seekSide = 0
    @State private var seekAccum = 0
    @State private var seekReset: Task<Void, Never>?
    // drags
    @State private var drag: DragKind?
    @State private var dragBase: CGFloat = 0
    @State private var dismissY: CGFloat = 0
    @State private var hud: (volume: Bool, value: CGFloat)?
    @State private var hudTask: Task<Void, Never>?
    @State private var savedBrightness: CGFloat?
    @State private var size: CGSize = .zero
    @State private var full: CGSize = .zero
    // Continue Watching tray (same player, picture moves up)
    @State private var trayOpen = false
    @State private var fillBeforeTray = false
    @Environment(AppModel.self) private var model

    private var trayPortrait: Bool { trayOpen && full.height > full.width }

    enum DragKind { case volume, brightness, dismiss }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { full = $0 }
            // One surface for every state: the tray only translates it, so the picture never reloads or flashes.
            VideoSurface(active: true)
                .ignoresSafeArea()
                .offset(y: trayPortrait ? (PlayerCWLayout.videoCenter - 0.5) * full.height : 0)
                .scaleEffect(1 - min(dismissY, 400) / 1600)
                .offset(y: dismissY)
                .accessibilityHidden(true)

            gestureLayer

            if seekSide != 0 { SeekRipple(side: seekSide, seconds: seekAccum).allowsHitTesting(false) }

            if pc.buffering && !pc.isPlaying && pc.failed == nil {
                ProgressView().controlSize(.large).tint(.white)
                    .accessibilityLabel(Text("Loading"))
            }

            if (chrome || trayOpen) && pc.failed == nil {
                PlayerChrome(panel: $panel, trayOpen: $trayOpen, onClose: close, onInteraction: scheduleHide,
                             onPick: pickFromTray, onDetails: detailsFromTray, onOpenDetails: openCurrentDetails)
                    .transition(.opacity)
            }

            if let f = pc.failed { PlaybackErrorView(message: f, onRetry: { pc.retry() }, onClose: close) }

            if let hud { LevelHUD(volume: hud.volume, value: hud.value).transition(.opacity) }

            PlayerPanelHost(panel: $panel)

            VolumeHost().frame(width: 1, height: 1).opacity(0.01).accessibilityHidden(true)
            #if DEBUG
            PlayerStateProbe().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            #endif
        }
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .statusBarHidden(!(chrome || trayOpen))
        .persistentSystemOverlays(chrome || trayOpen ? .automatic : .hidden)
        .animation(reduceMotion ? nil : Motion.chrome, value: chrome)
        .animation(reduceMotion ? Motion.fade : Motion.playerTray, value: trayOpen)
        .onChange(of: trayOpen) { _, open in
            // The list needs the whole picture visible above it: fit while open, restore after.
            if open { fillBeforeTray = pc.fillsScreen; if pc.fillsScreen { pc.fillsScreen = false } }
            else { if fillBeforeTray { pc.fillsScreen = true }; scheduleHide() }
        }
        .onChange(of: pc.req?.key) { _, k in if k == nil { trayOpen = false } }
        .animation(.smooth(duration: 0.3), value: panel)
        .onAppear {
            Orientation.unlock()
            savedBrightness = Self.screen?.brightness
            scheduleHide()
        }
        .onDisappear {
            if let b = savedBrightness { Self.screen?.brightness = b }
            if UIDevice.current.userInterfaceIdiom == .phone, Self.windowScene?.interfaceOrientation.isLandscape == true {
                Orientation.set(.portrait); Orientation.unlockWhenPortrait()
            }
        }
        .onChange(of: pc.isPlaying) { _, playing in if playing { scheduleHide() } else { withAnimation { chrome = true } } }
        .accessibilityAction(.escape) { close() }
        .accessibilityAction(.magicTap) { pc.togglePlay() }
    }

    // MARK: Gestures

    private var gestureLayer: some View {
        Color.clear
            .contentShape(.rect)
            .ignoresSafeArea()
            .gesture(
                SpatialTapGesture(count: 2).onEnded { v in doubleTap(at: v.location.x) }
                    .exclusively(before: TapGesture().onEnded { toggleChrome() })
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 14)
                    .onChanged(dragChanged)
                    .onEnded(dragEnded)
            )
            .simultaneousGesture(
                MagnifyGesture().onEnded { v in
                    let fill = v.magnification > 1
                    if fill != pc.fillsScreen { pc.fillsScreen = fill }
                }
            )
            .environment(\.layoutDirection, .leftToRight)
    }

    private func toggleChrome() {
        if trayOpen { withAnimation(reduceMotion ? Motion.fade : Motion.playerTray) { trayOpen = false }; return }
        withAnimation { chrome.toggle() }
        if chrome { scheduleHide() }
    }

    private func doubleTap(at x: CGFloat) {
        if trayOpen { return }
        // Live: double tap shows / hides the controls (seeking is on the buttons), same as before.
        if pc.isLive { toggleChrome(); return }
        let side = x < size.width / 2 ? -1 : 1
        if side != seekSide { seekAccum = 0 }
        seekSide = side
        seekAccum += 10
        let from = pc.position
        pc.seek(by: Double(side * 10))
        pc.learnFromSeek(from: from, to: pc.position)
        seekReset?.cancel()
        seekReset = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { seekSide = 0; seekAccum = 0 }
        }
    }

    private func dragChanged(_ v: DragGesture.Value) {
        if trayOpen { return }
        if drag == nil {
            let vertical = abs(v.translation.height) > abs(v.translation.width)
            guard vertical else { return }
            let x = v.startLocation.x
            if x < size.width * 0.22 {
                drag = .brightness; dragBase = Self.screen?.brightness ?? 0.5
            } else if x > size.width * 0.78 {
                drag = .volume; dragBase = CGFloat(AVAudioSession.sharedInstance().outputVolume)
            } else if v.translation.height > 0 {
                drag = .dismiss
            } else { return }
        }
        switch drag {
        case .volume, .brightness:
            let value = min(1, max(0, dragBase - v.translation.height / max(size.height * 0.6, 200)))
            if drag == .volume { SystemVolume.shared.set(Float(value)) } else { Self.screen?.brightness = value }
            hudTask?.cancel()
            hud = (drag == .volume, value)
        case .dismiss:
            dismissY = max(0, v.translation.height)
        case nil: break
        }
    }

    private func dragEnded(_ v: DragGesture.Value) {
        defer { drag = nil }
        switch drag {
        case .dismiss:
            if v.translation.height > 140 || v.predictedEndTranslation.height > 380 { close() }
            else { withAnimation(.smooth(duration: 0.3)) { dismissY = 0 } }
        case .volume, .brightness:
            hudTask = Task {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { hud = nil }
            }
        case nil: break
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled, pc.isPlaying, panel == nil, !trayOpen, !UIAccessibility.isVoiceOverRunning else { return }
            withAnimation { chrome = false }
        }
    }

    private func close() {
        trayOpen = false
        withAnimation(reduceMotion ? Motion.fade : Motion.playerDismiss) {
            pc.stop()
        }
        dismissY = 0
    }

    // MARK: Continue Watching

    /// Another title in the same player: the tray folds back while the new item loads (no restart of the surface).
    private func pickFromTray(_ h: HistoryItem) {
        withAnimation(reduceMotion ? Motion.fade : Motion.playerTray) { trayOpen = false }
        PlaybackLauncher.resume(h)
    }

    private func detailsFromTray(_ h: HistoryItem) {
        close()
        AppRouter.shared.push(.vod(PlaybackLauncher.vod(for: h)))
    }

    /// Title "›": the details of what's playing (closes the player, like the reference).
    private func openCurrentDetails() {
        guard let r = pc.req, !pc.isLive else { return }
        let vod: Vod?
        if !r.seriesId.isEmpty { vod = model.seriesList.first { $0.id == r.seriesId } }
        else if r.key.hasPrefix("movie:") { let id = String(r.key.dropFirst(6)); vod = model.movies.first { $0.id == id } }
        else { vod = nil }
        guard let v = vod else { return }
        close()
        AppRouter.shared.push(.vod(v))
    }

    static var windowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
    }
    static var screen: UIScreen? { windowScene?.screen }
}

/// "‹‹ 20 seconds" ripple on the tapped side.
private struct SeekRipple: View {
    let side: Int
    let seconds: Int
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                if side > 0 { Spacer() }
                VStack(spacing: 6) {
                    Image(systemName: side > 0 ? "goforward" : "gobackward").font(.title2.weight(.semibold))
                    Text("\(seconds) seconds").font(.caption.weight(.bold)).monospacedDigit()
                }
                .foregroundStyle(.white)
                .frame(width: g.size.width * 0.36, height: g.size.height)
                .background(.white.opacity(0.12), in: UnevenRoundedRectangle(
                    topLeadingRadius: side > 0 ? g.size.height : 0, bottomLeadingRadius: side > 0 ? g.size.height : 0,
                    bottomTrailingRadius: side > 0 ? 0 : g.size.height, topTrailingRadius: side > 0 ? 0 : g.size.height))
                if side < 0 { Spacer() }
            }
        }
        .ignoresSafeArea()
        .environment(\.layoutDirection, .leftToRight)
        .sensoryFeedback(.impact(weight: .light), trigger: seconds)
        .accessibilityHidden(true)
    }
}

/// Volume / brightness level while dragging on the screen edges.
private struct LevelHUD: View {
    let volume: Bool
    let value: CGFloat
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: volume ? (value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill") : "sun.max.fill")
                .font(.body.weight(.semibold))
                .frame(width: 24)
            ProgressCapsule(value: Double(value), height: 6)
                .frame(width: 140)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 14)
        .glassEffect(.regular, in: .capsule)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 24)
        .accessibilityElement()
        .accessibilityLabel(volume ? Text("Volume") : Text("Brightness"))
        .accessibilityValue(Text(Double(value), format: .percent.precision(.fractionLength(0))))
    }
}

private struct PlaybackErrorView: View {
    let message: String
    var onRetry: () -> Void
    var onClose: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(Palette.warning)
            Text("Can't play this right now").font(.title3.weight(.bold))
            Text(message).font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Close", action: onClose).buttonStyle(.glass)
                Button("Retry", action: onRetry).buttonStyle(.glassProminent).tint(Palette.brand)
            }
            .controlSize(.large)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(maxWidth: 420)
    }
}
