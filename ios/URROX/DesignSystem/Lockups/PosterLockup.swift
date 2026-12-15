import SwiftUI

/// 2:3 poster with title (and optional meta) underneath. Purely visual — the caller wraps it in a link/button.
struct PosterLockup: View {
    let vod: Vod
    var width: CGFloat
    var showsTitle = true
    var progress: Double? = nil
    @Environment(AppModel.self) private var model

    private var radius: CGFloat { min(16, max(10, width * 0.1)) }
    private var favKey: String { (vod.isSeries ? "series:" : "movie:") + vod.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Artwork(url: TMDB.cachedPoster(vod) ?? vod.icon, displayWidth: width, fallbackTitle: vod.name)
                .frame(width: width, height: width * 1.5)
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0 {
                        ProgressCapsule(value: progress, height: 3).padding(.horizontal, 8).padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if model.isFav(favKey) {
                        Image(systemName: "heart.fill")
                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(5).background(.black.opacity(0.45), in: .circle)
                            .padding(6)
                            .accessibilityLabel(Text("Favorite"))
                    }
                }
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            if showsTitle {
                VStack(alignment: .leading, spacing: 1) {
                    Text(VodMeta.cleanTitle(vod.name)).font(TypeScale.lockupTitle).lineLimit(1)
                    if let meta = VodMeta.short(vod) {
                        Text(meta).font(TypeScale.lockupMeta).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(VodMeta.cleanTitle(vod.name)))
        .accessibilityValue(Text(VodMeta.short(vod) ?? ""))
    }
}

/// Title / year / genre helpers shared by lockups and detail pages (only data the server really sends).
enum VodMeta {
    /// "Inception (2010)" → "Inception"; also strips common "EN - " style prefixes.
    static func cleanTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if let r = s.range(of: #"\s*[\(\[]\d{4}[\)\]]\s*$"#, options: .regularExpression) { s.removeSubrange(r) }
        if let r = s.range(of: #"^[A-Z]{2,3}\s*[-|:]\s+"#, options: .regularExpression) { s.removeSubrange(r) }
        return s.isEmpty ? raw : s
    }
    static func year(_ raw: String) -> String? {
        guard let r = raw.range(of: #"(19|20)\d{2}"#, options: .regularExpression) else { return nil }
        return String(raw[r])
    }
    static func rating(_ vod: Vod) -> String? {
        guard let d = Double(vod.rating), d > 0 else { return nil }
        return String(format: "%.1f", d > 10 ? d / 10 : d)
    }
    static func short(_ vod: Vod) -> String? {
        let parts = [year(vod.name), vod.genre?.components(separatedBy: CharacterSet(charactersIn: ",/")).first?.trimmingCharacters(in: .whitespaces)]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
