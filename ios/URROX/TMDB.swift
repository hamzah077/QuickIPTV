import Foundation
import Observation
import os

/// صور وشعارات وتفاصيل من TMDB (قاعدة بيانات الأفلام).
/// كل عمل له رقم واحد موثوق (Record): من السيرفر لو صحيح، غير كذا بحث بالعربي والإنجليزي (TitleMatch). منه يطلع كل شي:
/// الشعار، البوستر، الخلفية، صور الحلقات، القصة، الطاقم، والتريلرات. النتيجة تنحفظ بالجهاز، والفشل المؤقت ما ينحفظ أبدا.
/// رقم عمل تصحح (وصل من السيرفر رقم أصح): اللي يعرض شعاره أو بوستره برا صفحته يحدثه
@MainActor @Observable final class TMDBChanges {
    static let shared = TMDBChanges()
    var n = 0
}

enum TMDB {
    /// ما فيه مفتاح مكتوب بالكود: يجي وقت البناء من Secrets.xcconfig أو سر GitHub (شوف ios/Config/README.md).
    /// (تنبيه: أي مفتاح داخل تطبيق منشور ينقدر يستخرج منه — الحل الكامل خادم وسيط: TMDB_PROXY_HOST)
    private static func conf(_ k: String) -> String { (Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "").trimmingCharacters(in: .whitespaces) }
    private static let key = conf("TMDBKey")
    private static let proxy = conf("TMDBProxyHost")
    private static let base = proxy.isEmpty ? "https://api.themoviedb.org/3" : "https://\(proxy)/3"
    static var configured: Bool { !key.isEmpty || !proxy.isEmpty }
    private static let img = "https://image.tmdb.org/t/p/"

    // MARK: التشخيص (Debug بس): أسماء بحث وأرقام — بدون مفاتيح ولا روابط السيرفر
    static func log(_ s: @autoclosure () -> String) {
        #if DEBUG
        let t = s(); logger.debug("\(t, privacy: .public)")
        #endif
    }
    private static let logger = Logger(subsystem: "com.urrox.player", category: "tmdb")

    // MARK: المحفوظ

    struct Record: Codable {
        /// رقم TMDB (٠ = ما لقينا)
        var id = 0
        /// server | search | old (من نسخة قديمة، ينتظر تأكيد)
        var src = ""
        var conf = 0.0
        var at = Date.distantPast
        /// بصمة اللي بحثنا فيه: وصلت بيانات أحسن (سنة، اسم أصلي) = نبحث من جديد
        var asked = ""
        /// رقم من السيرفر طلع غلط: ما نجربه كل مرة
        var badServer: Int?
        /// الآيفون: تأكد بالمطابقة الحذرة. القديم بدونها ما ينعرض لين يتأكد من جديد
        var strict: Bool?
        // الصور (كلها لنفس الرقم)
        var artAt: Date?
        var title: [String: String] = [:]
        var lang = ""
        var poster = "", backdrop = ""
        var logos: [String] = []
        /// التريلرات (yt2) والطولية (yv2)
        var yt: String?, yv: String?
        /// الآيفون: التيزر الطولي من نفس قناة التريلر الرسمي ("-" = ما فيه). القديم (yv) كان يصدق أي عنوان فيه official
        var yc: String?

        mutating func dropArt() { artAt = nil; title = [:]; lang = ""; poster = ""; backdrop = ""; logos = []; yt = nil; yv = nil; yc = nil }
    }

    private static let lock = NSLock()
    private static let file: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var u = d.appendingPathComponent("tmdb5.json"); var v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)
        return u
    }()
    nonisolated(unsafe) private static var mem: [String: Record] = {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }()
    nonisolated(unsafe) private static var dirty = false
    /// مزود الحساب: نفس الرقم (123) عند مزود ثاني فيلم ثاني
    nonisolated(unsafe) private static var scope = ""

    /// الحساب تغير. أول مرة بعد التحديث: ننقل المحفوظ القديم له (ما ينمسح شي من السجل والمفضلة والتحميلات)
    static func use(server: String) {
        var h: UInt64 = 0xcbf29ce484222325
        for b in server.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let s = String(h, radix: 36)
        lock.lock(); let same = scope == s; scope = s; lock.unlock()
        if !same { migrate() }
    }

    /// النسخ القديمة (tmdbPosters4): «ما لقينا» والفاضي ينشال كله. الموجود يبقى يطلع على طول،
    /// ورقمه يتأكد بالمطابقة الجديدة أول ما ينفتح العمل: نفس الرقم = يبقى، غيره = ينشال معه صوره.
    private static func migrate() {
        let old = "tmdbPosters4", d = UserDefaults.standard
        guard let o = d.dictionary(forKey: old) as? [String: String] else { return }
        var out: [String: Record] = [:]
        for (k, v) in o where !v.isEmpty && v != "0" {
            let field: String, item: String
            if k.hasPrefix("movie:") || k.hasPrefix("series:") { field = "poster"; item = k }
            else if let c = k.firstIndex(of: ":") { field = String(k[..<c]); item = String(k[k.index(after: c)...]) } else { continue }
            guard item.hasPrefix("movie:") || item.hasPrefix("series:") else { continue }
            var r = out[item] ?? Record()
            switch field {
            case "poster": r.poster = v
            case "bd": r.backdrop = v
            case "logo": r.logos = [v]
            case "id": r.id = Int(v) ?? 0
            case "yv2": r.yv = v
            default: break          // yt2 ينعاد (كان ممكن ينحفظ لرقم غلط)
            }
            out[item] = r
        }
        lock.lock()
        for (k, var r) in out where r.id > 0 { r.src = "old"; let n = scope + ":" + k; if mem[n] == nil { mem[n] = r } }
        lock.unlock()
        touch()
        d.removeObject(forKey: old); d.removeObject(forKey: "tmdbNegCleared1")
        log("migrated \(out.count) of \(o.count)")
    }

    private static func item(_ v: Vod) -> String { lock.withLock { scope } + ":" + (v.isSeries ? "series:" : "movie:") + v.id }
    /// الآيفون: ما نعرض بوستر إلا لو متأكدين إنه حق الفيلم (غير كذا صورة السيرفر). الآيباد مثل ما كان
    private static var strict: Bool { !isPad }
    private static func valid(_ r: Record?) -> Record? { strict && r?.strict != true ? nil : r }
    static func record(_ v: Vod) -> Record? { let k = item(v); return valid(lock.withLock { mem[k] }) }
    private static func edit(_ k: String, _ f: (inout Record) -> Void) {
        lock.lock()
        var r = mem[k] ?? Record(); f(&r); mem[k] = r
        // امتلى؟ نشيل ربعه (الأقدم)
        if mem.count > 6000 { for x in mem.sorted(by: { $0.value.at < $1.value.at }).prefix(1500) where x.key != k { mem[x.key] = nil } }
        lock.unlock()
        touch()
    }
    /// الكتابة تتجمع: ما نكتب الملف مع كل فيلم
    private static func touch() {
        lock.lock(); let first = !dirty; dirty = true; lock.unlock()
        guard first else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            lock.lock(); let copy = mem; dirty = false; lock.unlock()
            if let d = try? JSONEncoder().encode(copy) { try? d.write(to: file, options: .atomic) }
        }
    }
    #if DEBUG
    /// للاختبار: يعبي الذاكرة ويرجع كم بقي وهل آخر واحد موجود
    static func qaFill(_ n: Int) -> (left: Int, last: Bool) {
        let old = lock.withLock { mem }; defer { lock.withLock { mem = old } }
        for i in 0..<n { edit("qa:\(i)") { $0.at = Date() } }
        return lock.withLock { (mem.count, mem["qa:\(n - 1)"] != nil) }
    }
    #endif

    // MARK: الشبكة

    enum Reply { case ok([String: Any]), missing, failed }

    /// ٥ طلبات مع بعض بالكثير، ولو قال TMDB «كثير» (429) الكل ينتظر
    private actor Gate {
        static let shared = Gate()
        private var free = 5, waiting: [CheckedContinuation<Void, Never>] = [], until = Date.distantPast
        func enter() async {
            if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
            let w = until.timeIntervalSinceNow; if w > 0 { try? await Task.sleep(for: .seconds(w)) }
        }
        func leave() { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
        func hold(_ s: Double) { until = max(until, Date().addingTimeInterval(s)) }
    }
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12; c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// missing = TMDB نفسه يقول ما فيه (404). failed = نت أو مفتاح أو ضغط: مؤقت، ما ينحفظ
    private static func fetch(_ p: String, _ q: [String: String], lang: String = "en-US") async -> Reply {
        if lang.isEmpty { return .missing }          // ما نحتاجه
        guard configured else { log("no TMDB key in this build"); return .failed }
        var c = URLComponents(string: base + p)
        c?.queryItems = (proxy.isEmpty ? [URLQueryItem(name: "api_key", value: key)] : []) + [URLQueryItem(name: "language", value: lang)]
            + q.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = c?.url else { return .failed }
        for n in 0..<2 {
            await Gate.shared.enter()
            let res = try? await session.data(from: u)
            await Gate.shared.leave()
            guard let res, let h = res.1 as? HTTPURLResponse else { log("GET \(p) network error"); return .failed }
            switch h.statusCode {
            case 200: return (try? JSONSerialization.jsonObject(with: res.0) as? [String: Any]).map { .ok($0) } ?? .failed
            case 404: return .missing
            case 429 where n == 0: await Gate.shared.hold(min(10, Double(h.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2))
            default: log("GET \(p) http \(h.statusCode)"); return .failed
            }
        }
        return .failed
    }
    private static func get(_ p: String, _ q: [String: String], lang: String = "en-US") async -> [String: Any]? {
        if case .ok(let o) = await fetch(p, q, lang: lang) { return o }
        return nil
    }

    /// نفس الطلب من أكثر من مكان بنفس اللحظة = طلب واحد والكل ينتظره (وما ينلغي لو انقفلت صفحة وحدة)
    nonisolated(unsafe) private static var flights: [String: Task<Void, Never>] = [:]
    private static func once(_ k: String, _ f: @escaping @Sendable () async -> Void) async {
        let t: Task<Void, Never> = lock.withLock {
            if let t = flights[k] { return t }
            let t = Task { await f(); lock.withLock { flights[k] = nil } }
            flights[k] = t; return t
        }
        await t.value
    }

    // MARK: الرقم الموثوق

    private static func intID(_ s: String?) -> Int? { s.flatMap { Int($0) ?? Double($0).flatMap { Int(exactly: $0) } }.flatMap { $0 > 0 ? $0 : nil } }
    private static func intYear(_ s: String?) -> Int? { s.flatMap { Int($0.prefix(4)) }.flatMap { (1880...2100).contains($0) ? $0 : nil } }

    /// كل اللي نعرفه عن العمل من السيرفر (القائمة + التفاصيل لو وصلت)
    private struct Known: Sendable { var tmdb: Int?; var year: Int?; var original: String? }
    private static func known(_ v: Vod, _ i: [String: Any]?) -> Known {
        func first(_ ks: [String]) -> String? { ks.lazy.compactMap { i?.str($0) }.first { !$0.isEmpty } }
        return Known(tmdb: intID(first(["tmdb_id", "tmdb"])) ?? intID(v.tmdb), year: intYear(first(["releasedate", "releaseDate", "release_date", "year"])) ?? intYear(v.year),
                     original: first(["original_title", "original_name", "o_name"]) ?? v.original)
    }

    /// رقم الفيلم/المسلسل بـ TMDB — 0 = ما لقى، nil = فشل مؤقت (نعيد بعدين).
    /// وصلت تفاصيل السيرفر برقم أصح من اللي عندنا؟ يتأكد منه ويبدله (وصوره القديمة تنشال)
    static func resolve(_ v: Vod, info: [String: Any]? = nil) async -> Int? {
        guard !v.id.isEmpty else { return 0 }
        let k = item(v), kn = known(v, info), ask = "\(v.name)|\(kn.year ?? 0)|\(kn.original ?? "")"
        func settled() -> Int?? {
            guard let r = valid(lock.withLock { mem[k] }) else { return .none }
            // رقم السيرفر جديد علينا؟ لازم نتأكد منه
            if let s = kn.tmdb, s != r.badServer, !(r.src == "server" && (r.id == s || info == nil)) { return .none }
            if r.id > 0, r.src != "old", r.src == "server" || r.asked == ask || info == nil { return .some(r.id) }
            // «ما لقينا» مو للأبد: ٣ أيام، أو أول ما توصل بيانات أكثر
            if r.id == 0, r.src == "search", Date().timeIntervalSince(r.at) < 3 * 86400, r.asked == ask || info == nil { return .some(0) }
            return .none
        }
        if case .some(let id) = settled() { return id }
        await once("id:\(k):\(kn.tmdb ?? 0):\(ask)") { await find(v, k, kn, ask) }
        if case .some(let id) = settled() { return id }
        // فشل مؤقت: اللي عندنا من قبل أحسن من ولا شي
        return valid(lock.withLock { mem[k] }).flatMap { $0.id > 0 ? $0.id : nil }
    }

    private static func store(_ k: String, id: Int, src: String, conf: Double, ask: String) {
        let before = lock.withLock { mem[k]?.id }
        edit(k) { r in
            if r.id != id || (strict && r.strict != true) { r.dropArt() }          // رقم ثاني = صور عمل ثاني (والقديم ينختار بوستره من جديد)
            if strict { r.strict = true }
            r.id = id; r.src = src; r.conf = conf; r.asked = ask; r.at = Date()
        }
        if let before, before != id { Task { @MainActor in TMDBChanges.shared.n += 1 } }
        log("\(k) → \(id) (\(src), \(String(format: "%.2f", conf)))")
    }

    private static func find(_ v: Vod, _ k: String, _ kn: Known, _ ask: String) async {
        let old = lock.withLock { mem[k] }, kind = v.isSeries ? "tv" : "movie"
        let p = TitleMatch.parse(v.name, original: kn.original, year: kn.year)
        log("\(k) \(kind) «\(v.name)» candidates: \(p.candidates.map { "\($0.text)\($0.year.map { " \($0)" } ?? "")\($0.weak ? " (part)" : "")" })")

        // ١) رقم السيرفر: من نفس النوع والاسم أو السنة يشبهون = هو. شكله عمل ثاني؟ ما نرفضه إلا لو البحث لقى الصح
        var suspect: Int?
        // (رفضناه من قبل؟ نراجعه لو وصلت بيانات جديدة)
        if let s = kn.tmdb, s != old?.badServer || (strict && old?.asked != ask) {
            switch await fetch("/\(kind)/\(s)", ["append_to_response": "alternative_titles,translations"]) {
            case .ok(let o):
                let fits = strict
                    ? TitleMatch.trusts(p, nameYear: parsed(v.name).year, titles: titles(o), year: intYear(o[v.isSeries ? "first_air_date" : "release_date"] as? String),
                                        original: o["original_language"] as? String ?? "", series: v.isSeries)
                    : plausible(o, p, series: v.isSeries)
                if fits { if strict { edit(k) { $0.badServer = nil } }; store(k, id: s, src: "server", conf: 1, ask: ask); return }
                log("\(k) server id \(s) looks like a different title"); suspect = s
            case .missing: log("\(k) server id \(s) not found as \(kind)"); edit(k) { $0.badServer = s }
            case .failed: return
            }
        }

        // ٢) بحث: كل اسم بلغته، بالسنة أول ثم بدونها
        var best: (id: Int, conf: Double)?, near: [Int] = [], seen = Set<String>(), asked = 0
        search: for c in p.candidates {
            for text in TitleMatch.spellings(c.text) {
                for y in c.year == nil ? [nil] : [c.year, nil] {
                    guard asked < 10, seen.insert("\(text.lowercased())|\(y ?? 0)|\(c.lang.rawValue)").inserted else { continue }
                    var q = ["query": text]; if let y { q[v.isSeries ? "first_air_date_year" : "year"] = String(y) }
                    asked += 1
                    guard case .ok(let o) = await fetch("/search/\(kind)", q, lang: c.lang == .ar ? "ar" : "en-US") else { return }          // فشل مؤقت: ما نحكم
                    let rs = (o["results"] as? [[String: Any]] ?? []).filter { ($0["media_type"] as? String).map { $0 == kind } ?? true }
                    var hit: (id: Int, conf: Double, pop: Double)?, hits: [TitleMatch.Hit] = []
                    for (n, r) in rs.enumerated() {
                        guard let id = r["id"] as? Int else { continue }
                        let ry = intYear(r[v.isSeries ? "first_air_date" : "release_date"] as? String), pop = r["popularity"] as? Double ?? 0
                        let names = ["title", "name", "original_title", "original_name"].compactMap { r[$0] as? String }
                        let s = strict ? TitleMatch.strictScore(c, titles: names, year: ry, series: v.isSeries) : TitleMatch.score(c, titles: names, year: ry, series: v.isSeries)
                        if strict, s >= TitleMatch.accept, !hits.contains(where: { $0.id == id }) { hits.append(.init(id: id, score: s, votes: r["vote_count"] as? Int ?? 0)) }
                        if s >= TitleMatch.accept, s > (hit?.conf ?? 0) || (s == hit?.conf && pop > (hit?.pop ?? 0)) { hit = (id, s, pop) }
                        // TMDB لقاه باسم بديل ما يطلع بالنتيجة: نراجعه لو السنة تطابق
                        if s < TitleMatch.accept, !c.weak, near.count < 3, !near.contains(id), let cy = c.year, let ry, abs(cy - ry) <= 1 { near.append(id) }
                        if s < TitleMatch.accept, !c.weak, !strict, c.year == nil, n < 3, near.count < 3, !near.contains(id) { near.append(id) }
                    }
                    if strict { hit = TitleMatch.clear(hits, c).map { ($0.id, $0.score, 0) } }
                    if let hit, hit.conf > (best?.conf ?? 0) { best = (hit.id, hit.conf) }
                    if (best?.conf ?? 0) >= (c.year == nil ? TitleMatch.accept : TitleMatch.sure) { break search }
                }
            }
        }
        // ٣) الأسماء البديلة والترجمات
        if best == nil {
            for id in near.prefix(3) {
                guard case .ok(let o) = await fetch("/\(kind)/\(id)", ["append_to_response": "alternative_titles,translations"]) else { return }
                let y = intYear(o[v.isSeries ? "first_air_date" : "release_date"] as? String), ts = titles(o)
                let s = p.candidates.filter { !$0.weak }.map { strict ? TitleMatch.strictScore($0, titles: ts, year: y, series: v.isSeries) : TitleMatch.score($0, titles: ts, year: y, series: v.isSeries) }.max() ?? 0
                if s >= TitleMatch.accept, s > (best?.conf ?? 0) { best = (id, s) }
            }
        }
        // وصل رقم السيرفر من طلب ثاني وحنا نبحث: هو الأصح، ما نكتب فوقه
        if kn.tmdb == nil, let r = lock.withLock({ mem[k] }), r.src == "server", old?.src != "server" { return }
        if let best {
            if let suspect, suspect != best.id { log("\(k) server id \(suspect) rejected"); edit(k) { $0.badServer = suspect } }
            store(k, id: best.id, src: suspect == best.id ? "server" : "search", conf: best.conf, ask: ask)
        }
        // الآيفون: مو متأكدين = كأننا ما لقيناه، وتبقى صورة السيرفر
        else if strict { if let suspect { edit(k) { $0.badServer = suspect } }; store(k, id: 0, src: "search", conf: 0, ask: ask) }
        // ما فيه دليل إن رقم السيرفر غلط (يمكن الاسم ترجمة ثانية): نثق فيه
        else if let suspect { store(k, id: suspect, src: "server", conf: 0.6, ask: ask) }
        // رقم قديم كان بتطابق الاسم والبحث الجديد ما لقى غيره: يبقى
        else if let old, old.id > 0, old.id != old.badServer { store(k, id: old.id, src: old.src == "server" ? "server" : "search", conf: 0.5, ask: ask) }
        else { store(k, id: 0, src: "search", conf: 0, ask: ask) }
    }

    /// كل أسماء العمل: الرسمي والأصلي والبديلة والترجمات
    private static func titles(_ o: [String: Any]) -> [String] {
        var t = ["title", "name", "original_title", "original_name"].compactMap { o[$0] as? String }
        let a = o["alternative_titles"] as? [String: Any]
        t += ((a?["titles"] ?? a?["results"]) as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
        t += ((o["translations"] as? [String: Any])?["translations"] as? [[String: Any]] ?? []).compactMap { ($0["data"] as? [String: Any]).flatMap { ($0["title"] ?? $0["name"]) as? String } }
        return t.filter { !$0.isEmpty }
    }

    /// رقم السيرفر نثق فيه، إلا لو الاسم والسنة الاثنين ما لهم علاقة (رقم فيلم محطوط على مسلسل، أو غلطة مزود)
    private static func plausible(_ o: [String: Any], _ p: TitleMatch.Parsed, series: Bool) -> Bool {
        let ts = titles(o), sim = p.candidates.flatMap { c in ts.map { TitleMatch.similarity(c.text, $0) } }.max() ?? 0
        if sim >= 0.6 { return true }
        guard let want = p.year, let got = intYear(o[series ? "first_air_date" : "release_date"] as? String) else {
            // ما فيه سنة: اسم بنفس اللغة وما يشبه أبدا = غلط
            let same = p.candidates.contains { c in ts.contains { TitleMatch.isArabic($0) == (c.lang == .ar) } }
            return !(same && sim < 0.35)
        }
        return abs(want - got) <= 1 || (series && want > got)
    }

    // MARK: الصور (طلب واحد: الشعار والبوستر والخلفية والاسم الرسمي والقصة)

    private static var app: TitleMatch.Lang { AppLang.isArabic ? .ar : .en }

    /// يرجع السجل بصوره. nil = فشل مؤقت. id = 0 ما لقينا العمل
    @discardableResult
    static func art(_ v: Vod, info: [String: Any]? = nil) async -> Record? {
        guard let id = await resolve(v, info: info) else { return nil }
        let k = item(v), la = app
        guard id > 0 else { return record(v) ?? Record() }
        func fresh() -> Record? {
            guard let r = lock.withLock({ mem[k] }), r.id == id, let at = r.artAt, r.title[la.rawValue] != nil else { return nil }
            // ناقص شي (شعار مثلا)؟ نعيد السؤال كل أسبوع، يمكن انضاف
            return !r.logos.isEmpty && !r.poster.isEmpty && !r.backdrop.isEmpty || Date().timeIntervalSince(at) < 7 * 86400 ? r : nil
        }
        if let r = fresh() { log("\(k) art cache hit"); return r }
        await once("art:\(k):\(id):\(la.rawValue)") { await loadArt(v, k, id, la) }
        // الطلب فشل وعندنا صوره من قبل: تبقى
        return fresh() ?? record(v).flatMap { $0.id == id && $0.artAt != nil ? $0 : nil }
    }

    private static func loadArt(_ v: Vod, _ k: String, _ id: Int, _ la: TitleMatch.Lang) async {
        let kind = v.isSeries ? "tv" : "movie"
        let rep = await fetch("/\(kind)/\(id)", ["append_to_response": "images", "include_image_language": "ar,en,null"], lang: la == .ar ? "ar" : "en-US")
        if case .missing = rep { edit(k) { if $0.id == id { $0.dropArt(); $0.id = 0; $0.src = "search"; $0.at = Date() } }; return }
        guard case .ok(let o) = rep else { return }
        let im = o["images"] as? [String: Any] ?? [:]
        func list(_ n: String) -> [[String: Any]] { (im[n] as? [[String: Any]] ?? []).filter { (($0["file_path"] as? String) ?? "").hasPrefix("/") } }
        func num(_ x: [String: Any], _ n: String) -> Double { (x[n] as? NSNumber)?.doubleValue ?? 0 }
        func lang(_ x: [String: Any]) -> String { x["iso_639_1"] as? String ?? "" }
        func path(_ x: [String: Any]?) -> String? { x?["file_path"] as? String }
        func votes(_ a: [String: Any], _ b: [String: Any]) -> Bool { num(a, "vote_average") != num(b, "vote_average") ? num(a, "vote_average") > num(b, "vote_average") : num(a, "width") > num(b, "width") }

        // بوستر بدون كتابة (ما يتلخبط مع الشعار) ← الرسمي
        var poster = path(list("posters").filter { lang($0).isEmpty }.sorted(by: votes).first) ?? (o["poster_path"] as? String)
        let wide = list("backdrops").filter { num($0, "width") >= 1280 }
        let backdrop = path((wide.isEmpty ? list("backdrops") : wide).filter { lang($0).isEmpty }.sorted(by: votes).first) ?? (o["backdrop_path"] as? String)
        // الشعارات بالترتيب: كلها احتياط لبعض. JPG مو شعار شفاف
        let orig = o["original_language"] as? String ?? "", want = TitleMatch.artLang(original: orig)
        // الآيفون: الأعمال العربية عربي، وغيرها إنجليزي (مهما كانت لغة التطبيق)
        let order = strict ? (want == "ar" ? ["ar", "", "en"] : ["en", "", "ar"]) : TitleMatch.logoOrder(original: orig, app: la)
        let logos = list("logos").filter { !(path($0) ?? "").lowercased().hasSuffix(".jpg") }.sorted {
            let a = order.firstIndex(of: lang($0)) ?? 9, b = order.firstIndex(of: lang($1)) ?? 9
            return a != b ? a < b : votes($0, $1)
        }
        if strict {
            // الأكثر تقييم أول: صورة قيمها واحد بـ ١٠ كانت تغلب البوستر المعروف
            func solid(_ x: [String: Any]) -> Double { let n = num(x, "vote_count"); return (num(x, "vote_average") * n + 5 * 4) / (n + 4) }
            func pick(_ l: String) -> String? {
                path(list("posters").filter { lang($0) == l && (l == want || num($0, "vote_count") > 0) }.max { solid($0) != solid($1) ? solid($0) < solid($1) : num($0, "width") < num($1, "width") })
            }
            // فيه اسم مرسوم بنفس اللغة ينحط فوقه؟ البوستر النظيف (ما يتكرر الاسم مرتين). غير كذا البوستر الرسمي بلغته.
            // ولا واحد (بس بوستر كوري مثلا) = صورة السيرفر
            let named = logos.first.map { lang($0) == want } ?? false
            poster = named ? pick("") ?? pick(want) : pick(want) ?? pick("")
        }
        var urls: [String] = []
        for l in logos.prefix(5) {
            let f = path(l) ?? ""
            if f.lowercased().hasSuffix(".svg") { urls.append(img + "w500" + f.dropLast(4) + ".png") }          // TMDB يرسم SVG كـ PNG شفاف بنفس الاسم
            else { if num(l, "width") > 500, num(l, "width") <= 3000 { urls.append(img + "original" + f) }; urls.append(img + "w500" + f) }
        }
        let title = (o["title"] as? String) ?? (o["name"] as? String) ?? ""
        setOverview(id, v.isSeries, la, o["overview"] as? String ?? "")
        edit(k) { r in
            guard r.id == id else { return }          // وصل رقم أصح والطلب شغال: ما نكتب فوقه
            r.artAt = Date(); r.lang = orig; r.title[la.rawValue] = title
            if let poster { r.poster = img + "original" + poster } else if strict { r.poster = "" }
            if let backdrop { r.backdrop = img + "original" + backdrop }
            r.logos = urls
        }
        log("\(k) art: original=\(orig) logo=\(logos.first.map { lang($0).isEmpty ? "none" : lang($0) } ?? "-") (\(logos.count)) poster=\(poster != nil) backdrop=\(backdrop != nil)")
    }

    // MARK: للواجهة

    /// رابط البوستر المحفوظ من قبل (بدون نت) — عشان الصفحة تبدأ تحمل الصورة من أول فريم
    static func cachedPoster(_ v: Vod) -> String? { record(v).flatMap { $0.poster.isEmpty ? nil : $0.poster } }
    static func cachedBackdrop(_ v: Vod) -> String? { record(v).flatMap { $0.backdrop.isEmpty ? nil : $0.backdrop } }
    /// nil = لسا ما نعرف، فاضية = ما فيه شعار
    static func cachedLogos(_ v: Vod) -> [String]? {
        guard let r = record(v) else { return nil }
        return !r.logos.isEmpty ? r.logos : r.artAt != nil || (r.id == 0 && r.src == "search") ? [] : nil
    }
    static func poster(_ v: Vod, info: [String: Any]? = nil) async -> String? { await art(v, info: info).flatMap { $0.poster.isEmpty ? nil : $0.poster } ?? cachedPoster(v) }
    static func backdrop(_ v: Vod, info: [String: Any]? = nil) async -> String? { await art(v, info: info).flatMap { $0.backdrop.isEmpty ? nil : $0.backdrop } ?? cachedBackdrop(v) }
    /// شعارات الاسم بالترتيب (الأول الأنسب، والباقي احتياط لو ما تحمل). nil = فشل مؤقت، فاضية = ما فيه
    static func logos(_ v: Vod, info: [String: Any]? = nil) async -> [String]? { await art(v, info: info)?.logos }

    /// الاسم ككتابة (لما ما فيه شعار): الرسمي بلغة التطبيق لو عرفناه، غير كذا اسم السيرفر منظف
    /// الآيفون: ما فيه اسم مرسوم = اسم السيرفر زي ما هو (بدون تغيير ولا اسم TMDB)
    static func title(_ v: Vod) -> String {
        if !isPad, cachedLogos(v)?.isEmpty ?? true { return serverName(v) }
        if let t = record(v)?.title[app.rawValue], !t.isEmpty { return t }
        return displayName(v.name)
    }

    static func serverName(_ v: Vod) -> String {
        let n = v.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? displayName(v.name) : n
    }
    /// الكتابة اللي تطلع مكان الاسم المرسوم (ما فيه، أو ما تحملت صورته)
    static func plainTitle(_ v: Vod) -> String { isPad ? title(v) : serverName(v) }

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
        let k = item(vod), kind = vod.isSeries ? "tv" : "movie"
        guard let id = await resolve(vod, info: info), id > 0 else { return [] }       // فشل مؤقت أو ما لقينا العمل
        if let r = record(vod), r.id == id, let c = r.yt { return c.isEmpty ? [] : order(c) }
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
        edit(k) { if $0.id == id { $0.yt = entries } }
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
        guard let c = record(vod)?.yt else { return [] }
        var r = Set<String>()
        for e in c.components(separatedBy: ",") {
            let p = e.split(separator: ":", maxSplits: 1).map(String.init)
            if p.count == 2, p[0] == "0" || p[0] == "2" { r.insert(p[1]) }
        }
        return r
    }

    /// بيانات فيديو يوتيوب (العنوان والقناة)
    private static func oembed(_ id: String) async -> [String: Any]? {
        guard let u = URL(string: "https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=" + id),
              let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    static func verticalTeaser(_ vod: Vod) async -> String? { let v = await verticalTeasers(vod); return v.0 ?? v.1 }

    /// تيزر/تريلر طولي من يوتيوب شورتس: (الرسمي — العنوان فيه official/رسمي، أي طولي مطابق). كل نتيجة نتأكد من عنوانها
    /// (oEmbed: فيها اسم الفيلم وكلمة تريلر/تيزر). فشل النت ما يتحفظ
    static func verticalTeasers(_ vod: Vod) async -> (String?, String?) {
        let k = item(vod), rid = record(vod)?.id
        // الآيفون: رسمي فقط. كلمة official بالعنوان يكتبها أي أحد — نقبل الطولي بس لو نزلته نفس القناة اللي نزلت تريلر/تيزر TMDB الرسمي
        var owners = Set<String>()
        if !isPad {
            if let c = record(vod)?.yc { return (c == "-" ? nil : c, nil) }
            let keys = officialKeys(vod)
            guard !keys.isEmpty else { return (nil, nil) }          // ما له فيديو رسمي نقارن فيه (بدون بحث)
            for id in keys.sorted().prefix(2) { if let a = await oembed(id)?["author_url"] as? String, !a.isEmpty { owners.insert(a.lowercased()) } }
            guard !owners.isEmpty else { return (nil, nil) }
        } else if let c = record(vod)?.yv {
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
            if !isPad {
                guard let a = o["author_url"] as? String, owners.contains(a.lowercased()), good.dropLast().contains(where: { t.contains($0) }) else { continue }          // نفس القناة، وتيزر/تريلر فعلا (مو «official clip»)
                official = id; break
            }
            if any == nil { any = id }
            if official == nil, t.contains("official") || t.contains("رسمي") { official = id; break }
        }
        if !isPad { edit(k) { if $0.id == rid { $0.yc = official ?? "-" } }; return (official, nil) }
        edit(k) { if $0.id == rid { $0.yv = (official ?? "-") + "|" + (any ?? "-") } }          // العمل تغير رقمه والبحث شغال: ما نحفظ
        return (official, any)
    }

    // MARK: الأسماء

    private static func parsed(_ raw: String) -> TitleMatch.Parsed {
        // (محفوظ بالذاكرة: تعابير نمطية كثيرة لكل اسم، والصفحات تطلبه مع كل رسمة)
        if let hit = lock.withLock({ cleaned[raw] }) { return hit }
        let r = TitleMatch.parse(raw)
        lock.lock(); if cleaned.count > 3000 { cleaned = [:] }; cleaned[raw] = r; lock.unlock()
        return r
    }
    nonisolated(unsafe) private static var cleaned: [String: TitleMatch.Parsed] = [:]

    /// اسم السيرفر منظف من الوسوم. واجهة عربية + اسم فيه عربي = العربي، غير كذا اللاتيني لو موجود
    static func displayName(_ raw: String) -> String {
        let p = parsed(raw)
        if AppLang.isArabic, let a = p.arabic { return a }
        if !p.name.isEmpty { return p.name }
        return p.arabic ?? raw
    }

    /// "4K | The Runner - مترجم (2026) 3D" → ("The Runner", "2026")
    static func clean(_ raw: String) -> (String, String?) {
        let p = parsed(raw)
        return (p.name.isEmpty ? raw : p.name, p.year.map { String($0) })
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
    /// المفتاح برقم TMDB نفسه: تصحح الرقم = بيانات جديدة، ونفس العمل عند مزودين = طلب واحد
    private static func vk(_ vod: Vod, _ id: Int) -> String { (vod.isSeries ? "tv:" : "movie:") + String(id) }
    fileprivate static func setOverview(_ id: Int, _ series: Bool, _ la: TitleMatch.Lang, _ t: String) {
        xSet("ov:\(la.rawValue):" + (series ? "tv:" : "movie:") + String(id), t.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// رابط الفيلم/المسلسل بموقع TMDB (للمشاركة) — nil = ما لقينا رقمه
    static func webURL(_ vod: Vod) async -> URL? {
        guard let id = await resolve(vod), id > 0 else { return nil }
        return URL(string: "https://www.themoviedb.org/\(vod.isSeries ? "tv" : "movie")/\(id)")
    }

    /// القصة بلغة التطبيق: عربي (لو موجودة بالعربي) أو إنجليزي — nil = ما فيه (تبقى قصة السيرفر)
    static func overview(_ vod: Vod) async -> String? {
        let ar = AppLang.isArabic
        guard let id = await resolve(vod), id > 0 else { return nil }
        let k = "ov:\(ar ? "ar" : "en"):" + vk(vod, id)
        if let c: String = xGet(k) { return c.isEmpty ? nil : c }
        guard let o = await get("/\(vod.isSeries ? "tv" : "movie")/\(id)", [:], lang: ar ? "ar" : "en-US") else { return nil }
        let t = (o["overview"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        xSet(k, t)
        return t.isEmpty ? nil : t
    }

    /// الطاقم: المخرج أول، وبعده الممثلين (بالترتيب) — صورة كل واحد (لو موجودة) واسم الشخصية
    static func credits(_ vod: Vod) async -> [TMDBPerson] {
        guard let id = await resolve(vod), id > 0 else { return [] }
        let k = "cr:" + vk(vod, id)
        if let c: [TMDBPerson] = xGet(k) { return c }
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

    /// حلقات موسم بأرقامها الفعلية: صورة لقطة، والوصف (عربي لو موجود، غير كذا إنجليزي)، والاسم والمدة وتاريخ العرض
    static func season(_ vod: Vod, _ n: Int) async -> [Int: TMDBEpisode] { await seasonOrFail(vod, n) ?? [:] }
    /// nil = فشل مؤقت (نعيد). فاضي = TMDB ما عنده هالموسم
    static func seasonOrFail(_ vod: Vod, _ n: Int) async -> [Int: TMDBEpisode]? {
        guard vod.isSeries, n >= 0 else { return [:] }
        guard let id = await resolve(vod) else { return nil }
        guard id > 0 else { return [:] }
        let arabic = AppLang.isArabic, k = "se:\(id):\(n):\(arabic)"
        if let c: [Int: TMDBEpisode] = xGet(k) { return c }
        await once(k) {
            // وصف الحلقة بلغة التطبيق: العربي (لو موجود) — التطبيق إنجليزي = إنجليزي بس
            async let arabicReply = fetch("/tv/\(id)/season/\(n)", [:], lang: arabic ? "ar" : "")
            let en = await fetch("/tv/\(id)/season/\(n)", [:]), ar = await arabicReply
            func eps(_ r: Reply) -> [[String: Any]] {
                guard case .ok(let o) = r else { return [] }
                // season_number يتأكد إنها حلقات هالموسم
                return (o["episodes"] as? [[String: Any]] ?? []).filter { ($0["season_number"] as? Int ?? n) == n }
            }
            if case .failed = en, eps(ar).isEmpty { return }
            if case .failed = ar { return }
            var out: [Int: TMDBEpisode] = [:]
            for x in eps(en) + eps(ar) {
                guard let num = x["episode_number"] as? Int else { continue }
                let o = out[num]
                func pick(_ f: String, _ prev: String?) -> String { let v = x[f] as? String ?? ""; return v.isEmpty ? prev ?? "" : v }
                // «Episode 5» مو اسم: لو العربي فيه اسم فعلي ناخذه، والعكس
                func real(_ s: String?) -> String? { s.flatMap { $0.isEmpty || $0.range(of: #"^\s*(Episode|الحلقة)\s*\d+\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil ? nil : $0 } }
                let name = real(o?.name) ?? real(x["name"] as? String) ?? pick("name", o?.name)
                out[num] = TMDBEpisode(still: (x["still_path"] as? String).flatMap { $0.hasPrefix("/") ? "https://image.tmdb.org/t/p/w780" + $0 : nil } ?? o?.still ?? "",
                                       overview: pick("overview", o?.overview), name: name, runtime: x["runtime"] as? Int ?? o?.runtime ?? 0, air: pick("air_date", o?.air))
            }
            log("tv \(id) season \(n): \(out.count) episodes, stills \(out.values.filter { !$0.still.isEmpty }.count)")
            xSet(k, out)
        }
        return xGet(k)
    }

    /// كل الفيديوهات الرسمية على يوتيوب: التريلرات أول، بعدها التيزرات، والمقاطع والكواليس
    static func videos(_ vod: Vod) async -> [TMDBVideo] {
        guard let id = await resolve(vod), id > 0 else { return [] }
        let k = "vi:" + vk(vod, id)
        if let c: [TMDBVideo] = xGet(k) { return c }
        guard let o = await get("/\(vod.isSeries ? "tv" : "movie")/\(id)/videos", ["include_video_language": "en,ar,null"]) else { return [] }
        let order = ["Trailer": 0, "Teaser": 1, "Clip": 2, "Featurette": 3, "Behind the Scenes": 4]
        let vids = (o["results"] as? [[String: Any]] ?? [])
            .filter { ($0["site"] as? String) == "YouTube" && order[$0["type"] as? String ?? ""] != nil && !(($0["key"] as? String) ?? "").isEmpty }
            // الآيفون: التريلر والتيزر الرسمي بس (بدون مقاطع وكواليس، ولا اللي TMDB ما علّم عليه رسمي)
            .filter { isPad || (($0["official"] as? Bool ?? false) && ["Trailer", "Teaser"].contains($0["type"] as? String ?? "")) }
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
        guard let id = await resolve(vod), id > 0 else { return nil }
        let k = "co:" + vk(vod, id)
        if let c: TMDBCollection = xGet(k) { return c }
        if let none: Bool = xGet(k + "-none"), none { return nil }
        guard let m = await get("/movie/\(id)", [:]) else { return nil }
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
