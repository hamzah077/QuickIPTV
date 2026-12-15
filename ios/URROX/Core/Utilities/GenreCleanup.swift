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
