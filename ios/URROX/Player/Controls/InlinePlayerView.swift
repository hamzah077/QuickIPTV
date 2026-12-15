import SwiftUI

/// iPad (wide layouts): the video plays inside the detail page header, with compact glass controls and a
/// button to go full screen. Leaving the page ends playback (no floating mini-player).
struct InlinePlayerView: View {
    @Environment(PlayerController.self) private var pc
    @State private var chrome = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black
            VideoSurface(active: !pc.fullscreen)
            #if DEBUG
            PlayerStateProbe().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            #endif
            if pc.buffering && !pc.isPlaying { ProgressView().tint(.white).controlSize(.large) }
            if chrome {
                VStack {
                    HStack {
                        Spacer()
                        if PiP.shared.available && (pc.engine == .av || pc.canPipHandoff) {
                            GlassIconButton(systemImage: "pip.enter", label: "Picture in Picture") { pc.pipButton() }
                        }
                        GlassIconButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "Full Screen") {
                            pc.inlineHost = false
                            pc.fullscreen = true
                        }
                        GlassIconButton(systemImage: "xmark", label: "Stop") { pc.stop() }
                    }
                    Spacer()
                    HStack(spacing: 16) {
                        Button { pc.togglePlay(); scheduleHide() } label: {
                            Image(systemName: pc.isPlaying ? "pause.fill" : "play.fill").font(.title2.weight(.bold)).frame(width: 52, height: 52)
                        }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                        .accessibilityLabel(pc.isPlaying ? Text("Pause") : Text("Play"))
                        PlayerScrubber(onInteraction: scheduleHide)
                    }
                }
                .padding(16)
                .foregroundStyle(.white)
                .transition(.opacity)
            }
            if let f = pc.failed {
                VStack(spacing: 10) {
                    Text(f).font(.subheadline).multilineTextAlignment(.center)
                    Button("Retry") { pc.retry() }.buttonStyle(.glass)
                }
                .foregroundStyle(.white).padding()
            }
        }
        .environment(\.colorScheme, .dark)
        .contentShape(.rect)
        .onTapGesture { withAnimation { chrome.toggle() }; if chrome { scheduleHide() } }
        .onAppear(perform: scheduleHide)
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, pc.isPlaying else { return }
            withAnimation { chrome = false }
        }
    }
}
