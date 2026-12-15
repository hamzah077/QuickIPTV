import SwiftUI

/// Live channel card: logo on a soft surface, LIVE badge, name, current program and its progress.
struct ChannelLockup: View {
    let channel: Channel
    var width: CGFloat
    var showsProgram = true

    var body: some View {
        let nn = showsProgram ? LiveNowNext(channel) : nil
        VStack(alignment: .leading, spacing: 7) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.surface)
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    Artwork(url: channel.icon, displayWidth: width * 0.6, contentMode: .fit, fallbackTitle: channel.name)
                        .background(Palette.surface)
                        .padding(width * 0.14)
                }
                .overlay(alignment: .topLeading) { LiveBadgeView().padding(8) }
                .overlay(alignment: .bottom) {
                    if let now = nn?.now {
                        ProgressCapsule(value: now.progress, height: 3, track: .primary.opacity(0.15), fill: Palette.live)
                            .padding(.horizontal, 10).padding(.bottom, 8)
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
            VStack(alignment: .leading, spacing: 1) {
                Text(channel.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let now = nn?.now {
                    Text(now.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

extension EpgItem {
    var progress: Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(max(Date().timeIntervalSince(start) / total, 0), 1)
    }
}
