import SwiftUI
import AVKit
import MediaPlayer

private struct AVSurface: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool
    let onLayer: (AVPlayerLayer) -> Void
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Surface {
        let view = Surface(); view.playerLayer.player = player; view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        onLayer(view.playerLayer)
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}
private struct MPVSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        let video = MPVEngine.shared.view
        video.removeFromSuperview()
        video.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(video)
        NSLayoutConstraint.activate([video.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                                     video.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                                     video.topAnchor.constraint(equalTo: host.topAnchor),
                                     video.bottomAnchor.constraint(equalTo: host.bottomAnchor)])
        return host
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
private struct OutputVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsVolumeSlider = true
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct PlayerScreen: View {
    @Environment(PlaybackSession.self) private var session
    @Environment(LibraryStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chrome = true
    @State private var volumeOpen = false
    @State private var tray = false
    @State private var dragY: CGFloat = 0
    @State private var scrub: Double?
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            let height = tray ? g.size.height * (wide ? 0.60 : 0.48) : g.size.height
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                video.frame(width: g.size.width, height: height).clipped()
                surfaceGestures(width: g.size.width).frame(height: height)
                if chrome {
                    VStack(spacing: 0) {
                        topBar
                        Spacer()
                        if !wide || !tray { transport }
                        Spacer()
                        if !tray { progress }
                        actionRow
                    }
                    .padding(18).frame(height: height)
                    .background {
                        LinearGradient(colors: [.black.opacity(0.58), .clear, .clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                    }
                    .transition(.opacity)
                }
                if tray {
                    historyPanel(wide: wide)
                        .frame(width: g.size.width, height: max(0, g.size.height - height))
                        .offset(y: height)
                        .transition(.opacity)
                }
                if session.buffering { ProgressView().tint(.white).frame(height: height).allowsHitTesting(false) }
                if let failure = session.failure {
                    VStack(spacing: 12) {
                        Text(failure).multilineTextAlignment(.center)
                        if !session.closing { Button("Close") { close() }.buttonStyle(.glass) }
                    }.padding(20).background(.regularMaterial, in: .rect(cornerRadius: 20)).padding(30).frame(height: height)
                }
            }
            .offset(y: dragY)
            .scaleEffect(1 - min(dragY, 300) / 1800)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.32, bounce: 0.04), value: tray)
            .foregroundStyle(.white)
        }
        .background(.black)
        .preferredColorScheme(.dark)
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if QAConfiguration.enabled {
                Text("position=\(Int(session.position));engine=\(session.activeEngine.rawValue);id=\(session.sessionID.uuidString);tray=\(tray ? 1 : 0);failed=\(session.failure == nil ? 0 : 1);closing=\(session.closing ? 1 : 0)")
                    .font(.system(size: 8)).foregroundStyle(.white)
                    .padding(3).background(.black)
                    .accessibilityIdentifier("qa.player.status").allowsHitTesting(false)
            }
        }
        #endif
        .onAppear { scheduleHide() }
        .onDisappear { hideTask?.cancel() }
        .onChange(of: session.playing) { _, _ in scheduleHide() }
        .accessibilityAction(.escape) { close() }
    }

    @ViewBuilder private var video: some View {
        if session.activeEngine == .mpv { MPVSurface() }
        else { AVSurface(player: session.av, fill: session.fillVideo) { layer in
            session.attachPictureInPicture(to: layer)
        } }
    }
    private func surfaceGestures(width: CGFloat) -> some View {
        Color.clear.contentShape(.rect)
            .onTapGesture(count: 2, coordinateSpace: .local) { point in
                guard !tray, !volumeOpen else { return }
                session.seek(session.position + (point.x < width / 2 ? -10 : 10))
                scheduleHide()
            }
            .onTapGesture {
                if volumeOpen { withAnimation(Brand.motion) { volumeOpen = false }; scheduleHide() }
                else if tray { withAnimation(Brand.motion) { tray = false }; scheduleHide() }
                else { withAnimation(.easeInOut(duration: 0.22)) { chrome.toggle() }; scheduleHide() }
            }
            .simultaneousGesture(MagnifyGesture().onEnded { value in
                if abs(value.magnification - 1) > 0.15 { session.toggleFill() }
            })
            .gesture(DragGesture(minimumDistance: 16)
                .onChanged { value in
                    guard !tray, !volumeOpen, value.translation.height > abs(value.translation.width) else { return }
                    dragY = max(0, value.translation.height)
                }
                .onEnded { value in
                    if dragY > 140 || (dragY > 25 && value.predictedEndTranslation.height > 380) {
                        close()
                    } else {
                        withAnimation(.smooth(duration: 0.28)) { dragY = 0 }
                    }
                })
    }
    private var topBar: some View {
        ZStack(alignment: .topTrailing) {
            HStack {
                GlassAction(symbol: "xmark", label: "Close Player") { close() }.accessibilityIdentifier("player.close")
                Spacer()
                GlassAction(symbol: session.fillVideo ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", label: "Fit or Fill") { session.toggleFill() }
                if session.activeEngine == .avplayer {
                    if session.pipPossible || session.pipActive {
                        GlassAction(symbol: session.pipActive ? "pip.exit" : "pip.enter", label: "Picture in Picture") {
                            session.togglePictureInPicture(); scheduleHide()
                        }
                    }
                    RoutePicker().frame(width: 44, height: 44)
                        .glassEffect(.regular, in: .circle)
                }
                GlassAction(symbol: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: "Volume") {
                    withAnimation(Brand.motion) { volumeOpen.toggle() }
                    scheduleHide()
                }.accessibilityIdentifier("player.volume")
            }
            if volumeOpen {
                HStack(spacing: 10) {
                    Button { session.toggleMute() } label: {
                        Image(systemName: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 36, height: 44)
                    }.buttonStyle(.plain).accessibilityIdentifier("player.mute")
                    OutputVolume().frame(width: 138, height: 44)
                }
                .padding(.horizontal, 12)
                .glassEffect(.regular, in: .capsule)
                .offset(y: 56)
                .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
                .zIndex(1)
            }
        }.zIndex(2)
    }
    private var transport: some View {
        HStack(spacing: 35) {
            Button { session.seek(session.position - 10); scheduleHide() } label: { Image(systemName: "gobackward.10").font(.system(size: 31)) }.disabled(session.isLive)
            Button { session.togglePlay(); scheduleHide() } label: {
                Image(systemName: session.playing ? "pause.fill" : "play.fill").font(.system(size: 52)).frame(width: 72, height: 72)
            }
            Button { session.seek(session.position + 10); scheduleHide() } label: { Image(systemName: "goforward.10").font(.system(size: 31)) }.disabled(session.isLive)
        }.buttonStyle(.plain)
    }
    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let r = session.request {
                if !r.sub.isEmpty { Text(r.sub).font(.subheadline).foregroundStyle(.white.opacity(0.8)) }
                Text(r.title).font(.title2.bold()).lineLimit(2)
            }
            if !session.isLive && session.duration > 0 {
                Slider(value: Binding(get: { min(session.duration, scrub ?? session.position) }, set: { scrub = $0 }), in: 0...max(1, session.duration), onEditingChanged: { editing in
                    if editing { hideTask?.cancel(); scrub = session.position }
                    else { if let scrub { session.seek(scrub) }; scrub = nil; scheduleHide() }
                }).tint(.white)
                HStack {
                    Text(fmtTime(scrub ?? session.position)); Spacer()
                    Text("-" + fmtTime(max(0, session.duration - (scrub ?? session.position))))
                }.font(.caption.monospacedDigit())
            }
        }
    }
    private var actionRow: some View {
        HStack {
            Button {
                withAnimation(Brand.motion) { tray.toggle(); volumeOpen = false }
                scheduleHide()
            } label: { Text("Continue Watching").font(.subheadline.weight(.medium)) }
                .buttonStyle(.glass)
                .tint(tray ? Color.white : Color.gray)
                .accessibilityIdentifier("player.continue")
            if !session.isLive {
                Menu {
                    Menu("Audio") {
                        ForEach(session.trackChoices(audio: true)) { track in Button(track.title) { session.selectTrack(track.id, audio: true) } }
                    }
                    Menu("Subtitles") {
                        Button("Off") { session.selectTrack(nil, audio: false) }
                        ForEach(session.trackChoices(audio: false)) { track in Button(track.title) { session.selectTrack(track.id, audio: false) } }
                    }
                    ForEach([Float(0.5), 1, 1.25, 1.5, 2], id: \.self) { value in
                        Button(String(format: "%gx", value)) { session.setRate(value); scheduleHide() }
                    }
                } label: { Image(systemName: "ellipsis").padding(10) }
                    .buttonStyle(.glass)
            }
            Spacer()
        }
    }
    @ViewBuilder private func historyPanel(wide: Bool) -> some View {
        let entries = store.history.filter { !$0.finished && $0.key != session.request?.key }
        if entries.isEmpty {
            ContentUnavailableView("Continue Watching", systemImage: "play.rectangle", description: Text("Nothing to resume yet."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if wide {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(entries) { entry in
                        Button { select(entry) } label: { ResumeTile(entry: entry, width: 180) }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(entries) { entry in
                        Button { select(entry) } label: {
                            HStack(spacing: 12) {
                                CinemaArt(source: entry.artwork).frame(width: 112, height: 63).clipShape(.rect(cornerRadius: 8))
                                VStack(alignment: .leading) {
                                    Text(entry.title).font(.headline).lineLimit(2)
                                    Text(entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    ProgressView(value: entry.progress).tint(.white)
                                }
                                Spacer(minLength: 0)
                            }
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }.padding(18)
            }
        }
    }
    private func select(_ entry: ResumeEntry) {
        guard let api = store.api, let next = entry.request(using: api) else { return }
        Task { await session.replace(with: next, store: store) }
    }
    private func close() {
        hideTask?.cancel()
        Task {
            await session.stop()
            if session.request != nil { withAnimation(.smooth(duration: 0.28)) { dragY = 0 } }
        }
    }
    private func scheduleHide() {
        hideTask?.cancel()
        #if DEBUG
        if QAConfiguration.enabled { return }
        #endif
        guard session.playing, !tray, !volumeOpen, scrub == nil else { return }
        hideTask = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            withAnimation(.easeInOut(duration: 0.25)) { chrome = false }
        }
    }
}
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white; view.activeTintColor = .white
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
struct ResumeTile: View {
    let entry: ResumeEntry
    let width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CinemaArt(source: entry.artwork).frame(width: width, height: width * 9 / 16)
                .overlay(alignment: .bottom) { ProgressView(value: entry.progress).tint(.red).padding(6) }
                .clipShape(.rect(cornerRadius: 10))
            Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }.frame(width: width, alignment: .leading)
    }
}
