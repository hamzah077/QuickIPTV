import Foundation
import Libmpv
// اختبار: نفس كود التطبيق (MPVStream.swift + MPVOptions.swift) مع libmpv — خط زمني دقيق لكل خطوة
setvbuf(stdout, nil, _IONBF, 0)
let a = CommandLine.arguments
let url = URL(string: a[1])!
let start = a[2]                                     // none | ثواني
let conns = Int(a[3]) ?? 4
let chunkKB = Int(a[4]) ?? 512
let warm = a.count > 5 && a[5] == "warm"
let steady = a.count > 6 ? Int(a[6]) ?? 4 : 4
ParallelStream.steadyParallel = steady
ParallelStream.maxParallel = conns
ParallelStream.chunk = chunkKB * 1024
let t0 = Date()
func T() -> String { String(format: "%6.2f", Date().timeIntervalSince(t0)) }
ParallelStream.trace = { print("  \(T()) [net] \($0)") }
if warm { ParallelStream.prewarm(url); Thread.sleep(forTimeInterval: 5); print("  \(T()) prewarm done (5s on details page)") }
let m = mpv_create()!
func opt(_ k: String, _ v: String) { mpv_set_option_string(m, k, v) }
opt("vo", "null"); opt("ao", "null")
for (k, v) in MPVOptions.common { opt(k, v) }
opt("start", start)
mpv_initialize(m)
MPVStreamProtocol.register(m)
let tl = Date()
print("  \(T()) loadfile (conns=\(conns) chunk=\(chunkKB)KB start=\(start))")
let strs: [String] = ["loadfile", MPVStreamProtocol.wrap(url)]
var args: [UnsafePointer<CChar>?] = strs.map { UnsafePointer(strdup($0)) }; args.append(nil)
mpv_command(m, &args)
func prop(_ n: String) -> Double { var v = 0.0; return mpv_get_property(m, n, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : -1 }
func flag(_ n: String) -> Int32 { var v: Int32 = -1; mpv_get_property(m, n, MPV_FORMAT_FLAG, &v); return v }
var pfc: Int32 = -2, firstPos = -1.0, playing = -1.0
while Date().timeIntervalSince(tl) < 40 {
    let e = mpv_wait_event(m, 0.03)!.pointee
    switch e.event_id {
    case MPV_EVENT_FILE_LOADED: print("  \(T()) FILE_LOADED dur=\(prop("duration"))")
    case MPV_EVENT_PLAYBACK_RESTART: print("  \(T()) PLAYBACK_RESTART time-pos=\(prop("time-pos"))")
    case MPV_EVENT_END_FILE: print("  \(T()) END_FILE"); exit(1)
    default: break
    }
    let p = flag("paused-for-cache")
    if p != pfc { print("  \(T()) paused-for-cache=\(p) cache=\(String(format: "%.1f", prop("demuxer-cache-duration")))s"); pfc = p }
    let tp = prop("time-pos")
    if firstPos < 0, tp >= 0 { firstPos = tp }
    if playing < 0, tp > firstPos + 0.3, p == 0 {
        playing = Date().timeIntervalSince(tl)
        print(String(format: "RESULT conns=%d chunk=%dKB start=%@ warm=%@: PLAYING after %.2fs", conns, chunkKB, start, warm ? "yes" : "no", playing))
        break
    }
}
if playing < 0 { print("RESULT conns=\(conns) start=\(start): NOT PLAYING after 40s") }
mpv_terminate_destroy(m)
Thread.sleep(forTimeInterval: 1.5)   // حفظ أول/آخر الملف بالجهاز
