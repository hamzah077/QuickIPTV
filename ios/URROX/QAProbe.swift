#if DEBUG
import SwiftUI

/// مجس الاختبار الآلي (نسخة Debug ومع ‎-qaProbe فقط — ما يدخل نسخة الناس):
/// يكتب حالة المشغل والسجل والذاكرة وتعليقات الواجهة في /tmp/qa_app.json عشان الاختبارات تتأكد من الشي الفعلي مو من الشكل.
@MainActor enum QAProbe {
    static var on: Bool { ProcessInfo.processInfo.arguments.contains("-qaProbe") }
    private static var timer: Timer?
    private static let link = Link()
    static let born = Date()

    /// أطول تعليقات للخيط الرئيسي + فجوات الفريمات (من CADisplayLink)
    private final class Link: NSObject {
        var last: CFTimeInterval = 0, gaps: [Int] = [], worst = 0, total = 0
        var dl: CADisplayLink?
        func start() { dl = CADisplayLink(target: self, selector: #selector(tick(_:))); dl?.add(to: .main, forMode: .common) }
        @objc func tick(_ l: CADisplayLink) {
            let n = CACurrentMediaTime(); defer { last = n }
            guard last > 0 else { return }
            let ms = Int((n - last) * 1000)
            if ms >= 100 { gaps.append(ms); total += ms; worst = max(worst, ms); if gaps.count > 400 { gaps.removeFirst() } }
        }
    }

    static func start() {
        guard on, timer == nil else { return }
        link.start()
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
        if let i = a.firstIndex(of: "-qaLogin"), a.indices.contains(i + 1), AppModel.shared.accounts.isEmpty {
            let p = a[i + 1].components(separatedBy: "|")
            if p.count == 3 { Task { try? await AppModel.shared.addAccount(Account(id: "qa-main", name: "QA", server: p[0], username: p[1], password: p[2])) } }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { write() } }
    }

    private static func write() {
        let pc = PlayerController.shared, m = AppModel.shared
        if FileManager.default.fileExists(atPath: "/tmp/qa_reset") { resetStalls(); try? FileManager.default.removeItem(atPath: "/tmp/qa_reset") }
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        let o: [String: Any] = [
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
            "path": (DetailsNav.shared.paths.values.map(\.count).max() ?? 0)]
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: URL(fileURLWithPath: "/tmp/qa_app.json"), options: .atomic) }
    }
    static func resetStalls() { link.gaps = []; link.worst = 0; link.total = 0 }
}
#endif
