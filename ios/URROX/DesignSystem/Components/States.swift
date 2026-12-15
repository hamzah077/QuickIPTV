import SwiftUI

/// Skeleton shelf shown while a library loads for the first time — keeps the layout stable.
struct SkeletonShelf: View {
    var wide = false
    @Environment(\.metrics) private var m
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let w = wide ? m.wideWidth : m.posterWidth
        let h = wide ? w * 9 / 16 : w * 1.5
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 6).fill(Palette.placeholder).frame(width: 160, height: 18)
                .padding(.horizontal, m.margin)
            HStack(spacing: m.shelfSpacing) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.placeholder).frame(width: w, height: h)
                }
            }
            .padding(.horizontal, m.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .opacity(pulse ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Loading"))
    }
}

/// Inline, non-blocking error banner (cached content stays visible underneath).
struct InlineErrorBanner: View {
    let message: String
    var retry: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.title3).foregroundStyle(Palette.warning)
            Text(message).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if let retry { Button("Retry", action: retry).buttonStyle(.glass) }
        }
        .padding(14)
        .background(Palette.surface, in: .rect(cornerRadius: 16, style: .continuous))
    }
}
