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

    enum DragKind { case volume, brightness, dismiss }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(active: true)
                .ignoresSafeArea()
                .scaleEffect(1 - min(dismissY, 400) / 1600)
                .offset(y: dismissY)
                .accessibilityHidden(true)

            gestureLayer

            if seekSide != 0 { SeekRipple(side: seekSide, seconds: seekAccum).allowsHitTesting(false) }

            if pc.buffering && !pc.isPlaying && pc.failed == nil {
                ProgressView().controlSize(.large).tint(.white)
                    .accessibilityLabel(Text("Loading"))
            }

            if chrome && pc.failed == nil {
                PlayerChrome(panel: $panel, onClose: close, onInteraction: scheduleHide)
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
        .statusBarHidden(!chrome)
        .persistentSystemOverlays(chrome ? .automatic : .hidden)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: chrome)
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
        withAnimation { chrome.toggle() }
        if chrome { scheduleHide() }
    }

    private func doubleTap(at x: CGFloat) {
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
            guard !Task.isCancelled, pc.isPlaying, panel == nil, !UIAccessibility.isVoiceOverRunning else { return }
            withAnimation { chrome = false }
        }
    }

    private func close() {
        withAnimation(.smooth(duration: 0.3)) {
            pc.stop()
        }
        dismissY = 0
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
