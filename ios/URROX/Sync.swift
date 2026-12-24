import Foundation
import CryptoKit
import SwiftUI

/// مزامنة سجل المشاهدة والمفضلة بين كل الأجهزة (أندرويد/آيفون/آيباد) عن طريق Cloudflare Worker.
/// نفس قواعد الأندرويد (Sync.kt) والخادم (cloudflare/worker.js): الأحدث يفوز لكل عنصر.
/// للخادم يوصل رمز مشفر بس — ما يوصل اسم المستخدم ولا كلمة المرور ولا السيرفر.
/// كلمة المرور داخلة بالرمز: الكود عام، فبدونها أي أحد يعرف السيرفر واسم المستخدم يقدر يحسب الرمز.
@MainActor @Observable
final class SyncService {
    static let shared = SyncService()
    private static let appKey = "urrox-sync-v1"
    private static let secret = "URROX·sync·2026"

    /// خادم المزامنة الافتراضي (يتغير من الإعدادات ← المزامنة)
    static let defaultURL = "https://urrox-sync.lf2nx3.workers.dev"
    var url: String = UserDefaults.standard.string(forKey: "syncUrl") ?? SyncService.defaultURL {
        didSet { UserDefaults.standard.set(url, forKey: "syncUrl") }
    }
    var on: Bool = UserDefaults.standard.object(forKey: "syncOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(on, forKey: "syncOn") }
    }
    private(set) var busy = false
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "syncLast") as? Date
    private(set) var failed = false
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var pending: Task<Void, Never>?

    var ready: Bool { on && !url.trimmingCharacters(in: .whitespaces).isEmpty && model?.current != nil }

    static func syncId(server: String, username: String, password: String) -> String {
        // v3: اسم المستخدم + كلمة المرور فقط (بدون الخادم) — نفس الحساب على أي عنوان/رمز يتزامن
        let raw = "v3|\(username.trimmingCharacters(in: .whitespaces).lowercased())|\(password)|\(secret)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // وقت آخر تغيير لكل مفضلة ("live:123" → ms) — لكل حساب
    private func favKey() -> String { "syncFavTs:\(model?.current?.id ?? "")" }
    private var favTimes: [String: Int64] {
        get { (UserDefaults.standard.dictionary(forKey: favKey()) as? [String: Int64]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: favKey()) }
    }
    func touchFav(_ key: String) { var t = favTimes; t[key] = Int64(Date().timeIntervalSince1970 * 1000); favTimes = t }

    /// مزامنة بعد مهلة قصيرة (التغييرات المتتالية = مزامنة وحدة)
    func kick(after: Double = 0.4) {
        guard ready else { return }
        pending?.cancel()
        queued = true
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(after))
            guard !Task.isCancelled else { return }
            self?.queued = false
            await self?.run()
        }
    }
    /// التطبيق راح للخلفية: مزامنة أخيرة مع مهلة من النظام
    func syncInBackground() {
        guard ready else { return }
        pending?.cancel(); queued = false
        var id = UIBackgroundTaskIdentifier.invalid
        let end = { @MainActor in if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
        id = UIApplication.shared.beginBackgroundTask(withName: "urrox.sync") { MainActor.assumeIsolated { end() } }
        Task { await run(); end() }
    }
    /// أثناء المشاهدة: يرفع التقدم كل فترة (ما يتأجل للأبد زي kick)
    func kickThrottled(after: Double = 8) { if queued { return }; kick(after: after) }
    @ObservationIgnored private var queued = false

    // MARK: المزامنة المباشرة
    /// آخر نسخة للخادم عرفناها (وقتها بالميلي ثانية) — الاستعلام الخفيف يقارن فيها
    /// لكل حساب لحاله: رقم حساب ثاني كان يخلي الخادم يقول «ما تغير شي» بعد التبديل، وما توصل تغييرات الجهاز الثاني
    private func stampKey(_ acc: String) -> String { "syncServerTs:\(acc)" }
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    var foreground = true

    /// نافذة تعريف المزامنة المباشرة: مرة وحدة بس بعد هذا التحديث
    var showIntro = false
    func maybeShowIntro() {
        guard !UserDefaults.standard.bool(forKey: "syncIntroShown2026"), model?.current != nil else { return }
        UserDefaults.standard.set(true, forKey: "syncIntroShown2026")
        showIntro = true
    }
    func introSyncNow() { on = true; Task { await run() } }

    /// والتطبيق مفتوح: كل كم ثانية نسأل الخادم "تغير شي؟" (طلب خفيف). تغير = نسحب وندمج على طول.
    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.maybeShowIntro()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard let self, self.foreground, self.ready, !self.busy, !self.queued else { continue }
                await self.pollOnce()
            }
        }
    }
    private func pollOnce() async {
        guard let m = model, let acc = m.current else { return }
        let base = url.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let since = (UserDefaults.standard.object(forKey: stampKey(acc.id)) as? NSNumber)?.int64Value ?? 0
        guard let u = URL(string: "\(base)/v1/sync/\(Self.syncId(server: acc.server, username: acc.username, password: acc.password))?since=\(since)") else { return }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.setValue(Self.appKey, forHTTPHeaderField: "X-URROX-Key")
        guard let res = try? await URLSession.shared.data(for: req), ((res.1 as? HTTPURLResponse)?.statusCode ?? 0) < 300,
              let o = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any] else { return }
        if o["unchanged"] as? Bool == true { return }
        await run()                                   // تغير شي بجهاز ثاني: ندمج
    }

    /// عنصر السجل بصيغة الخادم، بدون أي بيانات دخول
    static func wire(_ h: HistoryItem, _ accounts: [Account]) -> [String: Any] {
        ["key": h.key, "type": h.type, "title": h.title, "sub": h.sub, "image": PlayLink.sensitive(h.image, accounts) ? "" : h.image,
         "url": "", "ext": PlayLink.ext(h.url) ?? "", "seriesId": h.seriesId,
         "pos": Int64(h.pos), "dur": Int64(h.dur), "ts": Int64(h.ts.timeIntervalSince1970 * 1000), "season": h.season, "ep": h.epNum]
    }

    /// تغير شي والمزامنة شغالة؟ نعيدها بعد ما تخلص (كان التغيير يضيع لين تغيير ثاني)
    @ObservationIgnored private var again = false

    @discardableResult
    func run() async -> Bool {
        if busy { again = true; return false }
        guard let m = model, let acc = m.current, on else { return false }
        let base = url.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: "\(base)/v1/sync/\(Self.syncId(server: acc.server, username: acc.username, password: acc.password))") else { failed = true; return false }
        busy = true
        defer { busy = false; if again { again = false; kick(after: 0.5) } }
        // اللي عندنا بصيغة الخادم (ts بالميلي ثانية)
        // رابط التشغيل ما يروح للخادم أبدا: فيه اسم المستخدم وكلمة المرور. نرسل الصيغة بس، وكل جهاز يبني رابطه من حسابه.
        // (url يبقى فاضي ومو محذوف: الأندرويد والويندوز يقرون الحقل، والفاضي عندهم = افتح صفحة العمل)
        let hist = m.history.map { Self.wire($0, m.accounts) }
        var favs: [String: Any] = [:]
        let times = favTimes
        for k in m.favs { favs[k] = ["on": true, "ts": times[k] ?? 0] }
        for (k, t) in times where favs[k] == nil { favs[k] = ["on": false, "ts": t] }
        let g = Guide.shared
        var body: [String: Any] = ["history": hist, "favs": favs, "removed": m.historyTombs.mapValues { Int64($0 * 1000) }]
        // روابط الدليل: الأحدث يفوز. فيها رابط بكلمة المرور؟ ما نرسل القائمة كلها (لو أرسلناها ناقصة انحذف الرابط من باقي الأجهزة)
        if !g.urls.contains(where: { PlayLink.sensitive($0, m.accounts) }) { body["epg"] = ["urls": g.urls, "ts": g.urlsTs] as [String: Any] }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.appKey, forHTTPHeaderField: "X-URROX-Key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let res = try? await URLSession.shared.data(for: req), ((res.1 as? HTTPURLResponse)?.statusCode ?? 0) < 300,
              let o = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any], m.current?.id == acc.id else { failed = true; return false }
        func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
        var items: [HistoryItem] = []
        let mine = Dictionary(m.history.map { ($0.key, $0.url) }, uniquingKeysWith: { a, _ in a })
        for h in o["history"] as? [[String: Any]] ?? [] {
            guard let key = h["key"] as? String, !key.isEmpty else { continue }
            var it = HistoryItem(key: key, type: h["type"] as? String ?? "", title: h["title"] as? String ?? "", sub: h["sub"] as? String ?? "",
                                 image: h["image"] as? String ?? "", url: "")
            // ما نستخدم رابط جهاز ثاني (ممكن بحساب أو عنوان قديم): ناخذ منه الصيغة بس ونبنيه بحسابنا
            let ext = (h["ext"] as? String).flatMap(PlayLink.ext) ?? (h["url"] as? String).flatMap(PlayLink.ext) ?? mine[key].flatMap(PlayLink.ext)
            it.url = m.playLink(key: key, type: it.type, ext: ext)
            it.seriesId = h["seriesId"] as? String ?? ""
            it.pos = num(h["pos"]); it.dur = num(h["dur"])
            it.ts = Date(timeIntervalSince1970: num(h["ts"]) / 1000)
            it.season = Int(num(h["season"])); it.epNum = Int(num(h["ep"]))
            items.append(it)
        }
        var newFavs = Set<String>(); var newTimes: [String: Int64] = [:]
        for (k, v) in o["favs"] as? [String: [String: Any]] ?? [:] {
            newTimes[k] = Int64(num(v["ts"]))
            if v["on"] as? Bool == true { newFavs.insert(k) }
        }
        // دمج مع اللي عندنا الحين (مو استبدال): أي تغيير صار وقت الطلب وهو أحدث = يبقى
        let localTimes = favTimes
        var mergedFavs = Set<String>()
        var keys = Set(newTimes.keys); keys.formUnion(localTimes.keys); keys.formUnion(m.favs)
        for k in keys {
            let lt = localTimes[k] ?? 0
            if newTimes[k] == nil || lt > newTimes[k]! { newTimes[k] = lt; if m.favs.contains(k) { mergedFavs.insert(k) } }
            else if newFavs.contains(k) { mergedFavs.insert(k) }
        }
        // المحذوف من أجهزة ثانية: ندمجه عندنا (الأحدث يفوز) وينحذف من سجلنا
        var tombs = m.historyTombs
        for (k, v) in o["removed"] as? [String: Any] ?? [:] {
            let t = num(v) / 1000
            if t > (tombs[k] ?? 0) { tombs[k] = t }
        }
        m.historyTombs = tombs
        m.applySync(history: items, favs: mergedFavs)
        // روابط الدليل: لو اللي بالخادم أحدث (تعدلت بجهاز ثاني) تصير هي اللي عندنا
        if let e = o["epg"] as? [String: Any] {
            let ts = Int64(num(e["ts"]))
            let list = (e["urls"] as? [String] ?? []).filter { $0.hasPrefix("http") }
            // روابطنا اللي فيها كلمة المرور ما تنرسل، فما تكون بقائمة الخادم: تبقى عندنا
            if ts > g.urlsTs { g.applySynced(list + g.urls.filter { PlayLink.sensitive($0, m.accounts) && !list.contains($0) }, ts: ts) }
        }
        favTimes = newTimes
        if let up = (o["updated"] as? NSNumber)?.int64Value { UserDefaults.standard.set(NSNumber(value: up), forKey: stampKey(acc.id)) }
        lastSync = Date(); failed = false
        UserDefaults.standard.set(lastSync, forKey: "syncLast")
        return true
    }
}

// MARK: - الإعدادات ← المزامنة

struct SyncSettingsSection: View {
    /// الآيفون: «السجل والمزامنة» — السجل والنسخة الاحتياطية معها بنفس القسم
    let phone: Bool
    init(phone: Bool = false) { self.phone = phone }
    private var tint: Color { phone ? .green : .cyan }
    @Bindable private var sync = SyncService.shared
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        SwiftUI.Section {
            if phone { NavigationLink { HistoryView() } label: { SettingsLabel("سجل المشاهدة", "clock.arrow.circlepath", tint) } }
            Toggle(isOn: $sync.on) { SettingsLabel("مزامنة السجل والمفضلة", "arrow.triangle.2.circlepath", tint) }
                .tint(.green)
                .onChange(of: sync.on) { _, v in if v { Task { await sync.run() } } }
            // رابط المزامنة مخفي (يبقى المحفوظ يشتغل)
            Button { Task { await sync.run() } } label: {
                HStack {
                    SettingsLabel("المزامنة الآن", "arrow.clockwise", tint)
                    Spacer()
                    if sync.busy { ProgressView() }
                    else if sync.failed { Text("تعذرت المزامنة").font(.footnote).foregroundStyle(.red) }
                    else if let d = sync.lastSync { Text(d, style: .relative).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .disabled(sync.busy || sync.url.isEmpty || !sync.on)
            if phone { NavigationLink { BackupView() } label: { SettingsLabel("النسخة الاحتياطية", "externaldrive.fill", tint) } }
        } header: {
            Text(phone ? "السجل والمزامنة" : "المزامنة")
        }
        .alert("رابط المزامنة", isPresented: $editing) {
            TextField(String(localized: "https://urrox-sync.xxx.workers.dev"), text: $text)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("حفظ") {
                sync.url = text.trimmingCharacters(in: .whitespaces)
                if sync.on { Task { await sync.run() } }
            }
            Button("إلغاء", role: .cancel) {}
        }
    }
}
