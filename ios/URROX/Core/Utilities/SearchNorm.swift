import SwiftUI

enum SearchNorm {
    static func norm(_ s: String) -> String {
        var t = s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        let map: [Character: Character] = ["أ": "ا", "إ": "ا", "آ": "ا", "ة": "ه", "ى": "ي",
                                           "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4", "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9"]
        t = String(t.map { map[$0] ?? $0 })
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
    static func tokens(_ q: String) -> [String] {
        q.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { norm(String($0)) }.filter { !$0.isEmpty }
    }
    static func matches(_ name: String, _ t: [String]) -> Bool {
        let n = cache.get(name); return t.allSatisfy { n.contains($0) }
    }
    /// الأسماء المطبعة تنحفظ مرة وحدة (قبل: كل حرف تكتبه يعيد تطبيع آلاف الأسماء = تقطيع في الكتابة)
    static let cache = NormCache()
}

final class NormCache: @unchecked Sendable {
    private var map: [String: String] = [:]
    private let lock = NSLock()
    func get(_ name: String) -> String {
        lock.lock(); defer { lock.unlock() }
        if let n = map[name] { return n }
        if map.count > 120_000 { map.removeAll(keepingCapacity: true) }
        let n = SearchNorm.norm(name); map[name] = n; return n
    }
    /// كل أسماء القائمة بقفل واحد (قبل: قفل لكل اسم، و3 بحوث مع بعض تتزاحم عليه = لاق)
    func getMany(_ names: [String]) -> [String] {
        lock.lock(); defer { lock.unlock() }
        if map.count > 120_000 { map.removeAll(keepingCapacity: true) }
        return names.map { name in
            if let n = map[name] { return n }
            let n = SearchNorm.norm(name); map[name] = n; return n
        }
    }
}

extension SearchNorm {
    /// الفلترة برا الخيط الرئيسي: الكتابة والكيبورد ما يتأثرون مهما كبرت القوائم
    static func filter<T: Sendable>(_ items: [T], _ t: [String], limit: Int = .max, name: @escaping @Sendable (T) -> String) async -> [T] {
        await Task.detached(priority: .userInitiated) {
            let names = cache.getMany(items.map(name))
            var out: [T] = []
            for (i, n) in names.enumerated() where t.allSatisfy({ n.contains($0) }) {
                out.append(items[i]); if out.count >= limit { break }
            }
            return out
        }.value
    }
    /// بعد تحميل القوائم: نجهز الأسماء بالخلفية عشان أول بحث يكون سريع
    static func warm(_ names: [String]) {
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(4))                 // بعد ما يهدى التطبيق من التحميل
            // دفعات (قفل واحد لكل دفعة بدل قفل لكل اسم)
            for i in stride(from: 0, to: names.count, by: 1000) { _ = cache.getMany(Array(names[i..<min(i + 1000, names.count)])) }
        }
    }
}

/// البحث ينتظر لين توقف كتابة شوي (180ms) — المسح فوري
struct Debounced: ViewModifier {
    let text: String
    @Binding var out: String
    func body(content: Content) -> some View {
        content.task(id: text) {
            if text.isEmpty { out = ""; return }
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { out = text }
        }
    }
}
extension View {
    func debounced(_ text: String, into out: Binding<String>) -> some View { modifier(Debounced(text: text, out: out)) }
}
