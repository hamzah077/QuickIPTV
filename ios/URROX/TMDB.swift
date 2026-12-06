import Foundation

/// بوسترات بجودة عالية من TMDB (قاعدة بيانات الأفلام) للأماكن الكبيرة: الإعلان بالرئيسية وصورة صفحة الفيلم/المسلسل.
/// رقم TMDB من تفاصيل السيرفر لو موجود، غير كذا بحث بالاسم (منظف) والسنة. النتيجة تنحفظ بالجهاز (طلب واحد لكل فيلم).
enum TMDB {
    private static let key = "599a510a95f29db82d61797ac9b73b16"
    private static let base = "https://api.themoviedb.org/3"
    private static let storeKey = "tmdbPosters"
    private static let lock = NSLock()
    /// "movie:123" → رابط البوستر ("" = ما لقينا)
    nonisolated(unsafe) private static var mem: [String: String] = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: String] ?? [:]

    private static func cached(_ k: String) -> String? { lock.lock(); defer { lock.unlock() }; return mem[k] }
    private static func save(_ k: String, _ v: String) {
        lock.lock()
        mem[k] = v
        if mem.count > 3000 { mem = [:] }
        let copy = mem
        lock.unlock()
        UserDefaults.standard.set(copy, forKey: storeKey)
    }

    /// رابط البوستر بأعلى جودة (أو nil لو ما لقينا) — [info] تفاصيل السيرفر (للرقم والسنة) لو موجودة
    static func poster(_ vod: Vod, info: [String: Any]? = nil) async -> String? {
        let k = (vod.isSeries ? "series:" : "movie:") + vod.id
        let kind = vod.isSeries ? "tv" : "movie"
        let tid = (info?.str("tmdb_id")).flatMap { $0.isEmpty ? nil : $0 } ?? info?.str("tmdb") ?? ""
        if let c = cached(k) {
            if !c.isEmpty { return c }
            // البحث بالاسم ما لقى — بس فيه رقم TMDB من السيرفر: نجرب فيه
            guard Int(tid) ?? 0 > 0, let o = await get("/\(kind)/\(tid)", [:]), let p = o["poster_path"] as? String, !p.isEmpty else { return nil }
            let url = "https://image.tmdb.org/t/p/original" + p
            save(k, url)
            return url
        }
        var path: String?
        // ١) رقم TMDB من السيرفر
        if Int(tid) ?? 0 > 0, let o = await get("/\(kind)/\(tid)", [:]) {
            path = o["poster_path"] as? String
        }
        // ٢) بحث بالاسم والسنة
        if path == nil {
            let (name, nameYear) = clean(vod.name)
            if !name.isEmpty {
                let rel = info?.str(vod.isSeries ? "releaseDate" : "releasedate") ?? ""
                let year = nameYear ?? (rel.count >= 4 ? String(rel.prefix(4)) : nil)
                var q = ["query": name]
                if let year { q[vod.isSeries ? "first_air_date_year" : "year"] = year }
                var hit = await get("/search/\(kind)", q)
                if ((hit?["results"] as? [Any])?.isEmpty ?? true), year != nil { hit = await get("/search/\(kind)", ["query": name]) }
                let first = (hit?["results"] as? [[String: Any]])?.first { ($0["poster_path"] as? String)?.isEmpty == false }
                path = first?["poster_path"] as? String
            }
        }
        let url = path.map { "https://image.tmdb.org/t/p/original" + $0 } ?? ""
        save(k, url)
        return url.isEmpty ? nil : url
    }

    private static func get(_ p: String, _ q: [String: String]) async -> [String: Any]? {
        var c = URLComponents(string: base + p)
        c?.queryItems = [URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "language", value: "en-US")]
            + q.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = c?.url, let res = try? await URLSession.shared.data(from: u),
              (res.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: res.0) as? [String: Any]
    }

    /// "The Runner - مترجم (2026) 4K" → ("The Runner", "2026")
    static func clean(_ raw: String) -> (String, String?) {
        var s = raw
        var year: String?
        if let r = s.range(of: #"(19|20)\d{2}"#, options: .regularExpression) { year = String(s[r]) }
        for sep in [" - ", " | ", " – ", " — "] {
            if let r = s.range(of: sep) {
                let left = String(s[..<r.lowerBound]), right = String(s[r.upperBound...])
                // الجزء اللي فيه عربي فقط (مترجم/مدبلج…) ينشال — غير كذا نخلي الأطول
                if right.range(of: #"[؀-ۿ]"#, options: .regularExpression) != nil { s = left }
                else if left.range(of: #"[؀-ۿ]"#, options: .regularExpression) != nil { s = right }
            }
        }
        s = s.replacingOccurrences(of: #"[\(\[\{][^\)\]\}]*[\)\]\}]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)\b(4k|uhd|fhd|hd|sd|hdr|1080p?|720p?|2160p?|hevc|x26[45]|web-?dl|bluray|multi|vip)\b"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b(19|20)\d{2}\b"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(مترجم|مدبلج|مترجمة|مدبلجة|كامل|حصري)"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^[A-Z]{2,3}\s*[:|-]\s*"#, with: "", options: .regularExpression)      // "AR: …" / "EN | …"
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -|:•·"))
        return (s, year)
    }
}
