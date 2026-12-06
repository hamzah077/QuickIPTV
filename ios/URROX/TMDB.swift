import Foundation

/// بوسترات بجودة عالية من TMDB (قاعدة بيانات الأفلام) للأماكن الكبيرة: الإعلان بالرئيسية وصورة صفحة الفيلم/المسلسل.
/// رقم TMDB من تفاصيل السيرفر لو موجود، غير كذا بحث بالاسم (منظف) والسنة. النتيجة تنحفظ بالجهاز (طلب واحد لكل فيلم).
enum TMDB {
    private static let key = "599a510a95f29db82d61797ac9b73b16"
    private static let base = "https://api.themoviedb.org/3"
    private static let storeKey = "tmdbPosters3"      // (2: نسخة أولى كانت تحفظ «ما لقينا» حتى لو النت فشل)
    private static let lock = NSLock()
    /// "movie:123" → رابط البوستر ("" = ما لقينا)
    nonisolated(unsafe) private static var mem: [String: String] = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: String] ?? [:]

    /// رابط البوستر المحفوظ من قبل (بدون نت) — عشان الصفحة تبدأ تحمل الصورة من أول فريم
    static func cachedPoster(_ vod: Vod) -> String? {
        guard let c = cached((vod.isSeries ? "series:" : "movie:") + vod.id), !c.isEmpty else { return nil }
        return c
    }
    /// نفس البوستر بمقاس أصغر (w780 ≈ ١٥٠ كيلو بدل ميقات): يطلع بسرعة، والأصلي يركب فوقه بنفس الصورة
    static func preview(_ url: String) -> String { url.replacingOccurrences(of: "/t/p/original/", with: "/t/p/w780/") }
    /// يبدأ يجيب بوستر الفيلم قبل لا تفتح الصفحة (لحظة الضغط) — بمقاس الواجهة بالضبط عشان تلقاه جاهز
    static func prefetchHero(_ vod: Vod, width W: CGFloat, scale: CGFloat) {
        let px = W * 1.5 * scale * 1.6
        Task {
            guard let p = await poster(vod) else { return }
            for s in [preview(p), p] { if let u = CachedImage.imageURL(s) { Task { _ = await ImageStore.shared.load(u, px: px) } } }
        }
    }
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
        // ٢) بحث بالاسم والسنة — نختار اللي اسمه مطابق (مو أول نتيجة: «The Runner» كانت تجيب «The Maze Runner»)
        var failed = false
        if path == nil {
            let (name, nameYear) = clean(vod.name)
            if !name.isEmpty {
                let rel = info?.str(vod.isSeries ? "releaseDate" : "releasedate") ?? ""
                let year = nameYear ?? (rel.count >= 4 ? String(rel.prefix(4)) : nil)
                let hit = await get("/search/\(kind)", ["query": name])
                if hit == nil { failed = true }
                let results = (hit?["results"] as? [[String: Any]] ?? []).filter { ($0["poster_path"] as? String)?.isEmpty == false }
                path = best(results, name: name, year: year, series: vod.isSeries)?["poster_path"] as? String
            }
        }
        if path == nil && failed { return nil }          // النت فشل: ما نحفظ شي (نعيد المرة الجاية)
        let url = path.map { "https://image.tmdb.org/t/p/original" + $0 } ?? ""
        save(k, url)
        return url.isEmpty ? nil : url
    }

    /// رقم الفيلم/المسلسل بـ TMDB (من السيرفر، غير كذا بحث بالاسم والسنة) — 0 = ما لقى، nil = النت فشل
    private static func tmdbID(_ vod: Vod, info: [String: Any]?) async -> Int? {
        let k = "id:" + (vod.isSeries ? "series:" : "movie:") + vod.id
        if let c = cached(k), let n = Int(c), n > 0 { return n }
        let tid = (info?.str("tmdb_id")).flatMap { $0.isEmpty ? nil : $0 } ?? info?.str("tmdb") ?? ""
        if let n = Int(tid), n > 0 { save(k, String(n)); return n }
        if let c = cached(k) { return Int(c) ?? 0 }
        let kind = vod.isSeries ? "tv" : "movie"
        let (name, nameYear) = clean(vod.name)
        guard !name.isEmpty else { return 0 }
        let rel = info?.str(vod.isSeries ? "releaseDate" : "releasedate") ?? ""
        let year = nameYear ?? (rel.count >= 4 ? String(rel.prefix(4)) : nil)
        guard let hit = await get("/search/\(kind)", ["query": name]) else { return nil }
        let n = best(hit["results"] as? [[String: Any]] ?? [], name: name, year: year, series: vod.isSeries)?["id"] as? Int ?? 0
        save(k, String(n))
        return n
    }

    /// شعار اسم الفيلم (نفس تصميم الاسم بالفيلم نفسه، صورة شفافة) — nil = ما فيه
    static func cachedLogo(_ vod: Vod) -> String? { cached("logo:" + (vod.isSeries ? "series:" : "movie:") + vod.id) }
    static func logo(_ vod: Vod, info: [String: Any]? = nil) async -> String? {
        let k = "logo:" + (vod.isSeries ? "series:" : "movie:") + vod.id
        if let c = cached(k) { return c }
        guard let id = await tmdbID(vod, info: info) else { return nil }
        if id <= 0 { save(k, ""); return "" }
        let kind = vod.isSeries ? "tv" : "movie"
        guard let o = await get("/\(kind)/\(id)/images", ["include_image_language": "en,ar,null"]) else { return nil }
        let logos = (o["logos"] as? [[String: Any]] ?? []).filter { !(($0["file_path"] as? String) ?? "").isEmpty }
        func lang(_ l: [String: Any]) -> Int {
            switch l["iso_639_1"] as? String { case "en": return 0; case nil: return 1; case "ar": return 2; default: return 3 }
        }
        let pick = logos.sorted {
            let a = lang($0), b = lang($1)
            if a != b { return a < b }
            return ($0["vote_average"] as? Double ?? 0) > ($1["vote_average"] as? Double ?? 0)
        }.first
        // الشعارات SVG تنطلب PNG بنفس الاسم
        let url = (pick?["file_path"] as? String).map { "https://image.tmdb.org/t/p/w500" + $0.replacingOccurrences(of: ".svg", with: ".png") } ?? ""
        save(k, url)
        return url
    }

    /// تريلرات يوتيوب الرسمية من TMDB (أكواد يوتيوب، الأحسن أول): تريلر رسمي ← تريلر ← تيزر رسمي ← تيزر، والأحدث أول.
    /// [] = ما فيه. تنحفظ بالجهاز (طلب واحد لكل فيلم)
    /// teaserFirst: التيزر أول وبعده التريلر (اللي يشتغل ورا البوستر الكبير)
    static func trailers(_ vod: Vod, info: [String: Any]? = nil, teaserFirst: Bool = false) async -> [String] {
        // المحفوظ: "ترتيب:كود" (0 تريلر رسمي، 1 تريلر، 2 تيزر رسمي، 3 تيزر)
        func order(_ c: String) -> [String] {
            let es = c.components(separatedBy: ",").compactMap { e -> (Int, String)? in
                let p = e.split(separator: ":", maxSplits: 1).map(String.init)
                return p.count == 2 ? (Int(p[0]) ?? 9, p[1]) : nil
            }
            let w: (Int) -> Int = { r in teaserFirst ? (r >= 2 ? r - 2 : r + 2) : r }
            return es.enumerated().sorted { (w($0.element.0), $0.offset) < (w($1.element.0), $1.offset) }.map(\.element.1)
        }
        let k = "yt2:" + (vod.isSeries ? "series:" : "movie:") + vod.id
        let kind = vod.isSeries ? "tv" : "movie"
        if let c = cached(k) { return c.isEmpty ? [] : order(c) }
        guard let id = await tmdbID(vod, info: info) else { return [] }       // النت فشل: ما نحفظ
        if id <= 0 { save(k, ""); return [] }
        // كل اللغات (الإنجليزي والعربي وبدون لغة) — مو بس لغة الطلب
        guard let o = await get("/\(kind)/\(id)/videos", ["include_video_language": "en,ar,null"]) else { return [] }
        let vids = (o["results"] as? [[String: Any]] ?? []).filter {
            ($0["site"] as? String) == "YouTube" && !(($0["key"] as? String) ?? "").isEmpty
        }
        func rank(_ v: [String: Any]) -> Int {
            let t = v["type"] as? String ?? "", off = v["official"] as? Bool ?? false
            switch t {
            case "Trailer": return off ? 0 : 1
            case "Teaser": return off ? 2 : 3
            default: return 9
            }
        }
        let list = vids.filter { rank($0) < 9 }
            .sorted { a, b in
                let ra = rank(a), rb = rank(b)
                if ra != rb { return ra < rb }
                return (a["published_at"] as? String ?? "") > (b["published_at"] as? String ?? "")
            }
        var seen = Set<String>()
        let entries = list.compactMap { v -> String? in
            guard let key = v["key"] as? String, seen.insert(key).inserted else { return nil }
            return "\(rank(v)):\(key)"
        }.prefix(8).joined(separator: ",")
        save(k, entries)
        return entries.isEmpty ? [] : order(entries)
    }

    /// كود يوتيوب من رابط أو كود مباشر
    static func ytID(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        if let r = t.range(of: #"(?:v=|youtu\.be/|embed/)([A-Za-z0-9_-]{6,})"#, options: .regularExpression) {
            return String(t[r]).components(separatedBy: CharacterSet(charactersIn: "=/")).last ?? ""
        }
        return t.contains("/") || t.contains(".") ? "" : t
    }

    /// قائمة التريلرات للعرض: TMDB أول، وبعدها تريلر السيرفر (لو مو مكرر) — أكواد مفصولة بفاصلة
    static func trailerList(_ vod: Vod, info: [String: Any]?, server: String, teaserFirst: Bool = false) async -> String {
        var ids = await trailers(vod, info: info, teaserFirst: teaserFirst)
        let s = ytID(server)
        if !s.isEmpty && !ids.contains(s) { ids.append(s) }
        return ids.joined(separator: ",")
    }

    /// أحسن نتيجة: الاسم مطابق والسنة مطابقة ← الاسم مطابق ← اسم قريب (فيه الاسم) — غير كذا ولا شي
    private static func best(_ rs: [[String: Any]], name: String, year: String?, series: Bool) -> [String: Any]? {
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let q = norm(name)
        func titles(_ r: [String: Any]) -> [String] {
            (series ? ["name", "original_name"] : ["title", "original_title"]).compactMap { r[$0] as? String }.map(norm)
        }
        func yr(_ r: [String: Any]) -> String { String(((r[series ? "first_air_date" : "release_date"] as? String) ?? "").prefix(4)) }
        let exact = rs.filter { titles($0).contains(q) }
        if let y = year, let r = exact.first(where: { yr($0) == y }) { return r }
        if !exact.isEmpty {
            // بدون سنة: الأحدث من المطابقين (أغلب الأفلام بالقوائم جديدة)
            return exact.max { yr($0) < yr($1) }
        }
        if let y = year, let r = rs.first(where: { yr($0) == y && titles($0).contains { $0.contains(q) || q.contains($0) } }) { return r }
        return nil
    }

    private static func get(_ p: String, _ q: [String: String]) async -> [String: Any]? {
        var c = URLComponents(string: base + p)
        c?.queryItems = [URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "language", value: "en-US")]
            + q.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = c?.url, let res = try? await URLSession.shared.data(from: u),
              (res.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: res.0) as? [String: Any]
    }

    /// اسم الفيلم وسنته بس (للبحث): "4K | The Runner - مترجم (2026) 3D" → ("The Runner", "2026")
    /// الفواصل والجودة (4K/3D/HD…) واللغة (مترجم/مدبلج/AR:…) تنشال
    static func clean(_ raw: String) -> (String, String?) {
        var s = raw
        // السنة: اللي بين أقواس أول، غير كذا آخر سنة بالاسم
        var year: String?
        if let r = s.range(of: #"[\(\[]\s*(19|20)\d{2}\s*[\)\]]"#, options: .regularExpression) {
            year = String(s[r]).filter(\.isNumber)
        } else {
            let ns = s as NSString
            let m = (try? NSRegularExpression(pattern: #"(?<![0-9])(19|20)\d{2}(?![0-9])"#))?.matches(in: s, range: NSRange(location: 0, length: ns.length)) ?? []
            if let last = m.last { year = ns.substring(with: last.range) }
        }
        if let y = year { s = s.replacingOccurrences(of: y, with: " ") }
        s = s.replacingOccurrences(of: #"[\(\[\{][^\)\]\}]*[\)\]\}]"#, with: " ", options: .regularExpression)
        // اللي فيه لاتيني + عربي: نخلي اللاتيني (الاسم الأصلي)
        if s.range(of: #"[A-Za-z]{2,}"#, options: .regularExpression) != nil {
            s = s.replacingOccurrences(of: #"[\u0600-\u06FF]+"#, with: " ", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"(مترجم|مدبلج|مترجمة|مدبلجة|كامل|حصري|بجودة|عالية|فيلم|مسلسل)"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)^\s*[a-z]{2,3}\s*[:|]\s*"#, with: "", options: .regularExpression)       // "AR:" / "EN |"
        s = s.replacingOccurrences(of: #"(?i)(?<![a-z0-9])(4k|8k|uhd|fhd|hd|sd|hq|hdr|hdr10|dv|sdr|3d|2d|imax|1080p?|720p?|480p?|2160p?|hevc|h\.?26[45]|x26[45]|web-?dl|webrip|bluray|brrip|dvdrip|multi|vip|dolby|atmos|extended|remastered|uncut|directors?\s*cut|s\d{1,2}(e\d{1,3})?)(?![a-z0-9])"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[|_•·~+*#/\\]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s[-–—:.]+\s|\s[-–—:.]+$|^[-–—:.]+\s"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -–—:.,"))
        return (s, year)
    }
}
