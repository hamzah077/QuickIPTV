import SwiftUI
import UIKit

final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()
    private let mem = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        mem.totalCostLimit = 120 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 20 * 1024 * 1024, diskCapacity: 400 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad          // مرة وحدة من النت، بعدها من الجهاز
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: cfg)
    }

    func cached(_ key: String) -> UIImage? { mem.object(forKey: key as NSString) }

    func load(_ url: URL, px: CGFloat) async -> UIImage? {
        let key = "\(url.absoluteString)#\(Int(px))"
        if let i = cached(key) { return i }
        let t: Task<UIImage?, Never> = lock.withLock {
            if let t = inflight[key] { return t }
            let t = Task<UIImage?, Never>.detached(priority: .utility) { [session] in
            guard let (data, _) = try? await session.data(from: url), let img = UIImage(data: data) else { return nil }
            // نصغرها لمقاس الخانة بس (صور البوسترات أحيانا ٢٠٠٠ بكسل)
            let scale = px / max(img.size.width, img.size.height)
            let out = scale < 1 ? (await img.byPreparingThumbnail(ofSize: CGSize(width: img.size.width * scale, height: img.size.height * scale)) ?? img)
                                : (await img.byPreparingForDisplay() ?? img)
            return out
        }
            inflight[key] = t
            return t
        }
        let img = await t.value
        lock.withLock { inflight[key] = nil }
        if let img { mem.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }
}

struct CachedImage: View {
    /// روابط صور السيرفر أحيانا فيها مسافات أو حروف عربية أو فراغ بالآخر = URL(string:) يرجع nil والصورة ما تطلع
    /// صور الواجهة الكبيرة (فوق الصفحات): TMDB يرسل مقاس صغير (w185/w500…) — نطلب الأصلي بأعلى جودة.
    /// غير TMDB: نفس الرابط (جودته من السيرفر)
    static func hiRes(_ raw: String) -> String {
        guard raw.contains("image.tmdb.org/t/p/"),
              let r = raw.range(of: #"/t/p/[^/]+/"#, options: .regularExpression) else { return raw }
        return raw.replacingCharacters(in: r, with: "/t/p/original/")
    }

    static func imageURL(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let u = URL(string: t), u.scheme != nil, u.host != nil { return u }
        if let e = t.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlQueryAllowed)),
           let u = URL(string: e), u.scheme != nil, u.host != nil { return u }
        return nil
    }

    let url: String
    let size: CGSize
    var contentMode: ContentMode = .fill
    var placeholder = true
    var align: Alignment = .center
    @Environment(\.displayScale) private var scale
    @State private var img: UIImage?
    @State private var imgKey = ""                      // الخلايا تنعاد تستخدم: لازم نعرف الصورة لأي رابط

    private var px: CGFloat {
        let v = max(size.width, size.height) * scale * (contentMode == .fill ? 1.6 : 1)
        return v.isFinite ? min(max(v, 0), 8000) : 0          // مقاس غريب (لا نهائي) كان يطيح Int(px)
    }
    private var key: String { "\(url)#\(Int(px))" }

    var body: some View {
        ZStack {
            if let img = (imgKey == key ? img : nil) ?? ImageStore.shared.cached(key) {
                Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
                    .frame(width: size.width, height: size.height, alignment: align)
            } else if placeholder {
                Color.gray.opacity(0.18)
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: key) {
            if imgKey != key { img = nil; imgKey = key }
            guard size.width > 1, ImageStore.shared.cached(key) == nil, let u = Self.imageURL(url) else { return }
            let k = key
            let loaded = await ImageStore.shared.load(u, px: px)
            if !Task.isCancelled, k == imgKey { withAnimation(.easeOut(duration: 0.15)) { img = loaded } }
        }
    }
}


