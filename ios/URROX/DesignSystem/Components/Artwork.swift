import SwiftUI
import UIKit

/// Remote artwork with a stable placeholder, downsampled to the size it is shown at
/// (ImageStore: memory + disk cache, request de-duplication, cancellation with the view).
struct Artwork: View {
    let url: String
    /// Points the image is displayed at (longest side) — used for downsampling.
    var displayWidth: CGFloat
    var contentMode: ContentMode = .fill
    /// Shows the title in the placeholder while/if the image is missing.
    var fallbackTitle: String? = nil
    /// false for logos / transparent art drawn over other content.
    var showsPlaceholder = true

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false

    private var px: CGFloat { (max(displayWidth, 40) * scale / 120).rounded(.up) * 120 }
    private var key: String { ImageStore.url(url).map { "\($0.absoluteString)#\(Int(px))" } ?? "" }

    var body: some View {
        Rectangle()
            .fill(showsPlaceholder ? Palette.placeholder : Color.clear)
            .overlay {
                if let img = image ?? ImageStore.shared.cached(key) {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                } else if let t = fallbackTitle, failed || url.isEmpty {
                    Text(t)
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
            }
            .clipped()
            .task(id: key) {
                if ImageStore.shared.cached(key) != nil { return }
                guard let u = ImageStore.url(url) else { failed = true; return }
                let img = await ImageStore.shared.load(u, px: px)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.22)) { image = img; failed = img == nil }
            }
            .accessibilityHidden(true)
    }
}
