import Foundation

/// أسماء السيرفر ← أسماء بحث، ومقارنتها بنتائج TMDB. منطق صافي بدون نت ولا واجهة (ينجرب لحاله: ios/QA/title_tests.swift).
/// الاسم الأصلي ما يتغير أبدا: هنا نطلع منه نسخ للبحث والعرض بس.
enum TitleMatch {
    enum Lang: String { case ar, en }

    /// اسم نبحث فيه. weak = جزء من الاسم (قبل/بعد فاصلة): ما ينقبل إلا بسنة تطابق
    struct Candidate: Hashable {
        let text: String
        let lang: Lang
        var year: Int?
        var weak = false
    }

    struct Parsed {
        /// الاسم منظف (بلغته، وبدون وسوم وسنة)
        let name: String
        let arabic: String?
        let latin: String?
        let year: Int?
        let candidates: [Candidate]
    }

    // MARK: الوسوم

    private static let arW = #"(?<![\p{L}\p{N}])"#, arE = #"(?![\p{L}\p{N}])"#
    /// جودة وصيغة وترجمة: معروفة بس (كلمة كاملة)
    private static let latinTags = #"(?i)(?<![a-z0-9])(4k|8k|uhd|fhd|qhd|hd|sd|hq|hdr10\+?|hdr|dv|sdr|3d|2160p?|1440p?|1080[pi]?|720p?|576p?|480p?|360p?|hevc|avc|h\.?26[45]|x26[45]|web[ .-]?dl|web[ .-]?rip|blu[ .-]?ray|bdrip|brrip|dvdrip|dvdscr|hdrip|hdcam|camrip|hdts|hdtv|ac3|eac3|aac|dts|ddp?5\.1|5\.1|10bit|dual[ .-]?audio|multi[ .-]?subs?|dolby|atmos|remastered|subbed|dubbed)(?![a-z0-9])"#
    /// كلمات ممكن تكون اسم فيلم (VIP، IMAX…): تنشال بس لو بقى بعدها اسم
    private static let softTags = #"(?i)(?<![a-z0-9])(vip|multi|imax|extended|uncut|director'?s\s*cut|2d|sub|dub|web|cam)(?![a-z0-9])"#
    private static let seasonTags = #"(?i)(?<![a-z0-9])(s\d{1,2}\s*[ .-]?\s*e(p)?\s*\d{1,4}|s\d{1,2}|seasons?\s*\d{1,2}|(episode|ep)\.?\s*\d{1,4})(?![a-z0-9])"#
    private static let ordinals = "الاول|الأول|الاولى|الأولى|الثاني|الثانية|الثانيه|الثالث|الثالثة|الرابع|الرابعة|الخامس|الخامسة|السادس|السادسة|السابع|السابعة|الثامن|الثامنة|التاسع|التاسعة|العاشر|العاشرة|الاخير|الأخير|الاخيرة|الأخيرة"
    private static let arabicSeason = "\(arW)(ال)?(موسم|حلقة|حلقه|حلقات)\\s*(\\d{1,4}|\(ordinals))?\(arE)"
    private static let arabicTags = "\(arW)(ال)?(مترجمة|مترجمه|مترجم|مدبلجة|مدبلجه|مدبلج|حصريا|حصري|بجودة\\s*عالية|بجوده\\s*عاليه|بدون\\s*حذف|نسخة\\s*أصلية)\(arE)"
    /// بأول الاسم فقط (فيه أعمال اسمها فيها «فيلم»): الاسم الكامل يبقى احتمال
    private static let kindWord = "^\\s*(ال)?(فيلم|فلم|مسلسل|انمي|أنمي|برنامج|مسرحية)\\s+(?=[\\p{L}\\p{N}])"
    private static let prefixes = "AR|ARA|ARAB|ARABIC|EN|ENG|ENGLISH|FR|FRENCH|TR|TURK|TURKISH|HI|HINDI|IN|INDIAN|KR|KOR|KOREAN|JP|JAPANESE|CN|CHINESE|ES|SPANISH|DE|GERMAN|IT|ITALIAN|RU|UK|US|USA|KSA|UAE|EG|SY|LB|KW|IQ|MA|DZ|TN|EX-?YU|PL|PT|NL|SE|NF|NETFLIX|AMZN|AMAZON|PRIME|DSNP|DISNEY\\+?|D\\+|HBO|HBO\\s?MAX|MAX|OSN\\+?|MBC|SHAHID|SHAHID\\s?VIP|STARZ|STARZPLAY|APPLE|APPLE\\s?TV\\+?|ATV\\+?|HULU|PARAMOUNT\\+?|PEACOCK|VOD|MOVIES?|SERIES|4K|8K|UHD|FHD|HD|SD|HEVC|VIP|KIDS|ANIME|TOD|ROTANA|WATCH\\s?IT"
    private static let arabicPrefixes = "عربي|اجنبي|أجنبي|تركي|هندي|كوري|مترجم|مدبلج|افلام|أفلام|مسلسلات|رمضان|انمي|أنمي|اطفال|أطفال|نتفلكس|شاهد"

    private static func sub(_ s: String, _ p: String, _ r: String = " ") -> String { s.replacingOccurrences(of: p, with: r, options: .regularExpression) }
    private static func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
    private static func trim(_ s: String) -> String {
        sub(s, #"\s+"#).trimmingCharacters(in: CharacterSet(charactersIn: " -–—:.,،|/\\_•·~*#+\"'"))
    }
    static func isArabic(_ s: String) -> Bool { s.unicodeScalars.contains { arabicLetter($0) } }
    static func isLatin(_ s: String) -> Bool { s.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value < 0x250 } }
    private static func arabicLetter(_ u: Unicode.Scalar) -> Bool {
        (0x0620...0x06D3).contains(u.value) && !(0x0660...0x0669).contains(u.value) && u.value != 0x066A || (0x0750...0x077F).contains(u.value) || (0xFB50...0xFEFC).contains(u.value)
    }
    private static func letters(_ s: String) -> Int { s.unicodeScalars.filter { $0.properties.isAlphabetic }.count }

    /// ٠١٢ و۰۱۲ ← 012، وبدون علامات اتجاه مخفية
    static func digits(_ s: String) -> String {
        var o = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0x0660...0x0669: o.append(Unicode.Scalar(u.value - 0x0660 + 48)!)
            case 0x06F0...0x06F9: o.append(Unicode.Scalar(u.value - 0x06F0 + 48)!)
            case 0x200B...0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF: continue
            case 0x00A0: o.append(" ")
            default: o.append(u)
            }
        }
        return String(o)
    }

    /// يشيل الوسوم المعروفة. الناتج فاضي؟ يرجع الاسم مثل ما هو (اسم العمل ممكن يكون «VIP»)
    static func stripTags(_ s0: String, kind: Bool = true) -> String {
        var s = s0
        for p in [latinTags, seasonTags, arabicSeason, arabicTags] { s = sub(s, p) }
        var t = trim(s)
        let soft = trim(sub(t, softTags)); if letters(soft) > 1 { t = soft }
        if t.isEmpty { return trim(s0) }          // الاسم كله يشبه وسم («HD»)
        let full = trim(sub(t, "\(arW)(كامل|كاملة)\\s*$")); if letters(full) > 1 { t = full }          // بآخره بس («كامل العدد» اسم مسلسل)
        if kind { let k = trim(sub(t, kindWord, "")); if letters(k) > 1 { t = k } }
        return t
    }

    /// "AR | " و"[Arabic] " و"NETFLIX: " وغيرها بأول الاسم — المعروف بس، وممكن أكثر من واحد
    private static func stripPrefix(_ s0: String) -> String {
        var s = s0
        for _ in 0..<4 {
            var n = sub(s, "(?i)^\\s*[\\[({|]\\s*(\(prefixes)|\(arabicPrefixes))\\s*[\\])}|]\\s*[-–—:|]*\\s*", "")
            n = sub(n, "(?i)^\\s*(\(prefixes)|\(arabicPrefixes))\\s*([|»•]+|:\\s|\\s[-–—]+\\s|:(?=\\S)|[-–—](?=\\s))\\s*", "")
            n = sub(n, #"^\s*[A-Z]{2,3}\s*\|\s*"#, "")          // أي رمز بلد/مزود قصير قبل |
            if n == s || letters(n) + n.filter(\.isNumber).count < 1 { break }
            s = n
        }
        return s
    }

    private static func intYear(_ s: Substring) -> Int? { Int(s.filter(\.isNumber)) }

    // MARK: التحليل

    static func parse(_ raw: String, original: String? = nil, year given: Int? = nil, thisYear: Int = Calendar(identifier: .gregorian).component(.year, from: Date())) -> Parsed {
        var s = digits(raw).replacingOccurrences(of: "ـ", with: "")
        // "The.Runner.2026.1080p"
        if !s.trimmingCharacters(in: .whitespaces).contains(" "), s.filter({ $0 == "." }).count >= 2 { s = s.replacingOccurrences(of: ".", with: " ") }
        s = stripPrefix(s)

        // السنة: اللي بين أقواس أكيدة. غيرها آخر رقم ينفع سنة، بس ممكن يكون من الاسم (1917، 2012، Wonder Woman 1984)
        var year = given.flatMap { (1880...(thisYear + 3)).contains($0) ? $0 : nil }
        var loose: Int?          // سنة مو أكيدة
        var withNumber: String?          // الاسم بالرقم
        if let r = s.range(of: #"[(\[{]\s*(18|19|20)\d{2}(\s*[-–]\s*((18|19|20)\d{2})?)?\s*[)\]}]"#, options: .regularExpression) {
            let y = intYear(s[r].dropFirst().drop(while: { $0 == " " }).prefix(4)); if year == nil { year = y }
            s.replaceSubrange(r, with: " ")
        } else {
            let ns = s as NSString
            let m = (try? NSRegularExpression(pattern: #"(?<![\p{N}\p{L}])(18|19|20)\d{2}(?![\p{N}\p{L}])"#))?.matches(in: s, range: NSRange(location: 0, length: ns.length)) ?? []
            if let last = m.last, let y = Int(ns.substring(with: last.range)), y <= thisYear + 2 {
                let cut = ns.replacingCharacters(in: last.range, with: " ")
                // شلناه وما بقى اسم؟ الرقم هو الاسم
                let left = trim(stripAll(cut)); if letters(left) + left.filter(\.isNumber).count > 0 { withNumber = s; loose = y; s = cut }
            }
        }

        // اللي بين الأقواس: وسم ينشال، أو اسم ثاني ينحفظ
        func brackets(_ t0: String) -> (String, [String]) {
            var t = t0, inside: [String] = []
            while let r = t.range(of: #"[(\[{][^()\[\]{}]*[)\]}]"#, options: .regularExpression) {
                let inner = trim(stripAll(String(t[r].dropFirst().dropLast())))
                if letters(inner) >= 2, !isTagOnly(inner) { inside.append(inner) }
                t.replaceSubrange(r, with: " ")
            }
            return (t.replacingOccurrences(of: #"[()\[\]{}]"#, with: " ", options: .regularExpression), inside)
        }
        let (outside, inside) = brackets(s)
        let main = stripTags(outside)

        var list: [Candidate] = []
        func add(_ t0: String, weak: Bool = false, _ y: Int?) {
            let t = trim(t0)
            guard !t.isEmpty, letters(t) + t.filter(\.isNumber).count >= 1 else { return }
            let l: Lang = isArabic(t) ? .ar : .en
            if !list.contains(where: { $0.text == t && $0.year == y }) { list.append(Candidate(text: t, lang: l, year: y, weak: weak)) }
        }
        let y = year ?? loose
        let runs = scripts(main), mixed = runs.ar != nil && runs.la != nil
        if let o = original.map({ stripTags(brackets(digits($0)).0) }), !o.isEmpty { add(o, y) }
        if mixed { for t in [runs.la, runs.ar] { if let t { add(t, y) } } } else { add(runs.ar ?? main, y) }
        for t in inside { let r = scripts(t); if r.ar != nil && r.la != nil { [r.la, r.ar].forEach { if let x = $0 { add(x, y) } } } else { add(t, y) } }
        // الرقم ممكن من الاسم
        if let w = withNumber { let n = stripTags(brackets(w).0), r = scripts(n); if r.ar != nil && r.la != nil { [r.la, r.ar].forEach { if let x = $0 { add(x, year) } } } else { add(n, year) } }
        // كلمة «فيلم/مسلسل» ممكن من الاسم نفسه
        let unkind = stripTags(outside, kind: false); if unkind != main, !mixed { add(unkind, y) }
        // أجزاء: عنوان فرعي أو اسمين بنفس اللغة
        for t in [runs.la, runs.ar].compactMap({ $0 }) + (mixed ? [] : [main]) {
            let parts = t.components(separatedBy: CharacterSet(charactersIn: "|/•·_")).flatMap { split($0) }.map(trim).filter { letters($0) >= 3 || (!$0.isEmpty && $0.allSatisfy(\.isNumber)) }
            if parts.count > 1 { for p in parts { add(p, weak: true, y) } }
        }
        let name = mixed ? (runs.la ?? main) : (runs.ar ?? main)
        return Parsed(name: clean(name), arabic: runs.ar.map(clean) ?? inside.first(where: isArabic), latin: runs.la.map(clean) ?? inside.first(where: { !isArabic($0) }), year: y, candidates: list)
    }

    private static func stripAll(_ s: String) -> String {
        var t = s
        for p in [latinTags, softTags, seasonTags, arabicSeason, arabicTags] { t = sub(t, p) }
        return t
    }
    private static func isTagOnly(_ s: String) -> Bool { has(trim(s), "(?i)^(\(prefixes)|\(arabicPrefixes)|كامل|كاملة|فيلم|مسلسل)$") }
    /// رموز الفواصل بين الاسمين تنشال من نص العرض
    private static func clean(_ s: String) -> String { trim(sub(s, #"[|_•·~+*#/\\]+"#)) }
    private static func split(_ s: String) -> [String] { sub(s, #"\s+[-–—]+\s+|\s*:\s+|\s+:\s*"#, "\u{1}").components(separatedBy: "\u{1}") }

    /// يفصل العربي عن اللاتيني (بأي ترتيب وبدون فاصلة). الأرقام تلحق الكلام اللي قبلها
    static func scripts(_ s: String) -> (ar: String?, la: String?) {
        var ar: [String] = [], la: [String] = [], last: Lang?, lead: [String] = []
        for w in s.split(separator: " ").map(String.init) {
            if isArabic(w) { ar += lead + [w]; lead = []; last = .ar }
            else if isLatin(w) { la += lead + [w]; lead = []; last = .en }
            else if last == .ar { ar.append(w) } else if last == .en { la.append(w) } else { lead.append(w) }
        }
        func out(_ x: [String]) -> String? { let t = trim(x.joined(separator: " ")); return letters(t) >= 2 ? t : nil }
        // «العربية AR»: رمز لحاله جنب اسم عربي مو اسم
        if let a = out(ar), let l = out(la), isTagOnly(l) { return (a, nil) }
        return (out(ar), out(la))
    }

    /// نفس الاسم بكتابة TMDB الرسمية: السيرفرات تكتب «احلى» وTMDB «أحلى»
    static func spellings(_ t: String) -> [String] {
        guard isArabic(t) else { return [t] }
        var o = [t]
        let h = t.split(separator: " ").map { w -> String in w.hasPrefix("ا") && !w.hasPrefix("ال") && w.count > 2 ? "أ" + w.dropFirst() : String(w) }.joined(separator: " ")
        let plain = arabicPlain(t)
        for x in [h, plain] where !o.contains(x) { o.append(x) }
        return o
    }

    // MARK: المقارنة

    private static func arabicPlain(_ s: String) -> String {
        var o = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0x0622, 0x0623, 0x0625, 0x0671: o.append("ا")
            case 0x0649, 0x06CC: o.append("ي")
            case 0x06A9: o.append("ك")
            case 0x0640, 0x064B...0x065F, 0x0670: continue
            default: o.append(u)
            }
        }
        return String(o)
    }

    /// للمقارنة بس: حروف وأرقام، بدون تشكيل وهمزات، وبدون the بالبداية
    static func words(_ s: String) -> [String] {
        var t = arabicPlain(digits(s))
        for (a, b) in [("ة", "ه"), ("ؤ", "و"), ("ئ", "ي"), ("&", " and ")] { t = t.replacingOccurrences(of: a, with: b) }
        t = t.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        t = t.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        var w = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if w.count > 1, w[0] == "the" { w.removeFirst() }
        return w
    }
    static func fold(_ s: String) -> String { words(s).joined() }

    /// ٠…١ — واحد = نفس الاسم
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = words(a), y = words(b), p = x.joined(), q = y.joined()
        guard !p.isEmpty, !q.isEmpty else { return 0 }
        if p == q { return 1 }
        // أرقام مختلفة = جزء ثاني أو عمل ثاني، مو نفس الاسم
        if x.filter({ $0.allSatisfy(\.isNumber) }) != y.filter({ $0.allSatisfy(\.isNumber) }) { return 0.3 }
        let d = distance(Array(p), Array(q)), lev = 1 - Double(d) / Double(max(p.count, q.count))
        // واحد فيه عنوان فرعي زيادة
        let (sm, lg) = x.count <= y.count ? (x, y) : (y, x)
        let starts = lg.starts(with: sm) && sm.joined().count >= 4
        return min(0.97, max(lev, starts ? 0.86 : 0))
    }
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]; row[0] = i
            for j in 1...b.count { let t = row[j]; row[j] = a[i - 1] == b[j - 1] ? prev : min(prev, row[j], row[j - 1]) + 1; prev = t }
        }
        return row[b.count]
    }

    /// ثقة النتيجة (٠ = مرفوضة). السنة: الفيلم ±١، والمسلسل ممكن السيرفر يكتب سنة موسم متأخر
    static func score(_ c: Candidate, titles: [String], year y: Int?, series: Bool) -> Double {
        let sim = titles.map { similarity(c.text, $0) }.max() ?? 0
        guard let want = c.year, let got = y, got > 0 else {
            // ما عندنا سنة نتأكد فيها: الاسم لازم يكون نفسه بالضبط، والجزء من الاسم ما يكفي
            return sim == 1 ? (c.weak ? 0.55 : 0.8) : 0
        }
        let diff = abs(want - got), later = series && want > got && want - got <= 25
        if sim == 1 {
            if diff == 0 { return c.weak ? 0.9 : 1 }
            if diff == 1 { return c.weak ? 0.8 : 0.95 }
            if later { return c.weak ? 0 : 0.8 }
            return diff == 2 && !c.weak ? 0.75 : 0
        }
        if c.weak { return 0 }
        if sim >= 0.85 { return diff == 0 ? 0.85 : diff == 1 ? 0.75 : 0 }
        return 0
    }
    // MARK: الحذر (الآيفون): صورة السيرفر أحسن من بوستر فيلم ثاني

    /// مثل score بس ما يقبل إلا الأكيد: نفس الاسم والسنة ±١. الفرق البسيط بالكتابة مع نفس السنة بالضبط. «نفس البداية» ما تكفي
    static func strictScore(_ c: Candidate, titles: [String], year y: Int?, series: Bool) -> Double {
        let sim = titles.map { similarity(c.text, $0) }.max() ?? 0
        guard let want = c.year else { return sim == 1 && !c.weak ? 0.8 : 0 }
        guard let got = y, got > 0 else { return 0 }
        let diff = abs(want - got)
        if c.weak { return sim == 1 && diff == 0 ? 0.9 : 0 }
        if sim == 1 { return diff == 0 ? 1 : diff == 1 ? 0.95 : series && want > got && want - got <= 25 ? 0.8 : 0 }
        return sim >= 0.9 && diff == 0 ? 0.85 : 0
    }

    /// نتيجة بحث: كم شخص قيمها (المشهور غير المغمور اللي بنفس الاسم)
    struct Hit { let id: Int; let score: Double; let votes: Int }
    /// الأحسن، أو nil لو فيه أكثر من عمل بنفس الاسم وما نقدر نفرق بينهم
    static func clear(_ hits: [Hit], _ c: Candidate) -> Hit? {
        guard let top = hits.max(by: { ($0.score, $0.votes) < ($1.score, $1.votes) }) else { return nil }
        let rival = hits.filter { $0.id != top.id && $0.score == top.score }.map(\.votes).max()
        if let rival, top.votes < 200 || rival * 20 > top.votes { return nil }
        // بدون سنة وكلمة وحدة («الهروب»، «Runner»): لازم يكون معروف
        if c.year == nil, words(c.text).count < 2, top.votes < 200 { return nil }
        return top
    }

    /// رقم السيرفر: ينقبل لو الاسم يشبه والسنة ما تعارض. سنة متطابقة لحالها ما تكفي (كانت تكفي = بوستر فيلم ثاني من نفس السنة).
    /// الاستثناء: اسم السيرفر ترجمة عربية لعمل أجنبي (كل مزود يترجم بطريقته) والسنة المكتوبة بالاسم نفسها بالضبط
    static func trusts(_ p: Parsed, nameYear: Int?, titles: [String], year got: Int?, original: String, series: Bool) -> Bool {
        let sim = p.candidates.flatMap { c in titles.map { similarity(c.text, $0) } }.max() ?? 0
        if let want = p.year, let got {
            let diff = abs(want - got), later = series && want > got
            if sim >= 0.85 { return diff <= 2 || later }
            if sim >= 0.6 { return diff <= 1 }
        } else if sim >= 0.85 { return true }
        return original != "ar" && p.latin == nil && p.arabic != nil && nameYear != nil && nameYear == got
    }

    /// لغة البوستر والشعار: العمل العربي عربي، وغيره إنجليزي
    static func artLang(original: String) -> String { original == "ar" ? "ar" : "en" }

    static let accept = 0.7
    /// نوقف البحث من هنا
    static let sure = 0.95

    // MARK: اللوقو والحلقات

    /// ترتيب لغات الشعار: لغة العمل أول (العربي عربي حتى والتطبيق إنجليزي)، غير كذا لغة التطبيق. الفاضي = بدون لغة
    static func logoOrder(original: String, app: Lang) -> [String] {
        switch original {
        case "ar": return ["ar", "", "en"]
        case "en": return ["en", "", "ar"]
        default: return app == .ar ? ["ar", "en", ""] : ["en", "", "ar"]
        }
    }

    /// رقم الموسم والحلقة من اسمها لو السيرفر ما أرسل الرقم: S01E05، «الحلقة 5»، «Episode 5»
    static func episodeNumber(_ title: String) -> Int? {
        let t = digits(title)
        for p in [#"(?i)s\d{1,2}\s*[ ._-]?\s*e(?:p)?\s*(\d{1,4})"#, #"(?:حلقة|حلقه)\s*(\d{1,4})"#, #"(?i)(?:episode|ep)\.?\s*(\d{1,4})"#] {
            if let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range(at: 1), in: t) { return Int(t[r]) }
        }
        return nil
    }
}
