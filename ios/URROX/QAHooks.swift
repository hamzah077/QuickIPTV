#if DEBUG
import AVFoundation
import CryptoKit
import SwiftUI
import UserNotifications

private final class BenchWatch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var got: Int64 = 0, calls = 0, first: Date?, err: String?, code = 0
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite _: Int64) { got = w; calls += 1; if first == nil { first = Date() } }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo _: URL) { code = (t.response as? HTTPURLResponse)?.statusCode ?? 0; err = "finished" }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) { if let e { err = "\((e as NSError).domain) \((e as NSError).code)" } }
}

/// أوامر الاختبار داخل التطبيق (Debug ومع ‎-qaProbe فقط): الاختبار يكتب /tmp/qa_cmd.json والتطبيق ينفذ الكود الفعلي ويرجع النتيجة.
/// تستخدم للي ما ينوصل له من الواجهة: ترحيل كلمات المرور، انقطاع الصوت، التزامن بين الحسابات والمزامنة.
@MainActor enum QAHooks {
    private static var lastId = 0
    private static var results: [String: Any] = [:]
    nonisolated private static let traceLock = NSLock()
    nonisolated(unsafe) private static var lines: [String] = []
    nonisolated(unsafe) private static var traceT0 = Date()

    static func install() {
        guard QAProbe.on else { return }
        try? FileManager.default.removeItem(atPath: "/tmp/qa_cmd.json")
        // خط زمن طلبات البث (أرقام وأكواد بس، ما فيه روابط)
        PersistentStream.trace = { s in let t = Date(); traceLock.withLock { lines.append("\(String(format: "%.1f", t.timeIntervalSince(traceT0))) \(s.prefix(70))"); if lines.count > 40 { lines.removeFirst() } } }
        QAProbe.extra = {
            poll()
            return ["cmd": results, "np": NowPlaying.shared.probe, "paused": PlayerController.shared.paused, "needPass": AppModel.shared.needsPassword != nil,
                    "vo": UIAccessibility.isVoiceOverRunning, "contrast": UIAccessibility.isDarkerSystemColorsEnabled, "tmdb": TMDB.configured]
        }
    }

    private static func poll() {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: "/tmp/qa_cmd.json")), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let id = o["id"] as? Int, id != lastId, let c = o["cmd"] as? String else { return }
        lastId = id
        let a = o["arg"] as? String ?? ""
        Task { let r = await run(c, a); results = ["id": id, "r": r] }
    }

    private static func run(_ c: String, _ a: String) async -> String {
        let m = AppModel.shared, pc = PlayerController.shared
        switch c {
        // MARK: الحسابات
        case "seedPlain":           // نرجع الجهاز لحالة النسخة القديمة: كلمات المرور نص صريح وما فيه Keychain. ‎half = الترحيل انقطع بعد أول حساب
            var l = m.accounts
            if l.count < 2 { l.append(Account(id: "qa-two", name: "QA-B", server: l[0].server, username: "second", password: "test")) }
            Persist.save(AccountStore.key, l); UserDefaults.standard.removeObject(forKey: AccountStore.versionKey)
            for x in l { Secrets.delete(x.id) }
            if a == "half" { _ = Secrets.save(l[0].id, l[0].password) }
            return "\(l.count)"
        case "trace": let t = traceLock.withLock { let l = lines; lines = []; traceT0 = Date(); return l }; return t.joined(separator: " / ")
        case "seedHistory":
            let api = m.api; m.mergeHistory((0..<5).map { i in HistoryItem(key: "movie:\(12000 + i)", type: "movie", title: "H\(i)", sub: "", image: "", url: api?.vodURL("\(12000 + i)", ext: "mp4")?.absoluteString ?? "", seriesId: "", pos: 300, dur: 6000) }); m.flushHistory(); return "\(m.history.count)"
        case "historyLinks": let g = m.history.filter { $0.url.contains("/\(m.current?.username ?? "?")/") }.count; let raw: [HistoryItem] = Persist.load("history:\(m.currentId)") ?? []; return "\(g)|\(raw.filter { $0.url.contains("urrox-acc:") }.count)"
        case "dropKeychain": for x in m.accounts { Secrets.delete(x.id) }; return "ok"          // نسخة جهاز بدون Keychain
        case "accounts":            // عدد | كلهم لهم كلمة مرور بالذاكرة | نص صريح بالجهاز | بالـ Keychain | رقم الترحيل
            let raw = (Persist.load(AccountStore.key) ?? [Account]())
            let kc = m.accounts.filter { Secrets.read($0.id) == .found($0.password) }.count
            return "\(m.accounts.count)|\(m.accounts.allSatisfy { !$0.password.isEmpty })|\(raw.filter { !$0.password.isEmpty }.count)|\(kc)|\(UserDefaults.standard.integer(forKey: AccountStore.versionKey))|\(m.accounts.map(\.id).joined(separator: ","))"
        case "add":                 // اسم|مستخدم|مرور
            let p = a.components(separatedBy: "|")
            do { try await m.addAccount(Account(id: "qa-\(p[0])", name: p[0], server: m.accounts.first?.server ?? "http://127.0.0.1:8000", username: p[1], password: p[2])); return "ok" } catch { return "ERR \(error)" }
        case "editPass":
            guard var x = m.current else { return "ERR" }; x.password = a
            do { try await m.updateAccount(x); return "ok" } catch { return "ERR" }
        case "open": guard let x = m.accounts.first(where: { $0.name == a }) else { return "ERR" }; m.open(x); await m.loadAll(); return "ok"
        case "loginRace":           // خادم|خادم…: كل العناوين مع بعض. الناجح لازم يكون اللي أكد الدخول، ويبقى بعد فتح اتصال جديد
            let h = a.components(separatedBy: "|"), x = Account(id: "race", name: "", server: h[0], username: "test", password: "test", alts: Array(h.dropFirst())), y = Xtream(x)
            do { _ = try await y.login(); return "ok|\(y.base)|\(Xtream(x).base)" } catch { return "ERR|\(error.localizedDescription)" }
        case "syncWire":            // اللي يروح للخادم: ما فيه رابط ولا بيانات دخول
            let l = m.history.map { SyncService.wire($0, m.accounts) }, t = String(describing: l)
            return "\(l.count)|\(l.allSatisfy { ($0["url"] as? String) == "" })|\(l.contains { ($0["ext"] as? String)?.isEmpty == false })|\(t.contains("/movie/") || t.contains("/series/") || t.contains("/live/"))"
        case "eps": let r = try? await m.api?.seriesInfo(a); return "\(r?.seasons.values.reduce(0) { $0 + $1.count } ?? -1)"
        case "wifi": Downloads.shared.qaWifi(a == "up"); return "ok"
        case "wifiOnly": if !a.isEmpty { Downloads.shared.wifiOnly = a == "1" }; return "\(Downloads.shared.wifiOnly)"
        case "dlOwners": return Downloads.shared.items.map { "\($0.id)=\($0.acc ?? "-")=\(Downloads.shared.mine($0))" }.joined(separator: ",")
        case "removeAcc": guard let x = m.accounts.first(where: { $0.name == a }) else { return "ERR" }; m.removeAccount(x); return Secrets.read(x.id) == .missing ? "gone" : "left"
        case "scan": return scan(a)
        case "mask":
            let x = Account(id: "z1", name: "", server: "http://h:1", username: "u/1@x", password: "p+a s/ك"), y = Xtream(x)
            guard let u = y.vodURL("55", ext: "mkv")?.absoluteString else { return "ERR url" }
            let h = LinkMask.hide(u, [x]), s = LinkMask.show(h, [x])
            return "\(s == u)|\(!h.contains("p+a") && h.hasSuffix("/55.mkv"))|\(u.components(separatedBy: "/").count == 7)|\(y.switchHost(from: URL(string: "http://old:9/movie/u/p/7.mp4")!)?.absoluteString == "http://h:1/movie/u/p/7.mp4")"
        case "backup":              // الملف بدون بيانات الحساب ما فيه كلمة المرور بأي مكان
            guard let d = m.historyBackupData(withAccount: false), let b = AppModel.readHistoryBackup(d) else { return "ERR" }
            let t = String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/"), leak = t.contains("/" + (m.current?.password ?? "?") + "/") || t.contains("\"password\"")
            let live = LinkMask.show(b.history.first?.url ?? "", [], fallback: m.current)
            return "\(!leak)|\(b.history.count == m.history.count)|\(live == m.history.first?.url)"

        // MARK: السجل والمزامنة
        case "switchDuringUpdate":  // تحديث الحساب الحالي ثم تبديل بالنص
            m.popupUpdate(); try? await Task.sleep(for: .milliseconds(700))
            guard m.updating, let x = m.accounts.first(where: { $0.name == a }) else { return "ERR updating=\(m.updating)" }
            m.open(x); await m.loadAll(); return "ok"
        case "libs": return "\(m.current?.name ?? "")|\(m.channels.count)|\(m.movies.count)|\(m.seriesList.count)|\(m.movies.first?.name ?? "")"
        case "favDuringSync":       // المزامنة شغالة (السيرفر بطيء) ونضيف مفضلة: لازم توصل السيرفر بدون أي تغيير ثاني
            let t = Task { await SyncService.shared.run() }; try? await Task.sleep(for: .milliseconds(400))
            let busy = SyncService.shared.busy; if !m.isFav(a) { m.toggleFav(a) }; SyncService.shared.kick(after: 0.05); _ = await t.value; return "busy=\(busy)"
        case "fav": return "\(m.isFav(a))"
        case "restoreDeleted":      // حذف ← استرجاع نسخة ← مزامنة: يبقى
            guard let h = m.history.first(where: { $0.type == "movie" }) else { return "ERR" }
            m.removeHistory(h); _ = await SyncService.shared.run(); let gone = !m.history.contains { $0.key == h.key }
            m.mergeHistory([h]); _ = await SyncService.shared.run(); try? await Task.sleep(for: .seconds(1)); _ = await SyncService.shared.run()
            return "\(gone)|\(m.history.contains { $0.key == h.key })"

        // MARK: المشغل
        case "interrupt":           // نفس إشعارات النظام (مكالمة / سحب السماعة)
            let n = NotificationCenter.default, S = AVAudioSession.self
            if a == "unplug" { n.post(name: S.routeChangeNotification, object: nil, userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]) }
            else if a == "began" { n.post(name: S.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]) }
            else { n.post(name: S.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue, AVAudioSessionInterruptionOptionKey: a == "ended" ? AVAudioSession.InterruptionOptions.shouldResume.rawValue : 0]) }
            return "ok"
        case "remote": pc.remote(play: a == "play"); NowPlaying.shared.sync(force: true); return "ok"
        case "seekStorm": for i in 0..<8 { pc.seek(to: Double(10 + i * 5)); try? await Task.sleep(for: .milliseconds(60)) }; return "\(pc.position)"
        case "seek": pc.seek(to: Double(a) ?? 0); return "ok"

        // MARK: الصور والكاش والتنبيهات
        case "bigImage":            // بوستر ٢٠٠٠×٣٠٠٠ يتصغر وقت الفك، ورد الخطأ ما ينحفظ
            guard let i = await ImageStore.shared.load(URL(string: "http://127.0.0.1:8000/big/\(a)")!, px: 400) else { return "nil" }
            return "\(Int(i.size.width * i.scale))x\(Int(i.size.height * i.scale))"
        case "purgeImages": ImageStore.shared.qaPurge(); m.liveCats = m.liveCats; return "ok"
        case "tmdbFill": let r = TMDB.qaFill(6500); return "\(r.left)|\(r.last)"
        case "notify":
            let c = UNUserNotificationCenter.current()
            return "\(c.delegate === ForegroundNotifications.shared)"
        case "guide":               // دليل البرامج: نقيس أطول شغل على الواجهة وقت ما يتحمل ويترتب
            QAProbe.resetStalls(); Guide.shared.add("http://127.0.0.1:8000/epg.xml"); await Guide.shared.load(); try? await Task.sleep(for: .seconds(2))
            return "\(Guide.shared.programs(for: m.channels.first { $0.epgId == "ch5.sa" } ?? m.channels[0])?.count ?? 0)"
        // MARK: الحساب الفعلي (أرقام فقط — ما يرجع أي اسم أو رابط)
        case "openVod":             // نوع:رقم:صيغة
            let p = a.components(separatedBy: ":"), n = Int(p[1]) ?? 0
            let l = p[0] == "s" ? m.seriesList : m.movies.filter { p[2].isEmpty || $0.ext.lowercased() == p[2] }
            guard l.indices.contains(n) else { return "none" }
            DetailsNav.open(l[n]); return "ok"
        case "playLive":
            guard m.channels.indices.contains(Int(a) ?? -1) else { return "none" }
            pc.channels = Array(m.channels.prefix(200)); pc.playChannel(m.channels[Int(a)!]); return "ok"
        case "nextLive": pc.next(); return "ok"
        case "stop": pc.stop(); return "ok"
        case "tailBench":           // نفس آخر الملف (الفهرس) بطريقتين: مسار التطبيق، وطلب عادي — كم ياخذ كل واحد
            let l = m.movies.filter { $0.ext.lowercased() == "mp4" }; guard let v = l.dropFirst(Int(a) ?? 0).first, let u = m.api?.vodURL(v.id, ext: v.ext) else { return "none" }
            return await Task.detached(priority: .userInitiated) { () -> String in
                let s = PersistentStream(url: u), t0 = Date(); guard s.open() else { s.close(); return "open failed" }
                let size = s.size, from = max(0, size - 6_000_000), open = Date().timeIntervalSince(t0); var buf = [CChar](repeating: 0, count: 65536), got = 0, first = 0.0
                _ = s.seek(from); let t1 = Date(); while true { let r = s.read(&buf, 65536); if r <= 0 { break }; if got == 0 { first = Date().timeIntervalSince(t1) }; got += Int(r) }
                let mine = Date().timeIntervalSince(t1); s.close(); try? await Task.sleep(for: .seconds(4))
                var q = URLRequest(url: u); q.setValue("bytes=\(from)-", forHTTPHeaderField: "Range"); q.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent")
                let c = URLSession(configuration: .ephemeral), t2 = Date(), d = try? await c.data(for: q); let plain = Date().timeIntervalSince(t2); c.invalidateAndCancel()
                return String(format: "open=%.1fs app: %dKB in %.1fs (first %.1fs) | plain: %dKB in %.1fs", open, got / 1024, mine, first, (d?.0.count ?? 0) / 1024, plain)
            }.value
        case "exts": return Dictionary(grouping: m.movies, by: { $0.ext.lowercased() }).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: ",")
        case "slow":                // كل حركات النظام أبطأ: فريمات أكثر للتحليل
            for w in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) { w.layer.speed = Float(a) ?? 1 }; return "ok"
        case "commit": return SettingsView.version
        case "shrink":              // نصغر القوائم بالذاكرة: رجوع العدد الكامل = وصل من السيرفر فعلا مو من المحفوظ
            m.channels = Array(m.channels.prefix(1)); m.movies = Array(m.movies.prefix(1)); m.seriesList = Array(m.seriesList.prefix(1)); return "ok"
        case "netlog": return NetLog.take().joined(separator: " ; ")
        case "steps": return "\(m.updating)|\(m.updTotal)|\(m.updPopup)|" + m.updSteps.map { "\($0.state):\($0.count):\($0.why)" }.joined(separator: "|") + "|\(m.channels.count),\(m.movies.count),\(m.seriesList.count)"
        case "update": m.popupUpdate(); return "ok"
        case "bgBench":             // نفس الرابط: جلسة الخلفية الفعلية (زي التحميل)، ثم معها رؤوس الطلب نفسه، ثم جلسة عادية برؤوس المشغل. كود الرد وكم بايت وصل
            guard let v = m.movies.first, let u = m.api?.vodURL(v.id, ext: v.ext) else { return "none" }
            let e = m.seriesList.first == nil ? nil : try? await m.api?.seriesInfo(m.seriesList[0].id).seasons.values.first?.first
            let eu = e.flatMap { x in m.api?.episodeURL(x.id, ext: x.ext) }
            var o = [String]()
            for (name, link, bg, hdr) in [("bg-movie", u, true, false), ("bg-movie+hdr", u, true, true), ("fg-movie", u, false, true), ("bg-episode", eu ?? u, true, false), ("fg-episode", eu ?? u, false, true)] {
                let c = bg ? URLSessionConfiguration.background(withIdentifier: "qa.\(UUID().uuidString)") : .ephemeral
                c.isDiscretionary = false; c.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
                var q = URLRequest(url: link); if hdr { q.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent"); q.setValue("identity", forHTTPHeaderField: "Accept-Encoding"); q.setValue("bytes=0-", forHTTPHeaderField: "Range") }
                let w = BenchWatch(), s = URLSession(configuration: c, delegate: w, delegateQueue: nil), t = s.downloadTask(with: q), t0 = Date(); t.resume()
                while Date().timeIntervalSince(t0) < 25, w.got < 5_000_000, w.err == nil { try? await Task.sleep(for: .milliseconds(200)) }
                o.append("\(name): \((t.response as? HTTPURLResponse)?.statusCode ?? w.code) first=\(w.first.map { String(format: "%.1f", $0.timeIntervalSince(t0)) } ?? "-")s \(w.got / 1000)KB calls=\(w.calls) err=\(w.err ?? "-") host=\(t.currentRequest?.url?.host == link.host ? "same" : "moved")")
                t.cancel(); s.invalidateAndCancel(); try? await Task.sleep(for: .seconds(4))
            }
            return o.joined(separator: " | ")
        case "dlStart":
            guard let v = m.movies.first, let u = m.api?.vodURL(v.id, ext: v.ext) else { return "none" }
            Downloads.shared.start(PlayRequest(url: u, key: "movie:\(v.id)", title: v.name, sub: "", type: "movie")); return "ok"
        case "dlState": let i = Downloads.shared.items.first; return "\(i?.status ?? "-")|\((i?.received ?? 0) / 1024)KB"
        case "dlTrace": return Downloads.takeTrace()
        case "dlHash":              // بصمة الملف المحمّل: نفس ملف السيرفر بالضبط؟
            guard let u = Downloads.shared.localURL(a) else { return "none" }
            return await Task.detached { (try? Data(contentsOf: u, options: .mappedIfSafe)).map { SHA256.hash(data: $0).prefix(8).map { String(format: "%02x", $0) }.joined() } ?? "err" }.value
        case "dlFiles": return ((try? FileManager.default.contentsOfDirectory(atPath: URL.documentsDirectory.appendingPathComponent("Downloads").path)) ?? []).sorted().joined(separator: ",")
        case "dlItem": let i = Downloads.shared.item(a); return "\(i?.status ?? "-")|\(i?.received ?? -1)|\(i?.total ?? -1)|\(i?.why ?? "-")"
        case "dlEpisode":           // أصغر حلقة من أول مسلسلات فيها حلقات
            for x in m.seriesList.prefix(6) { if let e = try? await m.api?.seriesInfo(x.id).seasons.values.first?.first, let u = m.api?.episodeURL(e.id, ext: e.ext) { Downloads.shared.start(PlayRequest(url: u, key: "ep:\(e.id)", title: e.title, sub: "", type: "episode")); return "ep:\(e.id)" } }
            return "none"
        case "dlPlay":
            guard let i = Downloads.shared.item(a), let u = Downloads.shared.localURL(a) else { return "none" }
            PlayerController.shared.play(PlayRequest(url: u, key: a, title: i.title, sub: "", type: i.type)); return "ok"
        case "dlPause": if let k = Downloads.shared.items.first?.id { Downloads.shared.pause(k) }; return "ok"
        case "dlResume": if let k = Downloads.shared.items.first?.id { Downloads.shared.resume(k) }; return "ok"
        case "dlRemove": Downloads.shared.items.forEach { Downloads.shared.remove($0.id) }; return "\(Downloads.shared.items.count)"
        default: return "ERR unknown"
        }
    }

    /// يدور كلمة مرور بكل ملفات التطبيق (بأشكالها المرمزة): يرجع أسماء الملفات بس
    private static func scan(_ pass: String) -> String {
        let enc = pass.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? pass
        let path = pass.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? pass
        let pathTwice = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? path
        let twice = enc.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? enc
        let needles = Set([pass, enc, path, pathTwice, twice, pass.replacingOccurrences(of: "/", with: "\\/"), Data(pass.utf8).base64EncodedString()]).flatMap { [Data($0.utf8), $0.data(using: .utf16LittleEndian)!] }
        UserDefaults.standard.synchronize()
        var hit: [String] = [], n = 0
        let home = URL(fileURLWithPath: NSHomeDirectory())
        for case let f as URL in FileManager.default.enumerator(at: home, includingPropertiesForKeys: [.isRegularFileKey])! {
            guard (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, let d = try? Data(contentsOf: f, options: .mappedIfSafe) else { continue }
            n += 1
            if needles.contains(where: { d.range(of: $0) != nil }) { hit.append(f.path.replacingOccurrences(of: home.path, with: "")) }
        }
        // (التفضيلات ممكن ما انكتبت بالملف: نفحص القيم نفسها، والبيانات داخلها)
        for (k, v) in UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:] {
            let d = (v as? Data) ?? Data(String(describing: v).utf8)
            if needles.contains(where: { d.range(of: $0) != nil }) { hit.append("defaults:\(k)") }
        }
        return "\(n) files|" + (hit.isEmpty ? "clean" : hit.prefix(12).joined(separator: ","))
    }
}
#endif
