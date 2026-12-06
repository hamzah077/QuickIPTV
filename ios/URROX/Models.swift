import Foundation

// MARK: - الحساب

struct Account: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String            // أي اسم (يطلع في الترحيب)
    var server: String
    var username: String
    var password: String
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
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? nil ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil ?? ""
        sub = (try? c.decodeIfPresent(String.self, forKey: .sub)) ?? nil ?? ""
        image = (try? c.decodeIfPresent(String.self, forKey: .image)) ?? nil ?? ""
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil ?? ""
        seriesId = (try? c.decodeIfPresent(String.self, forKey: .seriesId)) ?? nil ?? ""
        pos = (try? c.decodeIfPresent(Double.self, forKey: .pos)) ?? nil ?? 0
        dur = (try? c.decodeIfPresent(Double.self, forKey: .dur)) ?? nil ?? 0
        ts = (try? c.decodeIfPresent(Date.self, forKey: .ts)) ?? nil ?? Date()
        season = (try? c.decodeIfPresent(Int.self, forKey: .season)) ?? nil ?? 0
        epNum = (try? c.decodeIfPresent(Int.self, forKey: .epNum)) ?? nil ?? 0
    }
}

extension HistoryBackup {
    private enum K: String, CodingKey { case app, version, created, account, history, favs, settings, server, username, password }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        app = (try? c.decodeIfPresent(String.self, forKey: .app)) ?? nil ?? "URROX"
        guard app == "URROX" else { throw DecodingError.dataCorruptedError(forKey: .app, in: c, debugDescription: "not URROX") }
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? nil ?? 1
        created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? nil
            ?? ((try? c.decodeIfPresent(Double.self, forKey: .created)) ?? nil).map { Date(timeIntervalSince1970: $0 > 1e11 ? $0 / 1000 : $0) }
            ?? Date()
        account = (try? c.decodeIfPresent(String.self, forKey: .account)) ?? nil ?? ""
        // عنصر سجل خربان ما يرفض النسخة كلها: نتخطاه
        if var arr = try? c.nestedUnkeyedContainer(forKey: .history) {
            var out: [HistoryItem] = []
            while !arr.isAtEnd {
                guard let one = try? arr.decode(Failable.self) else { break }
                if let h = one.h { out.append(h) }
            }
            history = out
        } else { history = [] }
        favs = (try? c.decodeIfPresent([String].self, forKey: .favs)) ?? nil
        settings = (try? c.decodeIfPresent([String: String].self, forKey: .settings)) ?? nil
        server = (try? c.decodeIfPresent(String.self, forKey: .server)) ?? nil
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? nil
        password = (try? c.decodeIfPresent(String.self, forKey: .password)) ?? nil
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
