import SwiftUI

/// يمسح ملفات أنواع الأفلام القديمة (من الميزة الملغية)
enum GenreCleanup {
    static func run() {
        let fm = FileManager.default
        guard let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        for f in files where f.hasPrefix("genres-") && f.hasSuffix(".json") { try? fm.removeItem(at: dir.appendingPathComponent(f)) }
    }
}

extension PlayerController {
    /// القناة تشتغل على طول (صفحة القناة فوق كل شي — نفس المباشر)
    func watchChannel(_ ch: Channel, list: [Channel], api: Xtream?) {
        guard let api, let u = api.liveURL(ch.id) else { return }
        queue = nil
        openSource = nil          // من مكان ثاني (الرئيسية/البحث): الحركة العادية من تحت
        channels = list
        var t = Transaction(); t.disablesAnimations = watchLive != nil
        withTransaction(t) { watchVod = nil; watchLive = ch; mini = false }
        play(PlayRequest(url: u, key: "live:\(ch.id)", title: ch.name, sub: "", type: "live", image: ch.icon))
    }
}
