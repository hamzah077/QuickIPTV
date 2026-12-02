import Foundation
import Observation

/// دليل البرامج (XMLTV خارجي) + تعرّف تلقائي على القنوات.
/// نفس قواعد نسخة الأندرويد (Epg.kt): يتجاهل _ و - والجودة (HD/4K/1080p) و"Backup"، ويوحّد Sports/Sport،
/// SD1 = 1، English 1 = 1EN، وبادئات الدول (FR: = نسخة القناة الفرنسية، TR:/USA: ما تنربط بالغلط).
@MainActor @Observable
final class Guide {
    static let shared = Guide()

    /// الدليل الوحيد (كل الأدلة القديمة انحذفت): دليل beIN
    nonisolated static let url = URL(string: "https://raw.githubusercontent.com/m3bdelaziz-netizen/amwaj-epg/main/bein.com.xml")!
    private nonisolated static let ttl: TimeInterval = 12 * 3600

    /// يتغيّر لما يتحمّل الدليل (الصفحات تعيد عرض البرامج)
    private(set) var version = 0
    @ObservationIgnored private var data = GuideData()
    @ObservationIgnored private var cache: [String: String] = [:]      // stream_id → معرّف قناة الدليل ("" = ما فيه)
    @ObservationIgnored private var loading = false

    /// برامج القناة (من الدليل بس). nil = القناة مو بالدليل أو الدليل ما تحمّل للحين
    func programs(for ch: Channel) -> [EpgItem]? {
        _ = version
        guard !data.programs.isEmpty else { return nil }
        let cid = cache[ch.id] ?? {
            let m = data.match(epgId: ch.epgId, name: ch.name) ?? ""
            cache[ch.id] = m
            return m
        }()
        return cid.isEmpty ? nil : data.programs[cid]
    }

    /// يحمّل الدليل: المحفوظ بالجهاز أول (لو جديد)، وإلا من النت — كله بالخلفية
    func load(force: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let parsed = await Task.detached(priority: .utility) { () -> GuideData? in
            let fm = FileManager.default
            guard let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("guide", isDirectory: true) else { return nil }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("bein.xml")
            // ملفات الأدلة القديمة: تنحذف
            for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f != "bein.xml" {
                try? fm.removeItem(at: dir.appendingPathComponent(f))
            }
            let age = ((try? fm.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
            if force || age > Guide.ttl {
                var req = URLRequest(url: Guide.url, timeoutInterval: 60)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                if let res = try? await URLSession.shared.data(for: req),
                   ((res.1 as? HTTPURLResponse)?.statusCode ?? 200) < 400, res.0.count > 100 {
                    try? res.0.write(to: file, options: .atomic)
                }
            }
            guard let d = try? Data(contentsOf: file) else { return nil }
            return GuideData.parse(d)
        }.value
        if let parsed, !parsed.programs.isEmpty {
            data = parsed
            cache = [:]
            version += 1
        }
    }
}

// MARK: - البيانات والمطابقة (بدون واجهة — تنحسب بالخلفية)

struct GuideData: Sendable {
    var programs: [String: [EpgItem]] = [:]
    var byId: [String: String] = [:]
    var byFull: [String: String] = [:]
    var byCore: [String: String] = [:]

    // MARK: قراءة XMLTV

    static func parse(_ d: Data) -> GuideData {
        let p = XMLParser(data: d)
        let h = XMLTVHandler()
        p.delegate = h
        p.parse()
        var g = GuideData()
        for (k, v) in h.progs { g.programs[k] = v.sorted { $0.start < $1.start } }
        for cid in g.programs.keys { best(&g.byId, Keys.idKey(cid), cid) }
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
