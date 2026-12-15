import SwiftUI
import UIKit

/// يحمل الصورة مرة وحدة، يصغرها لمقاس الخانة (أخف على الذاكرة والتمرير)، ويحفظها بالذاكرة وبالجهاز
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
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in self?.purgeMemory() }
    }

    /// عنوان صورة صالح من نص الخادم (مع ترميز المسافات والحروف العربية)
    static func url(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let u = URL(string: t), u.scheme != nil, u.host != nil { return u }
        if let e = t.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlQueryAllowed)),
           let u = URL(string: e), u.scheme != nil, u.host != nil { return u }
        return nil
    }

    /// ضغط الذاكرة: نفرّغ الصور المفكوكة (الملفات تبقى بكاش الجهاز)
    func purgeMemory() { mem.removeAllObjects() }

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
