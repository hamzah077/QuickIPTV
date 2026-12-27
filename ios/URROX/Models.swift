import Foundation

// MARK: - الحساب

struct Account: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String            // أي اسم (يطلع في الترحيب)
    var server: String
    var username: String
    var password: String
    /// عناوين بديلة للخادم: لو الأساسي ما اشتغل أو خرب بعد الدخول يجرّب الباقي
    var alts: [String]? = nil

    /// كل العناوين بالترتيب (الأساسي أول)
    var servers: [String] {
        var out: [String] = []
        for s in [server] + (alts ?? []) {
            let n = Xtream.normalize(s)
            if !n.isEmpty, !out.contains(n) { out.append(n) }
        }
        return out
    }
}

/// رموز الخوادم: يكتب المستخدم الرمز بدل العنوان ويتحول لعناوين الخادم (مع البورت) — أول عنوان هو الأساسي
enum ServerCodes {
    static let codes: [String: [String]] = [
        "111": [
            "http://u643-a.store:2095",
            "http://u729-v.space:2095",
            "http://u7436-u.world:2095",
            "http://ui-mi.com:2095",
            "http://live-sa.com:2095",
        ],
    ]
    /// خانة الخادم: عنوان، أو عدة عناوين (سطر/فاصلة)، أو رمز → قائمة عناوين مطبّعة. فاضي = رمز مو معروف
    static func resolve(_ text: String) -> [String] {
        let toks = text.components(separatedBy: CharacterSet(charactersIn: " \n\t,;،")).filter { !$0.isEmpty }
        guard !toks.isEmpty else { return [] }
        if toks.count == 1, let c = codes[toks[0]] { return c.map(Xtream.normalize).filter { !$0.isEmpty } }
        if toks.count == 1, toks[0].allSatisfy(\.isNumber) { return [] }
        var out: [String] = []
        for t in toks { let n = Xtream.normalize(t); if !out.contains(n) { out.append(n) } }
        return out
    }
}

// MARK: - المحتوى

struct Category: Identifiable, Hashable, Codable {
    let id: String
    let name: String
}

struct Channel: Identifiable, Hashable, Codable {
    let id: String
    let num: Int
    let name: String
    let icon: String
    let categoryId: String
    let epgId: String
    /// الآيفون (ChannelLogos): شعار السيرفر الأصلي — [icon] ممكن يكون شعار iptv-org
    var src: String? = nil
    /// شعارات احتياط لو [icon] ما تحمل (آخرها شعار السيرفر)
    var alts: [String]? = nil
    /// الاسم الرسمي والجودة والاحتياطية (nil = ما انطابقت، يبقى اسم السيرفر)
    var info: ChannelInfo? = nil

    /// الاسم للعرض. [name] يبقى اسم السيرفر (الدليل والسجل يعتمدون عليه)
    var title: String { info?.name ?? name }
    /// العلامات نص، لقارئ الشاشة والتنبيهات
    var badgeText: [String] {
        guard let i = info else { return [] }
        return [i.quality, i.backup.map { $0.isEmpty ? String(localized: "احتياطي") : String(localized: "احتياطي \($0)") }].compactMap { $0 }
    }
    var spoken: String { ([title] + badgeText).joined(separator: " ") }
}

/// فيلم أو مسلسل
struct Vod: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let icon: String
    let categoryId: String
    let ext: String
    let rating: String
    let isSeries: Bool
    let added: Int
    /// النوع (أكشن، دراما…) لو السيرفر يرسله بالقائمة (المسلسلات عادة)
    var genre: String? = nil
    /// من قائمة السيرفر لو أرسلها (اختيارية: المكتبات المحفوظة من قبل تنفتح عادي)
    var tmdb: String? = nil
    var year: String? = nil
    var original: String? = nil

    /// رقم TMDB مو stream_id ولا series_id: حقوله لحالها، والصفر والفاضي = ما أرسله
    mutating func meta(_ o: [String: Any]) {
        func first(_ ks: [String]) -> String? { ks.lazy.map { o.str($0).trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && $0 != "0" && $0.lowercased() != "null" } }
        tmdb = first(["tmdb", "tmdb_id"]).flatMap { Int($0) ?? Double($0).flatMap { Int(exactly: $0) } }.flatMap { $0 > 0 ? String($0) : nil }
        year = first(isSeries ? ["releaseDate", "releasedate", "release_date", "year"] : ["year", "releasedate", "releaseDate", "release_date"])
            .map { String($0.prefix(4)) }.flatMap { Int($0).map { (1880...2100).contains($0) } == true ? $0 : nil }
        original = first(["original_name", "original_title", "o_name"]).flatMap { $0 == name ? nil : $0 }
    }
}

struct Episode: Identifiable, Hashable {
    let id: String
    let season: Int
    let num: Int
    let title: String
    let ext: String
    let plot: String
    let image: String
    let duration: String
    /// صور ثانية للحلقة نفسها من السيرفر (احتياط)
    var more: [String] = []
}

struct EpgItem: Identifiable, Hashable {
    var id: String { "\(start.timeIntervalSince1970)" }
    let title: String
    let start: Date
    let end: Date
    var isNow: Bool { let n = Date(); return start <= n && n < end }
}

// MARK: - سجل المشاهدة

struct HistoryItem: Codable, Identifiable, Hashable {
    var key: String             // movie:123 | ep:456 | live:789
    var type: String            // movie | episode | live
    var title: String
    var sub: String
    var image: String
    var url: String
    var seriesId: String = ""
    var pos: Double = 0         // ثواني
    var dur: Double = 0
    var ts: Date = Date()
    var season: Int = 0
    var epNum: Int = 0
    var id: String { key }

    /// خلصها (أو قريب من النهاية)
    var finished: Bool { dur > 0 && pos >= dur - 60 }
    /// مشاهدة فعلية (مو تشغيل بالغلط): أكثر من دقيقتين أو خلصها
    var meaningful: Bool { pos >= 120 || finished }
}

/// ملف النسخة الاحتياطية لسجل المشاهدة
struct HistoryBackup: Codable {
    var app = "URROX"
    var version = 1
    var created: Date
    var account: String
    var history: [HistoryItem]
    // النسخة الكاملة (الإصدار 2): المفضلة والإعدادات، وبيانات الحساب (كلمة المرور بس لو اخترت «مع بيانات الحساب»)
    var favs: [String]? = nil
    var settings: [String: String]? = nil
    var server: String? = nil
    var username: String? = nil
    var password: String? = nil
}

// قراءة متساهلة للنسخ الاحتياطية: أي حقل ناقص (نسخة من إصدار أقدم/أحدث) ياخذ قيمته الافتراضية
// (قبل: Codable يطلب كل الحقول حتى اللي لها قيمة افتراضية = نسخة قديمة بدون «season» مثلا ترفض كلها:
//  «هذا الملف ليس نسخة احتياطية من URROX»)
extension HistoryItem {
    private enum K: String, CodingKey { case key, type, title, sub, image, url, seriesId, pos, dur, ts, season, epNum }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        key = try c.decode(String.self, forKey: .key)
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        sub = (try? c.decodeIfPresent(String.self, forKey: .sub)) ?? ""
        image = (try? c.decodeIfPresent(String.self, forKey: .image)) ?? ""
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        seriesId = (try? c.decodeIfPresent(String.self, forKey: .seriesId)) ?? ""
        pos = (try? c.decodeIfPresent(Double.self, forKey: .pos)) ?? 0
        dur = (try? c.decodeIfPresent(Double.self, forKey: .dur)) ?? 0
        ts = (try? c.decodeIfPresent(Date.self, forKey: .ts)) ?? Date()
        season = (try? c.decodeIfPresent(Int.self, forKey: .season)) ?? 0
        epNum = (try? c.decodeIfPresent(Int.self, forKey: .epNum)) ?? 0
    }
}

extension HistoryBackup {
    private enum K: String, CodingKey { case app, version, created, account, history, favs, settings, server, username, password }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        app = (try? c.decodeIfPresent(String.self, forKey: .app)) ?? "URROX"
        guard app == "URROX" else { throw DecodingError.dataCorruptedError(forKey: .app, in: c, debugDescription: "not URROX") }
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        let d1: Date? = try? c.decodeIfPresent(Date.self, forKey: .created)
        let n1: Double? = try? c.decodeIfPresent(Double.self, forKey: .created)
        if let d1 { created = d1 }
        else if let n1 { created = Date(timeIntervalSince1970: n1 > 1e11 ? n1 / 1000 : n1) }
        else { created = Date() }
        account = (try? c.decodeIfPresent(String.self, forKey: .account)) ?? ""
        // عنصر سجل خربان ما يرفض النسخة كلها: نتخطاه
        if var arr = try? c.nestedUnkeyedContainer(forKey: .history) {
            var out: [HistoryItem] = []
            while !arr.isAtEnd {
                guard let one = try? arr.decode(Failable.self) else { break }
                if let h = one.h { out.append(h) }
            }
            history = out
        } else { history = [] }
        favs = (try? c.decodeIfPresent([String].self, forKey: .favs))
        settings = (try? c.decodeIfPresent([String: String].self, forKey: .settings))
        server = (try? c.decodeIfPresent(String.self, forKey: .server))
        username = (try? c.decodeIfPresent(String.self, forKey: .username))
        password = (try? c.decodeIfPresent(String.self, forKey: .password))
        // نسخة الأندرويد (prefs) ما تنقرا هنا — تروح لـ fromAndroid
        if history.isEmpty && favs == nil && server == nil && username == nil { throw DecodingError.dataCorruptedError(forKey: .history, in: c, debugDescription: "empty") }
    }
    /// عنصر يتقرا دايم (لو خربان يرجع nil بدل ما يوقف القراءة)
    private struct Failable: Decodable {
        let h: HistoryItem?
        init(from decoder: Decoder) throws { h = try? HistoryItem(from: decoder) }
    }
}

/// طلب تشغيل فيلم/حلقة/قناة
struct PlayRequest: Hashable, Identifiable {
    var url: URL
    var key: String
    var title: String
    var sub: String
    var type: String            // movie | episode | live
    var image: String = ""
    var seriesId: String = ""
    var season: Int = 0
    var epNum: Int = 0
    var start: Double = 0
    var id: String { key }
}

// MARK: - مساعدات JSON (سيرفرات Xtream ترجع أرقام أحيانا كنصوص والعكس)

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String {
        switch self[k] {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return ""
        }
    }
    func int(_ k: String) -> Int { Int(str(k)) ?? Int(Double(str(k)) ?? 0) }
}

func fmtTime(_ secs: Double) -> String {
    guard secs.isFinite, secs >= 0 else { return "--:--" }
    let s = Int(secs)
    let h = s / 3600, m = (s % 3600) / 60, ss = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, ss) : String(format: "%d:%02d", m, ss)
}


extension Array where Element: Identifiable, Element.ID: Hashable {
    /// بدون تكرار بنفس الرقم — بعض السيرفرات ترجع نفس القناة/الفيلم مرتين،
    /// والقوائم (List/ForEach) ممكن تكرش لو تكرر نفس المعرف
    func uniqued() -> [Element] {
        var seen = Set<Element.ID>()
        return filter { seen.insert($0.id).inserted }
    }
}
