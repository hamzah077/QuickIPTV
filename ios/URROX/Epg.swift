import Foundation
import Observation
import SwiftUI

/// دليل البرامج (XMLTV خارجي) + تعرف تلقائي على القنوات.
/// نفس قواعد نسخة الأندرويد (Epg.kt): يتجاهل _ و - والجودة (HD/4K/1080p) و"Backup"، ويوحد Sports/Sport،
/// SD1 = 1، English 1 = 1EN، وبادئات الدول (FR: = نسخة القناة الفرنسية، TR:/USA: ما تنربط بالغلط).
@MainActor @Observable
final class Guide {
    static let shared = Guide()

    private nonisolated static let ttl: TimeInterval = 12 * 3600
    private static let urlsKey = "epgUrls"

    /// روابط الأدلة (تنضاف يدوي من الإعدادات ← دليل البرامج)
    /// (رابط دليل السيرفر فيه كلمة المرور: بالجهاز ينحفظ بدونها)
    var urls: [String] = (UserDefaults.standard.stringArray(forKey: Guide.urlsKey) ?? []).map { LinkMask.show($0, AppModel.shared.accounts) } {
        didSet { UserDefaults.standard.set(urls.map { LinkMask.hide($0, AppModel.shared.accounts) }, forKey: Guide.urlsKey) }
    }
    /// وقت آخر تعديل على الروابط (للمزامنة: الأحدث يفوز) — روابط قديمة بدون وقت = 1، ولا شي = 0
    var urlsTs: Int64 {
        let t = (UserDefaults.standard.object(forKey: "epgUrlsTs") as? NSNumber)?.int64Value ?? 0
        return t > 0 ? t : (urls.isEmpty ? 0 : 1)
    }
    private func touchUrls() {
        UserDefaults.standard.set(NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000)), forKey: "epgUrlsTs")
        SyncService.shared.kick()
    }
    /// المزامنة: روابط من جهاز ثاني (بوقتها) — والدليل ينعاد تحميله
    func applySynced(_ list: [String], ts: Int64) {
        guard list != urls else { UserDefaults.standard.set(NSNumber(value: ts), forKey: "epgUrlsTs"); return }
        urls = list
        UserDefaults.standard.set(NSNumber(value: ts), forKey: "epgUrlsTs")
        Task { await load(force: true) }
    }
    /// حالة الدليل للإعدادات
    private(set) var status = ""
    private(set) var busy = false

    /// بدون كاش على الجهاز (الرابط ممكن فيه كلمة المرور)
    nonisolated private static let net: URLSession = { let c = URLSessionConfiguration.default; c.urlCache = nil; return URLSession(configuration: c) }()

    func add(_ u: String) {
        let t = u.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, URL(string: t)?.scheme?.hasPrefix("http") == true, !urls.contains(t) else { return }
        urls.append(t)
        touchUrls()
        Task { await load(force: true) }
    }
    func remove(_ u: String) {
        urls.removeAll { $0 == u }
        touchUrls()
        Task { await load(force: true) }
    }
    /// كم قناة تعرفنا عليها من قنوات الحساب — nil = لسا نحسب
    private(set) var matched: Int?
    @ObservationIgnored private var warming: Task<Void, Never>?

    /// مطابقة كل القنوات مع الدليل بالخلفية. (كل قناة عشرات التعابير النمطية: كانت تنحسب على الواجهة وقت التمرير،
    /// وصفحة «دليل البرامج» تحسب آلاف القنوات مرة وحدة = التطبيق يعلق)
    func warm(_ chans: [Channel]) {
        warming?.cancel()
        guard !data.programs.isEmpty, !chans.isEmpty else { matched = 0; return }
        let d = data, v = version, known = cache
        warming = Task {
            let out = await Task.detached(priority: .utility) { () -> [String: String] in
                var m: [String: String] = [:]
                for c in chans where known[c.id] == nil { m[c.id] = d.match(epgId: c.epgId, name: c.name) ?? "" }
                return m
            }.value
            guard !Task.isCancelled, v == version else { return }
            cache.merge(out) { a, _ in a }
            matched = chans.reduce(0) { n, c in
                if let m = manual[c.id] { return n + ((data.programs[m]?.isEmpty == false) ? 1 : 0) }
                return n + ((data.programs[cache[c.id] ?? ""]?.isEmpty == false) ? 1 : 0)
            }
        }
    }

    /// يتغير لما يتحمل الدليل (الصفحات تعيد عرض البرامج)
    private(set) var version = 0
    @ObservationIgnored private var data = GuideData()
    @ObservationIgnored private var cache: [String: String] = [:]      // stream_id → معرف قناة الدليل ("" = ما فيه)
    @ObservationIgnored private var loading = false

    /// الربط اليدوي: stream_id → قناة الدليل ("" = بدون دليل) — الضغط المطول على القناة
    private(set) var manual: [String: String] = (UserDefaults.standard.dictionary(forKey: "epgMap") as? [String: String]) ?? [:]
    func link(_ ch: Channel, to cid: String?) {
        if let cid { manual[ch.id] = cid } else { manual.removeValue(forKey: ch.id) }
        UserDefaults.standard.set(manual, forKey: "epgMap")
        version += 1
    }
    /// قنوات الدليل (للربط اليدوي): المعرف والاسم
    var guideChannels: [(id: String, name: String)] {
        _ = version
        return data.programs.keys.map { ($0, data.labels[$0] ?? $0) }.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }
    func label(_ cid: String) -> String { data.labels[cid] ?? cid }
    func programsOf(_ cid: String) -> [EpgItem] { data.programs[cid] ?? [] }

    /// برامج القناة (من الدليل بس). nil = القناة مو بالدليل أو الدليل ما تحمل للحين
    func programs(for ch: Channel) -> [EpgItem]? {
        _ = version
        if let m = manual[ch.id] { return m.isEmpty ? [] : data.programs[m] }
        guard !data.programs.isEmpty else { return nil }
        let cid = cache[ch.id] ?? {
            let m = data.match(epgId: ch.epgId, name: ch.name) ?? ""
            cache[ch.id] = m
            return m
        }()
        return cid.isEmpty ? nil : data.programs[cid]
    }

    /// يحمل الدليل: المحفوظ بالجهاز أول (لو جديد)، وإلا من النت — كله بالخلفية
    func load(force: Bool = false) async {
        guard !loading else { return }
        loading = true; busy = true
        defer { loading = false; busy = false }
        let list = urls
        let parsed = await Task.detached(priority: .utility) { () -> (GuideData, Int) in
            let fm = FileManager.default
            guard let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("guide", isDirectory: true) else { return (GuideData(), 0) }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let files = list.map { u in (u, dir.appendingPathComponent(Guide.fileName(u))) }
            // ملفات الأدلة اللي انحذفت روابطها (والقديمة كلها): تنمسح
            let keep = Set(files.map { $0.1.lastPathComponent })
            for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) {
                try? fm.removeItem(at: dir.appendingPathComponent(f))
            }
            var errors = 0
            var datas: [Data] = []
            for (u, file) in files {
                let age = ((try? fm.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
                if force || age > Guide.ttl, let url = URL(string: u) {
                    var req = URLRequest(url: url, timeoutInterval: 90)
                    req.cachePolicy = .reloadIgnoringLocalCacheData
                    if let res = try? await Guide.net.data(for: req),
                       ((res.1 as? HTTPURLResponse)?.statusCode ?? 200) < 400, res.0.count > 100 {
                        try? Guide.unzip(res.0).write(to: file, options: .atomic)
                    }
                }
                if let d = try? Data(contentsOf: file) { datas.append(d) } else { errors += 1 }
            }
            return (GuideData.parse(datas), errors)
        }.value
        data = parsed.0
        cache = [:]; matched = nil
        version += 1
        warm(AppModel.shared.channels)
        status = list.isEmpty ? String(localized: "لا يوجد دليل — أضف رابطا")
            : !data.programs.isEmpty ? String(localized: "الدليل فيه \(data.programs.count) قناة")
            : parsed.1 >= list.count ? String(localized: "تعذر تحميل الدليل") : String(localized: "الدليل فارغ")
    }

    nonisolated static func fileName(_ u: String) -> String {
        var h: UInt64 = 1469598103934665603                    // FNV-1a (ثابت بين التشغيلات)
        for b in u.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return "\(h).xml"
    }

    /// ملف .gz: نفكه (رأس gzip + deflate) — وإلا يرجع زي ما هو
    nonisolated static func unzip(_ d: Data) -> Data {
        guard d.count > 18, d[d.startIndex] == 0x1f, d[d.startIndex + 1] == 0x8b else { return d }
        let b = [UInt8](d)
        let flg = b[3]
        var i = 10
        if flg & 4 != 0, i + 2 <= b.count { i += 2 + Int(b[i]) + Int(b[i + 1]) << 8 }
        if flg & 8 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flg & 16 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flg & 2 != 0 { i += 2 }
        guard i < b.count - 8 else { return d }
        let raw = Data(b[i..<(b.count - 8)]) as NSData
        if let o = try? raw.decompressed(using: .zlib) { return o as Data }
        return d
    }
}

// MARK: - البيانات والمطابقة (بدون واجهة — تنحسب بالخلفية)

struct GuideData: Sendable {
    var programs: [String: [EpgItem]] = [:]
    var byId: [String: String] = [:]
    var byFull: [String: String] = [:]
    var byCore: [String: String] = [:]
    var labels: [String: String] = [:]

    // MARK: قراءة XMLTV

    static func parse(_ ds: [Data]) -> GuideData {
        let h = XMLTVHandler()
        for d in ds {
            let p = XMLParser(data: d)
            p.delegate = h
            p.parse()
        }
        var g = GuideData()
        for (k, v) in h.progs { g.programs[k] = v.sorted { $0.start < $1.start } }
        for cid in g.programs.keys { best(&g.byId, Keys.idKey(cid), cid) }
        for (name, cid) in h.names where g.labels[cid] == nil { g.labels[cid] = name }
        for (name, cid) in h.names where g.programs[cid] != nil {
            let (f, c) = Keys.keys(name)
            best(&g.byFull, f, cid); best(&g.byCore, c, cid)
        }
        return g
    }

    private static func best(_ m: inout [String: String], _ k: String, _ cid: String) {
        guard !k.isEmpty else { return }
        if let o = m[k], Keys.rank(o) <= Keys.rank(cid) { return }
        m[k] = cid
    }

    // MARK: المطابقة

    func match(epgId: String, name: String) -> String? {
        if !epgId.isEmpty {
            if programs[epgId] != nil { return epgId }
            if let k = programs.keys.first(where: { $0.caseInsensitiveCompare(epgId) == .orderedSame }) { return k }
            let k = Keys.idKey(epgId)
            if let v = byId[k] ?? byFull[k] { return v }
        }
        guard !name.isEmpty else { return nil }
        let p = Keys.prefix(name)
        let (full, core) = Keys.keys(name)
        if let l = Keys.langPrefix[p] { return look(full + l, core + l) }     // FR:beIN Sport 1 = beIN SPORTS 1 FR
        guard Keys.okPrefix.contains(p) else { return nil }                    // TR:/USA:/AU: … قنوات دول ثانية
        if let v = look(full, core) { return v }
        // "BEIN_Fatafeat" / "BEIN_JEEM": القناة بالدليل بدون كلمة beIN
        if core.hasPrefix("bein"), core.count > 6 { return look(String(full.dropFirst(4)), String(core.dropFirst(4))) }
        return nil
    }

    private func look(_ full: String, _ core: String) -> String? {
        if let v = byId[full] ?? byFull[full] ?? byId[core] ?? byCore[core] { return v }
        // اسم الدليل أطول (beIN Movies 1 ↔ beINMovies1Premiere) — بشرط تكون قناة وحدة بس
        guard core.count >= 4 else { return nil }
        let cl = core.last?.isNumber ?? false
        func ok(_ k: String) -> Bool {
            guard k.hasPrefix(core) else { return false }
            guard k.count > core.count else { return true }
            let nx = k[k.index(k.startIndex, offsetBy: core.count)]
            return !(nx.isNumber && cl)
        }
        var hits = Set<String>()
        for (k, v) in byId where ok(k) { hits.insert(v) }
        for (k, v) in byCore where ok(k) { hits.insert(v) }
        return hits.count == 1 ? hits.first : nil
    }
}

private final class XMLTVHandler: NSObject, XMLParserDelegate {
    var progs: [String: [EpgItem]] = [:]
    var names: [(String, String)] = []
    private var cid = "", start = 0.0, stop = 0.0, title = ""
    private var inChan = false, inProg = false, keep = false
    private var text = "", grab = false
    private let lo = Date().timeIntervalSince1970 - 6 * 3600
    private let hi = Date().timeIntervalSince1970 + 30 * 3600

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        switch el {
        case "channel": inChan = true; cid = a["id"] ?? ""
        case "display-name": if inChan { text = ""; grab = true }
        case "programme":
            inProg = true; cid = a["channel"] ?? ""
            start = Self.time(a["start"]); stop = Self.time(a["stop"])
            keep = start > 0 && stop > lo && start < hi          // برامج خارج اليوم: ما نقرا عنوانها
            title = ""
        case "title": if inProg && keep && title.isEmpty { text = ""; grab = true }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { if grab { text += s } }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        switch el {
        case "display-name":
            grab = false
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if inChan, !t.isEmpty, !t.allSatisfy(\.isNumber) { names.append((t, cid)) }
        case "title":
            if grab { title = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            grab = false
        case "channel": inChan = false
        case "programme":
            if inProg && keep {
                progs[cid, default: []].append(EpgItem(title: title, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: stop)))
            }
            inProg = false
        default: break
        }
    }

    /// وقت XMLTV مثل "20261119180000 +0300" → ثواني
    static func time(_ s: String?) -> Double {
        guard let s, s.count >= 14 else { return 0 }
        let c = Array(s.utf8)
        func num(_ a: Int, _ b: Int) -> Int? {
            var v = 0
            for k in a..<b { guard k < c.count, c[k] >= 48, c[k] <= 57 else { return nil }; v = v * 10 + Int(c[k] - 48) }
            return v
        }
        guard let y = num(0, 4), let mo = num(4, 6), let d = num(6, 8), let h = num(8, 10), let mi = num(10, 12), let se = num(12, 14) else { return 0 }
        var comps = DateComponents()
        comps.year = y; comps.month = mo; comps.day = d; comps.hour = h; comps.minute = mi; comps.second = se
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        guard var t = cal.date(from: comps)?.timeIntervalSince1970 else { return 0 }
        if let z = c[14...].firstIndex(where: { $0 == 43 || $0 == 45 }), z + 5 <= c.count, let zh = num(z + 1, z + 3), let zm = num(z + 3, z + 5) {
            let off = Double(zh * 3600 + zm * 60)
            t -= c[z] == 43 ? off : -off
        }
        return t
    }
}

// MARK: - مفاتيح المطابقة (نفس Epg.kt)

enum Keys {
    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static let tags = "fhd|uhd|hd|sd|hq|4k|8k|hevc|h265|h264|1080p?|720p?|2160p?|raw|vip|plus|multi|ott|live|low|tv|ch|channel|قناة|قناه|arabic|عربي"
    private static let rxPrefix = rx(#"^\s*[\[(|]?\s*([a-z]{2}|ksa|uae|usa|ara|arb|gcc|mena)\s*[\])|:]+\s*[-|:]*\s*(?=\S)"#)
    private static let rxBackup = rx(#"(?:\(|\[)?\b(?:(?:backup|bkp|bk|alt)\s*\d*|b\s*\d+)(?:\)|\])?\s*$"#)
    private static let rxSep = rx(#"[^\p{L}\p{N}]+"#)
    private static let rxTag = rx(#"(?<![\p{L}\p{N}])(?:"# + tags + #")(?![\p{L}\p{N}])"#)
    private static let rxTail = rx(#"(?:fhd|uhd|hd|sd|4k|8k|hevc|tv)+$"#)
    private static let rxQnum = rx(#"(?<![\p{L}\p{N}])(?:sd|hd|fhd|uhd)(\d+)(?![\p{L}\p{N}])"#)
    private static let nums = ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10"]
    private static let rxNumW = rx(#"\b(one|two|three|four|five|six|seven|eight|nine|ten)\b"#)
    private static let rxNumTail = rx(#"(?<=[a-z])(one|two|three|four|five|six|seven|eight|nine|ten)$"#)
    private static let rxLang = rx(#"(en|fr)(\d+)$"#)
    private static let rxSpace = rx(#"[_\-.]+"#)
    private static let rxMarks = rx(#"[\x{064B}-\x{0652}\x{0640}]"#)
    private static let rxZeros = rx(#"(?<![0-9])0+(?=[1-9])"#)
    private static let rxAt = rx(#"@[a-z0-9]+$"#)
    private static let rxCC = rx(#"\.[a-z]{2,3}$"#)
    private static let rxSplit = rx(#"(?<=[a-z])(?=[0-9])|(?<=[0-9])(?=[a-z])"#)
    private static let rxRegion = rx(#"^.*?(?:\.([a-z]{2,4}))?(?:@(\w+))?$"#)
    private static let syn: [(NSRegularExpression, String)] = [
        (rx(#"\bsports\b"#), "sport"), (rx(#"(?:بي|بى)\s*(?:ان|إن|أن)\s*"#), "bein "),
        (rx(#"\bbe\s*in\b"#), "bein"), (rx("سبورت(?:س)?"), "sport"), (rx("ماكس"), "max"),
        (rx("اكسترا|إكسترا"), "xtra"), (rx(#"\bextra\b"#), "xtra"), (rx("نيوز"), "news"),
        (rx(#"ام\s*(?:بي|بى)\s*(?:سي|سى)"#), "mbc"), (rx("روتانا"), "rotana"), (rx("الجزيره"), "aljazeera"),
        (rx("العربيه"), "alarabiya"), (rx("دبي"), "dubai"), (rx(#"ابو\s*ظبي"#), "abudhabi"), (rx("الرياضيه"), "sport"),
        (rx("سينما"), "cinema"), (rx("دراما"), "drama"), (rx("افلام"), "aflam"), (rx("خليجيه"), "khalijia"),
        (rx(#"\bkhal[ei]+j[iy]+a\b"#), "khalijia"), (rx(#"\benglish\b"#), "en"), (rx(#"\bfrench\b"#), "fr"),
        (rx(#"\bbara+e+a?m\b"#), "baraem"), (rx("الكاس"), "alkass"), (rx(#"\bal\s*kass\b"#), "alkass"),
    ]
    static let langPrefix = ["fr": "fr", "en": "en", "uk": "en"]
    static let okPrefix: Set<String> = ["", "ar", "sa", "ksa", "ae", "uae", "qa", "kw", "eg", "bh", "om", "jo", "lb", "iq", "ma", "dz", "tn", "ara", "arb", "gcc", "mena"]
    private static let arab: Set<String> = ["ae", "qa", "eg", "lb", "kw", "ma", "iq", "jo", "om", "bh", "dz", "tn", "sy", "ps", "ly", "sd", "ye", "mr", ""]
    private static let home: Set<String> = ["sd", "hd", "mena", "middleeast", "arabic", "arabichd", ""]

    private static func sub(_ s: String, _ r: NSRegularExpression, _ t: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }
    private static func subNums(_ s: String, _ r: NSRegularExpression) -> String {
        var out = s
        for m in r.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let all = Range(m.range, in: out), let g = Range(m.range(at: 1), in: s), let n = nums[String(s[g])] else { continue }
            out.replaceSubrange(all, with: n)
        }
        return out
    }
    private static func group(_ r: NSRegularExpression, _ s: String, _ i: Int) -> String {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let g = Range(m.range(at: i), in: s) else { return "" }
        return String(s[g])
    }

    static func norm(_ s: String) -> String {
        var n = s.lowercased().precomposedStringWithCompatibilityMapping
        n = sub(n, rxMarks, "")
        return n.replacingOccurrences(of: "أ", with: "ا").replacingOccurrences(of: "إ", with: "ا").replacingOccurrences(of: "آ", with: "ا")
            .replacingOccurrences(of: "ة", with: "ه").replacingOccurrences(of: "ى", with: "ي")
    }
    private static func spaced(_ s: String) -> String { sub(norm(s), rxSpace, " ") }

    static func prefix(_ s: String) -> String { group(rxPrefix, spaced(s), 1) }

    private static func base(_ s: String) -> String {
        var n = spaced(s)
        n = sub(n, rxPrefix, "")
        n = sub(sub(n, rxBackup, ""), rxBackup, "")
        for (r, v) in syn { n = sub(n, r, v) }
        n = sub(n, rxQnum, " $1")
        n = subNums(n, rxNumW)
        return sub(n, rxZeros, "")
    }
    private static func fin(_ k: String) -> String { sub(k.replacingOccurrences(of: "sports", with: "sport"), rxLang, "$2$1") }

    /// (كامل، أساسي)
    static func keys(_ s: String) -> (String, String) {
        let n = base(s)
        let full = sub(n, rxSep, "")
        let core = sub(sub(sub(n, rxTag, " "), rxSep, ""), rxTail, "")
        return (fin(full), fin(core.isEmpty ? full : core))
    }

    static func idKey(_ cid: String) -> String {
        var c = sub(sub(norm(cid), rxAt, ""), rxCC, "")
        c = subNums(c, rxNumTail)
        c = sub(c, rxSplit, " ").replacingOccurrences(of: "sports", with: "sport")
        let k = sub(sub(sub(base(c), rxTag, " "), rxSep, ""), rxTail, "")
        return fin(k.isEmpty ? sub(c, rxSep, "") : k)
    }

    /// نفس القناة لأكثر من منطقة: السعودية ثم العربية ثم الباقي (أقل = أفضل)
    static func rank(_ cid: String) -> Int {
        let l = cid.lowercased()
        let cc = group(rxRegion, l, 1), reg = group(rxRegion, l, 2)
        return (cc == "sa" ? 0 : arab.contains(cc) ? 1 : 3) + (home.contains(reg) ? 0 : 3)
    }
}

// MARK: - الإعدادات ← دليل البرامج (الروابط يدوي)

struct EpgSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    private var guide: Guide { Guide.shared }

    var body: some View {
        List {
            SwiftUI.Section {
                LabeledContent("القنوات التي تم التعرف عليها") {
                    if let m = guide.matched { Text("\(m) من \(model.channels.count)").monospacedDigit() } else { ProgressView() }
                }
                if !guide.status.isEmpty { Text(guide.status).font(.footnote).foregroundStyle(.secondary) }
            }
            SwiftUI.Section {
                ForEach(guide.urls, id: \.self) { u in
                    Text(u).font(.footnote).lineLimit(2).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                        .swipeActions { Button("حذف", role: .destructive) { guide.remove(u) }.tint(.red) }
                }
                HStack {
                    TextField(String(localized: "https://…/epg.xml"), text: $text)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                        .onSubmit(add)
                    Button("إضافة", action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("روابط الدليل")
            }
            SwiftUI.Section {
                Button { Task { await guide.load(force: true) } } label: {
                    HStack { Label("تحديث الدليل الآن", systemImage: "arrow.clockwise"); Spacer(); if guide.busy { ProgressView() } }
                }
                .disabled(guide.busy || guide.urls.isEmpty)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("دليل البرامج")
        .task(id: "\(guide.version)|\(model.channels.count)|\(guide.manual.count)") { guide.warm(model.channels) }
    }

    private func add() {
        guide.add(text)
        text = ""
    }
}

// MARK: - الربط اليدوي (ضغطة مطولة على القناة ← ربط دليل البرامج)

struct EpgLinkSheet: View {
    let ch: Channel
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    private var guide: Guide { Guide.shared }

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    row(String(localized: "تلقائي"), sub: String(localized: "يتعرف التطبيق على القناة تلقائيا"), on: guide.manual[ch.id] == nil) { guide.link(ch, to: nil) }
                    row(String(localized: "بدون دليل"), sub: nil, on: guide.manual[ch.id] == "") { guide.link(ch, to: "") }
                }
                SwiftUI.Section("قنوات الدليل") {
                    let all = guide.guideChannels
                    let k = Keys.keys(q).0
                    let shown = k.isEmpty ? all : all.filter { Keys.keys($0.name).0.contains(k) || $0.id.lowercased().contains(q.lowercased()) }
                    if all.isEmpty { Text("لا يوجد دليل — أضف رابطا من الإعدادات ← دليل البرامج").foregroundStyle(.secondary) }
                    ForEach(shown, id: \.id) { c in
                        let now = guide.programsOf(c.id).first { $0.isNow }
                        row(c.name, sub: now.map { String(localized: "الآن: \($0.title)") } ?? c.id, on: guide.manual[ch.id] == c.id) { guide.link(ch, to: c.id) }
                    }
                }
            }
            .searchable(text: $q, prompt: "ابحث في قنوات الدليل")
            .navigationTitle(ch.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
    }

    private func row(_ t: String, sub: String?, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { act(); dismiss() } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).foregroundStyle(.primary)
                    if let sub { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
