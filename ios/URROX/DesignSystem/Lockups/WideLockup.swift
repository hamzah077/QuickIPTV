import SwiftUI

/// 16:9 card: Continue Watching, episodes, wide promos. Title + detail line below.
struct WideLockup: View {
    let image: String
    let title: String
    var subtitle: String? = nil
    var progress: Double? = nil
    var width: CGFloat
    var badge: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Artwork(url: image, displayWidth: width, fallbackTitle: title)
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    if progress != nil {
                        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let progress {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(.white)
                            ProgressCapsule(value: progress, height: 4)
                        }
                        .padding(10)
                    }
                }
                .overlay(alignment: .topLeading) { if let badge { Badge(text: badge, tint: .black.opacity(0.55)).padding(8) } }
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
