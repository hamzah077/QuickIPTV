import Foundation
import Observation
import SwiftUI
import UIKit

/// التحميلات: تكمل بالخلفية (حتى لو قفلت التطبيق)، توقيف/استكمال، والتشغيل من الجهاز بدون إنترنت
@MainActor
@Observable
final class Downloads: NSObject {
    static let shared = Downloads()

    struct Item: Codable, Identifiable, Hashable {
        var key: String
        var title: String
        var sub: String
        var image: String
        var url: String             // الرابط الأصلي
        var file: String = ""       // اسم الملف بالجهاز (بعد ما يخلص)
        var type: String
        var seriesId: String = ""
        var season: Int = 0
        var epNum: Int = 0
        var status: String = "running"      // running | paused | done | failed
        var received: Int64 = 0
        var total: Int64 = 0
        /// ليش فشل (يطلع بالقائمة)
        var why: String? = nil
        /// نكمله من عندنا: السيرفر ما يرسل ETag/Last-Modified، والنظام بدونها يرجع التحميل من الصفر مع كل إيقاف
        var parts: Bool? = nil
        var id: String { key }
        var frac: Double { total > 0 ? Double(received) / Double(total) : 0 }
        /// السيرفر ما يرسل حجم الملف (كثير من سيرفرات IPTV) — النسبة ما تنحسب، نعرض كم نزل بدلها
        var sizeUnknown: Bool { total <= 0 }
        /// النص تحت التحميل: "45٪" لو الحجم معروف، أو "120 ميغابايت" لو مو معروف
        var progressText: String {
            sizeUnknown ? ByteCountFormatter.string(fromByteCount: received, countStyle: .file) : String(localized: "\(Int(frac * 100))٪")
        }
    }

    private(set) var items: [Item] = Persist.load("downloads") ?? []
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var lastUI: [String: Date] = [:]
    /// وحدة لكل جلسة (الملف الكامل، والأجزاء)
    @ObservationIgnored var bgCompletion: [String: () -> Void] = [:]

    // MARK: اتصال واحد: ما نحمّل وإحنا نشاهد
    // لو الاشتراك يسمح باتصال واحد بس، أي تحميل شغال وقت المشاهدة ياخذ اتصال المشاهدة ويقطع البث.
    // فأول ما يبدأ التشغيل نوقف التحميلات (تكمل من مكانها)، ولما تخلص المشاهدة تكمل لحالها
    @ObservationIgnored private var watching = false
    /// موقوفة بسبب المشاهدة (محفوظة: لو انقفل التطبيق وقتها تكمل بالفتحة الجاية بدل ما تبقى متوقفة)
    @ObservationIgnored private var queued: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dlQueued") ?? []) {
        didSet { if queued != oldValue { UserDefaults.standard.set(Array(queued), forKey: "dlQueued") } }
    }
    /// إعادة تلقائية محدودة لما ينقطع النت (كانت تبقى «متوقف» لين تضغط)
    @ObservationIgnored private var retries: [String: Int] = [:]
    @ObservationIgnored private var lastSaved = Date.distantPast
    @ObservationIgnored private var netBusy: Set<String> = []      // لسا فيها اتصال شغال على الشبكة

    private var singleConnection: Bool {
        guard let id = AppModel.shared.current?.id, let i = AccountInfo.load(id) else { return true }   // ما نعرف؟ نحتاط
        return i.maxCons <= 1
    }
    private var blocked: Bool { watching && singleConnection }

    private func syncGate() { ConnGate.setDownloads(blocked ? netBusy.count : 0) }

    /// المشغل يبدأ (remote) أو يوقف/يشغل ملف من الجهاز (false)
    func playback(remote: Bool) {
        watching = remote
        if remote {
            guard singleConnection else { return }
            for it in items where it.status == "running" {
                queued.insert(it.key)
                pause(it.key)
            }
            syncGate()
        } else if !queued.isEmpty {
            // ما نكمل فورا: لو رحت لفيلم ثاني خلال ثواني ما نفتح ونقفل
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                guard !self.watching else { return }
                let keys = self.queued
                self.queued.removeAll()
                keys.forEach { self.resume($0) }
                self.syncGate()
            }
        } else {
            syncGate()
        }
    }

    @ObservationIgnored private lazy var session = makeSession("com.urrox.player.downloads")
    /// جلسة الخلفية لباقي الملف (استكمال من عندنا)
    @ObservationIgnored private lazy var partSession = makeSession("com.urrox.player.downloads.parts")

    private func makeSession(_ id: String) -> URLSession {
        var c = URLSessionConfiguration.background(withIdentifier: id)
        #if DEBUG
        // المحاكي بدون توقيع يرفض جلسات الخلفية (NSURLErrorDomain -1): الاختبارات تستخدم جلسة عادية، والتطبيق الفعلي ما يتغير
        if ProcessInfo.processInfo.arguments.contains("-qaProbe"), !ProcessInfo.processInfo.arguments.contains("-qaBackground") { c = .default }
        #endif
        c.isDiscretionary = false
        c.waitsForConnectivity = true           // النت مقطوع؟ ينتظر بدل ما يفشل
        c.urlCache = nil
        c.sessionSendsLaunchEvents = true
        c.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }

    nonisolated private static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    /// الأفلام المحملة ما تدخل نسخة iCloud الاحتياطية (جيجات، وتنعاد من السيرفر)
    nonisolated private static func skipBackup(_ u: URL) {
        var u = u, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }

    override init() {
        super.init()
        // نربط المهام اللي كانت شغالة قبل ما ينقفل التطبيق
        partSession.getAllTasks { all in
            Task { @MainActor in
                for t in all {
                    guard let (k, _) = Self.partID(t.taskDescription), let dt = t as? URLSessionDownloadTask, t.state != .completed, t.state != .canceling else { continue }
                    guard let it = self.item(k), it.status == "running", it.parts == true, self.tails[k] == nil else { if self.tails[k] !== dt { dt.cancel() }; continue }
                    self.tails[k] = dt; self.partLive[k, default: []].insert("b\(dt.taskIdentifier)"); self.netBusy.insert(k)
                }
                self.attached = true
                // خلص والتطبيق مقفل، أو انقطع بنصه: يجمع ويكمل من مكانه
                for it in self.items where it.status == "running" && it.parts == true { self.startParts(it.key) }
                self.syncGate()
            }
        }
        session.getAllTasks { all in
            Task { @MainActor in
                for t in all {
                    // مهمة لشي انحذف، أو مكررة لنفس الفيلم: تنلغي (اتصال زايد على السيرفر)
                    guard let k = t.taskDescription, let dt = t as? URLSessionDownloadTask, t.state != .completed, t.state != .canceling else { continue }
                    guard self.item(k)?.status == "running", self.tasks[k] == nil else { if self.tasks[k] !== dt { dt.cancel() }; continue }
                    self.tasks[k] = dt; self.netBusy.insert(k)
                }
                self.syncGate()
                // «جار التحميل» وما لها مهمة (التطبيق انقفل بالقوة): تصير متوقفة وتكمل بضغطة — كانت تبقى تدور للأبد
                try? await Task.sleep(for: .seconds(3))          // أحداث النظام المتأخرة (خلص/فشل) توصل أول
                for it in self.items where it.status == "running" && !self.active(it.key) { self.update(it.key) { $0.status = "paused" } }
                // اللي وقفناها عشان المشاهدة وانقفل التطبيق قبل ما ترجع
                if !self.watching { let q = self.queued; self.queued = []; for k in q where self.item(k)?.status == "paused" { self.resume(k) } }
            }
        }
    }

    private func save() { Persist.save("downloads", items) }

    func item(_ key: String) -> Item? { items.first { $0.key == key } }

    /// الملف بالجهاز لو التحميل خلص
    func localURL(_ key: String) -> URL? {
        guard let it = item(key), it.status == "done", !it.file.isEmpty else { return nil }
        let u = Self.dir.appendingPathComponent(it.file)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func start(_ r: PlayRequest) {
        if let it = item(r.key), it.status != "failed" { if it.status == "paused" { resume(r.key) }; return }
        items.removeAll { $0.key == r.key }
        try? FileManager.default.removeItem(at: Self.resumeFile(r.key))
        retries[r.key] = nil; Self.dropParts(r.key)
        // الرابط ينحفظ بدون اسم المستخدم وكلمة المرور
        items.insert(Item(key: r.key, title: r.title, sub: r.sub, image: r.image, url: LinkMask.hide(r.url.absoluteString, AppModel.shared.accounts), type: r.type,
                          seriesId: r.seriesId, season: r.season, epNum: r.epNum), at: 0)
        save()
        guard Self.hasSpace() else { update(r.key) { $0.status = "failed"; $0.why = String(localized: "المساحة بالجهاز لا تكفي") }; return }
        if blocked { queued.insert(r.key); update(r.key) { $0.status = "paused" }; return }       // يبدأ بعد المشاهدة
        let t = session.downloadTask(with: r.url)
        t.taskDescription = r.key
        tasks[r.key] = t
        netBusy.insert(r.key); syncGate()
        t.resume()
    }

    /// أقل من ٥٠٠ ميقا فاضية: ما نبدأ (التحميل يفشل بآخره والجهاز يمتلي)
    nonisolated private static func hasSpace() -> Bool {
        let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 else { return true }
        return n > 500 * 1024 * 1024
    }

    func pause(_ key: String) {
        if item(key)?.parts == true {
            guard active(key) else { return }
            retries[key] = nil; stopAll(key)
            let have = Self.size(Self.partFile(key))
            update(key) { $0.status = "paused"; $0.received = have }
            return
        }
        guard let t = tasks[key] else { return }
        tasks[key] = nil; retries[key] = nil
        update(key) { $0.status = "paused" }
        #if DEBUG
        if let h = t.response as? HTTPURLResponse {          // أسماء رؤوس بس: هل السيرفر يسمح بالاستكمال؟
            let has = { (n: String) in h.value(forHTTPHeaderField: n) != nil }
            UserDefaults.standard.set("\(h.statusCode) etag=\(has("ETag")) modified=\(has("Last-Modified")) ranges=\(h.value(forHTTPHeaderField: "Accept-Ranges") ?? "-") length=\(has("Content-Length"))", forKey: "qaDlHdr")
        }
        #endif
        t.cancel(byProducingResumeData: { data in
            Task { @MainActor in
                // حذفته أو كملته قبل ما توصل بيانات الاستكمال؟ ما نكتب شي قديم
                guard let data, self.tasks[key] == nil, self.item(key)?.status == "paused" else { return }
                Self.saveResume(data, key)
            }
        })
    }

    func resume(_ key: String) {
        guard let it = item(key), it.status != "done", !active(key) else { return }          // شغال أصلا؟ ما نفتح طلب ثاني
        guard Self.hasSpace() else { update(key) { $0.status = "failed"; $0.why = String(localized: "المساحة بالجهاز لا تكفي") }; return }
        if blocked { queued.insert(key); update(key) { $0.status = "paused" }; return }          // يكمل بعد المشاهدة
        queued.remove(key)
        if it.parts == true { update(key) { $0.status = "running"; $0.why = nil }; startParts(key); return }
        let rf = Self.resumeFile(key)
        let t: URLSessionDownloadTask
        if let data = try? Data(contentsOf: rf) { t = session.downloadTask(withResumeData: data); try? FileManager.default.removeItem(at: rf) }
        else if let u = URL(string: LinkMask.show(it.url, AppModel.shared.accounts, fallback: AppModel.shared.current)) { t = session.downloadTask(with: u) }
        else { return }
        t.taskDescription = key
        tasks[key] = t
        netBusy.insert(key); syncGate()
        update(key) { $0.status = "running"; $0.why = nil }
        t.resume()
    }

    func remove(_ key: String) {
        queued.remove(key); retries[key] = nil
        tasks[key]?.cancel(); stopAll(key)
        Self.dropParts(key)
        if let it = item(key), !it.file.isEmpty { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(it.file)) }
        try? FileManager.default.removeItem(at: Self.resumeFile(key))
        items.removeAll { $0.key == key }
        save()
    }

    #if DEBUG
    func resumeSize(_ key: String) -> Int { (try? Data(contentsOf: Self.resumeFile(key)))?.count ?? 0 }
    #endif
    nonisolated private static func resumeFile(_ key: String) -> URL { dir.appendingPathComponent(safe(key) + ".resume") }
    /// بيانات الاستكمال فيها الرابط الكامل: ما تدخل نسخة الجهاز الاحتياطية
    nonisolated private static func saveResume(_ d: Data, _ key: String) { let f = resumeFile(key); try? d.write(to: f, options: .atomic); skipBackup(f) }
    nonisolated private static func safe(_ key: String) -> String { key.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_") }

    private func update(_ key: String, _ f: (inout Item) -> Void) {
        guard let i = items.firstIndex(where: { $0.key == key }) else { return }
        f(&items[i])
        save()
    }

    // MARK: أحداث التحميل (من النظام)
    fileprivate func progress(_ key: String, _ got: Int64, _ total: Int64) {
        if let l = lastUI[key], Date().timeIntervalSince(l) < 0.5 { return }       // ما نحدث الواجهة أكثر من مرتين بالثانية
        lastUI[key] = Date()
        guard let i = items.firstIndex(where: { $0.key == key }) else { return }
        // أول رد من السيرفر: ما يسمح بالاستكمال وملفه كبير؟ نكمله من عندنا (بعد ما يقفل هذا الاتصال، مو معه)
        if items[i].parts == nil, items[i].status == "running", let t = tasks[key] {
            if total > Self.minPart, let h = t.response as? HTTPURLResponse, h.statusCode == 200, h.value(forHTTPHeaderField: "ETag") == nil, h.value(forHTTPHeaderField: "Last-Modified") == nil,
               let r = h.value(forHTTPHeaderField: "Accept-Ranges"), r.lowercased() != "none" {
                items[i].parts = true; items[i].total = total; save(); t.cancel(); return
            }
            if total > 0 { items[i].parts = false }
        }
        guard items[i].parts != true else { return }
        items[i].received = got; items[i].total = total
        // التقدم ينحفظ كل ١٠ ثواني (كان يضيع لو انقفل التطبيق)
        if Date().timeIntervalSince(lastSaved) > 10 { lastSaved = Date(); save() }
    }

    fileprivate func finished(_ key: String, file: String, size: Int64) {
        netBusy.remove(key); syncGate()
        update(key) { $0.status = "done"; $0.file = file; $0.received = size; $0.total = size; $0.why = nil }
        tasks[key] = nil; retries[key] = nil
        try? FileManager.default.removeItem(at: Self.resumeFile(key))
    }

    /// [task]: المهمة اللي انتهت — لو بدأت مهمة جديدة لنفس الفيلم (إيقاف ثم استكمال سريع) ما نلمسها
    fileprivate func failed(_ key: String, task: Int, resume: Data?, why: String? = nil, retry: Bool = false) {
        if let cur = tasks[key], cur.taskIdentifier != task { return }
        netBusy.remove(key); syncGate()
        guard item(key) != nil else { return }            // انحذف: لا ملف استكمال يتيم
        let running = item(key)?.status == "running"
        tasks[key] = nil
        if item(key)?.parts == true { if running { startParts(key) }; return }          // الاتصال الأول قفل، نبدأ من عندنا
        if let resume { Self.saveResume(resume, key) }
        if running || resume != nil { update(key) { $0.status = resume != nil ? "paused" : "failed"; $0.why = why } }
        // انقطع النت بالنص: نعيد لحالنا ٥ مرات بالكثير بتأخير يزيد (وقفته بنفسك؟ ما نلمسه)
        guard running, retry else { return }
        scheduleRetry(key)
    }

    private func scheduleRetry(_ key: String) {
        let n = retries[key] ?? 0
        guard n < 5 else { return }
        retries[key] = n + 1
        Task { @MainActor in
            try? await Task.sleep(for: .seconds([3, 10, 30, 60, 120][n]))
            guard let it = self.item(key), !self.active(key), it.status == "paused" || it.status == "failed", self.retries[key] == n + 1 else { return }
            self.resume(key)
        }
    }

    // MARK: استكمال من عندنا (سيرفر ما يسمح للنظام بالاستكمال)
    // التطبيق مفتوح: اتصال واحد مفتوح لآخر الملف (‎bytes=N-‎) ينكتب على الملف مباشرة، فالإيقاف والانقطاع ما يضيعون شي.
    // بالخلفية: الباقي كله مهمة وحدة عند النظام، ولما تخلص تنضاف على الملف.
    // (الأجزاء الصغيرة المحددة تجربت على السيرفر الفعلي: يبطئها حسب طولها، ٢ ميقا/ث بدل ٤٨)

    @ObservationIgnored private var streams: [String: URLSessionDataTask] = [:]
    @ObservationIgnored private var tails: [String: URLSessionDownloadTask] = [:]
    /// مهام لسا ما قفلت على الشبكة (حتى الملغية)
    @ObservationIgnored private var partLive: [String: Set<String>] = [:]
    /// يجهز الملف قبل ما يطلب الباقي
    @ObservationIgnored private var merging: Set<String> = []
    /// لين نعرف المهام اللي شغالة من قبل (بعد فتح التطبيق) ما نطلب شي جديد
    @ObservationIgnored private var attached = false
    @ObservationIgnored private var bgWait: Task<Void, Never>?
    @ObservationIgnored private var bgTime: UIBackgroundTaskIdentifier = .invalid
    nonisolated private static let mergeQ = DispatchQueue(label: "dl.merge", qos: .utility)
    @ObservationIgnored private lazy var writer = TailWriter()

    private func active(_ key: String) -> Bool { tasks[key] != nil || streams[key] != nil || tails[key] != nil || merging.contains(key) }

    /// أصغر من كذا ما يستاهل (يرجع من أول بثواني)
    nonisolated private static var minPart: Int64 {
        #if DEBUG
        let t = Int64(UserDefaults.standard.integer(forKey: "qaPart")); if t > 0 { return t }
        #endif
        return 16 << 20
    }
    nonisolated private static func partID(_ d: String?) -> (String, Int64)? {
        guard let d, let h = d.lastIndex(of: "#"), let i = Int64(d[d.index(after: h)...]) else { return nil }
        return (String(d[..<h]), i)
    }
    nonisolated private static func partFile(_ key: String) -> URL { dir.appendingPathComponent(safe(key) + ".part") }
    /// الباقي اللي نزله النظام بالخلفية، والرقم = مكانه بالملف
    nonisolated private static func tailFile(_ key: String, _ from: Int64) -> URL { dir.appendingPathComponent("\(safe(key)).seg\(from)") }
    nonisolated private static func size(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
    nonisolated private static func partNames(_ key: String) -> [String] {
        let pre = safe(key)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0 == pre + ".part" || $0.hasPrefix(pre + ".seg") }
    }
    nonisolated private static func dropParts(_ key: String) { mergeQ.async { for f in partNames(key) { dropFile(f) } } }

    /// يجهز الملف ويضيف اللي نزل بالخلفية. يرجع الموجود. (انقفل التطبيق بنص الإضافة؟ نقص الزايد ونعيدها — ما تنحذف إلا بعد ما تنضاف)
    nonisolated private static func merge(_ key: String) throws -> Int64 {
        let p = partFile(key), fm = FileManager.default, pre = safe(key) + ".seg"
        for name in partNames(key) where name.hasPrefix(pre) {
            guard let from = Int64(name.dropFirst(pre.count)), from <= size(p) else { dropFile(name); continue }
            let t = dir.appendingPathComponent(name)
            if from == 0 { try? fm.removeItem(at: p); try fm.moveItem(at: t, to: p); continue }
            let out = try FileHandle(forWritingTo: p), f = try FileHandle(forReadingFrom: t); defer { try? out.close(); try? f.close() }
            try out.truncate(atOffset: UInt64(from)); try out.seekToEnd()
            while let d = try autoreleasepool(invoking: { try f.read(upToCount: 4 << 20) }), !d.isEmpty { try out.write(contentsOf: d) }
            try out.synchronize(); try? fm.removeItem(at: t)
        }
        if !fm.fileExists(atPath: p.path) { fm.createFile(atPath: p.path, contents: nil); skipBackup(p) }
        return size(p)
    }

    private func startParts(_ key: String) {
        guard attached, let it = item(key), it.status == "running", it.total > 0, partLive[key] == nil, streams[key] == nil, tails[key] == nil, merging.insert(key).inserted else { return }
        Self.mergeQ.async {
            let r = Result { try Self.merge(key) }
            Task { @MainActor in
                self.merging.remove(key)
                guard let it = self.item(key) else { Self.dropParts(key); return }
                guard it.status == "running", self.streams[key] == nil, self.tails[key] == nil else { return }          // وقفته قبل ما يجهز
                guard case .success(let have) = r else { self.update(key) { $0.status = "failed"; $0.why = String(localized: "تعذر حفظ الملف") }; return }
                self.update(key) { $0.received = min(have, it.total) }
                if have == it.total { self.closeParts(key); return }
                guard have < it.total, let u = URL(string: LinkMask.show(it.url, AppModel.shared.accounts, fallback: AppModel.shared.current)) else { self.giveUp(key); return }
                var q = URLRequest(url: u); q.setValue("bytes=\(have)-", forHTTPHeaderField: "Range"); q.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                self.netBusy.insert(key); self.syncGate()
                if UIApplication.shared.applicationState == .background {
                    let t = self.partSession.downloadTask(with: q); t.taskDescription = "\(key)#\(have)"
                    self.tails[key] = t; self.partLive[key, default: []].insert("b\(t.taskIdentifier)"); t.resume()
                } else {
                    let t = self.writer.open(q, key: key, file: Self.partFile(key), from: have, total: it.total)
                    self.streams[key] = t; self.partLive[key, default: []].insert("f\(t.taskIdentifier)"); t.resume()
                }
            }
        }
    }

    private func stopAll(_ key: String) {
        let a = streams[key], b = tails[key]
        streams[key] = nil; tails[key] = nil; tasks[key] = nil
        a?.cancel(); b?.cancel()
    }

    /// السيرفر تجاهل المكان أو تغير الملف: نرجع للتحميل العادي من أول بالمحاولة الجاية
    private func giveUp(_ key: String) {
        stopAll(key); Self.dropParts(key)
        update(key) { $0.parts = false; $0.received = 0; $0.status = "failed"; $0.why = String(localized: "الملف وصل ناقصا") }
    }

    private func closeParts(_ key: String) {
        guard let it = item(key), let m = Self.moveFile(Self.partFile(key), key: key, url: it.url) else { update(key) { $0.status = "failed"; $0.why = String(localized: "تعذر حفظ الملف") }; return }
        finished(key, file: m.0, size: m.1)
    }

    fileprivate func partProgress(_ key: String, _ got: Int64) {
        guard streams[key] != nil || tails[key] != nil else { return }
        if let l = lastUI[key], Date().timeIntervalSince(l) < 0.5 { return }
        lastUI[key] = Date(); retries[key] = nil
        guard let i = items.firstIndex(where: { $0.key == key }) else { return }
        items[i].received = min(got, items[i].total)
        if Date().timeIntervalSince(lastSaved) > 10 { lastSaved = Date(); save() }
    }

    private func partClosed(_ key: String, _ id: String) {
        partLive[key]?.remove(id)
        if partLive[key]?.isEmpty == true { partLive[key] = nil; if tasks[key] == nil { netBusy.remove(key) } }
        syncGate()
        // قفل الاتصال القديم ولسا المفروض يحمّل (استكمال سريع، أو تسليم بين التطبيق والنظام): الحين نفتح الجديد، مو معه
        if partLive[key] == nil, let it = item(key), it.status == "running", it.parts == true, !active(key) { startParts(key) }
    }

    /// انقطع أو انرفض. retry = مشكلة نت (نعيد لحالنا بحدود)
    private func partFailed(_ key: String, why: String?, retry: Bool) {
        guard item(key)?.status == "running" else { return }
        update(key) { $0.status = retry ? "paused" : "failed"; $0.why = why }
        if retry { scheduleRetry(key) }
    }

    /// الاتصال المباشر قفل (خلص، انقطع، أو لغيناه) والملف مقفول على القرص
    fileprivate func streamClosed(_ key: String, _ t: URLSessionTask, code: Int, bad: Bool, error: NSError?) {
        partClosed(key, "f\(t.taskIdentifier)")
        guard streams[key]?.taskIdentifier == t.taskIdentifier else {
            if item(key) == nil { Self.dropParts(key) } else if item(key)?.status == "paused" { let have = Self.size(Self.partFile(key)); update(key) { $0.received = have } }
            endBgTime(); return
        }
        streams[key] = nil
        #if DEBUG
        if error != nil || bad { UserDefaults.standard.set("stream http \(code) \(error?.domain ?? "-") \(error?.code ?? 0)", forKey: "qaDlErr") }
        #endif
        if code >= 400 { partFailed(key, why: String(localized: "رفض الخادم التحميل (\(code))"), retry: false); return }
        if bad { giveUp(key); return }
        if let error, !Self.isNet(error) { partFailed(key, why: Self.isFull(error) ? String(localized: "المساحة بالجهاز لا تكفي") : error.localizedDescription, retry: false); return }
        guard let it = item(key), Self.size(Self.partFile(key)) >= it.total else { partFailed(key, why: String(localized: "انقطع الاتصال"), retry: true); return }
        startParts(key)          // كامل: يقفله
    }

    /// مهمة النظام خلصت: الملف لازم ينتقل قبل ما ترجع الدالة
    nonisolated fileprivate func tailArrived(_ key: String, _ from: Int64, _ t: URLSessionDownloadTask, _ loc: URL) {
        let h = t.response as? HTTPURLResponse, code = h?.statusCode ?? 0, id = t.taskIdentifier
        MainActor.assumeIsolated {
            if self.tails[key]?.taskIdentifier == id { self.tails[key] = nil }
            guard let it = self.item(key), it.parts == true else { return }
            if code >= 400 { self.partFailed(key, why: String(localized: "رفض الخادم التحميل (\(code))"), retry: false); return }
            guard Self.fits(h, from: from, total: it.total), Self.size(loc) == it.total - from else { if it.status == "running" { self.giveUp(key) }; return }
            let d = Self.tailFile(key, from); try? FileManager.default.removeItem(at: d)
            guard (try? FileManager.default.moveItem(at: loc, to: d)) != nil else { self.partFailed(key, why: String(localized: "تعذر حفظ الملف"), retry: false); return }
            Self.skipBackup(d); self.startParts(key)
        }
    }
    fileprivate func tailFailed(_ key: String, _ id: Int, _ e: NSError) {
        guard tails[key]?.taskIdentifier == id else { return }
        tails[key] = nil
        partFailed(key, why: Self.isFull(e) ? String(localized: "المساحة بالجهاز لا تكفي") : Self.isNet(e) ? String(localized: "انقطع الاتصال") : nil, retry: Self.isNet(e))
    }

    /// الرد يبدأ من المكان اللي طلبناه، والملف نفس حجمه؟
    nonisolated fileprivate static func fits(_ h: HTTPURLResponse?, from: Int64, total: Int64) -> Bool {
        guard let h else { return false }
        if h.statusCode == 200 { return from == 0 && (h.expectedContentLength == total) }
        return h.statusCode == 206 && h.value(forHTTPHeaderField: "Content-Range")?.replacingOccurrences(of: " ", with: "") == "bytes\(from)-\(total - 1)/\(total)"
    }
    nonisolated fileprivate static func isNet(_ e: NSError) -> Bool { e.domain == NSURLErrorDomain && [NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet, NSURLErrorCannotConnectToHost].contains(e.code) }
    nonisolated fileprivate static func isFull(_ e: NSError) -> Bool { (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC)) || (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError) || (e.domain == NSURLErrorDomain && e.code == NSURLErrorCannotWriteToFile) }

    /// التطبيق راح للخلفية: نكمل على نفس الاتصال ثواني (يمكن يرجع بسرعة)، وبعدها نسلم الباقي للنظام
    func background() {
        guard !streams.isEmpty, bgTime == .invalid else { return }
        bgTime = UIApplication.shared.beginBackgroundTask(withName: "dl") { MainActor.assumeIsolated { self.handOff(); self.endBgTime(force: true) } }
        bgWait = Task { @MainActor in try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { self.handOff() } }
    }
    private func handOff() { for k in Array(streams.keys) { let t = streams[k]; streams[k] = nil; t?.cancel() } }
    private func endBgTime(force: Bool = false) {
        guard bgTime != .invalid, force || streams.isEmpty else { return }
        // نعطي النظام لحظة يستلم المهمة الجديدة
        let id = bgTime; bgTime = .invalid
        if force { UIApplication.shared.endBackgroundTask(id) } else { Task { @MainActor in try? await Task.sleep(for: .seconds(2)); UIApplication.shared.endBackgroundTask(id) } }
    }
    /// رجع التطبيق: اللي توه بدأ عند النظام يرجع لنا (عشان الإيقاف ما يضيع شي)، واللي مشى كثير يكمل مكانه
    func foreground() {
        bgWait?.cancel(); bgWait = nil; endBgTime(force: true)
        for (k, t) in tails where t.countOfBytesReceived < Self.minPart {
            tails[k] = nil; t.cancel()          // يقفل ثم يكمل لحاله (partClosed)
        }
    }

    nonisolated fileprivate static func moveFile(_ tmp: URL, key: String, url: String) -> (String, Int64)? {
        var ext = (URL(string: url)?.pathExtension ?? "").lowercased()
        if ext.isEmpty || ext.count > 5 { ext = "mp4" }
        let name = safe(key) + "." + ext
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { return nil }
        skipBackup(dest)
        let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return (name, size)
    }
}

extension Downloads: URLSessionDownloadDelegate {
    /// حجم الملف الكامل حسب السيرفر (الاستكمال: من Content-Range)
    nonisolated fileprivate static func expected(_ h: HTTPURLResponse?) -> Int64? {
        guard let h, h.value(forHTTPHeaderField: "Content-Encoding") == nil else { return nil }
        if h.statusCode == 206 { return h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) } }
        return h.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
    }
    nonisolated fileprivate static func dropFile(_ name: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        guard let k = t.taskDescription else { return }
        if let (key, from) = Downloads.partID(k) { MainActor.assumeIsolated { self.partProgress(key, from + w) }; return }
        MainActor.assumeIsolated { self.progress(k, w, e) }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        guard let k = t.taskDescription else { return }
        if let (key, from) = Downloads.partID(k) { tailArrived(key, from, t, loc); return }
        let url = t.originalRequest?.url?.absoluteString ?? ""
        // صفحة خطأ من السيرفر (403/404/500) مو فيلم: كانت تنحفظ وتطلع «جاهز» وما تشتغل
        let http = t.response as? HTTPURLResponse
        let bad = http.map { $0.statusCode >= 400 || ($0.mimeType ?? "").hasPrefix("text/") } ?? false
        let id = t.taskIdentifier
        // لازم ننقل الملف هنا قبل ما النظام يحذفه
        var moved = bad ? nil : Downloads.moveFile(loc, key: k, url: url)
        var why = bad ? String(localized: "رفض الخادم التحميل (\(http?.statusCode ?? 0))") : moved == nil ? String(localized: "تعذر حفظ الملف") : nil
        // الملف أقصر من اللي وعد فيه السيرفر = ناقص، ما نعتبره جاهز
        if let m = moved, let want = Downloads.expected(http), m.1 < want {
            Downloads.dropFile(m.0); moved = nil
            why = String(localized: "الملف وصل ناقصا")
        }
        #if DEBUG
        if moved == nil { UserDefaults.standard.set("http \(http?.statusCode ?? -1) \(http?.mimeType ?? "-")", forKey: "qaDlErr") }
        #endif
        MainActor.assumeIsolated {
            if let m = moved { self.finished(k, file: m.0, size: m.1) } else { self.failed(k, task: id, resume: nil, why: why) }
        }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let k = t.taskDescription else { return }
        let part = Downloads.partID(k)
        if let part { MainActor.assumeIsolated { self.partClosed(part.0, "b\(t.taskIdentifier)") } }
        guard let error else { return }
        let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let id = t.taskIdentifier
        #if DEBUG
        UserDefaults.standard.set("\((error as NSError).domain) \((error as NSError).code)", forKey: "qaDlErr")
        #endif
        let e = error as NSError
        let net = Downloads.isNet(e), full = Downloads.isFull(e)
        let why: String? = net ? String(localized: "انقطع الاتصال") : full ? String(localized: "المساحة بالجهاز لا تكفي") : nil
        if let part { MainActor.assumeIsolated { self.tailFailed(part.0, id, e) }; return }
        MainActor.assumeIsolated { self.failed(k, task: id, resume: resume, why: why, retry: net) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        let id = s.configuration.identifier ?? ""
        // بعد ما ينضاف آخر جزء (ما نخلي النظام يوقفنا بنصه)
        Downloads.mergeQ.async { Task { @MainActor in self.bgCompletion.removeValue(forKey: id)?() } }
    }
}

/// يكتب الاتصال على الملف مباشرة (على طابوره، مو على الواجهة)
private final class TailWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Job { let key: String, file: URL, from: Int64, total: Int64; var out: FileHandle?; var got: Int64; var code = 0; var bad = false; var err: NSError?; var told = Date.distantPast }
    private let q: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .utility; return q }()
    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil; c.waitsForConnectivity = true; c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 7 * 86400
        c.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
        return URLSession(configuration: c, delegate: self, delegateQueue: q)
    }()

    func open(_ r: URLRequest, key: String, file: URL, from: Int64, total: Int64) -> URLSessionDataTask {
        let t = session.dataTask(with: r)
        lock.withLock { jobs[t.taskIdentifier] = Job(key: key, file: file, from: from, total: total, got: from) }
        return t
    }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler done: @escaping (URLSession.ResponseDisposition) -> Void) {
        let ok: Bool = lock.withLock {
            guard var j = jobs[t.taskIdentifier] else { return false }
            let h = r as? HTTPURLResponse; j.code = h?.statusCode ?? 0; j.bad = !Downloads.fits(h, from: j.from, total: j.total)
            if !j.bad { do { let o = try FileHandle(forWritingTo: j.file); try o.truncate(atOffset: UInt64(j.from)); try o.seekToEnd(); j.out = o } catch { j.err = error as NSError } }
            jobs[t.taskIdentifier] = j
            return j.out != nil
        }
        done(ok ? .allow : .cancel)
    }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        var tell: (String, Int64)?
        lock.withLock {
            guard var j = jobs[t.taskIdentifier], let o = j.out else { return }
            do { try o.write(contentsOf: d); j.got += Int64(d.count) } catch { j.err = error as NSError; try? o.close(); j.out = nil; t.cancel() }
            if Date().timeIntervalSince(j.told) > 0.5 { j.told = Date(); tell = (j.key, j.got) }
            jobs[t.taskIdentifier] = j
        }
        if let tell { Task { @MainActor in Downloads.shared.partProgress(tell.0, tell.1) } }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let j = lock.withLock({ jobs.removeValue(forKey: t.taskIdentifier) }) else { return }
        try? j.out?.close()
        let err = j.err ?? e.map { $0 as NSError }, code = j.code, bad = j.bad, key = j.key
        Task { @MainActor in Downloads.shared.streamClosed(key, t, code: code, bad: bad, error: err) }
    }
}

// MARK: - زر التحميل (فيلم/حلقة)

struct DownloadButton: View {
    @Environment(Downloads.self) private var dl
    let req: () -> PlayRequest?
    let key: String
    var size: CGFloat = 50

    var body: some View {
        let it = dl.item(key)
        Button {
            switch it?.status {
            case "running": dl.pause(key)
            case "paused": dl.resume(key)
            case "done": break
            default: if let r = req() { dl.start(r) }
            }
        } label: {
            ZStack {
                switch it?.status {
                case "running":
                    if it?.sizeUnknown == true {
                        ProgressView().frame(width: size * 0.5)            // الحجم مو معروف: دائرة تدور بدل النسبة
                    } else {
                        Circle().stroke(.primary.opacity(0.25), lineWidth: 3).frame(width: size * 0.5)
                        Circle().trim(from: 0, to: it?.frac ?? 0).stroke(.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: size * 0.5)
                    }
                    Image(systemName: "pause.fill").font(.system(size: size * 0.18))
                case "paused": Image(systemName: "arrow.down.circle")
                case "done": Image(systemName: "checkmark.circle.fill")
                default: Image(systemName: "arrow.down.to.line")
                }
            }
            .font(.system(size: size * 0.4))
            .frame(width: max(size, 44), height: max(size, 44))
            .contentShape(Rectangle())          // قبل: ينضغط رسم الأيقونة بس (١٣×١٨ نقطة)
        }
        .buttonStyle(.plain)
        // قارئ الشاشة: حالة التحميل بالعربي (قبل: يقرا اسم الأيقونة بالإنجليزي)
        .accessibilityLabel(Self.label(it?.status, frac: it?.frac ?? 0))
    }

    static func label(_ status: String?, frac: Double) -> String {
        switch status {
        case "running": return String(localized: "جار التحميل، اضغط للإيقاف")
        case "paused": return String(localized: "التحميل متوقف، اضغط للإكمال")
        case "done": return String(localized: "محمل")
        default: return String(localized: "تحميل")
        }
    }
}

// MARK: - صفحة التحميلات

struct DownloadsView: View {
    @Environment(Downloads.self) private var dl
    @Environment(PlayerController.self) private var pc

    var body: some View {
        List {
            if dl.items.isEmpty {
                ContentUnavailableView("لا توجد تحميلات", systemImage: "arrow.down.circle",
                                       description: Text("اضغط زر التحميل في صفحة أي فيلم أو حلقة لمشاهدته دون إنترنت"))
                    .listRowBackground(Color.clear)
            }
            ForEach(dl.items) { it in
                Button { play(it) } label: {
                    HStack(spacing: 12) {
                        Poster(url: it.image, radius: 8).frame(width: 96, height: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(it.title).lineLimit(1)
                            if !it.sub.isEmpty { Text(it.sub).font(.caption).foregroundStyle(Theme.muted) }
                            switch it.status {
                            case "done": Text("جاهز · \(ByteCountFormatter.string(fromByteCount: it.total, countStyle: .file))").font(.caption).foregroundStyle(.green.opacity(0.8))
                            case "failed": Text(verbatim: it.why.map { $0 + " · " + String(localized: "إعادة المحاولة") } ?? String(localized: "فشل — اضغط إعادة المحاولة")).font(.caption).foregroundStyle(Theme.red)
                            default:
                                if !it.sizeUnknown { ProgressView(value: it.frac).tint(Color.primary) }
                                Text(it.status == "paused" ? String(localized: "متوقف · \(it.progressText)") : it.progressText).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                            }
                        }
                        Spacer()
                        if it.status != "done" {
                            Button { it.status == "running" ? dl.pause(it.key) : dl.resume(it.key) } label: {
                                Image(systemName: it.status == "running" ? "pause.circle" : "arrow.clockwise.circle").font(.title2)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .accessibilityLabel(it.status == "running" ? String(localized: "إيقاف التحميل مؤقتا") : String(localized: "إكمال التحميل"))
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions { Button("حذف", role: .destructive) { dl.remove(it.key) }.tint(.red) }     // أحمر (لون التطبيق العام كان يخليه أبيض)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("التحميلات")
    }

    private func play(_ it: Downloads.Item) {
        if it.status == "failed" { dl.resume(it.key); return }          // السطر يقول «اضغط إعادة المحاولة» وما كان يسوي شي
        guard it.status == "done", let u = dl.localURL(it.key) else { return }
        pc.queue = nil
        pc.watchVod = nil; pc.watchLive = nil; pc.mini = false
        pc.play(PlayRequest(url: u, key: it.key, title: it.title, sub: it.sub, type: it.type, image: it.image,
                            seriesId: it.seriesId, season: it.season, epNum: it.epNum, start: AppModel.shared.resumePoint(it.key)))
        withAnimation(.calm(.default)) { pc.fullscreen = true }
    }
}
