import SwiftUI

/// Sequential list refresh (Live TV → Movies → Series) with per-stage progress.
/// Full screen after first sign-in; a sheet when started from Settings (can be hidden, keeps running).
struct LibraryRefreshView: View {
    @Environment(AppModel.self) private var model
    var fullScreen: Bool

    var body: some View {
        VStack(spacing: 0) {
            if fullScreen { Spacer() }
            VStack(spacing: 8) {
                Text(model.updating ? LocalizedStringKey("Preparing your library") : LocalizedStringKey("Ready"))
                    .font(fullScreen ? .title.weight(.bold) : .title3.weight(.bold))
                    .contentTransition(.opacity)
                Text("\(model.updTotal)%")
                    .font(.system(size: fullScreen ? 56 : 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(model.updTotal)))
                    .animation(.snappy, value: model.updTotal)
                    .foregroundStyle(Palette.brand)
            }
            .padding(.bottom, 28)

            VStack(spacing: 18) {
                ForEach(model.updSteps) { s in RefreshStepRow(step: s) }
            }
            .padding(20)
            .background(Palette.surface, in: .rect(cornerRadius: 22, style: .continuous))
            .frame(maxWidth: 520)

            if fullScreen {
                Spacer()
                Button("Skip — continue in background") { model.updFull = false }
                    .accessibilityIdentifier("refresh.skip")
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.glass)
                    .padding(.bottom, 24)
            } else {
                Button("Hide") { model.updPopup = false }
                    .buttonStyle(.glass)
                    .padding(.top, 20)
                Text("The update keeps running if you hide this.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, fullScreen ? 0 : 28)
        .frame(maxWidth: .infinity, maxHeight: fullScreen ? .infinity : nil)
        .background(fullScreen ? Palette.canvas : Color.clear)
    }
}

private struct RefreshStepRow: View {
    let step: AppModel.UpdStep

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(tint.opacity(0.18)).frame(width: 36, height: 36)
                switch step.state {
                case 1: ProgressView().controlSize(.small)
                case 2: Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(tint)
                case 3: Image(systemName: "exclamationmark").font(.footnote.weight(.bold)).foregroundStyle(tint)
                default: Circle().fill(.secondary.opacity(0.5)).frame(width: 6, height: 6)
                }
            }
            .animation(Motion.snappy, value: step.state)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(step.title).font(.body.weight(.semibold))
                    Spacer()
                    Text(detail).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressCapsule(value: step.state >= 2 ? 1 : step.frac, height: 4, track: .secondary.opacity(0.2), fill: tint)
                    .animation(.smooth, value: step.frac)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch step.state { case 2: Palette.success; case 3: Palette.live; default: Palette.brand }
    }
    private var detail: String {
        switch step.state {
        case 2: return "\(step.count.formatted()) \(step.unit)"
        case 3: return String(localized: "Failed")
        case 1: return step.bytes > 0 ? ByteCountFormatter.string(fromByteCount: step.bytes, countStyle: .file) : String(localized: "Waiting for server…")
        default: return String(localized: "Waiting")
        }
    }
}
