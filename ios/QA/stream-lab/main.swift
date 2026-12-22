// مختبر اتصالات البث: يشغل PersistentStream الفعلي (نفس ملف التطبيق) وAVPlayer على السيرفر الوهمي، ويقيس التداخل والوقت.
import AVFoundation
import Foundation

func get(_ p: String) -> [String: Any] {
    let d = try? Data(contentsOf: URL(string: "http://127.0.0.1:8000\(p)")!)
    return d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
}
func mode(_ m: [String: Any]) { try! JSONSerialization.data(withJSONObject: m).write(to: URL(fileURLWithPath: "/tmp/qa_mode.json")) }
func wipe() { try? FileManager.default.removeItem(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("urrox-stream")); let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("urrox-stream"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
var nonce = 0
setvbuf(stdout, nil, _IOLBF, 0)
func url(_ fast: Bool) -> URL { nonce += 1; return URL(string: "http://127.0.0.1:8000/movie/test/test/\(fast ? "fast" : "tail")\(nonce).mp4")! }

/// نفس قراءة MPV لملف MP4: أول ٦٤ ك، (الفهرس بالآخر؟ يقفز له ويقراه)، يرجع لأول الصورة ويقرا متتابع، وبعدها قفزة لمكان بعيد
func mpvLike(_ u: URL, tail: Bool) -> (ok: Bool, start: Double, seek: Double) {
    let s = PersistentStream(url: u), t0 = Date(); defer { s.close() }
    guard s.open() else { return (false, Date().timeIntervalSince(t0), 0) }
    var buf = [CChar](repeating: 0, count: 65536)
    func rd(_ n: Int) -> Bool { var left = n; while left > 0 { let r = s.read(&buf, min(left, 65536)); if r < 0 { return false }; if r == 0 { return true }; left -= Int(r) }; return true }
    guard rd(65536) else { return (false, Date().timeIntervalSince(t0), 0) }
    if tail { _ = s.seek(s.size - 127_000); guard rd(127_000) else { return (false, Date().timeIntervalSince(t0), 0) }; _ = s.seek(48) }
    guard rd(262_144) else { return (false, Date().timeIntervalSince(t0), 0) }
    let start = Date().timeIntervalSince(t0)
    guard rd(1_500_000) else { return (false, start, 0) }
    Thread.sleep(forTimeInterval: 0.3)
    let t1 = Date(); _ = s.seek(s.size * 6 / 10); let ok = rd(262_144)
    return (ok, start, Date().timeIntervalSince(t1))
}
func med(_ a: [Double]) -> Double { a.sorted()[a.count / 2] }

let N = 5
for (name, m) in [("normal", [:]), ("latency150ms", ["latency": 0.15]), ("slow400KBs", ["rate": 400_000, "latency": 0.1])] as [(String, [String: Any])] {
    for tail in [true, false] {
        for (vn, gap, probe) in [("current", 0.0, 0), ("gap60", 0.06, 0), ("gap150", 0.15, 0), ("probe256K", 0.0, 262_144), ("probe256K+gap60", 0.06, 262_144)] as [(String, Double, Int64)] {
            PersistentStream.reopenGap = gap; PersistentStream.probeBytes = probe
            var st: [Double] = [], sk: [Double] = [], ov: [Double] = [], oks = 0, reqs = 0, act = 0
            for _ in 0..<(name == "slow400KBs" ? 3 : N) {
                mode(m); _ = get("/qa/reset"); wipe()
                let r = mpvLike(url(!tail), tail: tail); Thread.sleep(forTimeInterval: 0.4)
                let s = get("/qa/stats"); if r.ok { oks += 1 }
                st.append(r.start); sk.append(r.seek); ov.append(Double(s["overlap_ms"] as? Int ?? -1)); reqs += s["media"] as? Int ?? 0; act = max(act, s["max_active"] as? Int ?? 0)
            }
            print(String(format: "LAB|mpv|%@|%@|%@|ok=%d/%d start=%.3f seek=%.3f overlapMed=%.0f overlapMax=%.0f maxActive=%d reqs=%.1f", name, tail ? "tail" : "faststart", vn, oks, st.count, med(st), med(sk), med(ov), ov.max()!, act, Double(reqs) / Double(st.count)))
        }
    }
}
PersistentStream.reopenGap = 0; PersistentStream.probeBytes = 0
for (name, m) in [("norange", ["norange": true]), ("http500", ["media": "500"]), ("http403", ["media": "403"]), ("cut400K", ["media": "cut"])] as [(String, [String: Any])] {
    for probe in [Int64(0), 262_144] {
        PersistentStream.probeBytes = probe; PersistentStream.clearRejected()
        mode(m); _ = get("/qa/reset"); wipe(); if name == "cut400K" { DispatchQueue.global().asyncAfter(deadline: .now() + 2) { mode([:]) } }
        let t = Date(), r = mpvLike(url(false), tail: true), s = get("/qa/stats")
        print(String(format: "LAB|mpv-fault|%@|probe=%lld|ok=%@ took=%.1f reqs=%d maxActive=%d overlap=%d rejected=%@", name, probe, "\(r.ok)", Date().timeIntervalSince(t), s["media"] as? Int ?? -1, s["max_active"] as? Int ?? -1, s["overlap_ms"] as? Int ?? -1, "\(PersistentStream.rejected)"))
    }
}
// مشغل آبل لحاله (نفس ملفات MP4) — للمقارنة فقط: مسار الأفلام بالتطبيق ما يستخدمه إلا بصورة داخل صورة
for (name, m) in [("normal", [:]), ("latency150ms", ["latency": 0.15]), ("norange", ["norange": true])] as [(String, [String: Any])] {
    for tail in [true, false] {
        var ov: [Double] = [], act = 0, reqs = 0, st: [Double] = [], ok = 0
        for _ in 0..<3 {
            mode(m); _ = get("/qa/reset")
            let p = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url(!tail)))); p.isMuted = true; let t0 = Date(); p.play()
            while p.currentTime().seconds < 0.3, Date().timeIntervalSince(t0) < 8 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            if p.currentTime().seconds >= 0.3 { ok += 1 }; st.append(Date().timeIntervalSince(t0))
            p.seek(to: CMTime(seconds: 80, preferredTimescale: 600)); RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            p.pause(); p.replaceCurrentItem(with: nil); RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let s = get("/qa/stats"); ov.append(Double(s["overlap_ms"] as? Int ?? -1)); act = max(act, s["max_active"] as? Int ?? 0); reqs += s["media"] as? Int ?? 0
        }
        print(String(format: "LAB|avplayer|%@|%@|ok=%d/3 start=%.2f overlapMed=%.0f overlapMax=%.0f maxActive=%d reqs=%.1f", name, tail ? "tail" : "faststart", ok, med(st), med(ov), ov.max()!, act, Double(reqs) / 3))
    }
}
