import Foundation
import Libmpv
// اختبار: نفس كود التطبيق (MPVStream.swift) مع libmpv — كم ياخذ لين أول صورة، وسرعة التحميل بعدها
setvbuf(stdout, nil, _IONBF, 0)
let url = URL(string: CommandLine.arguments[1])!
let start = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "none"
let mode = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : ""
let parallel = mode.hasPrefix("p")
if mode == "pw" { ParallelStream.prewarm(url); Thread.sleep(forTimeInterval: 4) }   // صفحة الفيلم مفتوحة ٤ ثواني قبل التشغيل
let m = mpv_create()!
func opt(_ k: String, _ v: String) { mpv_set_option_string(m, k, v) }
opt("vo", "null"); opt("ao", "null"); opt("user-agent", "IPTVSmartersPro")
opt("hr-seek", "no"); opt("cache", "yes"); opt("cache-pause-initial", "yes"); opt("cache-pause-wait", "1")
opt("demuxer-readahead-secs", "60"); opt("demuxer-max-bytes", "150MiB"); opt("start", start)
mpv_initialize(m)
MPVStreamProtocol.register(m)
let t0 = Date()
let target = parallel ? MPVStreamProtocol.wrap(url) : url.absoluteString
let strs: [String] = ["loadfile", target]
var args: [UnsafePointer<CChar>?] = strs.map { UnsafePointer(strdup($0)) }; args.append(nil)
mpv_command(m, &args)
var loaded = -1.0, first = -1.0
func prop(_ n: String) -> Double { var v = 0.0; return mpv_get_property(m, n, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : -1 }
while Date().timeIntervalSince(t0) < 60 {
    let e = mpv_wait_event(m, 0.05)!.pointee
    if e.event_id == MPV_EVENT_FILE_LOADED { loaded = Date().timeIntervalSince(t0) }
    if e.event_id == MPV_EVENT_END_FILE { print("END_FILE (error?)"); break }
    let tp = prop("time-pos")
    var paused: Int32 = 0; mpv_get_property(m, "paused-for-cache", MPV_FORMAT_FLAG, &paused)
    if first < 0, tp > 0, loaded > 0, paused == 0 { first = Date().timeIntervalSince(t0); break }
}
print(String(format: "RESULT %@ start=%@: file-loaded=%.2fs first-frame=%.2fs", mode == "pw" ? "PARALLEL+PREWARM" : parallel ? "PARALLEL" : "plain", start, loaded, first))
// سرعة التحميل أثناء التشغيل (10 ثواني)
let c0 = prop("demuxer-cache-duration")
Thread.sleep(forTimeInterval: 10)
var stalls: Int32 = 0; mpv_get_property(m, "paused-for-cache", MPV_FORMAT_FLAG, &stalls)
print(String(format: "  cache ahead: %.1fs -> %.1fs after 10s playing (paused-for-cache now=%d)", c0, prop("demuxer-cache-duration"), stalls))
mpv_terminate_destroy(m)
