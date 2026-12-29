import Foundation
import os

/// اتصال سيرفر Xtream Codes (نفس طلبات نسخة الأندرويد)
final class Xtream: @unchecked Sendable {
    let acc: Account
    /// كل عناوين الخادم: الأساسي أول، والباقي بدائل تنجرّب تلقائياً لو الحالي ما اشتغل
    let hosts: [String]
    private let lock = NSLock()
    nonisolated(unsafe) private var _base: String
    /// العنوان اللي شغال الحين (يتبدل لما يفشل)
    var base: String { lock.lock(); defer { lock.unlock() }; return _base }
    private let session: URLSession

    /// «+» بالاسم أو كلمة المرور: URLComponents يخليها زي ما هي والسيرفر يقراها مسافة = دخول غلط. نرمزها %2B (زي الأندرويد)
    static func plusSafe(_ q: String?) -> String? { q?.replacingOccurrences(of: "+", with: "%2B") }

    static func normalize(_ s: String) -> String {
        var b = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty { return "" }
        if !b.lowercased().hasPrefix("http") { b = "http://" + b }
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    init(_ acc: Account) {
        self.acc = acc
        let hs = acc.servers.isEmpty ? [Xtream.normalize(acc.server)] : acc.servers
        hosts = hs
        // العنوان اللي نجح قبل بهالجلسة يبقى (بعد الدخول أو التبديل كنا نرجع للأول ولو كان ميت = ٤٥ ثانية انتظار لكل طلب)
        _base = Self.goodLock.withLock({ Self.good[Self.hostKey(hs)] }).flatMap { hs.contains($0) ? $0 : nil } ?? hs[0]
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 45                  // قوائم الأفلام كبيرة على بعض السيرفرات
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil                      // الروابط فيها كلمة المرور: ما تنحفظ بكاش الشبكة على الجهاز
        session = URLSession(configuration: cfg)
    }

    /// آخر عنوان نجح لكل مجموعة عناوين (بالذاكرة: كل تشغيل للتطبيق يبدأ من الأساسي)
    nonisolated(unsafe) private static var good: [String: String] = [:]
    private static let goodLock = NSLock()
    private static func hostKey(_ hs: [String]) -> String { hs.joined(separator: "|") }
    private func use(_ h: String) {
        lock.withLock { _base = h }
        Self.goodLock.withLock { Self.good[Self.hostKey(hosts)] = h }
    }

    /// الاتصالات المفتوحة ماتت (رجعنا من خلفية طويلة أو تبدلت الشبكة): الطلب الجاي يفتح اتصال جديد بدل ما ينتظر على الميت
    func freshConnections() async { await session.flush() }

    private var up: String {
        // «/» داخل الاسم أو كلمة المرور لازم تترمز، وإلا الرابط ينقسم غلط
        let ok = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let u = acc.username.addingPercentEncoding(withAllowedCharacters: ok) ?? acc.username
        let p = acc.password.addingPercentEncoding(withAllowedCharacters: ok) ?? acc.password
        return "\(u)/\(p)"
    }

    /// المشغل فشل (الخادم خرب): نبدل لعنوان بديل. يرجع الرابط بالعنوان الجديد أو nil لو ما فيه بديل
    func switchHost(from url: URL) -> URL? {
        let s = url.absoluteString
        guard let cur = hosts.first(where: { s.hasPrefix($0 + "/") }) else {
            // رابط محفوظ بالسجل من خادم قديم (تغير العنوان، أو من جهاز ثاني): نفس المسار على الخادم الحالي
            guard let r = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath, r.count > 1 else { return nil }
            return URL(string: base + r)
        }
        guard hosts.count > 1, let i = hosts.firstIndex(of: cur) else { return nil }
        let next = hosts[(i + 1) % hosts.count]
        guard next != cur else { return nil }
        use(next)
        return URL(string: next + s.dropFirst(cur.count))
    }

    /// فيه عنوان ثاني نجربه لهالرابط؟
    func canSwitch(from url: URL) -> Bool {
        let s = url.absoluteString
        return hosts.count > 1 || !hosts.contains { s.hasPrefix($0 + "/") }
    }

    // MARK: آخر عنوان اشتغل عليه البث (محفوظ: كان كل فتح للتطبيق يبدأ من الأساسي ولو كان ما يبث، ويعيد نفس الانتظار)
    private func hostIndex(_ url: URL) -> Int? { let s = url.absoluteString; return hosts.firstIndex { s.hasPrefix($0 + "/") } }
    /// الرابط على العنوان اللي بث آخر مرة
    func preferred(_ url: URL) -> URL {
        guard hosts.count > 1, let i = hostIndex(url), let j = (UserDefaults.standard.dictionary(forKey: "streamHost") as? [String: Int])?[acc.id],
              j != i, hosts.indices.contains(j) else { return url }
        return URL(string: hosts[j] + url.absoluteString.dropFirst(hosts[i].count)) ?? url
    }
    /// بدأ البث من هالعنوان
    func streamed(_ url: URL) {
        guard hosts.count > 1, let i = hostIndex(url) else { return }
        var d = (UserDefaults.standard.dictionary(forKey: "streamHost") as? [String: Int]) ?? [:]
        if d[acc.id] != i { d[acc.id] = i; UserDefaults.standard.set(d, forKey: "streamHost") }
    }

    /// جرّب العنوان الحالي، ولو فشل جرّب الباقي (مرة وحدة لكل عنوان، ورا بعض)، والناجح يصير الحالي.
    /// [library]: القوائم والأقسام. رد 401/403/404 أو صفحة ويب من عنوان واحد ما يعني الاشتراك مرفوض (العنوان نفسه ممكن محجوب أو متغير):
    /// نجرّب الباقي قبل ما نقول «تعذر». كان أول 4xx يوقف كل شي والعناوين الثانية شغالة.
    /// التفاصيل تبقى مثل قبل (4xx ما ينتقل) عشان ما تزيد الطلبات. و429 = السيرفر يطلب نهدأ: نوقف
    private func failover<T>(library: Bool = false, _ run: (String) async throws -> T) async throws -> T {
        var last: Error?
        let cur = base
        for h in [cur] + hosts.filter({ $0 != cur }) {
            do {
                try Task.checkCancellation()
                let r: T
                do { r = try await run(h) } catch let e as URLError where e.code == .networkConnectionLost {
                    // اتصال محفوظ قفله السيرفر وإحنا ساكتين: مرة ثانية على نفس العنوان باتصال جديد (مو عطل بالعنوان)
                    try Task.checkCancellation(); await freshConnections(); r = try await run(h)
                }
                use(h)
                return r
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                if let xe = error as? XError {
                    let next: Bool = switch xe {
                    case .http(let c): c >= 500 || (library && c != 429)
                    // «مرفوض» من عنوان واحد بالقوائم: نجرب الباقي (الدخول نفسه نجح قبل، فممكن العنوان قديم)
                    case .notLibrary, .badLogin: library
                    default: false
                    }
                    guard next else { throw error }
                    last = error; continue
                }
                // رد السيرفر الصريح أوضح من «ما فيه اتصال»: ما نخلي عنوان ميت يغطي على السبب
                if !(last is XError) { last = error }
            }
        }
        throw last ?? XError.badServer
    }

    // MARK: روابط التشغيل
    func liveURL(_ id: String, fmt: String = "m3u8") -> URL? { URL(string: "\(base)/live/\(up)/\(id).\(fmt)") }
    func vodURL(_ id: String, ext: String) -> URL? { URL(string: "\(base)/movie/\(up)/\(id).\(ext)") }
    func episodeURL(_ id: String, ext: String) -> URL? { URL(string: "\(base)/series/\(up)/\(id).\(ext)") }

    // MARK: الطلبات
    /// عداد التحديث: كم نزل من القائمة (0…1، أو سالب = الحجم مو معروف وهذا كم بايت نزل)
    typealias Progress = @Sendable (Double) -> Void

    private func api(_ action: String?, _ extra: [String: String] = [:], library: Bool = false, again: Bool = false, progress: Progress? = nil) async throws -> Any {
        guard !acc.password.isEmpty else { throw XError.noPassword }          // Keychain لسا مقفل: السيرفر بيرفض أكيد، فما نطلب
        // تفاصيل فيلم/مسلسل: نخزنها بالجهاز ٢٤ ساعة (الإعلان والتريلر والصفحة كلهم يطلبون نفس الشي) + ما نكرر الطلب لو فشل قبل شوي
        let cacheable = progress == nil && (action == "get_vod_info" || action == "get_series_info")
        let key = "\(acc.id)|\(hosts[0])|\(acc.username)|\(action ?? "")|\(extra.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&"))"
        if cacheable {
            if let c = InfoCache.read(key, series: action == "get_series_info") { return c }
            // [again]: إعادة مقصودة. كانت الإعادة بعد ٠٫٨ ث تلقى «فشل قبل شوي» وترجع بدون ما تسأل السيرفر أصلا
            if !again, let e = InfoCache.recentlyFailed(key) { throw e }
        }
        // كل الطلبات تمر من بوابة: أقصى طلبين بنفس الوقت وبينها فاصل صغير — بعض السيرفرات تحظر الحساب لو كثرت الطلبات
        try await RequestGate.shared.enter(first: library)
        defer { Task { await RequestGate.shared.leave() } }
        do {
            let r = try await failover(library: library) { h in
                let t0 = Date()
                do {
                    let v = try await apiOnce(h, action, extra, progress: progress)
                    guard library else { return v }
                    let rows = try Self.rows(v)
                    NetLog.add(action, host: hosts.firstIndex(of: h) ?? 0, of: hosts.count, "ok rows=\(rows.count)", t0)
                    return rows
                } catch { NetLog.add(action, host: hosts.firstIndex(of: h) ?? 0, of: hosts.count, NetLog.code(error), t0); throw error }
            }
            // نحفظ التفاصيل الصحيحة بس. رد فاضي ([] من سيرفر مشغول) كان ينحفظ ٢٤ ساعة = الصفحة بدون قصة ولا حلقات طول اليوم
            if cacheable { if Self.usable(r, series: action == "get_series_info") { InfoCache.write(key, r) } }
            return r
        } catch {
            if cacheable, !Self.offline(error) { InfoCache.markFailed(key, error) }
            throw error
        }
    }

    /// ينحفظ بالجهاز؟ مسلسل بدون حلقات ما ينحفظ (كانت صفحته تبقى بدون حلقات ٢٤ ساعة)
    private static func usable(_ r: Any, series: Bool) -> Bool {
        guard let o = r as? [String: Any] else { return false }
        if series { return !((o["episodes"] as? [String: Any]) ?? [:]).isEmpty || !((o["episodes"] as? [Any]) ?? []).isEmpty }
        return !((o["info"] as? [String: Any]) ?? [:]).isEmpty
    }
    /// ما فيه نت (الطلب ما وصل السيرفر أصلا) أو انلغى: ما نعتبره رفض — وإلا التفاصيل تبقى مقفلة ١٠ دقايق بعد ما يرجع النت
    private static func offline(_ e: Error) -> Bool {
        if e is CancellationError { return true }
        guard let u = e as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cancelled, .internationalRoamingOff].contains(u.code)
    }

    private func apiOnce(_ host: String, _ action: String?, _ extra: [String: String], progress: Progress?) async throws -> Any {
        guard var c = URLComponents(string: "\(host)/player_api.php") else { throw XError.badServer }
        var q = [URLQueryItem(name: "username", value: acc.username), URLQueryItem(name: "password", value: acc.password)]
        if let action { q.append(URLQueryItem(name: "action", value: action)) }
        for (k, v) in extra { q.append(URLQueryItem(name: k, value: v)) }
        c.queryItems = q
        c.percentEncodedQuery = Xtream.plusSafe(c.percentEncodedQuery)
        guard let url = c.url else { throw XError.badServer }
        var req = URLRequest(url: url)
        if action == nil { req.timeoutInterval = 8 }
        // الطلبات العادية: طلب عادي بدون أي إضافات — العداد بس لقوائم التحديث
        guard let progress else {
            let (data, resp) = try await session.data(for: req)
            return try Self.json(data, resp)
        }
        let grab = TaskGrab()
        let poll: Task<Void, Never>? = Optional(progress).map { p in
            Task {
                while !Task.isCancelled {
                    if let t = grab.task {
                        let got = t.countOfBytesReceived, all = t.countOfBytesExpectedToReceive
                        if got > 0 { p(all > 0 ? Double(got) / Double(all) : -Double(got)) }
                    }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }
        defer { poll?.cancel() }
        let (data, resp) = try await session.data(for: req, delegate: grab)
        return try Self.json(data, resp)
    }

    private static func json(_ data: Data, _ resp: URLResponse) throws -> Any {
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw XError.http(h.statusCode) }
        guard let v = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { throw XError.notLibrary }
        return v
    }

    /// القوائم لازم تكون مصفوفة. كائن فيه auth=0 = الاشتراك مرفوض. أي شي ثاني = مو قائمة (كان ينحسب «٠ قناة» ونجاح)
    private static func rows(_ v: Any) throws -> [[String: Any]] {
        if let a = v as? [[String: Any]] { return a }
        if let a = v as? [Any] { return a.compactMap { $0 as? [String: Any] } }
        if let o = v as? [String: Any], let ui = o["user_info"] as? [String: Any], !accepted(ui) { throw XError.badLogin }
        throw XError.notLibrary
    }

    private func list(_ action: String, _ extra: [String: String] = [:], progress: Progress? = nil) async throws -> [[String: Any]] {
        (try await api(action, extra, library: true, progress: progress) as? [[String: Any]]) ?? []
    }

    /// تسجيل الدخول: يرجع معلومات الاشتراك
    /// كل العناوين تنجرّب مع بعض بنفس الوقت (مو وحدة ورا الثانية): أول سيرفر يرد بدخول صحيح يصير الحالي.
    /// كل سيرفر له ١٥ ثانية (مثل الأندرويد تقريباً) — السيرفرات البطيئة كانت تاخذ أكثر من ٥ ثواني = «انتهت مهلة الطلب»
    func login() async throws -> [String: Any] {
        let hs = hosts
        let (host, data): (String, Data) = try await withThrowingTaskGroup(of: Result<(String, Data), Error>.self) { g in
            for h in hs {
                g.addTask { [self] in
                    do { return .success((h, try await self.loginData(h))) } catch { return .failure(error) }
                }
            }
            // الناجح = سيرفر أكد الدخول نفسه (auth). رد «مرفوض» من واحد ما يوقف الباقي: ممكن عنوان قديم أو قاعدة بياناته متأخرة
            var why: [XError] = []
            for try await r in g {
                switch r {
                case .success(let v): g.cancelAll(); return v
                case .failure(let e): if let x = e as? XError { why.append(x) }
                }
            }
            try Task.checkCancellation()
            throw Self.reason(why)
        }
        use(host)
        guard let o = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any],
              let ui = o["user_info"] as? [String: Any] else { throw XError.badLogin }
        return ui
    }

    /// كل العناوين فشلت: السبب الأوضح للمستخدم. رفض صريح للدخول، ثم زحمة، ثم أي رد خطأ، ثم ما فيه اتصال
    static func reason(_ all: [XError]) -> XError {
        func rank(_ e: XError) -> Int {
            switch e {
            case .badLogin, .http(401), .http(403), .http(404): return 0          // لوحات كثيرة ترد 404 على الدخول الغلط
            case .http(429): return 1
            case .http: return 2
            default: return 3
            }
        }
        guard let e = all.min(by: { rank($0) < rank($1) }) else { return .unreachable }
        return rank(e) == 0 ? .badLogin : e
    }

    /// السيرفر قبل الدخول؟ (بعضهم يرسل auth رقم، وبعضهم نص أو true، وبعضهم ما يرسله)
    static func accepted(_ ui: [String: Any]) -> Bool { !["0", "false"].contains(ui.str("auth").lowercased()) }

    /// رد سيرفر واحد لتسجيل الدخول (يرمي خطأ لو ما رد، أو رد بشي مو حساب Xtream)
    private func loginData(_ host: String) async throws -> Data {
        guard var c = URLComponents(string: "\(host)/player_api.php") else { throw XError.badServer }
        c.queryItems = [URLQueryItem(name: "username", value: acc.username), URLQueryItem(name: "password", value: acc.password)]
        c.percentEncodedQuery = Xtream.plusSafe(c.percentEncodedQuery)
        guard let url = c.url else { throw XError.badServer }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw XError.http(h.statusCode) }
        guard let o = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any],
              let ui = o["user_info"] as? [String: Any] else { throw XError.badServer }
        guard Self.accepted(ui) else { throw XError.badLogin }
        return data
    }

    func liveCategories() async throws -> [Category] {
        try await list("get_live_categories").map { Category(id: $0.str("category_id"), name: $0.str("category_name")) }.uniqued()
    }
    func liveStreams(progress: Progress? = nil) async throws -> [Channel] {
        try await list("get_live_streams", progress: progress).map {
            Channel(id: $0.str("stream_id"), num: $0.int("num"), name: $0.str("name"), icon: $0.str("stream_icon"),
                    categoryId: $0.str("category_id"), epgId: $0.str("epg_channel_id"))
        }.uniqued()
    }
    func vodCategories(series: Bool) async throws -> [Category] {
        try await list(series ? "get_series_categories" : "get_vod_categories").map { Category(id: $0.str("category_id"), name: $0.str("category_name")) }.uniqued()
    }
    func movies(progress: Progress? = nil) async throws -> [Vod] {
        try await list("get_vod_streams", progress: progress).map { (o: [String: Any]) -> Vod in
            var v = Vod(id: o.str("stream_id"), name: o.str("name"), icon: o.str("stream_icon"), categoryId: o.str("category_id"),
                ext: o.str("container_extension").isEmpty ? "mp4" : o.str("container_extension"), rating: o.str("rating"),
                isSeries: false, added: o.int("added"), genre: o.str("genre").isEmpty ? nil : o.str("genre"))
            v.meta(o); return v
        }.uniqued()
    }
    func series(progress: Progress? = nil) async throws -> [Vod] {
        try await list("get_series", progress: progress).map { (o: [String: Any]) -> Vod in
            var v = Vod(id: o.str("series_id"), name: o.str("name"), icon: o.str("cover"), categoryId: o.str("category_id"),
                ext: "", rating: o.str("rating"), isSeries: true, added: o.int("last_modified"),
                genre: o.str("genre").isEmpty ? nil : o.str("genre"))
            v.meta(o); return v
        }.uniqued()
    }

    // تفاصيل الفيلم/المسلسل: تنحفظ بالذاكرة (الإعلان بالرئيسية وتريلره وصفحة الفيلم يستخدمون نفس الرد —
    // قبل: كل واحد يطلبها لحاله = طلبات زيادة على السيرفر، ولو رفض واحد منها تختفي القصة بصفحة الفيلم)
    private static let infoLock = NSLock()
    nonisolated(unsafe) private static var vodCache: [String: [String: Any]] = [:]
    nonisolated(unsafe) private static var seriesCache: [String: (info: [String: Any], seasons: [Int: [Episode]])] = [:]
    private func cacheKey(_ id: String) -> String { "\(hosts[0])|\(acc.username)|\(id)" }

    /// معلومات المسلسل + الحلقات مرتبة حسب الموسم
    func seriesInfo(_ id: String) async throws -> (info: [String: Any], seasons: [Int: [Episode]]) {
        let k = cacheKey(id)
        if let hit = Self.locked({ Self.seriesCache[k] }) { return hit }
        let t = Self.locked { () -> Task<InfoBox, Error> in
            if let t = Self.seriesFlight[k] { return t }
            let t = Task { let r = try await self.loadSeriesInfo(id, k); return InfoBox(info: r.info, seasons: r.seasons) }
            Self.seriesFlight[k] = t
            return t
        }
        defer { Self.locked { if Self.seriesFlight[k] == t { Self.seriesFlight[k] = nil } } }
        let b = try await t.value
        return (b.info, b.seasons)
    }
    private func loadSeriesInfo(_ id: String, _ k: String) async throws -> (info: [String: Any], seasons: [Int: [Episode]]) {
        var r: (info: [String: Any], seasons: [Int: [Episode]])
        do { r = try await fetchSeriesInfo(id) } catch {
            // السيرفر رفض/تأخر مرة: نعيد مرة وحدة بعد لحظة
            try await Task.sleep(for: .milliseconds(800))
            r = try await fetchSeriesInfo(id, again: true)
        }
        if r.seasons.isEmpty {          // رد بدون حلقات (السيرفر مشغول؟): محاولة ثانية، زي الأفلام
            try await Task.sleep(for: .milliseconds(800))
            if let x = try? await fetchSeriesInfo(id, again: true), !x.seasons.isEmpty || r.info.isEmpty { r = x }
        }
        if !r.seasons.isEmpty { Self.locked { Self.seriesCache[k] = r } }
        return r
    }
    /// المكتبة تحدثت: تفاصيل المسلسلات اللي بالذاكرة ممكن ناقصها حلقات
    static func forgetSeries() { locked { seriesCache = [:] } }

    /// رابط صورة صالح من السيرفر (نص أو قائمة). "/abc.jpg" = مسار TMDB
    static func picture(_ x: Any?) -> String? {
        let s = ((x as? String) ?? (x as? [Any])?.first as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("//") { return "https:" + s }
        if s.hasPrefix("/"), s.range(of: #"^/[A-Za-z0-9]{12,}\.(jpg|jpeg|png|webp)$"#, options: [.regularExpression, .caseInsensitive]) != nil { return "https://image.tmdb.org/t/p/w780" + s }
        return s.lowercased().hasPrefix("http") && CachedImage.imageURL(s) != nil ? s : nil
    }

    private func fetchSeriesInfo(_ id: String, again: Bool = false) async throws -> (info: [String: Any], seasons: [Int: [Episode]]) {
        guard let o = try await api("get_series_info", ["series_id": id], again: again) as? [String: Any] else { return ([:], [:]) }
        let info = o["info"] as? [String: Any] ?? [:]
        var out: [Int: [Episode]] = [:]
        func add(_ season: Int, _ arr: [[String: Any]]) {
            for e in arr {
                let inf = e["info"] as? [String: Any] ?? [:]
                let s = e.int("season") > 0 ? e.int("season") : season
                // السيرفر ما أرسل رقم الحلقة؟ من اسمها (S01E05 / الحلقة 5) — مو من ترتيبها
                let num = e.int("episode_num") > 0 ? e.int("episode_num") : TitleMatch.episodeNumber(e.str("title")) ?? 0
                let pics = [inf["movie_image"], inf["still_path"], inf["cover_big"], inf["cover"], inf["thumbnail"], inf["image"], e["movie_image"], e["cover"], e["still_path"]].compactMap { Self.picture($0) }
                // بدون رقم ما ينشغل، ورقمين فاضيين كانوا ينحسبون حلقة وحدة مكررة
                let eid = [e.str("id"), e.str("stream_id"), e.str("episode_id")].first { !$0.isEmpty } ?? ""
                guard !eid.isEmpty else { continue }
                out[s, default: []].append(Episode(
                    id: eid, season: s, num: num, title: e.str("title"),
                    ext: e.str("container_extension").isEmpty ? "mp4" : e.str("container_extension"),
                    plot: inf.str("plot"), image: pics.first ?? "", duration: inf.str("duration"), more: Array(pics.dropFirst())))
            }
        }
        if let eps = o["episodes"] as? [String: Any] {
            // الموسم قائمة حلقات، أو كائن {"0": حلقة، "1": حلقة}
            for (k, v) in eps { add(Int(k) ?? 1, v as? [[String: Any]] ?? (v as? [String: Any])?.values.compactMap { $0 as? [String: Any] } ?? []) }
        } else if let eps = o["episodes"] as? [[[String: Any]]] {
            for (i, arr) in eps.enumerated() { add(i + 1, arr) }
        } else if let eps = o["episodes"] as? [[String: Any]] {
            add(1, eps)          // قائمة وحدة، والموسم مكتوب داخل كل حلقة
        }
        for k in out.keys { out[k] = out[k]?.uniqued().sorted { $0.num < $1.num } }
        return (info, out)
    }

    /// نفس الفيلم مطلوب من أكثر من مكان بنفس اللحظة (الإعلان + تريلره + الصفحة) = طلب واحد والكل ينتظره
    func vodInfo(_ id: String) async throws -> [String: Any] {
        let k = cacheKey(id)
        if let hit = Self.locked({ Self.vodCache[k] }) { return hit }
        let t = Self.locked { () -> Task<InfoBox, Error> in
            if let t = Self.vodFlight[k] { return t }
            let t = Task { InfoBox(info: try await self.loadVodInfo(id, k)) }
            Self.vodFlight[k] = t
            return t
        }
        defer { Self.locked { if Self.vodFlight[k] == t { Self.vodFlight[k] = nil } } }
        return try await t.value.info
    }
    private struct InfoBox: @unchecked Sendable { var info: [String: Any]; var seasons: [Int: [Episode]] = [:] }
    nonisolated(unsafe) private static var vodFlight: [String: Task<InfoBox, Error>] = [:]
    nonisolated(unsafe) private static var seriesFlight: [String: Task<InfoBox, Error>] = [:]
    @discardableResult private static func locked<T>(_ f: () -> T) -> T { infoLock.lock(); defer { infoLock.unlock() }; return f() }

    private func loadVodInfo(_ id: String, _ k: String) async throws -> [String: Any] {
        var r: [String: Any]
        do { r = try await fetchVodInfo(id) } catch {
            try await Task.sleep(for: .milliseconds(800))
            r = try await fetchVodInfo(id, again: true)
        }
        if r.isEmpty {          // رد فاضي (السيرفر مشغول؟): محاولة ثانية
            try await Task.sleep(for: .milliseconds(800))
            r = (try? await fetchVodInfo(id, again: true)) ?? [:]
        }
        if !r.isEmpty { Self.locked { Self.vodCache[k] = r } }
        return r
    }

    private func fetchVodInfo(_ id: String, again: Bool = false) async throws -> [String: Any] {
        guard let o = try await api("get_vod_info", ["vod_id": id], again: again) as? [String: Any] else { return [:] }
        return o["info"] as? [String: Any] ?? [:]
    }
}

enum XError: LocalizedError {
    case badServer, badLogin, http(Int), unreachable, notLibrary, noPassword, noCategories
    var errorDescription: String? {
        switch self {
        case .badServer: return String(localized: "عنوان الخادم غير صحيح")
        case .badLogin: return String(localized: "اسم المستخدم أو كلمة المرور غير صحيحة")
        case .http(429): return String(localized: "السيرفر مشغول (429) — انتظر دقيقة")
        case .http(let c) where c == 401 || c == 403: return String(localized: "السيرفر رفض الطلب (\(c))")
        case .http(let c): return String(localized: "رد الخادم بخطأ (\(c))")
        case .notLibrary: return String(localized: "رد السيرفر مو مفهوم")
        case .noPassword: return String(localized: "كلمة المرور مقفلة — اقفل الجوال وافتحه")
        case .noCategories: return String(localized: "وصلت القائمة بدون أقسامها")
        case .unreachable: return String(localized: "ما رد أي سيرفر — تأكد من الاتصال أو جرّب بعد شوي")
        }
    }
}


/// يمسك طلب التنزيل نفسه (عشان نقرا كم نزل منه للعداد)
final class TaskGrab: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var t: URLSessionTask?
    var task: URLSessionTask? { lock.lock(); defer { lock.unlock() }; return t }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { lock.lock(); t = task; lock.unlock() }
}


/// سجل طلبات القوائم: أي عنوان (رقمه)، كود الرد أو الخطأ، والوقت. بدون روابط ولا أسماء ولا بيانات دخول
enum NetLog {
    private static let log = Logger(subsystem: "com.urrox.player", category: "library")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var lines: [String] = []
    static func code(_ e: Error) -> String {
        switch e {
        case XError.http(let c): return "HTTP \(c)"
        case XError.badLogin: return "auth=0"
        case XError.notLibrary: return "not-a-list"
        case let u as URLError: return "URLError \(u.code.rawValue)"
        case is CancellationError: return "cancelled"
        default: return "\((e as NSError).domain) \((e as NSError).code)"
        }
    }
    static func add(_ action: String?, host: Int, of n: Int, _ what: String, _ t0: Date) {
        let s = "\(action ?? "login") host \(host + 1)/\(n) \(what) \(String(format: "%.1f", Date().timeIntervalSince(t0)))s"
        lock.withLock { lines.append(s); if lines.count > 60 { lines.removeFirst() } }
        log.notice("\(s, privacy: .public)")
    }
    static func take() -> [String] { lock.withLock { let l = lines; lines = []; return l } }
}

/// رسالة قصيرة للمستخدم عن سبب فشل التحديث
func whyFailed(_ e: Error) -> String {
    if let x = e as? XError { return x.localizedDescription }
    guard let u = e as? URLError else { return String(localized: "رد السيرفر مو مفهوم") }
    switch u.code {
    case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return String(localized: "ما فيه إنترنت")
    case .timedOut: return String(localized: "السيرفر ما رد بالوقت")
    default: return String(localized: "تعذر الاتصال بالسيرفر (\(u.code.rawValue))")
    }
}

/// بوابة الطلبات للسيرفر: أقصى طلبين بنفس الوقت، وبين كل بداية طلب وثانية ٢٠٠ ملي ثانية
actor RequestGate {
    static let shared = RequestGate()
    private var running = 0
    private var last = Date.distantPast
    private var waiters: [(id: UUID, go: CheckedContinuation<Bool, Never>)] = []
    /// [first]: قوائم المكتبة قدام طلبات التفاصيل اللي تنتظر (نفس العدد: اثنين بس بنفس الوقت)
    /// يرمي CancellationError لو انلغى الطلب وهو ينتظر (سكرت الصفحة): كان يبقى بالطابور وياخذ دور وينطلب على الفاضي
    func enter(first: Bool = false) async throws {
        try Task.checkCancellation()
        if running >= 2 {
            let id = UUID()
            let mine = await withTaskCancellationHandler {
                await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                    if Task.isCancelled { c.resume(returning: false); return }
                    if first { waiters.insert((id, c), at: 0) } else { waiters.append((id, c)) }
                }
            } onCancel: { Task { await self.drop(id) } }
            guard mine else { throw CancellationError() }
        } else { running += 1 }
        let wait = 0.2 - Date().timeIntervalSince(last)
        last = Date().addingTimeInterval(max(wait, 0))
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        // وصل دوره بنفس لحظة الإلغاء: يرجع الدور (المنادي ما يرجعه لأن الدخول فشل)
        if Task.isCancelled { leave(); throw CancellationError() }
    }
    private func drop(_ id: UUID) {
        guard let i = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: i).go.resume(returning: false)
    }
    func leave() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().go.resume(returning: true) }
    }
}

/// تخزين تفاصيل الأفلام/المسلسلات بالجهاز (٢٤ ساعة)
enum InfoCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var failed: [String: (at: Date, why: Error)] = [:]
    private static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("xinfo", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static func file(_ key: String) -> URL {
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return dir.appendingPathComponent("\(h).json")
    }
    /// آخر مرة تحدثت قائمة المسلسلات: أي تفاصيل مسلسل محفوظة قبلها قديمة
    static func seriesChanged() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "seriesInfoSince"); Xtream.forgetSeries() }
    static func read(_ key: String, series: Bool = false) -> Any? {
        let f = file(key)
        guard let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              Date().timeIntervalSince(m) < 86_400, !series || m.timeIntervalSince1970 > UserDefaults.standard.double(forKey: "seriesInfoSince"), let d = try? Data(contentsOf: f) else { return nil }
        return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }
    static func write(_ key: String, _ v: Any) {
        guard JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v) else { return }
        try? d.write(to: file(key), options: .atomic)
    }
    static func markFailed(_ key: String, _ e: Error) { lock.withLock { failed[key] = (Date(), e) } }
    /// فشل قبل شوي؟ نرجع نفس السبب بدون طلب (الصفحة والإعلان والتريلر يطلبون نفس الشي ورا بعض).
    /// نص دقيقة: كانت ١٠ دقايق، فالصفحة تبقى فاضية والسيرفر رجع
    static func recentlyFailed(_ key: String) -> Error? {
        lock.withLock { failed[key].flatMap { Date().timeIntervalSince($0.at) < 30 ? $0.why : nil } }
    }
    static func forgetFailures() { lock.withLock { failed = [:] } }
}
