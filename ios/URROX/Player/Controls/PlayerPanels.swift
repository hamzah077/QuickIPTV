import SwiftUI
import AVFoundation

/// Trailing glass panels inside the player: episodes of the current series, channels of the current list.
struct PlayerPanelHost: View {
    @Binding var panel: PlayerPanel?
    @Environment(\.verticalSizeClass) private var vsize

    var body: some View {
        ZStack(alignment: .trailing) {
            if panel != nil {
                Color.black.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { panel = nil }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                Group {
                    switch panel {
                    case .episodes: EpisodesPanel(close: { panel = nil })
                    case .channels: ChannelsPanel(close: { panel = nil })
                    case .options: OptionsPanel(close: { panel = nil })
                    case nil: EmptyView()
                    }
                }
                .frame(maxWidth: 380)
                .frame(maxHeight: .infinity)
                .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
                .padding(.vertical, vsize == .compact ? 8 : 60)
                .padding(.trailing, 12)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { panel = nil }
            }
        }
    }
}

private struct PanelHeader: View {
    let title: String
    var close: () -> Void
    var body: some View {
        HStack {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            GlassIconButton(systemImage: "xmark", label: "Close", size: 36, action: close)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }
}

private struct EpisodesPanel: View {
    var close: () -> Void
    @Environment(PlayerController.self) private var pc
    @Environment(AppModel.self) private var model

    var body: some View {
        let list = pc.queue?.list ?? []
        let current = pc.req?.key
        VStack(spacing: 0) {
            PanelHeader(title: pc.queue?.name ?? String(localized: "Episodes"), close: close)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4, pinnedViews: .sectionHeaders) {
                        ForEach(Dictionary(grouping: list, by: \.season).keys.sorted(), id: \.self) { s in
                            Section {
                                ForEach(list.filter { $0.season == s }) { e in
                                    let on = "ep:\(e.id)" == current
                                    let h = model.history.first { $0.key == "ep:\(e.id)" }
                                    Button {
                                        if let i = list.firstIndex(of: e) { pc.playEpisode(at: i) }
                                        close()
                                    } label: {
                                        HStack(spacing: 12) {
                                            Text("\(e.num)").font(.headline.monospacedDigit()).frame(width: 30)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(e.title.isEmpty ? String(localized: "Episode \(e.num)") : e.title)
                                                    .font(.subheadline.weight(on ? .bold : .regular)).lineLimit(1)
                                                if let h, h.dur > 0, h.pos > 30 {
                                                    ProgressCapsule(value: h.finished ? 1 : h.progressFraction, height: 3).frame(width: 120)
                                                }
                                            }
                                            Spacer()
                                            if on { Image(systemName: "speaker.wave.2.fill").font(.footnote).accessibilityLabel(Text("Now Playing")) }
                                        }
                                        .padding(.horizontal, 12).padding(.vertical, 10)
                                        .background(on ? Color.white.opacity(0.14) : .clear, in: .rect(cornerRadius: 12))
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .id(e.id)
                                }
                            } header: {
                                Text("Season \(s)").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 12)
                }
                .onAppear { if let k = current { proxy.scrollTo(String(k.dropFirst(3)), anchor: .center) } }
            }
        }
        .foregroundStyle(.white)
    }
}

private struct ChannelsPanel: View {
    var close: () -> Void
    @Environment(PlayerController.self) private var pc

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: String(localized: "Channels · \(pc.channels.count)"), close: close)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(pc.channels) { ch in
                            let on = pc.req?.key == "live:\(ch.id)"
                            Button { pc.playChannel(ch) } label: {
                                HStack(spacing: 12) {
                                    Artwork(url: ch.icon, displayWidth: 56, contentMode: .fit, fallbackTitle: String(ch.name.prefix(2)))
                                        .frame(width: 56, height: 36)
                                        .background(.white.opacity(0.9), in: .rect(cornerRadius: 7))
                                        .clipShape(.rect(cornerRadius: 7))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ch.num > 0 ? "\(ch.num). \(ch.displayName)" : ch.displayName).font(.subheadline.weight(on ? .bold : .regular)).lineLimit(1)
                                        if let now = LiveNowNext(ch).now {
                                            Text(now.title).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if on { Image(systemName: "speaker.wave.2.fill").font(.footnote).accessibilityLabel(Text("Now Playing")) }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(on ? Color.white.opacity(0.14) : .clear, in: .rect(cornerRadius: 12))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .id(ch.id)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 12)
                }
                .onAppear { if let k = pc.req?.key { proxy.scrollTo(String(k.dropFirst(5)), anchor: .center) } }
            }
        }
        .foregroundStyle(.white)
    }
}

/// Audio, subtitles, speed, fill, mute, rotate, share — chips like the AVKit/Apple TV options card.
private struct OptionsPanel: View {
    var close: () -> Void
    @Environment(PlayerController.self) private var pc
    @Environment(\.verticalSizeClass) private var vsize
    @State private var audioPick = ""
    @State private var subPick = "off"
    @State private var muted = false
    @State private var savedVolume: Float = 0.5

    var body: some View {
        let audio = pc.tracks(audio: true), subs = pc.tracks(audio: false)
        VStack(spacing: 0) {
            PanelHeader(title: String(localized: "Playback Options"), close: close)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if audio.count > 1 {
                        group("Audio", audio.map { t in Chip(id: "a" + t.id, title: t.name, on: (audioPick.isEmpty ? audio.first?.id : audioPick) == t.id) {
                            audioPick = t.id; pc.selectTrack(t, audio: true) } })
                    }
                    if !subs.isEmpty {
                        group("Subtitles", [Chip(id: "off", title: String(localized: "Off"), on: subPick == "off") { subPick = "off"; pc.selectTrack(nil, audio: false) }]
                              + subs.map { t in Chip(id: "s" + t.id, title: t.name, on: subPick == t.id) { subPick = t.id; pc.selectTrack(t, audio: false) } })
                    }
                    if audio.count < 2 && subs.isEmpty {
                        Text("No other audio or subtitle tracks").font(.footnote).foregroundStyle(.white.opacity(0.6))
                    }
                    if !pc.isLive {
                        group("Playback Speed", [Float(0.5), 0.75, 1, 1.25, 1.5, 2].map { r in
                            Chip(id: "r\(r)", title: r == 1 ? String(localized: "Normal") : "\(r.formatted())×", on: pc.rate == r) { pc.setRate(r) } })
                    }
                    VStack(spacing: 2) {
                        Toggle(isOn: Binding(get: { pc.fillsScreen }, set: { pc.fillsScreen = $0 })) { Label("Fill Screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                        Toggle(isOn: Binding(get: { muted }, set: { setMuted($0) })) { Label("Mute", systemImage: "speaker.slash") }
                    }
                    .tint(Palette.brand)
                    HStack(spacing: 10) {
                        if UIDevice.current.userInterfaceIdiom == .phone {
                            Button { rotate(); close() } label: { Label("Rotate", systemImage: "rectangle.landscape.rotate") }
                                .buttonStyle(.glass)
                        }
                        if let r = pc.req, !pc.isLive {
                            ShareLink(item: VodMeta.cleanTitle(r.title)) { Label("Share", systemImage: "square.and.arrow.up") }
                                .buttonStyle(.glass)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
        .foregroundStyle(.white)
    }

    private struct Chip: Identifiable { let id: String; let title: String; let on: Bool; let action: () -> Void }

    private func group(_ title: LocalizedStringKey, _ chips: [Chip]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(chips) { c in
                        Button(action: c.action) {
                            Text(verbatim: c.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                .foregroundStyle(c.on ? Color.black : Color.white)
                                .padding(.horizontal, 14).frame(height: 36)
                                .background(c.on ? Color.white : Color.white.opacity(0.16), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: c.title))
                        .accessibilityAddTraits(c.on ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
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
}
