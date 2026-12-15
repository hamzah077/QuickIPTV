import Foundation
import Observation
import SwiftUI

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
        /// Why the last attempt failed (shown in Downloads; optional = older saved items still decode)
        var error: String? = nil
        var received: Int64 = 0
        var total: Int64 = 0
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
    @ObservationIgnored var bgCompletion: (() -> Void)?

    @ObservationIgnored private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: "com.urrox.player.downloads")
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        c.httpAdditionalHeaders = ["User-Agent": "IPTVSmartersPro"]
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    nonisolated private static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    override init() {
        super.init()
        // نربط المهام اللي كانت شغالة قبل ما ينقفل التطبيق
        session.getAllTasks { all in
            Task { @MainActor in
                for t in all { if let k = t.taskDescription, let dt = t as? URLSessionDownloadTask { self.tasks[k] = dt } }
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
        items.insert(Item(key: r.key, title: r.title, sub: r.sub, image: r.image, url: r.url.absoluteString, type: r.type,
                          seriesId: r.seriesId, season: r.season, epNum: r.epNum), at: 0)
        save()
        // Same client identity as the player: some IPTV servers drop requests from unknown user agents.
        var req = URLRequest(url: r.url)
        req.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent")
        let t = session.downloadTask(with: req)
        t.taskDescription = r.key
        tasks[r.key] = t
        t.resume()
    }

    func pause(_ key: String) {
        guard let t = tasks[key] else { return }
        t.cancel(byProducingResumeData: { data in
            Task { @MainActor in
                if let data { try? data.write(to: Self.resumeFile(key)) }
                self.update(key) { $0.status = "paused" }
            }
        })
        tasks[key] = nil
    }

    func resume(_ key: String) {
        guard let it = item(key) else { return }
        let rf = Self.resumeFile(key)
        let t: URLSessionDownloadTask
        if let data = try? Data(contentsOf: rf) { t = session.downloadTask(withResumeData: data); try? FileManager.default.removeItem(at: rf) }
        else if let u = URL(string: it.url) {
            var req = URLRequest(url: u); req.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent")
            t = session.downloadTask(with: req)
        }
        else { return }
        t.taskDescription = key
        tasks[key] = t
        update(key) { $0.status = "running" }
        t.resume()
    }

    func remove(_ key: String) {
        tasks[key]?.cancel(); tasks[key] = nil
        if let it = item(key), !it.file.isEmpty { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(it.file)) }
        try? FileManager.default.removeItem(at: Self.resumeFile(key))
        items.removeAll { $0.key == key }
        save()
    }

    nonisolated private static func resumeFile(_ key: String) -> URL { dir.appendingPathComponent(safe(key) + ".resume") }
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
        items[i].received = got; items[i].total = total
    }

    fileprivate func finished(_ key: String, file: String, size: Int64) {
        update(key) { $0.status = "done"; $0.file = file; $0.received = size; $0.total = size }
        tasks[key] = nil
    }

    fileprivate func failed(_ key: String, resume: Data?, reason: String? = nil) {
        if let resume { try? resume.write(to: Self.resumeFile(key)); update(key) { $0.status = "paused"; $0.error = reason } }
        else if item(key)?.status == "running" { update(key) { $0.status = "failed"; $0.error = reason } }
        tasks[key] = nil
    }

    nonisolated fileprivate static func moveFile(_ tmp: URL, key: String, url: String) -> (String, Int64)? {
        var ext = (URL(string: url)?.pathExtension ?? "").lowercased()
        if ext.isEmpty || ext.count > 5 { ext = "mp4" }
        let name = safe(key) + "." + ext
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return (name, size)
    }
}

extension Downloads {
    /// Bytes used by downloaded files (for the storage summary).
    nonisolated static func usedBytes() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    /// Free space available for new downloads.
    nonisolated static func freeBytes() -> Int64 {
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

extension Downloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        guard let k = t.taskDescription else { return }
        MainActor.assumeIsolated { self.progress(k, w, e) }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        guard let k = t.taskDescription else { return }
        let url = t.originalRequest?.url?.absoluteString ?? ""
        // The server answered with an error page (limit reached, expired…): never keep it as a video file.
        if let code = (t.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) {
            try? FileManager.default.removeItem(at: loc)
            MainActor.assumeIsolated { self.failed(k, resume: nil, reason: "HTTP \(code)") }
            return
        }
        // لازم ننقل الملف هنا قبل ما النظام يحذفه
        let moved = Downloads.moveFile(loc, key: k, url: url)
        MainActor.assumeIsolated {
            if let m = moved { self.finished(k, file: m.0, size: m.1) } else { self.failed(k, resume: nil) }
        }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let k = t.taskDescription, let error else { return }
        let ns = error as NSError
        let resume = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let reason = "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
        MainActor.assumeIsolated { self.failed(k, resume: resume, reason: reason) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        MainActor.assumeIsolated { self.bgCompletion?(); self.bgCompletion = nil }
    }
}

// MARK: - زر التحميل (فيلم/حلقة)

// MARK: - صفحة التحميلات
