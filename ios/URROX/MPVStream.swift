import Foundation
#if canImport(Libmpv)
import Libmpv
#endif

// تحميل متوازي للأفلام والحلقات (يشتغل داخل MPV كـ «urrox://…»)
//
// السبب (اختبار حقيقي على سيرفرك بفيلم The Runner):
//  - السيرفر يحدّ كل اتصال بـ ~650 كيلوبايت/ث
//  - فهرس الفيلم (moov ~٤٫٦ ميقا) بآخر الملف — أي مشغل لازم يقراه قبل أول صورة = ~٨٫٥ ث على اتصال واحد
//  - أثناء التشغيل: اتصال واحد بالكاد أسرع من الفيلم نفسه = الصوت يقطع
// الحل: نقسم الملف قطع صغيرة ونحملها بعدة اتصالات مع بعض، ونحمل آخر الملف (الفهرس) من أول لحظة،
// وصفحة الفيلم تجهزه قبل ما تضغط تشغيل (prewarm). النتيجة بالاختبار: ٣٫٢ ث بدل ٩٫٩ (وأقل مع التجهيز المسبق)
final class ParallelStream: @unchecked Sendable {
    nonisolated(unsafe) static var chunk = 512 * 1024          // نص ميقا لكل قطعة
    static let ahead = 8                   // كم قطعة نحمل مقدما من مكان القراءة
    static let tailChunks = 10             // آخر ٥ ميقا (فهرس MP4 / MKV) من أول لحظة
    // أقصى اتصالات مع بعض: ٤ (٨ اشتغلت بالاختبار بس بعد كذا تجربة ورا بعض السيرفر صار يرد 401 مؤقتا — حماية من الضغط)
    nonisolated(unsafe) static var maxParallel = 4
    static let keep = 160                  // أقصى قطع بالذاكرة (~٨٠ ميقا)

    /// تتبع (اختبار السرعة فقط): كل طلب قطعة متى بدأ ومتى خلص
    nonisolated(unsafe) static var trace: ((String) -> Void)?

    let url: URL
    private(set) var size: Int64 = -1
    private var pos: Int64 = 0
    private var chunks: [Int64: Data] = [:]
    private var order: [Int64] = []
    private var inflight: [Int64: URLSessionDataTask] = [:]
    private var failures: [Int64: Int] = [:]
    private var wanted: [Int64] = []
    private var cancelled = false
    private var openState = 0              // 0 ما بدأ، 1 يفتح، 2 تمام، 3 فشل
    private var finalURL: URL?
    private let cond = NSCondition()
    private let session: URLSession
    private let ua = "IPTVSmartersPro"
    private let created = Date()

    init(url: URL) {
        self.url = url
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = Self.maxParallel
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        session = URLSession(configuration: c)
    }

    // MARK: التجهيز المسبق (صفحة الفيلم/الحلقة): نعرف الحجم ونحمل أول الملف وآخره قبل ما تضغط تشغيل

    private static let lock = NSLock()
    nonisolated(unsafe) private static var warm: ParallelStream?

    static func prewarm(_ u: URL) {
        guard !u.isFileURL else { return }
        lock.lock()
        if let w = warm, w.url == u, Date().timeIntervalSince(w.created) < 300 { lock.unlock(); return }
        let old = warm
        let s = ParallelStream(url: u)
        warm = s
        lock.unlock()
        old?.close()
        DispatchQueue.global(qos: .utility).async { _ = s.open() }
    }

    /// MPV فتح الرابط: لو جهزناه نستخدم نفس المحمل (قطعه جاهزة)
    static func take(_ u: URL) -> ParallelStream {
        lock.lock(); defer { lock.unlock() }
        if let w = warm, w.url == u, Date().timeIntervalSince(w.created) < 300 {
            warm = nil
            return w
        }
        return ParallelStream(url: u)
    }

    // MARK: الفتح

    /// طلب صغير: نعرف حجم الملف والرابط النهائي (السيرفر يحول لسيرفر ثاني — نستخدمه مباشرة = أسرع بكل طلب)،
    /// وبعدها على طول: أول الملف + آخره مع بعض. false = السيرفر ما يدعم التحميل بأجزاء
    func open() -> Bool {
        cond.lock()
        if openState == 0 {
            openState = 1
            cond.unlock()
            var q = URLRequest(url: url)
            q.setValue(ua, forHTTPHeaderField: "User-Agent")
            q.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            let sem = DispatchSemaphore(value: 0)
            let box = Box()
            session.dataTask(with: q) { _, res, _ in
                defer { sem.signal() }
                guard let h = res as? HTTPURLResponse, h.statusCode == 206,
                      let cr = h.value(forHTTPHeaderField: "Content-Range"),
                      let t = cr.split(separator: "/").last.flatMap({ Int64($0) }), t > 0 else { return }
                box.total = t; box.final = h.url
            }.resume()
            sem.wait()
            let total = box.total, final = box.final
            Self.trace?("open size=\(box.total) final=\(box.final?.host ?? "-")")
            cond.lock()
            if total > 0 {
                size = total; finalURL = final; openState = 2
                let last = (size - 1) / Int64(Self.chunk)
                // أول قطعتين، وآخر الملف (الفهرس) — كلهم مع بعض
                let tailStart = max(2, last - Int64(Self.tailChunks) + 1)
                wanted = [0, 1] + (tailStart <= last ? Array((tailStart...last).reversed()) : [])
                pump()
            } else { openState = 3 }
            cond.broadcast()
        }
        while openState == 1 { cond.wait() }
        let ok = openState == 2
        cancelled = false
        if ok { pump() }
        cond.unlock()
        return ok
    }

    // MARK: القراءة (تنادى من خيط MPV — تنتظر لين توصل القطعة)

    func read(_ buf: UnsafeMutablePointer<CChar>, _ n: Int) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        guard size > 0 else { return -1 }
        if pos >= size { return 0 }
        let idx = pos / Int64(Self.chunk)
        pump()
        if chunks[idx] == nil { Self.trace?("read WAIT chunk \(idx) (pos \(pos))") }
        while chunks[idx] == nil && !cancelled {
            if (failures[idx] ?? 0) >= 4 { return -1 }
            if inflight[idx] == nil {
                // القطعة المطلوبة الحين أهم من أي تحميل مقدم: لو الاتصالات كلها مشغولة نلغي الأبعد
                if inflight.count >= Self.maxParallel, let far = inflight.keys.max(by: { abs($0 - idx) < abs($1 - idx) }) {
                    inflight[far]?.cancel(); inflight[far] = nil
                }
                fetch(idx)
            }
            cond.wait(until: Date().addingTimeInterval(0.5))
        }
        guard !cancelled, let d = chunks[idx] else { return -1 }
        let off = Int(pos - idx * Int64(Self.chunk))
        let len = min(n, d.count - off)
        guard len > 0 else { return 0 }
        d.withUnsafeBytes { raw in
            buf.withMemoryRebound(to: UInt8.self, capacity: len) { dst in
                dst.update(from: raw.baseAddress!.assumingMemoryBound(to: UInt8.self) + off, count: len)
            }
        }
        pos += Int64(len)
        touch(idx)
        return Int64(len)
    }

    func seek(_ to: Int64) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        Self.trace?("seek \(to) (chunk \(to / Int64(Self.chunk)))")
        guard to >= 0, size < 0 || to <= size else { return -1 }
        pos = to
        pump()
        return to
    }

    func cancel() {
        cond.lock()
        cancelled = true
        inflight.values.forEach { $0.cancel() }
        inflight.removeAll()
        cond.broadcast()
        cond.unlock()
    }

    func close() {
        cancel()
        session.invalidateAndCancel()
    }

    // MARK: التحميل

    /// يعبي الاتصالات الفاضية: أول شي القطع من مكان القراءة لقدام، بعدها المطلوب مقدما (أول/آخر الملف)
    private func pump() {
        guard !cancelled, size > 0 else { return }
        let last = (size - 1) / Int64(Self.chunk)
        let cur = min(pos / Int64(Self.chunk), last)
        wanted.removeAll { chunks[$0] != nil }
        let near = Array(cur...min(last, cur + Int64(Self.ahead)))
        for i in near + wanted where inflight.count < Self.maxParallel {
            if chunks[i] == nil && inflight[i] == nil && (failures[i] ?? 0) < 4 { fetch(i) }
        }
    }

    private func fetch(_ idx: Int64) {
        guard !cancelled, size > 0 else { return }
        let a = idx * Int64(Self.chunk)
        let b = min(a + Int64(Self.chunk), size) - 1
        guard b >= a else { return }
        var q = URLRequest(url: finalURL ?? url)
        q.setValue(ua, forHTTPHeaderField: "User-Agent")
        q.setValue("bytes=\(a)-\(b)", forHTTPHeaderField: "Range")
        let box = Box()
        let t = session.dataTask(with: q) { [weak self] data, res, err in
            guard let self else { return }
            self.cond.lock()
            if self.inflight[idx] === box.task { self.inflight[idx] = nil }
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            Self.trace?("fetch \(idx) done code=\(code) bytes=\(data?.count ?? 0)\(err.map { " err=\($0.localizedDescription)" } ?? "")")
            if let data, code == 206, data.count == Int(b - a + 1) {
                self.store(idx, data)
                self.failures[idx] = nil
            } else if (err as? URLError)?.code != .cancelled {
                self.failures[idx, default: 0] += 1
                // الرابط النهائي انتهت صلاحيته؟ نرجع للرابط الأصلي (يحولنا من جديد)
                if self.failures[idx, default: 0] >= 2 { self.finalURL = nil }
            }
            self.pump()
            self.cond.broadcast()
            self.cond.unlock()
        }
        box.task = t
        inflight[idx] = t
        Self.trace?("fetch \(idx) start (inflight \(inflight.count))")
        t.resume()
    }

    private func store(_ idx: Int64, _ d: Data) {
        chunks[idx] = d
        touch(idx)
        // الذاكرة: نشيل الأقدم (ما عدا القريب من مكان القراءة)
        let cur = pos / Int64(Self.chunk)
        var tries = order.count
        while order.count > Self.keep, tries > 0, let old = order.first {
            tries -= 1
            order.removeFirst()
            if abs(old - cur) > Int64(Self.ahead) { chunks[old] = nil } else { order.append(old) }
        }
    }

    private func touch(_ idx: Int64) {
        if let i = order.lastIndex(of: idx) { order.remove(at: i) }
        order.append(idx)
    }
}

private final class Box: @unchecked Sendable {
    var total: Int64 = -1
    var final: URL?
    var task: URLSessionDataTask?
}

#if canImport(Libmpv)
// MARK: ربطه بـ MPV (بروتوكول urrox://)

enum MPVStreamProtocol {
    static let scheme = "urrox"
    /// الرابط اللي نعطيه MPV: urrox:// + الرابط الأصلي (مشفّر عشان ما يتخربط)
    static func wrap(_ u: URL) -> String {
        scheme + "://" + (u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? u.absoluteString)
    }
    static func register(_ m: OpaquePointer) {
        _ = mpv_stream_cb_add_ro(m, scheme, nil, mpvStreamOpen)
    }
}

private func mpvStreamOpen(_ ud: UnsafeMutableRawPointer?, _ uri: UnsafeMutablePointer<CChar>?, _ info: UnsafeMutablePointer<mpv_stream_cb_info>?) -> Int32 {
    guard let uri, let info else { return MPV_ERROR_LOADING_FAILED.rawValue }
    let s = String(cString: uri)
    let raw = String(s.dropFirst(MPVStreamProtocol.scheme.count + 3)).removingPercentEncoding ?? ""
    guard let u = URL(string: raw) else { return MPV_ERROR_LOADING_FAILED.rawValue }
    let st = ParallelStream.take(u)
    guard st.open() else { st.close(); return MPV_ERROR_LOADING_FAILED.rawValue }
    info.pointee.cookie = Unmanaged.passRetained(st).toOpaque()
    info.pointee.read_fn = { c, buf, n in
        guard let c, let buf else { return -1 }
        return Unmanaged<ParallelStream>.fromOpaque(c).takeUnretainedValue().read(buf, Int(min(n, UInt64(Int32.max))))
    }
    info.pointee.seek_fn = { c, off in
        guard let c else { return Int64(MPV_ERROR_GENERIC.rawValue) }
        let r = Unmanaged<ParallelStream>.fromOpaque(c).takeUnretainedValue().seek(off)
        return r < 0 ? Int64(MPV_ERROR_GENERIC.rawValue) : r
    }
    info.pointee.size_fn = { c in
        guard let c else { return Int64(MPV_ERROR_UNSUPPORTED.rawValue) }
        return Unmanaged<ParallelStream>.fromOpaque(c).takeUnretainedValue().size
    }
    info.pointee.cancel_fn = { c in
        guard let c else { return }
        Unmanaged<ParallelStream>.fromOpaque(c).takeUnretainedValue().cancel()
    }
    info.pointee.close_fn = { c in
        guard let c else { return }
        let st = Unmanaged<ParallelStream>.fromOpaque(c)
        st.takeUnretainedValue().close()
        st.release()
    }
    return 0
}
#endif
