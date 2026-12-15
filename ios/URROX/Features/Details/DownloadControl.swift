import SwiftUI

/// Download state for one movie/episode: start → progress ring (pause) → paused (resume) → done (delete) / failed (retry).
struct DownloadControl: View {
    let key: String
    let request: () -> PlayRequest?
    var size: CGFloat = 44
    @State private var confirmDelete = false
    private let downloads = Downloads.shared

    var body: some View {
        let item = downloads.item(key)
        Button {
            switch item?.status {
            case nil: if let r = request() { downloads.start(r) }
            case "running": downloads.pause(key)
            case "paused", "failed": downloads.resume(key)
            default: confirmDelete = true
            }
        } label: {
            ZStack {
                switch item?.status {
                case "running":
                    Circle().stroke(.secondary.opacity(0.3), lineWidth: 2.5)
                    Circle().trim(from: 0, to: item?.sizeUnknown == true ? 0.25 : max(0.02, item?.frac ?? 0))
                        .stroke(Palette.brand, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.smooth, value: item?.frac)
                    Image(systemName: "pause.fill").font(.system(size: size * 0.26, weight: .bold))
                case "paused": Image(systemName: "arrow.down.circle.dotted")
                case "failed": Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(Palette.warning)
                case "done": Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success)
                default: Image(systemName: "arrow.down.circle")
                }
            }
            .font(.system(size: size * 0.4, weight: .semibold))
            .frame(width: size * 0.62, height: size * 0.62)
            .frame(width: size, height: size)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(Text(label(item?.status)))
        .accessibilityIdentifier("download")
        .accessibilityValue(item?.status == "running" ? Text(item?.progressText ?? "") : Text(item?.error ?? ""))
        .confirmationDialog("Delete Download", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Download", role: .destructive) { downloads.remove(key) }
        } message: {
            Text("The file is removed from this device. You can download it again later.")
        }
    }

    private func label(_ s: String?) -> LocalizedStringKey {
        switch s {
        case "running": "Pause Download"
        case "paused": "Resume Download"
        case "failed": "Retry Download"
        case "done": "Downloaded"
        default: "Download"
        }
    }
}
