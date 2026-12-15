import SwiftUI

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
