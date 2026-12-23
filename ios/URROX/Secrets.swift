import Foundation
import Security

/// كلمات مرور الحسابات في Keychain (كانت نص صريح في UserDefaults).
/// المفتاح = رقم الحساب. تنتقل مع نسخة الجهاز الاحتياطية المشفرة، وتنقرا والجهاز مقفل بعد أول فتح (التحميل والمزامنة بالخلفية).
enum Secrets {
    enum Read: Equatable { case found(String), missing, unavailable }
    private static let service = "com.urrox.player.account"

    #if DEBUG
    /// اختبار فشل Keychain: ‎-qaKeychain fail
    nonisolated(unsafe) static var failing = ProcessInfo.processInfo.arguments.contains("-qaKeychainFail")
    #else
    static let failing = false
    #endif

    private static func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id]
    }

    static func read(_ id: String) -> Read {
        if failing { return .unavailable }
        var q = query(id); q[kSecReturnData] = true; q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        switch SecItemCopyMatching(q as CFDictionary, &out) {
        case errSecSuccess: return (out as? Data).flatMap { String(data: $0, encoding: .utf8) }.map(Read.found) ?? .missing
        case errSecItemNotFound: return .missing
        default: return .unavailable                  // الجهاز لسا مقفل، أو التوقيع ما يسمح
        }
    }

    /// يحفظ ثم يقرا من جديد ويقارن: true = محفوظة فعلا
    static func save(_ id: String, _ password: String) -> Bool {
        if failing || password.isEmpty { return false }
        let v: [CFString: Any] = [kSecValueData: Data(password.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
        var s = SecItemUpdate(query(id) as CFDictionary, v as CFDictionary)
        if s == errSecItemNotFound { s = SecItemAdd(query(id).merging(v) { $1 } as CFDictionary, nil) }
        return s == errSecSuccess && read(id) == .found(password)
    }

    static func delete(_ id: String) { SecItemDelete(query(id) as CFDictionary) }
    /// تثبيت جديد: Keychain يبقى بعد حذف التطبيق، فنمسح بقايا الحسابات القديمة
    static func deleteAll() { SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary) }
}

/// قائمة الحسابات بالجهاز: كلمة المرور في Keychain، والباقي في UserDefaults مثل قبل
enum AccountStore {
    static let key = "accounts", versionKey = "credStore"
    static let version = 1

    /// يقرا الحسابات ويرجع كلمات مرورها. أول مرة بعد التحديث: ينقلها إلى Keychain.
    /// الترتيب: نحفظ ← نقرا ونتأكد ← وبعدها بس نمسح النص الصريح. انقطع بالنص أو فشل؟ النص الصريح باقي وتنعاد المحاولة الفتحة الجاية.
    /// locked = كلمات ما قدرنا نقراها الحين (مو ضايعة): ما نكتب فوقها
    static func load() -> (accounts: [Account], locked: Set<String>) {
        guard var list: [Account] = Persist.load(key), !list.isEmpty else {
            if UserDefaults.standard.object(forKey: versionKey) == nil, UserDefaults.standard.object(forKey: key) == nil { Secrets.deleteAll() }
            return ([], [])
        }
        var locked = Set<String>()
        if list.contains(where: { !$0.password.isEmpty }) { save(list, locked: []) }          // نص صريح باقي = ترحيل (أو إعادة محاولة)
        for i in list.indices where list[i].password.isEmpty {
            switch Secrets.read(list[i].id) {
            case .found(let p): list[i].password = p
            case .missing: break                       // نسخة مسترجعة بدون Keychain: التطبيق يطلب كلمة المرور
            case .unavailable: locked.insert(list[i].id)
            }
        }
        return (list, locked)
    }

    /// كلمة المرور تنمسح من UserDefaults بس لو Keychain أكد إنه حفظها
    static func save(_ list: [Account], locked: Set<String>) {
        var plain = false
        let out = list.map { a -> Account in
            guard !a.password.isEmpty else { return a }
            if Secrets.read(a.id) == .found(a.password) || Secrets.save(a.id, a.password) { var b = a; b.password = ""; return b }
            plain = true
            return a
        }
        Persist.save(key, out)
        if !plain { UserDefaults.standard.set(version, forKey: versionKey) }
    }
}

/// رابط التشغيل ينبني هنا من نوع العمل ورقمه وصيغته بالحساب الحالي. ما يوصل من المزامنة ولا يروح لها (فيه اسم المستخدم وكلمة المرور)
enum PlayLink {
    /// صيغة الملف من رابط أو من حقل «ext»: حروف وأرقام بس (اللي يجي من برا ما ندخله بالرابط زي ما هو)
    static func ext(_ s: String) -> String? {
        let e = (s.contains("/") ? (URL(string: s)?.pathExtension ?? "") : s).lowercased()
        return (1...5).contains(e.count) && e.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII } ? e : nil
    }
    /// «movie:123» ← «123»
    static func id(_ key: String) -> String? {
        guard let c = key.firstIndex(of: ":") else { return nil }
        let v = String(key[key.index(after: c)...])
        return !v.isEmpty && v.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") } ? v : nil
    }
    /// رابط فيه بيانات دخول؟ (حساب عندنا، أو ‎?password=، أو ‎http://user:pass@)
    static func sensitive(_ url: String, _ accounts: [Account]) -> Bool {
        LinkMask.hide(url, accounts) != url
            || url.range(of: #"(?i)[?&](password|passwd|pass|pwd|token)="#, options: .regularExpression) != nil
            || url.range(of: #"(?i)^https?://[^/?#]*@"#, options: .regularExpression) != nil
            || url.contains("urrox-acc:")
    }
}

/// روابط التشغيل فيها اسم المستخدم وكلمة المرور (‎/movie/الاسم/المرور/123.mp4). بالجهاز وبملف النسخة نحفظ مكانهم رقم الحساب بس.
enum LinkMask {
    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
    private static func tag(_ id: String) -> String { "/urrox-acc:\(id)/" }

    static func hide(_ url: String, _ accounts: [Account]) -> String {
        guard url.hasPrefix("http") else { return url }
        for a in accounts where !a.username.isEmpty && !a.password.isEmpty {
            // رابط دليل أو قائمة: ‎?username=…&password=…
            if let r = url.range(of: #"(?<=[?&]password=)[^&]+"#, options: .regularExpression),
               (url[r].removingPercentEncoding ?? "") == a.password || String(url[r]) == a.password { return url.replacingCharacters(in: r, with: "urrox-acc:\(a.id)") }
            for (u, p) in [(enc(a.username), enc(a.password)), (a.username, a.password)] {
                if let r = url.range(of: "/\(u)/\(p)/") { return url.replacingCharacters(in: r, with: tag(a.id)) }
            }
        }
        return url
    }
    /// fallback: نسخة احتياطية من جهاز ثاني (رقم حساب ما نعرفه) = الحساب الحالي
    static func show(_ url: String, _ accounts: [Account], fallback: Account? = nil) -> String {
        if let r = url.range(of: #"(?<=[?&]password=)urrox-acc:[^&]+"#, options: .regularExpression) {
            let id = url[r].dropFirst("urrox-acc:".count)
            guard let a = accounts.first(where: { $0.id == id }), !a.password.isEmpty else { return url }
            return url.replacingCharacters(in: r, with: a.password.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? a.password)
        }
        guard let r = url.range(of: #"/urrox-acc:[^/]+/"#, options: .regularExpression) else { return url }
        let id = url[r].dropFirst("/urrox-acc:".count).dropLast()
        guard let a = accounts.first(where: { $0.id == id }) ?? fallback, !a.password.isEmpty else { return url }
        return url.replacingCharacters(in: r, with: "/\(enc(a.username))/\(enc(a.password))/")
    }
    /// نص تشخيص (سجل المشغل): أي رابط فيه بيانات دخول ينقص
    static func scrub(_ s: String) -> String {
        s.replacingOccurrences(of: #"(https?|urrox)(://|%3A%2F%2F)\S+"#, with: "<link>", options: .regularExpression)
    }
}
