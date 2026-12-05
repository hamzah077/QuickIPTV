import Foundation
#if canImport(Libmpv)
import Libmpv
#endif

// تحميل متوازي للأفلام والحلقات (يشتغل داخل MPV كـ «urrox://…»)
//
// السبب (اختبار حقيقي على سيرفرك): السيرفر يحدّ كل اتصال بـ ~650 كيلوبايت/ث، وفهرس الفيلم (moov ~٤٫٦ ميقا)
// موجود بآخر الملف — أي مشغل لازم يقراه قبل أول صورة = ٧ ثواني على اتصال واحد. ٨ اتصالات مع بعض = ١٫٣ ث.
// وكمان أثناء التشغيل: اتصال واحد بالكاد أسرع من الفيلم نفسه = الصوت يقطع. هنا نقسم الملف قطع صغيرة
// ونحملها بعدة اتصالات مع بعض، ونحمل اللي بعدها مقدما.
final class ParallelStream: @unchecked Sendable {
    static let chunk = 512 * 1024          // نص ميقا لكل قطعة
    static let ahead = 12                  // كم قطعة نحمل مقدما
    static let maxParallel = 8             // أقصى اتصالات مع بعض
    static let keep = 160                  // أقصى قطع بالذاكرة (~٨٠ ميقا)

    let url: URL
    private(set) var size: Int64 = -1
    private var pos: Int64 = 0
    private var chunks: [Int64: Data] = [:]
    private var order: [Int64] = []
    private var inflight: [Int64: URLSessionDataTask] = [:]
    private var failures: [Int64: Int] = [:]
    private var cancelled = false
    private let cond = NSCondition()
    private let session: URLSession
    private let ua = "IPTVSmartersPro"

    init(url: URL) {
        self.url = url
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = Self.maxParallel
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        session = URLSession(configuration: c)
    }

    /// أول طلب: نعرف حجم الملف والرابط النهائي (السيرفر يحول لسيرفر ثاني — نستخدمه مباشرة بعدين = بدون تحويل كل مرة)
    /// ونحتفظ بأول قطعة (نفس الطلب). false = السيرفر ما يدعم التحميل بأجزاء
    private var finalURL: URL?
    func open() -> Bool {
        var q = URLRequest(url: url)
        q.setValue(ua, forHTTPHeaderField: "User-Agent")
        q.setValue("bytes=0-\(Self.chunk - 1)", forHTTPHeaderField: "Range")
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        session.dataTask(with: q) { [self] data, res, _ in
            defer { sem.signal() }
            guard let h = res as? HTTPURLResponse, h.statusCode == 206, let data,
                  let cr = h.value(forHTTPHeaderField: "Content-Range"),
                  let total = cr.split(separator: "/").last.flatMap({ Int64($0) }), total > 0 else { return }
            cond.lock()
            size = total
            finalURL = h.url
            store(0, data)
            cond.unlock()
            ok = true
        }.resume()
        sem.wait()
        return ok
    }

    // MARK: القراءة (تنادى من خيط MPV — تنتظر لين توصل القطعة)

    func read(_ buf: UnsafeMutablePointer<CChar>, _ n: Int) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        guard size > 0 else { return -1 }
        if pos >= size { return 0 }
        let idx = pos / Int64(Self.chunk)
        schedule(from: idx)
        while chunks[idx] == nil && !cancelled {
            if (failures[idx] ?? 0) >= 4 { return -1 }
            if inflight[idx] == nil { fetch(idx) }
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
        guard to >= 0, size < 0 || to <= size else { return -1 }
        pos = to
        // القفز لمكان جديد: نلغي التحميل المقدم البعيد عن المكان الجديد (يفضى المجال للمهم)
        let idx = to / Int64(Self.chunk)
        for (k, t) in inflight where k < idx || k > idx + Int64(Self.ahead) { t.cancel(); inflight[k] = nil }
        schedule(from: idx)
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

    /// القطعة المطلوبة + اللي بعدها مقدما (لين أقصى عدد اتصالات)
    private func schedule(from idx: Int64) {
        let last = size > 0 ? (size - 1) / Int64(Self.chunk) : idx
        var i = idx
        while i <= min(last, idx + Int64(Self.ahead)) && inflight.count < Self.maxParallel {
            if chunks[i] == nil && inflight[i] == nil && (failures[i] ?? 0) < 4 { fetch(i) }
            i += 1
        }
    }

    private func fetch(_ idx: Int64) {
        guard !cancelled else { return }
        let a = idx * Int64(Self.chunk)
        let b = min(a + Int64(Self.chunk), size) - 1
        guard b >= a else { return }
        var q = URLRequest(url: finalURL ?? url)
        q.setValue(ua, forHTTPHeaderField: "User-Agent")
        q.setValue("bytes=\(a)-\(b)", forHTTPHeaderField: "Range")
        let t = session.dataTask(with: q) { [weak self] data, res, err in
            guard let self else { return }
            self.cond.lock()
            self.inflight[idx] = nil
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            if let data, code == 206, data.count == Int(b - a + 1) {
                self.store(idx, data)
                self.failures[idx] = nil
            } else if (err as? URLError)?.code != .cancelled {
                self.failures[idx, default: 0] += 1
                // الرابط النهائي انتهت صلاحيته؟ نرجع للرابط الأصلي (يحولنا من جديد)
                if self.failures[idx, default: 0] >= 2 { self.finalURL = nil }
            }
            // نكمل التحميل المقدم من مكان القراءة الحالي
            if !self.cancelled { self.schedule(from: self.pos / Int64(Self.chunk)) }
            self.cond.broadcast()
            self.cond.unlock()
        }
        inflight[idx] = t
        t.resume()
    }

    private func store(_ idx: Int64, _ d: Data) {
        chunks[idx] = d
        touch(idx)
        // الذاكرة: نشيل الأقدم (ما عدا القريب من مكان القراءة)
        while order.count > Self.keep, let old = order.first {
            order.removeFirst()
            let cur = pos / Int64(Self.chunk)
            if abs(old - cur) > Int64(Self.ahead) { chunks[old] = nil } else { order.append(old) ; break }
        }
    }

    private func touch(_ idx: Int64) {
        if let i = order.lastIndex(of: idx) { order.remove(at: i) }
        order.append(idx)
    }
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
    let st = ParallelStream(url: u)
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
