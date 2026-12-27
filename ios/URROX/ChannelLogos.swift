import Foundation

/// اسم القناة الرسمي وعلاماتها (من iptv-org ومن اسم السيرفر)
struct ChannelInfo: Hashable, Codable, Sendable {
    /// «beIN SPORTS 1»
    let name: String
    /// 4K / FHD / HD / SD / LOW
    var quality: String? = nil
    /// رقم النسخة الاحتياطية («» = احتياطية بدون رقم، nil = الأساسية)
    var backup: String? = nil
}

/// الآيفون: القنوات من قاعدة iptv-org المفتوحة — الاسم الرسمي وأحسن شعار، والرابط والرقم والدليل والمفضلة تبقى مثل ما أرسلها السيرفر.
/// نحمل channels.json و logos.json مرة بالأسبوع، ونبني منهم فهرس صغير بالجهاز. ما انطابقت = اسم السيرفر وشعاره.
/// («BEIN_SPORT_1_HD_Backup_1» ← beINSports1.qa، والجودة HD والاحتياطية 1 علامات لحالها)
enum ChannelLogos {
    private static let channelsURL = URL(string: "https://iptv-org.github.io/api/channels.json")!
    private static let logosURL = URL(string: "https://iptv-org.github.io/api/logos.json")!
    /// تغيرت طريقة البناء = اسم جديد، فينبني من جديد بعد التحديث
    private static let version = 2
    private static var file: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chindex-\(version).txt")
    }

    // MARK: التجهيز

    static func loadSaved() { if isPad { PadChannelLogos.loadSaved() } }

    /// يحدث الفهرس من النت لو ما فيه أو قديم — true = تغير
    @discardableResult
    static func prepare() async -> Bool {
        if isPad { return await PadChannelLogos.prepare() }
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > 7 * 86400 else { return false }
        guard let c = await fetch(channelsURL, [ApiChannel].self), let l = await fetch(logosURL, [ApiLogo].self), c.count > 1000, l.count > 1000,
              let d = build(c, l).data(using: .utf8), (try? d.write(to: file, options: .atomic)) != nil else { return false }
        UserDefaults.standard.removeObject(forKey: doneKey)
        return true
    }

    private struct ApiChannel: Decodable {
        let id: String, name: String
        var alt_names: [String]?, country: String?, is_nsfw: Bool?, closed: String?
    }
    private struct ApiLogo: Decodable {
        let channel: String, url: String
        var feed: String?, in_use: Bool?, tags: [String]?, width: Double?, height: Double?, format: String?
    }
    private static func fetch<T: Decodable>(_ u: URL, _ t: T.Type) async -> T? {
        var q = URLRequest(url: u); q.cachePolicy = .reloadIgnoringLocalCacheData; q.timeoutInterval = 60
        guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(t, from: d)
    }

    /// المكتبات المحفوظة اللي طبقنا عليها الفهرس الحالي (ما نعيد المطابقة مع كل فتحة)
    private static let doneKey = "chindexDone"
    static func isDone(_ acc: String) -> Bool { isPad || (UserDefaults.standard.stringArray(forKey: doneKey) ?? []).contains("\(version):\(acc)") }
    static func markDone(_ acc: String) {
        guard !isDone(acc), FileManager.default.fileExists(atPath: file.path) else { return }
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: doneKey) ?? []) + ["\(version):\(acc)"], forKey: doneKey)
    }

    // MARK: الفهرس

    private static let sep: Character = "\u{1F}"

    /// سطر لكل قناة: الرقم، الاسم، الدولة، مقفلة، أرقام الاسم، الشعارات، مفاتيح الاسم الرسمي، مفاتيح الأسماء الثانية
    private static func build(_ chans: [ApiChannel], _ logos: [ApiLogo]) -> String {
        var art: [String: [(score: Int, area: Double, url: String)]] = [:]
        for l in logos {
            let fmt = (l.format ?? "").uppercased(), low = l.url.lowercased()
            // SVG و AVIF ما تنعرض بالصور العادية
            if l.url.isEmpty || l.url.contains(where: \.isWhitespace) || fmt == "SVG" || fmt == "AVIF" || low.hasSuffix(".svg") || low.hasSuffix(".avif") { continue }
            let tags = Set(l.tags ?? [])
            var s = 0
            if fmt == "PNG" || fmt == "WEBP" || tags.contains("transparent") { s += 100 }          // شفاف أول
            if l.in_use != false { s += 40 }
            if (l.feed ?? "").isEmpty { s += 20 }
            if tags.contains("solid") { s -= 30 }
            if tags.contains("black") || tags.contains("dark") { s -= 10 }
            if tags.contains("white"), !tags.contains("color") { s -= 5 }
            art[l.channel, default: []].append((score: s, area: min(l.width ?? 0, 1000) * min(l.height ?? 0, 1000), url: l.url))
        }
        var out = ""
        for c in chans where c.is_nsfw != true && !c.name.contains("\t") {
            let best = (art[c.id] ?? []).sorted { $0.score != $1.score ? $0.score > $1.score : $0.area > $1.area }.prefix(3).map(\.url)
            let base = c.id.split(separator: ".").dropLast().joined(separator: ".")
            let main = keys([c.name, base]), alt = keys(c.alt_names ?? [])
            let nums = numbers(synonyms(words(fold(c.name)))).joined(separator: ",")
            let f = [c.id, c.name, (c.country ?? "").lowercased(), (c.closed ?? "").isEmpty ? "0" : "1", nums,
                     best.joined(separator: String(sep)), main.joined(separator: String(sep)), alt.joined(separator: String(sep))]
            out += f.joined(separator: "\t") + "\n"
        }
        return out
    }
    /// كل اسم: مفتاحه الكامل، ومفتاحه بدون «TV/قناة» وقبله ~
    private static func keys(_ names: [String]) -> [String] {
        var r: [String] = []
        for n in names {
            let w = synonyms(words(fold(n))), k = w.joined(), l = "~" + loose(w)
            if !k.isEmpty, !r.contains(k) { r.append(k) }
            if l.count > 1, !r.contains(l) { r.append(l) }
        }
        return r
    }

    private struct Entry { let id: String, name: String, country: String, closed: Bool, nums: [String], logos: [String] }
    private struct Hit { let i: Int; let alias: Bool }
    private struct Index {
        var list: [Entry] = []
        var map: [String: [Hit]] = [:]
        var byId: [String: Int] = [:]
    }
    /// ينقرا وقت المطابقة بس (ما يبقى بالذاكرة)
    private static func load() -> Index? {
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var ix = Index()
        for line in s.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 8 else { continue }
            let i = ix.list.count
            ix.list.append(Entry(id: String(f[0]), name: String(f[1]), country: String(f[2]), closed: f[3] == "1",
                                 nums: f[4].split(separator: ",").map(String.init), logos: f[5].split(separator: sep).map(String.init)))
            ix.byId[f[0].lowercased()] = i
            for k in f[6].split(separator: sep) { ix.map[String(k), default: []].append(Hit(i: i, alias: false)) }
            for k in f[7].split(separator: sep) { ix.map[String(k), default: []].append(Hit(i: i, alias: true)) }
        }
        return ix.list.isEmpty ? nil : ix
    }

    // MARK: التطبيق

    /// [fresh] القائمة وصلت من السيرفر الحين (شعاراتها الأصلية). غير كذا من المحفوظ
    static func apply(_ list: [Channel], fresh: Bool = false) -> [Channel] {
        if isPad { return PadChannelLogos.apply(list) }
        guard !list.isEmpty else { return list }
        guard let ix = load() else { return fresh ? list.map { var c = $0; c.src = c.icon; return c } : list }
        // محفوظ من نسخة قديمة: شعار iptv-org انكتب فوق شعار السيرفر. الأصلي يرجع مع أول تحديث للقنوات
        let old = !fresh && list.contains { $0.src == nil } ? PadChannelLogos.savedURLs() : []
        return list.map { c in
            let src = c.src ?? (old.contains(c.icon) ? "" : c.icon)
            let m = match(c.name, epg: c.epgId, ix)
            let logos = m.map { ix.list[$0.i].logos } ?? []
            var o = Channel(id: c.id, num: c.num, name: c.name, icon: logos.first ?? src, categoryId: c.categoryId, epgId: c.epgId)
            o.src = src
            // الشعار الأول ما تحمل: اللي بعده، وآخرها شعار السيرفر
            let rest = (Array(logos.dropFirst()) + [src]).filter { !$0.isEmpty && $0 != o.icon }
            o.alts = rest.isEmpty ? nil : rest
            if let m { o.info = ChannelInfo(name: brand(ix.list[m.i].name), quality: m.quality, backup: m.backup) }
            return o
        }
    }
    private static func brand(_ n: String) -> String { n.replacingOccurrences(of: "beIN Sports", with: "beIN SPORTS") }

    // MARK: المطابقة

    private struct Match { let i: Int; let quality: String?; let backup: String? }

    private static func match(_ name: String, epg: String, _ ix: Index) -> Match? {
        var s = fold(name).replacingOccurrences(of: "_", with: " ")
        var hint: [String]?
        if let m = rxPrefix.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let whole = Range(m.range, in: s),
           let g = Range(m.range(at: 1), in: s) ?? Range(m.range(at: 2), in: s) {
            let p = String(s[g])
            if let c = regions[p] { hint = c; s = String(s[whole.upperBound...]) }
            else if ["en", "hd", "fhd", "vip", "4k"].contains(p) { s = String(s[whole.upperBound...]) }
        }
        let ws = words(s)
        // الجودة والاحتياطية تنشال من الاسم (وتنحفظ علامات)، ورقم القناة يبقى
        var core: [String] = [], tags = Set<String>(), backup: String?
        var i = 0
        while i < ws.count {
            var w = ws[i]
            let next = i + 1 < ws.count ? ws[i + 1] : ""
            let (letters, digits) = tail(w)
            if backupWords.contains(letters) {
                backup = digits
                if digits.isEmpty, (1...2).contains(next.count), isNum(next) { backup = next; i += 1 }
                i += 1; continue
            }
            if w == "full", next == "hd" { tags.insert("FHD"); i += 2; continue }
            if !core.isEmpty, let q = quality[w] { if !q.isEmpty { tags.insert(q) }; i += 1; continue }
            if ["fhd", "uhd", "hd", "sd"].contains(letters), (1...2).contains(digits.count), let q = quality[letters] { tags.insert(q); w = digits }          // «HD1» = القناة 1
            if letters == "b", digits.count == 1, !tags.isEmpty, i == ws.count - 1 { backup = digits; i += 1; continue }
            core.append(w); i += 1
        }
        let q = qualityOrder.first { tags.contains($0) }
        let plain = synonyms(core), latin = arabicToLatin(plain)

        var tries: [(w: [String], hint: [String]?)] = [(synonyms(ws), hint)]          // الكامل أول: «NTV UAE HD» اسم رسمي
        for v in plain == latin ? [plain] : [plain, latin] {
            tries.append((v, hint))
            if v.first == "bein", v.count > 1 {
                if v[1] == "sport" {
                    let r = Array(v.dropFirst(2))
                    for (a, full) in [("en", "english"), ("english", "english"), ("fr", "french"), ("french", "french")] where r.contains(a) {
                        tries.append((["bein", "sport", full] + r.filter { $0 != a }, hint))
                    }
                    for a in ["max", "afc", "xtra", "premium"] where r.contains(a) && r.first != a { tries.append((["bein", "sport", a] + r.filter { $0 != a }, hint)) }
                } else {
                    tries.append((["bein", "sport"] + v.dropFirst(), hint))
                    if !isNum(v[1]) { tries.append((Array(v.dropFirst()), arab)) }          // «BEIN_Fatafeat»
                }
            }
            if v.count > 1, let last = v.last, tailRegions.contains(last), let c = regions[last] { tries.append((Array(v.dropLast()), c)) }          // «CNN USA»
        }

        var got: Int?, cands: [Hit] = []
        search: for t in tries where !t.w.isEmpty {
            let k = t.w.joined(), l = loose(t.w), n = numbers(t.w)
            // «TR: beIN SPORTS 1» ← beIN Sports 1 Turk
            if let c = t.hint?.first, let suffixes = national[c] {
                for x in suffixes { if let r = pick(ix.map[k + x] ?? [], t.hint, true, n, ix) { got = r; break search } }
            }
            for (key, len) in [(k, k.count), ("~" + l, l.count)] where len >= 2 {
                let c = ix.map[key] ?? []
                if let r = pick(c, t.hint, len >= 4, n, ix) { got = r; cands = c; break search }
            }
        }
        // رقم الدليل: يحسم بين المتشابهات، أو يعرّف قناة اسمها ما انعرف. وما يغير رقم القناة (دليل غلط = القناة 1 تصير 2)
        if let e = epg.lowercased().split(separator: "@").first, let j = ix.byId[String(e)] {
            let n = numbers(latin), same = ix.list[j].nums == n
            if (same && cands.contains { $0.i == j }) || (got == nil && (n.isEmpty || same)) { got = j }
        }
        return got.map { Match(i: $0, quality: q, backup: backup) }
    }

    /// الاسم الرسمي قبل البديل، ومنطقة القناة أول. الرقم لازم يطابق: «الرياضية» بدون رقم ما تصير «الرياضية 3»
    private static func pick(_ c: [Hit], _ hint: [String]?, _ long: Bool, _ n: [String], _ ix: Index) -> Int? {
        guard !c.isEmpty else { return nil }
        for alias in [false, true] {
            let l = c.filter { $0.alias == alias && (ix.list[$0.i].nums.isEmpty || ix.list[$0.i].nums == n) }.map(\.i).sorted { a, b in
                let x = ix.list[a], y = ix.list[b]
                if x.closed != y.closed { return !x.closed }
                if x.logos.isEmpty != y.logos.isEmpty { return !x.logos.isEmpty }
                return x.id < y.id
            }
            guard !l.isEmpty else { continue }
            for h in hint ?? arab { if let i = l.first(where: { ix.list[$0].country == h }) { return i } }
            // بدون بادئة ومو عربية: الاسم الرسمي بس، وبدولة وحدة (أو بريطانيا/أمريكا) — غير كذا ما نخمن
            guard hint == nil, !alias, long else { continue }
            for h in ["uk", "us"] { if let i = l.first(where: { ix.list[$0].country == h }) { return i } }
            if Set(l.map { ix.list[$0].country }).count == 1 { return l[0] }
        }
        return nil
    }

    // MARK: الأسماء

    private static let rxPrefix = try! NSRegularExpression(pattern: #"^[^\p{L}\p{N}]*([a-z]{2,4})\s*[\])|:]+[\s\])|:\-]*(?=\S)|^[^\p{L}\p{N}]*([a-z]{2,3})\s+[-–]\s+(?=\S)"#)
    /// العربية بالترتيب (نفس الاسم بأكثر من دولة)
    private static let arab = ["qa", "ae", "sa", "kw", "bh", "om", "eg", "jo", "lb", "iq", "sy", "ps", "ye", "ma", "dz", "tn", "ly", "sd", "mr", "so"]
    private static let regions: [String: [String]] = {
        var r: [String: [String]] = [:]
        for k in ["ar", "ara", "arb", "arabic", "gcc", "mena", "عربي"] { r[k] = arab }
        for k in arab { r[k] = [k] + arab.filter { $0 != k } }
        r["ksa"] = r["sa"]; r["uae"] = r["ae"]
        for (c, names) in [("uk", "uk gb eng"), ("us", "us usa"), ("fr", "fr fra france"), ("tr", "tr tur turk turkey turkiye"), ("de", "de ger"), ("it", "it ita"),
                           ("es", "es esp"), ("pt", "pt por"), ("in", "in ind"), ("au", "au aus"), ("ca", "ca can"), ("ru", "ru rus")] {
            for n in names.split(separator: " ") { r[String(n)] = [c] }
        }
        for c in ["nl", "pk", "ir", "gr", "pl", "ro", "se", "br", "al"] { r[c] = [c] }
        return r
    }()
    /// دولة بآخر الاسم: الواضحة بس («in» و«it» كلمات)
    private static let tailRegions: Set<String> = ["ar", "ara", "arb", "arabic", "gcc", "mena", "عربي", "ksa", "uae", "qa", "ae", "sa", "kw", "bh", "om", "eg", "jo", "lb", "iq",
                                                   "uk", "us", "usa", "fr", "france", "turk", "turkey", "turkiye", "ger", "esp", "ita"]
    private static let national = ["tr": ["turk", "turkiye", "turkey"], "fr": ["france", "french"], "us": ["usa"], "uk": ["uk"], "es": ["spain", "espana"], "au": ["australia"], "ca": ["canada"]]
    private static let quality = ["8k": "8K", "4k": "4K", "uhd": "4K", "2160p": "4K", "fhd": "FHD", "1080p": "FHD", "1080": "FHD", "hd": "HD", "720p": "HD", "720": "HD",
                                  "sd": "SD", "576p": "SD", "480p": "SD", "low": "LOW", "lq": "LOW", "hq": "", "hevc": "", "h265": "", "h264": "", "x265": "",
                                  "raw": "", "vip": "", "50fps": "", "60fps": "", "multi": "", "ott": ""]
    private static let qualityOrder = ["8K", "4K", "FHD", "HD", "SD", "LOW"]
    private static let backupWords: Set<String> = ["backup", "bkp", "bk", "bckp", "احتياطي", "احتياط"]
    private static let same = ["sports": "sport", "movies": "movie", "extra": "xtra", "and": "", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
                               "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10"]
    private static let arabicWords = ["سبورت": "sport", "سبورتس": "sport", "الرياضيه": "sport", "رياضيه": "sport", "ماكس": "max", "نيوز": "news", "دبي": "dubai", "روتانا": "rotana",
                                      "سينما": "cinema", "دراما": "drama", "اكشن": "action", "مصر": "masr", "كوميدي": "comedy", "كوميديا": "comedy", "خليجيه": "khalijia",
                                      "كلاسيك": "classic", "كليب": "clip", "موسيقي": "music", "كيدز": "kids", "بوليوود": "bollywood", "العراق": "iraq", "اكسترا": "xtra",
                                      "الجزيره": "aljazeera", "العربيه": "alarabiya", "الكاس": "alkass", "الوثائقيه": "documentary", "مباشر": "mubasher", "بريميوم": "premium",
                                      "ابوظبي": "abudhabi", "افلام": "aflam", "الشارقه": "sharjah", "الوان": "alwan"]
    private static let arabicPhrases: [([String], String)] = [(["بي", "ان"], "bein"), (["بين"], "bein"), (["ام", "بي", "سي"], "mbc"), (["اس", "اس", "سي"], "ssc"),
                                                              (["او", "اس", "ان"], "osn"), (["ابو", "ظبي"], "abudhabi")]
    private static let looseWords: Set<String> = ["tv", "channel", "network", "قناه", "القناه"]

    /// حروف صغيرة بدون تشكيل، والهمزات والتاء والأرقام العربية موحدة
    private static func fold(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
            // (التفكيك يفصل الهمزة والمدة والحركات: تنشال هنا)
            if u.properties.generalCategory == .nonspacingMark || u.properties.generalCategory == .format || u == "\u{0640}" { continue }
            switch u {
            case "ٱ": out.append("ا")
            case "ة": out.append("ه")
            case "ى", "ی": out.append("ي")
            case "ک", "گ": out.append("ك")
            default:
                if u.value > 127, u.properties.numericType == .decimal, let v = u.properties.numericValue, let d = Unicode.Scalar(48 + UInt32(v)) { out.append(d) } else { out.append(u) }
            }
        }
        return String(out)
    }
    /// كلمات (حروف لاتينية وعربية وأرقام). «+» كلمة: Rotana+ غير Rotana
    private static func words(_ s: String) -> [String] {
        var r: [String] = [], w = String.UnicodeScalarView()
        func end() { if !w.isEmpty { r.append(String(w)); w = String.UnicodeScalarView() } }
        for u in s.unicodeScalars {
            if ("a"..."z").contains(u) || ("0"..."9").contains(u) || ("\u{0621}"..."\u{064A}").contains(u) { w.append(u) } else { end(); if u == "+" { r.append("plus") } }
        }
        end()
        return r
    }
    private static func isNum(_ s: String) -> Bool { !s.isEmpty && s.utf8.allSatisfy { (48...57).contains($0) } }
    /// «backup1» ← («backup»، «1»). أرقام بنص الكلمة أو أولها = الكلمة كاملة
    private static func tail(_ w: String) -> (String, String) {
        let d = String(w.reversed().prefix { $0.isASCII && $0.isNumber }.reversed()), l = String(w.dropLast(d.count))
        return l.isEmpty || l.contains { $0.isASCII && $0.isNumber } ? (w, "") : (l, d)
    }
    private static func synonyms(_ ws: [String]) -> [String] {
        var o: [String] = []
        for w in ws {
            let (l, d) = tail(w)
            for p in d.isEmpty ? [w] : [l, d] {
                let x = same[p] ?? p
                if x.isEmpty { continue }
                o.append(isNum(x) ? String(Int(x) ?? 0) : x)          // 01 = 1
            }
        }
        var r: [String] = []
        for w in o { if w == "in", r.last == "be" { r[r.count - 1] = "bein" } else { r.append(w) } }
        return r
    }
    private static func arabicToLatin(_ ws: [String]) -> [String] {
        var r: [String] = [], i = 0
        while i < ws.count {
            if let p = arabicPhrases.first(where: { i + $0.0.count <= ws.count && Array(ws[i..<(i + $0.0.count)]) == $0.0 }) { r.append(p.1); i += p.0.count }
            else { r.append(arabicWords[ws[i]] ?? ws[i]); i += 1 }
        }
        return r
    }
    private static func loose(_ ws: [String]) -> String {
        let k = ws.filter { !looseWords.contains($0) }.joined()
        return k.hasSuffix("tv") && k.count > 5 ? String(k.dropLast(2)) : k
    }
    private static func numbers(_ ws: [String]) -> [String] {
        ws.joined(separator: " ").split { !($0.isASCII && $0.isNumber) }.map(String.init)
    }
}
