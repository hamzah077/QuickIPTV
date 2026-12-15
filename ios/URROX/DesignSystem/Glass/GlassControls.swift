import SwiftUI

/// Circular Liquid Glass icon button (mute, favorite, close, more…). 44pt minimum target.
struct GlassIconButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    var size: CGFloat = 44
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(Text(label))
    }
}

/// The primary call to action over artwork: a solid white capsule ("▶ Play", "Resume").
struct PrimaryPlayButton: View {
    let title: String
    var systemImage = "play.fill"
    var progress: Double? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).font(.body.weight(.bold))
                Text(title).font(.headline)
                if let progress, progress > 0 {
                    Capsule().fill(Color(uiColor: .systemBackground).opacity(0.25))
                        .frame(width: 44, height: 4)
                        .overlay(alignment: .leading) { Capsule().fill(Color(uiColor: .systemBackground)).frame(width: 44 * min(progress, 1), height: 4) }
                        .accessibilityHidden(true)
                }
            }
            // White on dark (heroes, dark mode), black on light pages — always the strongest contrast.
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 26)
            .frame(minHeight: 50)
            .frame(maxWidth: .infinity)
            .background(Color.primary, in: .capsule)
        }
        .buttonStyle(.lift)
        .sensoryFeedback(.impact(weight: .light), trigger: title)
    }
}

/// Secondary glass capsule (More Info, Trailer, Download…).
struct GlassCapsuleButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minHeight: 36)
        }
        .buttonStyle(.glass)
    }
}

/// Small capsule badge: LIVE, 4K, HD, CC, rating.
struct Badge: View {
    let text: String
    var tint: Color? = nil
    var body: some View {
        Text(text)
            .font(TypeScale.badge)
            .foregroundStyle(tint == nil ? Color.secondary : .white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background {
                if let tint { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint) }
                else { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.secondary.opacity(0.6), lineWidth: 1) }
            }
    }
}

struct LiveBadgeView: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.white).frame(width: 5, height: 5)
            Text("LIVE")
        }
        .font(TypeScale.badge)
        .foregroundStyle(.white)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(Palette.live, in: .capsule)
        .accessibilityLabel(Text("Live"))
    }
}

/// Thin playback progress capsule.
struct ProgressCapsule: View {
    let value: Double
    var height: CGFloat = 4
    var track: Color = .white.opacity(0.3)
    var fill: Color = .white
    var body: some View {
        GeometryReader { g in
            Capsule().fill(track)
                .overlay(alignment: .leading) { Capsule().fill(fill).frame(width: g.size.width * min(max(value, 0), 1)) }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(min(max(value, 0), 1), format: .percent.precision(.fractionLength(0))))
    }
}
