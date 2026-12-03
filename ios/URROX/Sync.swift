import Foundation
import CryptoKit
import SwiftUI

/// مزامنة سجل المشاهدة والمفضلة بين كل الأجهزة (أندرويد/آيفون/آيباد) عن طريق Cloudflare Worker.
/// نفس قواعد الأندرويد (Sync.kt) والخادم (cloudflare/worker.js): الأحدث يفوز لكل عنصر.
/// للخادم يوصل رمز مشفّر بس — ما يوصل اسم المستخدم ولا كلمة المرور ولا السيرفر.
/// كلمة المرور داخلة بالرمز: الكود عام، فبدونها أي أحد يعرف السيرفر واسم المستخدم يقدر يحسب الرمز.
@MainActor @Observable
final class SyncService {
    static let shared = SyncService()
    private static let appKey = "urrox-sync-v1"
    private static let secret = "URROX·sync·2026"

    /// خادم المزامنة الافتراضي (يتغيّر من الإعدادات ← المزامنة)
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
        var s = server.trimmingCharacters(in: .whitespaces).lowercased()
        for p in ["http://", "https://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        while s.hasSuffix("/") { s.removeLast() }
        let raw = "v2|\(s)|\(username.trimmingCharacters(in: .whitespaces).lowercased())|\(password)|\(secret)"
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
    func kick(after: Double = 2) {
        guard ready else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(after))
            guard !Task.isCancelled else { return }
            await self?.run()
        }
    }

    @discardableResult
    func run() async -> Bool {
        guard let m = model, let acc = m.current, on, !busy else { return false }
        let base = url.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: "\(base)/v1/sync/\(Self.syncId(server: acc.server, username: acc.username, password: acc.password))") else { failed = true; return false }
        busy = true; defer { busy = false }
        // اللي عندنا بصيغة الخادم (ts بالميلي ثانية)
        let hist: [[String: Any]] = m.history.map { h in
            ["key": h.key, "type": h.type, "title": h.title, "sub": h.sub, "image": h.image, "url": h.url, "seriesId": h.seriesId,
             "pos": Int64(h.pos), "dur": Int64(h.dur), "ts": Int64(h.ts.timeIntervalSince1970 * 1000), "season": h.season, "ep": h.epNum]
        }
        var favs: [String: Any] = [:]
        let times = favTimes
        for k in m.favs { favs[k] = ["on": true, "ts": times[k] ?? 0] }
        for (k, t) in times where favs[k] == nil { favs[k] = ["on": false, "ts": t] }
        let g = Guide.shared
        let body: [String: Any] = ["history": hist, "favs": favs, "removed": [String: Int64](),
                                   "epg": ["urls": g.urls, "ts": g.urlsTs]]          // روابط الدليل: الأحدث يفوز
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.appKey, forHTTPHeaderField: "X-URROX-Key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let res = try? await URLSession.shared.data(for: req), ((res.1 as? HTTPURLResponse)?.statusCode ?? 0) < 300,
              let o = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any], m.current?.id == acc.id else { failed = true; return false }
        func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
        var items: [HistoryItem] = []
        for h in o["history"] as? [[String: Any]] ?? [] {
            guard let key = h["key"] as? String, !key.isEmpty else { continue }
            var it = HistoryItem(key: key, type: h["type"] as? String ?? "", title: h["title"] as? String ?? "", sub: h["sub"] as? String ?? "",
                                 image: h["image"] as? String ?? "", url: h["url"] as? String ?? "")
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
        m.applySync(history: items, favs: mergedFavs)
        // روابط الدليل: لو اللي بالخادم أحدث (تعدّلت بجهاز ثاني) تصير هي اللي عندنا
        if let e = o["epg"] as? [String: Any] {
            let ts = Int64(num(e["ts"]))
            let list = (e["urls"] as? [String] ?? []).filter { $0.hasPrefix("http") }
            if ts > g.urlsTs { g.applySynced(list, ts: ts) }
        }
        favTimes = newTimes
        lastSync = Date(); failed = false
        UserDefaults.standard.set(lastSync, forKey: "syncLast")
        return true
    }
}

// MARK: - الإعدادات ← المزامنة

struct SyncSettingsSection: View {
    @Bindable private var sync = SyncService.shared
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        SwiftUI.Section {
            Toggle(isOn: $sync.on) { Label("مزامنة السجل والمفضلة", systemImage: "arrow.triangle.2.circlepath") }
                .onChange(of: sync.on) { _, v in if v { Task { await sync.run() } } }
            Button { text = sync.url; editing = true } label: {
                LabeledContent {
                    Text(sync.url.isEmpty ? String(localized: "غير مضبوط") : sync.url.replacingOccurrences(of: "https://", with: ""))
                        .lineLimit(1).truncationMode(.middle)
                } label: { Label("رابط المزامنة", systemImage: "link") }
            }
            Button { Task { await sync.run() } } label: {
                HStack {
                    Label("زامن الآن", systemImage: "arrow.clockwise")
                    Spacer()
                    if sync.busy { ProgressView() }
                    else if sync.failed { Text("تعذّرت المزامنة").font(.footnote).foregroundStyle(.red) }
                    else if let d = sync.lastSync { Text(d, style: .relative).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .disabled(sync.busy || sync.url.isEmpty || !sync.on)
        } header: {
            Text("المزامنة")
        } footer: {
            Text("الأجهزة التي فيها الاشتراك نفسه (أندرويد وآيفون وآيباد) تتشارك سجل المشاهدة والمفضلة عبر رابط المزامنة.")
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
