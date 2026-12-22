import Foundation

/// بوسترات بجودة عالية من TMDB (قاعدة بيانات الأفلام) للأماكن الكبيرة: الإعلان بالرئيسية وصورة صفحة الفيلم/المسلسل.
/// رقم TMDB من تفاصيل السيرفر لو موجود، غير كذا بحث بالاسم (منظف) والسنة. النتيجة تنحفظ بالجهاز (طلب واحد لكل فيلم).
enum TMDB {
    /// ما فيه مفتاح مكتوب بالكود: يجي وقت البناء من Secrets.xcconfig أو سر GitHub (شوف ios/Config/README.md).
    /// (تنبيه: أي مفتاح داخل تطبيق منشور ينقدر يستخرج منه — الحل الكامل خادم وسيط: TMDB_PROXY_HOST)
    private static func conf(_ k: String) -> String { (Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "").trimmingCharacters(in: .whitespaces) }
    private static let key = conf("TMDBKey")
    private static let proxy = conf("TMDBProxyHost")
    private static let base = proxy.isEmpty ? "https://api.themoviedb.org/3" : "https://\(proxy)/3"
    static var configured: Bool { !key.isEmpty || !proxy.isEmpty }
    private static let storeKey = "tmdbPosters4"      // (2: نسخة أولى كانت تحفظ «ما لقينا» حتى لو النت فشل)
    private static let lock = NSLock()
    /// "movie:123" → رابط البوستر ("" = ما لقينا)
    nonisolated(unsafe) private static var mem: [String: String] = {
        var d = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: String] ?? [:]
        // مرة وحدة: نمسح نتائج «ما لقينا» القديمة (رقم 0 / شعار أو بوستر أو خلفية فاضية) عشان تنعاد بمنطق البحث الجديد.
        // الموجود (الصحيح) يبقى — ما يتحمّل شي من جديد
        let flag = "tmdbNegCleared1"
        if !UserDefaults.standard.bool(forKey: flag) {
            d = d.filter { !$0.value.isEmpty && $0.value != "0" }
            UserDefaults.standard.set(d, forKey: storeKey)
            UserDefaults.standard.set(true, forKey: flag)
        }
        return d
    }()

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
        // امتلى؟ نشيل ربعه بس (كان ينمسح كله = كل البوسترات والشعارات تنطلب من جديد مرة وحدة)
        if mem.count > 6000 { for x in mem.keys.filter({ $0 != k }).prefix(1500) { mem[x] = nil } }
        let first = !dirty
        dirty = true
        lock.unlock()
        // الكتابة تتجمع: القاموس كامل كان ينكتب بالجهاز مع كل فيلم
        guard first else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            lock.lock(); let copy = mem; dirty = false; lock.unlock()
            UserDefaults.standard.set(copy, forKey: storeKey)
        }
    }
    nonisolated(unsafe) private static var dirty = false
    #if DEBUG
    /// للاختبار: يعبي الذاكرة ويرجع كم بقي وهل آخر واحد موجود
    static func qaFill(_ n: Int) -> (left: Int, last: Bool) {
        let old = mem; defer { lock.withLock { mem = old } }
        for i in 0..<n { save("qa:\(i)", "x") }
        return lock.withLock { (mem.count, mem["qa:\(n - 1)"] != nil) }
    }
    #endif

    /// رابط البوستر بأعلى جودة (أو nil لو ما لقينا) — [info] تفاصيل السيرفر (للرقم والسنة) لو موجودة
    static func poster(_ vod: Vod, info: [String: Any]? = nil) async -> String? {
        let k = (vod.isSeries ? "series:" : "movie:") + vod.id
        let kind = vod.isSeries ? "tv" : "movie"
        let tid = (info?.str("tmdb_id")).flatMap { $0.isEmpty ? nil : $0 } ?? info?.str("tmdb") ?? ""
        if let c = cached(k) {
            if !c.isEmpty { return c }
            // ما لقى قبل — بس الحين فيه رقم TMDB من السيرفر: نجرب فيه
            guard Int(tid) ?? 0 > 0 else { return nil }
        }
        guard let id = await tmdbID(vod, info: info) else { return nil }        // النت فشل: ما نحفظ شي
        if id <= 0 { save(k, ""); return nil }
        var path: String?
        // ١) بوستر بدون كتابة (بدون لغة) — الأعلى تقييم. ما يتلخبط مع شعار الاسم
        if let o = await get("/\(kind)/\(id)/images", ["include_image_language": "null,en"]) {
            let ps = (o["posters"] as? [[String: Any]] ?? []).filter { !(($0["file_path"] as? String) ?? "").isEmpty }
            func votes(_ p: [String: Any]) -> Double { p["vote_average"] as? Double ?? 0 }
            path = ps.filter { ($0["iso_639_1"] as? String) == nil }.max { votes($0) < votes($1) }?["file_path"] as? String
        }
        // ٢) البوستر الرئيسي (فيه الاسم)
        if path == nil, let o = await get("/\(kind)/\(id)", [:]) { path = o["poster_path"] as? String }
        guard let path, !path.isEmpty else { return nil }
        let url = "https://image.tmdb.org/t/p/original" + path
        save(k, url)
        return url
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
        // أسماء السيرفر أحياناً فيها عنوان فرعي أو اسمين («Name - Subtitle» / «Name: Subtitle»): نجرب الاسم كامل ثم أجزاؤه. كل طلب على TMDB بس
        func hasArabic(_ s: String) -> Bool { s.range(of: #"[\u0600-\u06FF]"#, options: .regularExpression) != nil }
        var variants = [name]
        for sep in [" - ", " – ", ": ", " | ", " / "] {
            for part in name.components(separatedBy: sep) {
                let p = part.trimmingCharacters(in: .whitespaces)
                if p.count >= 3, !variants.contains(p) { variants.append(p) }
            }
        }
        // الاسم فيه لاتيني وعربي: بعد الأجزاء اللاتينية نجرب الجزء العربي لحاله (بحث بالعربي)
        if let ar = arabicPart(vod.name), !variants.contains(ar) { variants.append(ar) }
        var n = 0
        var failed = false
        for q in variants.prefix(4) {
            let qLang = hasArabic(q) ? "ar" : "en-US"
            var found = false
            for withYear in (year == nil ? [false] : [false, true]) {
                var params = ["query": q]
                if withYear, let y = year { params[vod.isSeries ? "first_air_date_year" : "year"] = y }
                guard let hit = await get("/search/\(kind)", params, lang: qLang) else { failed = true; break }
                if let id = best(hit["results"] as? [[String: Any]] ?? [], name: q, year: year, series: vod.isSeries)?["id"] as? Int { n = id; found = true; break }
            }
            if found || failed { break }
        }
        if failed && n == 0 { return nil }           // النت فشل: ما نحفظ «ما لقينا»
        save(k, String(n))
        return n
    }

    /// صورة خلفية عريضة بدون كتابة (الآيباد) — nil = ما فيه (أو النت فشل)
    static func cachedBackdrop(_ vod: Vod) -> String? {
        guard let c = cached("bd:" + (vod.isSeries ? "series:" : "movie:") + vod.id), !c.isEmpty else { return nil }
        return c
    }
    static func backdrop(_ vod: Vod, info: [String: Any]? = nil) async -> String? {
        let k = "bd:" + (vod.isSeries ? "series:" : "movie:") + vod.id
        if let c = cached(k) { return c.isEmpty ? nil : c }
        guard let id = await tmdbID(vod, info: info) else { return nil }
        if id <= 0 { save(k, ""); return nil }
        let kind = vod.isSeries ? "tv" : "movie"
        guard let o = await get("/\(kind)/\(id)/images", ["include_image_language": "null"]) else { return nil }
        func votes(_ p: [String: Any]) -> Double { p["vote_average"] as? Double ?? 0 }
        let path = (o["backdrops"] as? [[String: Any]] ?? [])
            .filter { ($0["iso_639_1"] as? String) == nil && !(($0["file_path"] as? String) ?? "").isEmpty }
            .max { votes($0) < votes($1) }?["file_path"] as? String
        let url = path.map { "https://image.tmdb.org/t/p/original" + $0 } ?? ""
        save(k, url)
        return url.isEmpty ? nil : url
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
            let w: (Int) -> Int = { r in teaserFirst ? ([2: 0, 0: 1, 3: 2, 1: 3][r] ?? r) : r }      // التيزر الرسمي ← التريلر الرسمي ← غير الرسمي (غير الرسمي كثير ممنوع = تأخير)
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
    /// vertical: يدور تيزر طولي (يوتيوب شورتس) ويحطه أول — يطلع بعلامة «v:» قبل الكود (الباقي بعده احتياط)
    static func trailerList(_ vod: Vod, info: [String: Any]?, server: String, teaserFirst: Bool = false, vertical: Bool = false) async -> String {
        let ids = await trailers(vod, info: info, teaserFirst: teaserFirst)
        let s = ytID(server)
        // ترتيب البحث: ١) طولي رسمي ٢) رسمي عادي (TMDB) ٣) طولي من يوتيوب ٤) أفقي من يوتيوب (غير الرسمي + تريلر السيرفر)
        let off = officialKeys(vod)
        var out: [String] = [], seen = Set<String>()
        func add(_ x: String, vert: Bool = false) { if !x.isEmpty, seen.insert(x).inserted { out.append(vert ? "v:" + x : x) } }
        let vt = vertical ? await verticalTeasers(vod) : (nil, nil)
        // رسمي فقط: طولي رسمي ثم تريلر/تيزر رسمي من TMDB. غير الرسمي وتريلر السيرفر ما يطلع نهائياً
        _ = s
        if let o = vt.0 { add(o, vert: true) }
        for i in ids where off.contains(i) { add(i) }
        return out.joined(separator: ",")
    }

    /// أكواد التريلرات «الرسمية» من TMDB (ترتيب ٠ أو ٢ بالمحفوظ)
    private static func officialKeys(_ vod: Vod) -> Set<String> {
        guard let c = cached("yt2:" + (vod.isSeries ? "series:" : "movie:") + vod.id) else { return [] }
        var r = Set<String>()
        for e in c.components(separatedBy: ",") {
            let p = e.split(separator: ":", maxSplits: 1).map(String.init)
            if p.count == 2, p[0] == "0" || p[0] == "2" { r.insert(p[1]) }
        }
        return r
    }

    static func verticalTeaser(_ vod: Vod) async -> String? { let v = await verticalTeasers(vod); return v.0 ?? v.1 }

    /// تيزر/تريلر طولي من يوتيوب شورتس: (الرسمي — العنوان فيه official/رسمي، أي طولي مطابق). كل نتيجة نتأكد من عنوانها
    /// (oEmbed: فيها اسم الفيلم وكلمة تريلر/تيزر). فشل النت ما يتحفظ
    static func verticalTeasers(_ vod: Vod) async -> (String?, String?) {
        let k = "yv2:" + (vod.isSeries ? "series:" : "movie:") + vod.id
        if let c = cached(k) {
            let p = c.components(separatedBy: "|")
            return (p.first == "-" || p.first?.isEmpty == true ? nil : p.first, p.count > 1 && p[1] != "-" ? p[1] : nil)
        }
        let (name, year) = clean(vod.name)
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let nq = norm(name)
        guard nq.count >= 2 else { return (nil, nil) }
        let q = [name, year ?? "", "official trailer #shorts"].filter { !$0.isEmpty }.joined(separator: " ")
        var c = URLComponents(string: "https://www.youtube.com/results")
        c?.queryItems = [URLQueryItem(name: "search_query", value: q)]
        guard let u = c?.url else { return (nil, nil) }
        var req = URLRequest(url: u)
        req.timeoutInterval = 8
        req.setValue(HeroTrailer.desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue("CONSENT=YES+1; SOCS=CAI", forHTTPHeaderField: "Cookie")
        guard let (data, res) = try? await URLSession.shared.data(for: req), (res as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return (nil, nil) }
        var seen = Set<String>(), cands: [String] = []
        let ns = html as NSString
        if let re = try? NSRegularExpression(pattern: #"/shorts/([A-Za-z0-9_-]{11})"#) {
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let id = ns.substring(with: m.range(at: 1))
                if seen.insert(id).inserted { cands.append(id) }
                if cands.count >= 8 { break }
            }
        }
        let good = ["trailer", "teaser", "تريلر", "تيزر", "إعلان", "اعلان", "official"]
        let bad = ["reaction", "review", "explained", "ending", "ردة فعل", "تحليل", "مراجعة"]
        var official: String?, any: String?
        for id in cands {
            guard let ou = URL(string: "https://www.youtube.com/oembed?format=json&url=" + "https://www.youtube.com/shorts/" + id),
                  let (d, r) = try? await URLSession.shared.data(from: ou), (r as? HTTPURLResponse)?.statusCode == 200,
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let title = o["title"] as? String else { continue }
            let t = title.lowercased()
            guard norm(title).contains(nq), good.contains(where: { t.contains($0) }), !bad.contains(where: { t.contains($0) }) else { continue }
            if any == nil { any = id }
            if official == nil, t.contains("official") || t.contains("رسمي") { official = id; break }
        }
        save(k, (official ?? "-") + "|" + (any ?? "-"))
        return (official, any)
    }

    /// أحسن نتيجة — دقيقة: الاسم (بعد التنظيف) والسنة بس. ما نخمّن: لو ما تطابق الاسم والسنة ما نرجع شي
    ///  ١) الاسم مطابق + نفس السنة  ٢) الاسم مطابق + سنة قريبة (±١: سنة العرض تختلف من مصدر لمصدر)
    ///  ٣) الاسم مطابق وما عندنا سنة (الأحدث)  ٤) نفس السنة + الاسم محتوى بالآخر (عنوان فيه عنوان فرعي)
    private static func best(_ rs: [[String: Any]], name: String, year: String?, series: Bool) -> [String: Any]? {
        let q = fold(name)
        guard !q.isEmpty else { return nil }
        func titles(_ r: [String: Any]) -> [String] {
            (series ? ["name", "original_name"] : ["title", "original_title"]).compactMap { r[$0] as? String }.map(fold).filter { !$0.isEmpty }
        }
        func yr(_ r: [String: Any]) -> Int { Int(((r[series ? "first_air_date" : "release_date"] as? String) ?? "").prefix(4)) ?? 0 }
        let exact = rs.filter { titles($0).contains(q) }
        if let ys = year, let y = Int(ys) {
            if let r = exact.first(where: { yr($0) == y }) { return r }
            if let r = exact.first(where: { abs(yr($0) - y) == 1 }) { return r }
            return rs.first(where: { yr($0) == y && titles($0).contains { t in t.count >= 4 && q.count >= 4 && (t.contains(q) || q.contains(t)) } })
        }
        return exact.max { yr($0) < yr($1) }
    }

    /// تطبيع للمقارنة: حروف وأرقام بس، بدون تشكيل/لهجات، وبدون "the" بالبداية
    private static func fold(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        t = t.replacingOccurrences(of: "&", with: " and ")
        for (a, b) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ى", "ي"), ("ة", "ه"), ("ـ", ""), ("ؤ", "و"), ("ئ", "ي")] { t = t.replacingOccurrences(of: a, with: b) }
        var w = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if w.count > 1, w.first == "the" { w.removeFirst() }
        return w.joined()
    }

    private static func get(_ p: String, _ q: [String: String], lang: String = "en-US") async -> [String: Any]? {
        var c = URLComponents(string: base + p)
        guard configured else { return nil }
        c?.queryItems = (proxy.isEmpty ? [URLQueryItem(name: "api_key", value: key)] : []) + [URLQueryItem(name: "language", value: lang)]
            + q.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = c?.url, let res = try? await URLSession.shared.data(from: u),
              (res.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: res.0) as? [String: Any]
    }

    /// اسم الفيلم وسنته بس (للبحث): "4K | The Runner - مترجم (2026) 3D" → ("The Runner", "2026")
    /// الفواصل والجودة (4K/3D/HD…) واللغة (مترجم/مدبلج/AR:…) تنشال
    /// الجزء العربي من الاسم (بدون وسوم/جودة/سنة/أقواس) — nil لو ما فيه عربي
    static func arabicPart(_ raw: String) -> String? {
        var s = raw.replacingOccurrences(of: #"[\(\[\{][^\)\]\}]*[\)\]\}]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(مترجم|مدبلج|مترجمة|مدبلجة|كامل|حصري|بجودة|عالية|فيلم|مسلسل)"#, with: " ", options: .regularExpression)
        let words = s.split(whereSeparator: { !($0.unicodeScalars.allSatisfy { (0x0600...0x06FF).contains($0.value) }) }).map(String.init)
        let r = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return r.count >= 2 ? r : nil
    }

    /// الاسم اللي نعرضه ككتابة (لما ما فيه شعار): منظف من وسوم السيرفر. واجهة عربية + اسم فيه عربي = العربي، غير كذا اللاتيني
    static func displayName(_ raw: String) -> String {
        if AppLang.isArabic, let ar = arabicPart(raw) { return ar }
        let c = clean(raw).0
        if !c.isEmpty { return c }
        return arabicPart(raw) ?? raw
    }

    /// (محفوظ بالذاكرة: ١٠ تعابير نمطية لكل اسم، والصفحات تطلبه مع كل رسمة)
    static func clean(_ raw: String) -> (String, String?) {
        lock.lock(); let hit = cleaned[raw]; lock.unlock()
        if let hit { return hit }
        let r = cleanRaw(raw)
        lock.lock(); if cleaned.count > 3000 { cleaned = [:] }; cleaned[raw] = r; lock.unlock()
        return r
    }
    nonisolated(unsafe) private static var cleaned: [String: (String, String?)] = [:]

    private static func cleanRaw(_ raw: String) -> (String, String?) {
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
        s = s.replacingOccurrences(of: #"(?i)(?<![a-z0-9])(4k|8k|uhd|fhd|hd|sd|hq|hdr|hdr10|dv|sdr|3d|2d|imax|1080p?|720p?|480p?|2160p?|hevc|h\.?26[45]|x26[45]|web-?dl|webrip|bluray|brrip|dvdrip|hdrip|hdcam|camrip|hdts|ac3|aac|dts|10bit|dual\s*audio|multi|vip|dolby|atmos|extended|remastered|uncut|directors?\s*cut|s\d{1,2}(e\d{1,3})?)(?![a-z0-9])"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[|_•·~+*#/\\]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s[-–—:.]+\s|\s[-–—:.]+$|^[-–—:.]+\s"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -–—:.,"))
        return (s, year)
    }
}


// MARK: - تفاصيل إضافية من TMDB لصفحة الفيلم/المسلسل (زي Apple TV): الطاقم بصورهم، الحلقات بصورها ووصفها، الإعلانات، والسلسلة

struct TMDBPerson: Hashable { let name: String; let role: String; let photo: String }
struct TMDBEpisode: Hashable { let still: String; let overview: String; let name: String; let runtime: Int; let air: String }
struct TMDBVideo: Hashable, Identifiable { var id: String { key }; let key: String; let name: String; let type: String }
struct TMDBPart: Hashable, Identifiable { var id: String { title + year }; let title: String; let year: String; let poster: String }
struct TMDBCollection: Hashable { let name: String; let parts: [TMDBPart] }

extension TMDB {
    /// ذاكرة الجلسة (ما تنحفظ بالجهاز — تتجدد مع كل تشغيل للتطبيق)
    private static let xLock = NSLock()
    nonisolated(unsafe) private static var xMem: [String: Any] = [:]
    private static func xGet<T>(_ k: String) -> T? { xLock.lock(); defer { xLock.unlock() }; return xMem[k] as? T }
    private static func xSet(_ k: String, _ v: Any) { xLock.lock(); xMem[k] = v; xLock.unlock() }
    private static func vk(_ vod: Vod) -> String { (vod.isSeries ? "series:" : "movie:") + vod.id }

    /// رابط الفيلم/المسلسل بموقع TMDB (للمشاركة) — nil = ما لقينا رقمه
    static func webURL(_ vod: Vod) async -> URL? {
        guard let id = await tmdbID(vod, info: nil), id > 0 else { return nil }
        return URL(string: "https://www.themoviedb.org/\(vod.isSeries ? "tv" : "movie")/\(id)")
    }

    /// القصة بلغة التطبيق: عربي (لو موجودة بالعربي) أو إنجليزي — nil = ما فيه (تبقى قصة السيرفر)
    static func overview(_ vod: Vod) async -> String? {
        let ar = AppLang.isArabic
        let k = "ov:\(ar ? "ar" : "en"):" + vk(vod)
        if let c: String = xGet(k) { return c.isEmpty ? nil : c }
        guard let id = await tmdbID(vod, info: nil), id > 0,
              let o = await get("/\(vod.isSeries ? "tv" : "movie")/\(id)", [:], lang: ar ? "ar" : "en-US") else { return nil }
        let t = (o["overview"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        xSet(k, t)
        return t.isEmpty ? nil : t
    }

    /// الطاقم: المخرج أول، وبعده الممثلين (بالترتيب) — صورة كل واحد (لو موجودة) واسم الشخصية
    static func credits(_ vod: Vod) async -> [TMDBPerson] {
        let k = "cr:" + vk(vod)
        if let c: [TMDBPerson] = xGet(k) { return c }
        guard let id = await tmdbID(vod, info: nil), id > 0 else { return [] }
        let path = vod.isSeries ? "/tv/\(id)/aggregate_credits" : "/movie/\(id)/credits"
        guard let o = await get(path, [:]) else { return [] }
        func photo(_ p: [String: Any]) -> String { (p["profile_path"] as? String).map { "https://image.tmdb.org/t/p/w185" + $0 } ?? "" }
        var out: [TMDBPerson] = []
        for c in (o["crew"] as? [[String: Any]] ?? []) where (c["job"] as? String) == "Director" || ((c["jobs"] as? [[String: Any]])?.contains { ($0["job"] as? String) == "Director" } ?? false) {
            if let n = c["name"] as? String, !out.contains(where: { $0.name == n }) { out.append(TMDBPerson(name: n, role: String(localized: "مخرج"), photo: photo(c))) }
            if out.count >= 2 { break }
        }
        for c in (o["cast"] as? [[String: Any]] ?? []).prefix(20) {
            guard let n = c["name"] as? String else { continue }
            let role = (c["character"] as? String) ?? ((c["roles"] as? [[String: Any]])?.first?["character"] as? String) ?? ""
            out.append(TMDBPerson(name: n, role: role.isEmpty ? String(localized: "تمثيل") : role, photo: photo(c)))
        }
        xSet(k, out)
        return out
    }

    /// حلقات موسم: صورة لقطة، والوصف (عربي لو موجود، غير كذا إنجليزي)، والاسم والمدة وتاريخ العرض — بالرقم
    static func season(_ vod: Vod, _ n: Int) async -> [Int: TMDBEpisode] {
        let arabic = AppLang.isArabic
        let k = "se:\(n):\(arabic):" + vk(vod)
        if let c: [Int: TMDBEpisode] = xGet(k) { return c }
        guard vod.isSeries, let id = await tmdbID(vod, info: nil), id > 0 else { return [:] }
        // وصف الحلقة بلغة التطبيق: العربي (لو موجود) — التطبيق إنجليزي = إنجليزي بس
        let arTask = Task { () -> [String: Any]? in arabic ? await get("/tv/\(id)/season/\(n)", [:], lang: "ar") : nil }
        let e = await get("/tv/\(id)/season/\(n)", [:])
        let a = await arTask.value
        var arMap: [Int: [String: Any]] = [:]
        for x in (a?["episodes"] as? [[String: Any]] ?? []) { if let num = x["episode_number"] as? Int { arMap[num] = x } }
        var out: [Int: TMDBEpisode] = [:]
        for x in (e?["episodes"] as? [[String: Any]] ?? a?["episodes"] as? [[String: Any]] ?? []) {
            guard let num = x["episode_number"] as? Int else { continue }
            let r = arMap[num]
            let ov = ((r?["overview"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? (x["overview"] as? String ?? "")
            out[num] = TMDBEpisode(still: (x["still_path"] as? String).map { "https://image.tmdb.org/t/p/w500" + $0 } ?? "",
                                   overview: ov, name: x["name"] as? String ?? "", runtime: x["runtime"] as? Int ?? 0,
                                   air: x["air_date"] as? String ?? "")
        }
        if a != nil || e != nil { xSet(k, out) }
        return out
    }

    /// كل الفيديوهات الرسمية على يوتيوب: التريلرات أول، بعدها التيزرات، والمقاطع والكواليس
    static func videos(_ vod: Vod) async -> [TMDBVideo] {
        let k = "vi:" + vk(vod)
        if let c: [TMDBVideo] = xGet(k) { return c }
        guard let id = await tmdbID(vod, info: nil), id > 0 else { return [] }
        guard let o = await get("/\(vod.isSeries ? "tv" : "movie")/\(id)/videos", ["include_video_language": "en,ar,null"]) else { return [] }
        let order = ["Trailer": 0, "Teaser": 1, "Clip": 2, "Featurette": 3, "Behind the Scenes": 4]
        let vids = (o["results"] as? [[String: Any]] ?? [])
            .filter { ($0["site"] as? String) == "YouTube" && order[$0["type"] as? String ?? ""] != nil && !(($0["key"] as? String) ?? "").isEmpty }
            .sorted {
                let a = order[$0["type"] as? String ?? ""] ?? 9, b = order[$1["type"] as? String ?? ""] ?? 9
                if a != b { return a < b }
                let oa = $0["official"] as? Bool ?? false, ob = $1["official"] as? Bool ?? false
                if oa != ob { return oa }
                return ($0["published_at"] as? String ?? "") > ($1["published_at"] as? String ?? "")
            }
        var seen = Set<String>()
        let out: [TMDBVideo] = vids.compactMap { v in
            guard let key = v["key"] as? String, seen.insert(key).inserted else { return nil }
            let t = v["type"] as? String ?? ""
            let label = t == "Trailer" ? String(localized: "تريلر") : t == "Teaser" ? String(localized: "تيزر") : t == "Clip" ? String(localized: "مقطع") : String(localized: "كواليس")
            return TMDBVideo(key: key, name: v["name"] as? String ?? "", type: label)
        }.prefix(12).map { $0 }
        xSet(k, out)
        return out
    }

    /// السلسلة اللي الفيلم جزء منها (لو فيه) وأجزاؤها بالترتيب
    static func collection(_ vod: Vod) async -> TMDBCollection? {
        guard !vod.isSeries else { return nil }
        let k = "co:" + vk(vod)
        if let c: TMDBCollection = xGet(k) { return c }
        if let none: Bool = xGet(k + "-none"), none { return nil }
        guard let id = await tmdbID(vod, info: nil), id > 0, let m = await get("/movie/\(id)", [:]) else { return nil }
        guard let bc = m["belongs_to_collection"] as? [String: Any], let cid = bc["id"] as? Int,
              let c = await get("/collection/\(cid)", [:]) else { xSet(k + "-none", true); return nil }
        let parts = (c["parts"] as? [[String: Any]] ?? [])
            .sorted { ($0["release_date"] as? String ?? "9999") < ($1["release_date"] as? String ?? "9999") }
            .compactMap { p -> TMDBPart? in
                guard let t = p["title"] as? String else { return nil }
                return TMDBPart(title: t, year: String((p["release_date"] as? String ?? "").prefix(4)),
                                poster: (p["poster_path"] as? String).map { "https://image.tmdb.org/t/p/w342" + $0 } ?? "")
            }
        guard parts.count > 1 else { xSet(k + "-none", true); return nil }
        let out = TMDBCollection(name: c["name"] as? String ?? (bc["name"] as? String ?? ""), parts: parts)
        xSet(k, out)
        return out
    }

    /// أجزاء السلسلة الموجودة بالمكتبة (معرف الجزء ← الفيلم) — مرور واحد بالخلفية.
    /// (كانت كل جزء يمر على كل الأفلام بتعابير نمطية وعلى الواجهة: مكتبة ٢٠ ألف فيلم = التطبيق يعلق ثواني)
    static func matches(_ parts: [TMDBPart], in list: [Vod]) async -> [String: Vod] {
        await Task.detached(priority: .userInitiated) {
            func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
            let want = parts.map { ($0, norm($0.title)) }.filter { !$0.1.isEmpty }
            var near: [String: [Vod]] = [:]
            for v in list {
                let n = norm(v.name)
                for (p, q) in want where n.contains(q) { near[p.id, default: []].append(v) }
            }
            var out: [String: Vod] = [:]
            for p in parts { if let c = near[p.id] { out[p.id] = match(p.title, year: p.year, in: c) } }
            return out
        }.value
    }

    /// يطابق اسم (وسنة) من TMDB مع فيلم بالسيرفر
    static func match(_ title: String, year: String, in list: [Vod]) -> Vod? {
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let q = norm(title)
        guard !q.isEmpty else { return nil }
        var fallback: Vod?
        for v in list {
            let (n, y) = clean(v.name)
            guard norm(n) == q else { continue }
            if y == nil || year.isEmpty || y == year { return v }
            if fallback == nil { fallback = v }
        }
        return fallback
    }
}
