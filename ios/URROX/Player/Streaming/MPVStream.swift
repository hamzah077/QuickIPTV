import Foundation
#if canImport(Libmpv)
import Libmpv
#endif

// تحميل متوازي للأفلام والحلقات (يشتغل داخل MPV كـ «urrox://…»)
//
// اللي بيّنه الاختبار على سيرفرك (خط زمني لكل طلب):
//  - السيرفر يحدّ كل اتصال بـ ~650 كيلوبايت/ث، وكل طلب جديد ياخذ ~٠٫٣–١ ث قبل أول بايت (أول طلب فيه تحويل لسيرفر ثاني)
//  - فهرس الفيلم (MP4: moov ~٤٫٦ ميقا) بآخر الملف — لازم ينقرا كامل قبل أول صورة
// الترتيب:
//  1) طلبين مع بعض من أول لحظة: أول الملف + آخر بايت (يعطينا الحجم) — بدون ما ننتظر واحد عشان الثاني
//  2) أول ما نعرف الحجم: آخر الملف (الفهرس) بـ ٨ اتصالات مع بعض — قبل أي شي ثاني
//  3) بعدها: من مكان القراءة لقدام (٤ اتصالات بعد ما يبدأ)
//  4) أول الملف وآخره ينحفظون بالجهاز: تكمل نفس الفيلم/الحلقة = يفتح بدون انتظار الشبكة
//  5) الرابط النهائي (بعد التحويل) ينحفظ: الطلبات الجاية تروح له مباشرة
final class ParallelStream: @unchecked Sendable {
    nonisolated(unsafe) static var chunk = 1024 * 1024            // ١ ميقا لكل قطعة (أول قطعة أسرع، والطلبات قليلة على السيرفر)
    static let ahead = 4                                        // كم قطعة نحمل مقدما من مكان القراءة (~٦ ميقا)
    static let tailBytes: Int64 = 5 * 1024 * 1024               // آخر ٥ ميقا من أول لحظة (فهرس MP4 / MKV)
    /// اتصالات مع بعض: ٨ وقت الفتح (الفهرس)، و٤ بعد ما يبدأ التشغيل (ما نضغط السيرفر — يرد 401 لو زاد)
    nonisolated(unsafe) static var maxParallel = 1       // سيرفرات IPTV تسمح باتصال واحد بس
    nonisolated(unsafe) static var steadyParallel = 1
    static let keep = 24                                        // أقصى قطع بالذاكرة (~٢٨ ميقا — MPV نفسه يحفظ اللي قراه)

    /// تتبع (اختبار السرعة فقط): كل طلب قطعة متى بدأ ومتى خلص
    nonisolated(unsafe) static var trace: ((String) -> Void)?

    let url: URL
    private(set) var size: Int64 = -1
    private var pos: Int64 = 0
    private var chunks: [Int64: Data] = [:]
    private var order: [Int64] = []
    private var inflight: [Int64: URLSessionDataTask] = [:]
    private var failures: [Int64: Int] = [:]
    /// مطلوب قبل أي شي (آخر الملف + أوله) — يطلع من القائمة أول ما يوصل
    private var wanted: [Int64] = []
    private var cancelled = false
    private var openState = 0              // 0 ما بدأ، 1 يفتح، 2 تمام، 3 فشل
    private var finalURL: URL?
    private var reads = 0
    /// كم قرا MPV من آخر قفزة: التحميل المقدم يبدأ بس لما يقرا متتابع (وقت الفتح يقرا شوي ويقفز = لا تحمل اللي حوله)
    private var sinceSeek: Int64 = 0
    /// طلب أول الملف (مع طلب الحجم) لسا ما رجع — ما نطلب القطعة صفر مرة ثانية
    private var headPending = false
    private let cond = NSCondition()
    private let session: URLSession
    private let ua = "IPTVSmartersPro"
    private let created = Date()

    init(url: URL) {
        self.url = url
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = Self.maxParallel + 2
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        session = URLSession(configuration: c)
        finalURL = Self.knownFinal(url)
    }

    // MARK: الرابط النهائي (السيرفر يحول كل طلب لسيرفر ثاني — نحفظ وين حولنا ونروح له مباشرة)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var finals: [URL: (URL, Date)] = [:]
    private static func knownFinal(_ u: URL) -> URL? {
        lock.lock(); defer { lock.unlock() }
        guard let (f, d) = finals[u], Date().timeIntervalSince(d) < 600 else { return nil }
        return f
    }
    private static func setFinal(_ u: URL, _ f: URL?) {
        lock.lock(); defer { lock.unlock() }
        if let f, f != u { finals[u] = (f, Date()) } else { finals[u] = nil }
    }

    // MARK: التجهيز المسبق (صفحة الفيلم/الحلقة): نعرف الحجم ونحمل أول الملف وآخره قبل ما تضغط تشغيل

    nonisolated(unsafe) private static var warm: ParallelStream?

    static func prewarm(_ u: URL) {
        return          // موقوف: ما نرسل أي طلب للسيرفر قبل ما تضغط تشغيل (كان يصير ~٢٥ طلب لكل صفحة تنفتح)
        guard !u.isFileURL else { return }
        lock.lock()
        if let w = warm, w.url == u, Date().timeIntervalSince(w.created) < 300 { lock.unlock(); return }
        lock.unlock()
        let s = ParallelStream(url: u)          // (برا القفل: الإنشاء نفسه يقرا الرابط النهائي المحفوظ بنفس القفل)
        lock.lock()
        let old = warm
        warm = s
        lock.unlock()
        old?.close()
        DispatchQueue.global(qos: .utility).async { _ = s.open() }
    }

    /// MPV فتح الرابط: لو جهزناه نستخدم نفس المحمل (قطعه جاهزة)
    static func take(_ u: URL) -> ParallelStream {
        lock.lock()
        if let w = warm, w.url == u, Date().timeIntervalSince(w.created) < 300 {
            warm = nil
            lock.unlock()
            return w
        }
        lock.unlock()
        return ParallelStream(url: u)
    }

    // MARK: الفتح

    private var lastIdx: Int64 { size > 0 ? (size - 1) / Int64(Self.chunk) : 0 }

    /// يرجع أول ما نعرف حجم الملف (MPV يكمل يطلب، والقطع توصل وراه). false = السيرفر ما يدعم التحميل بأجزاء
    func open() -> Bool {
        cond.lock()
        if openState == 0 {
            openState = 1
            if loadDisk() {
                // فتحته قبل؟ أول الملف وآخره محفوظين بالجهاز = يبدأ بدون انتظار الشبكة
                openState = 2
                Self.trace?("open from disk size=\(size) chunks=\(chunks.count)")
            } else {
                headPending = true
                cond.unlock()
                probe()
                cond.lock()
            }
            cond.broadcast()
        }
        while openState == 1 && !cancelled { cond.wait(until: Date().addingTimeInterval(0.5)) }
        let ok = openState == 2
        burstUntil = Date().addingTimeInterval(4)
        cancelled = false
        if ok { pump() }
        cond.unlock()
        return ok
    }

    /// طلبين مع بعض: أول قطعة (بياناتها نحتاجها على طول) + آخر بايت (رده أسرع = نعرف الحجم بدري)
    private func probe() {
        let first = Box()        // (المنادي ماسك القفل أو حاط headPending قبل)
        for (label, range) in [("head", "bytes=0-\(Self.chunk - 1)")] {   // طلب واحد بس (الحجم يجي من Content-Range)
            var q = URLRequest(url: finalURL ?? url)
            q.setValue(ua, forHTTPHeaderField: "User-Agent")
            q.setValue(range, forHTTPHeaderField: "Range")
            session.dataTask(with: q) { [weak self] data, res, err in
                guard let self else { return }
                let h = res as? HTTPURLResponse
                let total: Int64 = Self.totalSize(h)
                Self.trace?("probe \(label) code=\(h?.statusCode ?? 0) size=\(total)\(err.map { " err=\($0.localizedDescription)" } ?? "")")
                self.cond.lock()
                defer { self.cond.broadcast(); self.cond.unlock() }
                if h?.statusCode == 206, total > 0 {
                    if self.size < 0 {
                        self.size = total
                        if let f = h?.url { self.finalURL = f; Self.setFinal(self.url, f) }
                        self.openState = 2
                        // الفهرس: لو بأول الملف ما نحمل آخره أبداً. لو بآخره نحمل منه بس (مو ٥ ميقا ثابتة)
                        let last: Int64 = self.lastIdx
                        var ts: Int64? = max(0, total - Self.tailBytes)
                        if let data { ts = Self.tailPlan(head: data, total: total) }
                        self.tailFrom = ts.map { max(1, $0 / Int64(Self.chunk)) } ?? .max
                        var w: [Int64] = []
                        if self.tailFrom <= last { w.append(contentsOf: (self.tailFrom...last).reversed()) }
                        for i: Int64 in 0...1 where i <= last { w.append(i) }
                        self.wanted = w
                        Self.trace?("size known: tailFrom=\(self.tailFrom) last=\(self.lastIdx)")
                        self.pump()
                    }
                    if label == "head" {
                        self.headPending = false
                        if let data, data.count == min(Self.chunk, Int(total)) { self.store(0, data) }
                        self.pump()
                    }
                } else {
                    if label == "head" { self.headPending = false; self.pump() }
                    // الطلبين فشلوا: الرابط النهائي المحفوظ انتهى؟ نعيد على الرابط الأصلي، غير كذا السيرفر ما يدعم الأجزاء
                    first.fails += 1
                    if first.fails >= 1 && self.size < 0 {
                        if self.finalURL != nil {
                            self.finalURL = nil
                            Self.setFinal(self.url, nil)
                            self.headPending = true
                            self.probe()
                        } else {
                            self.openState = 3
                        }
                    }
                }
            }.resume()
        }
    }

    /// الحجم الكامل من Content-Range ("bytes 0-1/12345")
    private static func totalSize(_ h: HTTPURLResponse?) -> Int64 {
        guard let cr = h?.value(forHTTPHeaderField: "Content-Range"), let slash = cr.lastIndex(of: "/") else { return -1 }
        return Int64(cr[cr.index(after: slash)...]) ?? -1
    }

    // MARK: القراءة (تنادى من خيط MPV — تنتظر لين توصل القطعة)

    func read(_ buf: UnsafeMutablePointer<CChar>, _ n: Int) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        guard size > 0 else { return -1 }
        if pos >= size { return 0 }
        reads += 1
        let idx = pos / Int64(Self.chunk)
        pump()
        if chunks[idx] == nil { Self.trace?("read WAIT chunk \(idx) (pos \(pos))") }
        waiting = chunks[idx] == nil
        defer { waiting = false }
        while chunks[idx] == nil && !cancelled {
            if (failures[idx] ?? 0) >= 4 { return -1 }
            if inflight[idx] == nil && !(idx == 0 && headPending) {
                // القطعة المطلوبة الحين أهم من أي تحميل مقدم: لو الاتصالات كلها مشغولة نلغي الأبعد
                let others: [Int64] = inflight.keys.filter { !wanted.contains($0) }
                if inflight.count >= limit, let far = others.max(by: { abs($0 - idx) < abs($1 - idx) }) {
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
        sinceSeek += Int64(len)
        touch(idx)
        return Int64(len)
    }

    func seek(_ to: Int64) -> Int64 {
        cond.lock(); defer { cond.unlock() }
        Self.trace?("seek \(to) (chunk \(to / Int64(Self.chunk)))")
        guard to >= 0, size < 0 || to <= size else { return -1 }
        // قفزة بعيدة (تكمل من نص الفيلم/تقدم): دفعة اتصالات لين يتعبى البفر
        if abs(to - pos) > Int64(Self.ahead * Self.chunk) { burstUntil = Date().addingTimeInterval(4) }
        if to != pos { sinceSeek = 0 }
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
        saveDisk()
        session.invalidateAndCancel()
    }

    // MARK: التحميل

    /// وقت الفتح (لين يوصل الفهرس) ٨ اتصالات، بعدها ٤
    /// ٨ اتصالات: وقت الفتح (لين يوصل الفهرس)، أو MPV ينتظر قطعة، أو أول ٤ ثواني بعد الفتح/القفز. غير كذا ٤
    private var burstUntil = Date.distantPast
    private var waiting = false
    private var limit: Int { (!wanted.isEmpty || waiting || Date() < burstUntil) ? Self.maxParallel : Self.steadyParallel }

    /// يعبي الاتصالات الفاضية بالترتيب: القطعة اللي MPV يقراها الحين، بعدها المطلوب للفتح (الفهرس)، بعدها اللي قدام القراءة
    private func pump() {
        guard !cancelled, size > 0 else { return }
        let cur = min(pos / Int64(Self.chunk), lastIdx)
        wanted.removeAll { chunks[$0] != nil }
        // قبل ما يقرا MPV شي: ما فيه داعي نحمل من نص الملف — الفهرس أول
        var todo: [Int64] = [cur]
        todo.append(contentsOf: wanted)
        // قدام القراءة: بعد ما يقرا متتابع شوي (٦٤ كيلو) — وقت الفتح يقرا رؤوس صغيرة ويقفز
        if reads > 0 && sinceSeek >= 64 * 1024 { todo.append(contentsOf: cur...min(lastIdx, cur + Int64(Self.ahead))) }
        for i in todo where inflight.count < limit {
            if i == 0 && headPending { continue }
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
                if self.failures[idx, default: 0] >= 2 { self.finalURL = nil; Self.setFinal(self.url, nil) }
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
        // الذاكرة: نشيل الأقدم (ما عدا القريب من مكان القراءة، وأول الملف وآخره — ينحفظون بالجهاز)
        let cur = pos / Int64(Self.chunk)
        var tries = order.count
        while order.count > Self.keep, tries > 0, let old = order.first {
            tries -= 1
            order.removeFirst()
            if abs(old - cur) > Int64(Self.ahead) && !isEdge(old) { chunks[old] = nil } else { order.append(old) }
        }
    }

    private func touch(_ idx: Int64) {
        if let i = order.lastIndex(of: idx) { order.remove(at: i) }
        order.append(idx)
    }

    // MARK: الحفظ بالجهاز (أول الملف + آخره) — تكمل نفس الفيلم/الحلقة = يفتح على طول

    /// أول قطعة من آخر الملف نحتاجها (Int64.max = ما نحتاج آخر الملف — الفهرس بأوله)
    private var tailFrom: Int64 = .max
    private func isEdge(_ i: Int64) -> Bool { i <= 2 || (size > 0 && i >= tailFrom) }

    /// يقرا صناديق MP4 من أول الملف: وين الفهرس (moov)؟ nil = بأول الملف أو الملف مو MP4 (ما نحتاج آخره)، وإلا وين يبدأ بالبايت.
    /// ما قدر يعرف (الرأس أطول من اللي نزل) = آخر ٥ ميقا زي قبل
    static func tailPlan(head: Data, total: Int64) -> Int64? {
        let b = [UInt8](head)
        func u32(_ o: Int) -> Int64 { var v: Int64 = 0; for k in 0..<4 { v = (v << 8) + Int64(b[o + k]) }; return v }
        func type(_ o: Int) -> String { String(decoding: b[(o+4)..<(o+8)], as: UTF8.self) }
        guard b.count >= 16, type(0) == "ftyp" else { return nil }        // مو MP4 (مثل MKV): يشتغل بدون آخره
        var off = 0
        while off + 8 <= b.count {
            var sz = u32(off)
            if sz == 1 { guard off + 16 <= b.count else { break }; sz = (u32(off + 8) << 32) + u32(off + 12) }
            else if sz == 0 { sz = total - Int64(off) }
            let t = type(off)
            if t == "moov" { return nil }
            if t == "mdat" { let end = Int64(off) + sz; return end < total ? end : nil }
            guard sz >= 8 else { break }
            off += Int(sz)
        }
        return max(0, total - tailBytes)
    }

    private static let diskDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("urrox-stream", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let maxDiskFiles = 20             // ~٢٠ فيلم/حلقة (~١٢٠ ميقا)

    private var diskFile: URL {
        // الاسم من الرابط بدون اسم المستخدم/كلمة السر (آخر جزئين: رقم الفيلم والصيغة)
        let key = url.pathComponents.suffix(1).joined() + "-" + String(url.absoluteString.hashValueStable, radix: 36)
        return Self.diskDir.appendingPathComponent(key + ".cache")
    }

    /// صيغة الملف: ["URX2"][الحجم 8][عدد القطع 4][حجم القطعة 4][وقت الرابط النهائي 8][طوله 4 + نصه]
    /// [لكل قطعة: رقمها 8 + طولها 4 + بياناتها]
    private static let magic = Data("URX2".utf8)
    private func loadDisk() -> Bool {
        guard let d = try? Data(contentsOf: diskFile, options: .mappedIfSafe), d.count > 24, d.prefix(4) == Self.magic else { return false }
        var o = 4
        func int<T: FixedWidthInteger>(_: T.Type) -> T? {
            guard o + MemoryLayout<T>.size <= d.count else { return nil }
            let v = d.subdata(in: o..<(o + MemoryLayout<T>.size)).withUnsafeBytes { $0.loadUnaligned(as: T.self) }
            o += MemoryLayout<T>.size
            return T(littleEndian: v)
        }
        guard let total = int(Int64.self), total > 0, let n = int(UInt32.self), let csz = int(UInt32.self), Int(csz) == Self.chunk,
              let ft = int(UInt64.self), let fl = int(UInt32.self), o + Int(fl) <= d.count else { return false }
        // الرابط النهائي (بعد التحويل) لو عمره أقل من ساعة: الطلبات تروح له مباشرة (لو انتهى نرجع للأصلي لحالنا)
        let fs = String(decoding: d.subdata(in: o..<(o + Int(fl))), as: UTF8.self)
        o += Int(fl)
        if finalURL == nil, !fs.isEmpty, Date().timeIntervalSince1970 - Double(ft) < 3600, let f = URL(string: fs) {
            finalURL = f
            Self.setFinal(url, f)
        }
        var got: [Int64: Data] = [:]
        for _ in 0..<n {
            guard let i = int(Int64.self), let len = int(UInt32.self), o + Int(len) <= d.count else { return false }
            got[i] = d.subdata(in: o..<(o + Int(len)))
            o += Int(len)
        }
        guard got[0] != nil else { return false }
        size = total
        tailFrom = got.keys.filter { $0 > 2 }.min() ?? .max
        for (i, c) in got { chunks[i] = c; touch(i) }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: diskFile.path)
        return true
    }

    private func saveDisk() {
        cond.lock()
        let total = size
        let edge = chunks.filter { isEdge($0.key) }
        let fin = finalURL
        cond.unlock()
        guard total > 0, edge[0] != nil, edge.count >= 2 else { return }
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(Self.magic)
        put(total); put(UInt32(edge.count)); put(UInt32(Self.chunk))
        let fs = Data((fin?.absoluteString ?? "").utf8)
        put(UInt64(Date().timeIntervalSince1970)); put(UInt32(fs.count)); d.append(fs)
        for (i, c) in edge.sorted(by: { $0.key < $1.key }) { put(i); put(UInt32(c.count)); d.append(c) }
        let file = diskFile
        DispatchQueue.global(qos: .utility).async {
            try? d.write(to: file, options: .atomic)
            // نخلي آخر ٢٠ بس
            let fm = FileManager.default
            let all = (try? fm.contentsOfDirectory(at: Self.diskDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            guard all.count > Self.maxDiskFiles else { return }
            let sorted = all.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
            sorted.prefix(all.count - Self.maxDiskFiles).forEach { try? fm.removeItem(at: $0) }
        }
    }
}

private final class Box: @unchecked Sendable {
    var task: URLSessionDataTask?
    var fails = 0
}

private extension String {
    /// رقم ثابت من النص (hashValue يتغير مع كل تشغيل للتطبيق)
    var hashValueStable: UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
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
