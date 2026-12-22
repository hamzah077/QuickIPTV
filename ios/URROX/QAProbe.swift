#if DEBUG
import SwiftUI

/// مجس الاختبار الآلي (نسخة Debug ومع ‎-qaProbe فقط — ما يدخل نسخة الناس):
/// يكتب حالة المشغل والسجل والذاكرة وتعليقات الواجهة في /tmp/qa_app.json عشان الاختبارات تتأكد من الشي الفعلي مو من الشكل.
@MainActor enum QAProbe {
    static var on: Bool { ProcessInfo.processInfo.arguments.contains("-qaProbe") }
    private static var timer: Timer?
    private static let link = Link()
    /// بداية العملية نفسها (من النظام) — مو أول سطر بالكود
    static let born: Date = {
        var k = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &k, &n, nil, 0) == 0 else { return Date() }
        let t = k.kp_proc.p_starttime; return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6)
    }()

    /// وقت المعالج على الخيط الرئيسي لكل لفة (مو وقت الساعة): يفصل شغل التطبيق عن بطء رسم المحاكي
    private static var cpu0: UInt64 = 0, over8 = 0, over16 = 0, over50 = 0, cpuMax = 0.0, cpuSum = 0.0, turns = 0
    private static var firstFrame = 0.0, libAt = 0.0, libCPU = 0.0, bodies: [String: Int] = [:]
    /// إضافات من ملفات ثانية (النسخة الأصلية ما فيها)
    static var extra: (() -> [String: Any])?
    static func count(_ k: String) { if on { bodies[k, default: 0] += 1 } }
    private static func watchLoop() {
        let act = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let o = CFRunLoopObserverCreateWithHandler(nil, act, true, 2_000_001) { _, a in
            MainActor.assumeIsolated {
                let now = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                if a == .afterWaiting { cpu0 = now; return }
                guard cpu0 > 0 else { return }
                let ms = Double(now - cpu0) / 1e6; cpu0 = 0; turns += 1; cpuSum += ms; cpuMax = max(cpuMax, ms)
                if ms > 8.3 { over8 += 1 }; if ms > 16.7 { over16 += 1 }; if ms > 50 { over50 += 1 }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
    }
    fileprivate static func frame() {
        if firstFrame == 0 { firstFrame = Date().timeIntervalSince(born) }
        if libAt == 0, AppModel.shared.movies.count > 1000 { libAt = Date().timeIntervalSince(born); libCPU = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 }
    }

    /// أطول تعليقات للخيط الرئيسي + فجوات الفريمات (من CADisplayLink)
    private final class Link: NSObject {
        var last: CFTimeInterval = 0, gaps: [Int] = [], worst = 0, total = 0
        var dl: CADisplayLink?
        func start() { dl = CADisplayLink(target: self, selector: #selector(tick(_:))); dl?.add(to: .main, forMode: .common) }
        @objc func tick(_ l: CADisplayLink) {
            let n = CACurrentMediaTime(); defer { last = n }
            MainActor.assumeIsolated { QAProbe.frame() }
            guard last > 0 else { return }
            let ms = Int((n - last) * 1000)
            if ms >= 100 { gaps.append(ms); total += ms; worst = max(worst, ms); if gaps.count > 400 { gaps.removeFirst() } }
        }
    }

    static func start() {
        guard on, timer == nil else { return }
        link.start(); watchLoop()
        // انهيار: نكتب المكدس نص (ما فيه تقارير انهيار على أجهزة البناء)
        NSSetUncaughtExceptionHandler { e in
            try? "EXC \(e.name.rawValue): \(e.reason ?? "")\n\(e.callStackSymbols.prefix(30).joined(separator: "\n"))\n".write(toFile: "/tmp/qa_crash_exc.txt", atomically: true, encoding: .utf8)
        }
        for s in [SIGTRAP, SIGSEGV, SIGABRT, SIGILL, SIGBUS, SIGFPE] {
            signal(s) { sig in
                var f = [UnsafeMutableRawPointer?](repeating: nil, count: 60)
                let n = backtrace(&f, 60), fd = Darwin.open("/tmp/qa_crash.txt", O_WRONLY | O_CREAT | O_APPEND, 0o644)
                var line = Array("SIGNAL \(sig)\n".utf8); _ = Darwin.write(fd, &line, line.count)
                backtrace_symbols_fd(&f, n, fd); Darwin.close(fd); signal(sig, SIG_DFL); raise(sig)
            }
        }
        // ‎-qaLogin "server|user|pass": حساب وهمي للاختبارات اللي ما تختبر شاشة الدخول نفسها
        let a = ProcessInfo.processInfo.arguments
        if a.contains("-qaReset") { for x in AppModel.shared.accounts { AppModel.shared.removeAccount(x) } }          // جهاز نظيف: الاختبار ما يعتمد على اللي قبله
        if let i = a.firstIndex(of: "-qaLogin"), a.indices.contains(i + 1), AppModel.shared.accounts.isEmpty {
            let p = a[i + 1].components(separatedBy: "|")
            if p.count == 3 { Task { try? await AppModel.shared.addAccount({ let h = ServerCodes.resolve(p[0]); return Account(id: "qa-main", name: "QA", server: h.first ?? p[0], username: p[1], password: p[2], alts: h.count > 1 ? Array(h.dropFirst()) : nil) }()) } }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { write() } }
    }

    private static func write() {
        let pc = PlayerController.shared, m = AppModel.shared
        if FileManager.default.fileExists(atPath: "/tmp/qa_reset") { resetStalls(); try? FileManager.default.removeItem(atPath: "/tmp/qa_reset") }
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        var o: [String: Any] = [
            "t": Date().timeIntervalSince1970, "up": Date().timeIntervalSince(born),
            "engine": pc.engine == .mpv ? "mpv" : "av", "key": pc.req?.key ?? "", "playing": pc.isPlaying, "buffering": pc.buffering,
            "pos": pc.position, "dur": pc.duration, "failed": pc.failed ?? "", "full": pc.fullscreen, "mini": pc.mini,
            "subs": pc.subTracks.count, "audio": pc.audioTracks.count, "start": PlayerController.lastStart, "detail": PlayerController.lastDetail,
            "movies": m.movies.count, "channels": m.channels.count, "series": m.seriesList.count, "loading": m.loading, "updating": m.updating,
            "history": m.history.prefix(8).map { ["key": $0.key, "pos": $0.pos, "dur": $0.dur] as [String: Any] }, "hcount": m.history.count,
            "favs": Array(m.favs), "account": m.current?.name ?? "", "err": m.error ?? "",
            "mem": Int(info.phys_footprint / 1_048_576), "worst": link.worst, "stall": link.total, "stalls": link.gaps.count,
            "downloads": Downloads.shared.items.map { ["key": $0.key, "status": $0.status, "got": $0.received] as [String: Any] },
            "tab": String(describing: DetailsNav.currentTab), "dlerr": UserDefaults.standard.string(forKey: "qaDlErr") ?? "",
            "firstFrame": firstFrame, "libAt": libAt, "libCPU": libCPU, "cpu": Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9,
            "over8": over8, "over16": over16, "over50": over50, "cpuMax": cpuMax, "cpuSum": cpuSum, "turns": turns, "bodies": bodies,
            "path": (DetailsNav.shared.paths.values.map(\.count).max() ?? 0)]
        if let x = extra?() { o.merge(x) { $1 } }
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: URL(fileURLWithPath: "/tmp/qa_app.json"), options: .atomic) }
    }
    static func resetStalls() { link.gaps = []; link.worst = 0; link.total = 0; over8 = 0; over16 = 0; over50 = 0; cpuMax = 0; cpuSum = 0; turns = 0; bodies = [:] }
}
#endif
