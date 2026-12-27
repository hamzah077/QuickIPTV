import Foundation

/// الآيباد: مطابقة الشعارات مثل ما هي (بالاسم بس، بدون الاسم الرسمي والعلامات). الآيفون: ChannelLogos
/// شعارات القنوات من iptv-org (قاعدة بيانات مفتوحة للقنوات وشعاراتها) — بدل شعار السيرفر لما تنطابق القناة.
/// نحمل logos.json مرة كل أسبوعين، ونحفظ منه فهرس صغير (الاسم ← الرابط) بالجهاز.
/// المطابقة بالاسم: رقم القناة بـ iptv-org مثل «MBC1.ae» ← «mbc1»، واسم السيرفر «AR | MBC 1 HD» ← «mbc1».
enum PadChannelLogos {
    private static let src = URL(string: "https://iptv-org.github.io/api/logos.json")!
    private static let lock = NSLock()
    nonisolated(unsafe) private static var map: [String: String] = [:]
    nonisolated(unsafe) private static var loaded = false
    private static var file: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chlogos.json")
    }
    /// دول عربية: لو الاسم مكرر بأكثر من دولة نفضل شعارها
    private static let arab: Set<String> = ["sa", "ae", "qa", "kw", "bh", "om", "eg", "jo", "lb", "iq", "sy", "ps", "ye", "ma", "dz", "tn", "ly", "sd"]

    /// يقرأ الفهرس المحفوظ (سريع)، ويحدثه من النت لو قديم — يرجع true لو تغير
    /// الفهرس المحفوظ بالجهاز (ينادى من الخلفية قبل ما نطبق الشعارات)
    static func loadSaved() {
        if !isLoaded(), let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode([String: String].self, from: d) { setMap(m) }
    }

    @discardableResult
    static func prepare() async -> Bool {
        loadSaved()
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > 14 * 86400 else { return false }
        guard let (d, r) = try? await URLSession.shared.data(from: src), (r as? HTTPURLResponse)?.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return false }
        var best: [String: (Int, String)] = [:]
        for o in arr {
            guard let ch = o["channel"] as? String, let url = o["url"] as? String, !url.isEmpty else { continue }
            let fmt = (o["format"] as? String ?? "").uppercased()
            if fmt == "SVG" || fmt == "AVIF" || url.lowercased().hasSuffix(".svg") { continue }      // ما تنعرض بالصور العادية
            let parts = ch.split(separator: ".")
            guard let base = parts.first else { continue }
            let k = norm(String(base))
            guard !k.isEmpty else { continue }
            let country = parts.count > 1 ? String(parts[1]).lowercased() : ""
            var score = 0
            if arab.contains(country) { score += 8 }
            if o["feed"] == nil || o["feed"] is NSNull { score += 4 }
            if o["in_use"] as? Bool ?? false { score += 2 }
            let tags = o["tags"] as? [String] ?? []
            if !tags.contains("white") && !tags.contains("black") { score += 1 }      // ملون: يبان على الفاتح والغامق
            if (o["width"] as? Int ?? 0) >= 200 { score += 1 }
            if (best[k]?.0 ?? -1) < score { best[k] = (score, url) }
        }
        let m = best.mapValues(\.1)
        guard !m.isEmpty else { return false }
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: file, options: .atomic) }
        setMap(m)
        return true
    }

    /// الآيفون: الشعارات اللي بدلت شعار السيرفر بالنسخ القديمة (كان ينكتب فوقه وما ينحفظ الأصلي)
    static func savedURLs() -> Set<String> {
        guard let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [] }
        return Set(m.values)
    }

    // القفل من دوال عادية (مو async)
    private static func setMap(_ m: [String: String]) { lock.lock(); map = m; loaded = true; lock.unlock() }
    private static func isLoaded() -> Bool { lock.lock(); defer { lock.unlock() }; return loaded }

    /// رابط الشعار للاسم (أو nil) — من نسخة الفهرس (بدون ما نمسك القفل وقت التعابير النمطية)
    private static func logo(_ name: String, in map: [String: String]) -> String? {
        let k = norm(name)
        if !k.isEmpty, let u = map[k] { return u }
        let k2 = norm(name, stripPrefix: false)
        return k2.isEmpty || k2 == k ? nil : map[k2]
    }

    /// القنوات بشعارات iptv-org (اللي انطابقت) — الباقي شعار السيرفر
    static func apply(_ list: [Channel]) -> [Channel] {
        lock.lock(); let m = map; lock.unlock()
        if m.isEmpty { return list }
        return list.map { c in
            guard let u = logo(c.name, in: m), u != c.icon else { return c }
            return Channel(id: c.id, num: c.num, name: c.name, icon: u, categoryId: c.categoryId, epgId: c.epgId)
        }
    }

    /// «AR | MBC 1 HD» ← «mbc1»: نشيل بادئة الدولة والجودة والرموز، ونخلي الحروف والأرقام اللاتينية بس
    static func norm(_ raw: String, stripPrefix: Bool = true) -> String {
        var s = raw.lowercased()
        // (بدون الشرطة المفردة الملصوقة: «MBC-1» لا تنقص لـ «1»)
        if stripPrefix { s = s.replacingOccurrences(of: #"^\s*[\[\(|]?\s*[a-z]{2,3}\s*([\]\)|:]+|\s+-+|-+\s+)\s*"#, with: "", options: .regularExpression) }
        s = s.replacingOccurrences(of: #"[\[\(].*?[\]\)]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<![a-z0-9])(hd|fhd|uhd|sd|hq|4k|8k|hevc|h265|h264|1080p?|720p?|480p?|backup|bk|vip|raw|50fps|60fps)(?![a-z0-9])"#, with: " ", options: .regularExpression)
        return String(s.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }.map(Character.init))
    }
}
