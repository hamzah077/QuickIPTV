import Foundation

/// بيانات الاشتراك من السيرفر (user_info) — تنحفظ عشان تطلع على طول حتى بدون نت
struct AccountInfo: Codable {
    var status: String          // Active / Expired / Banned / Disabled
    var exp: Date?              // nil = بدون انتهاء
    var created: Date?
    var trial: Bool
    var activeCons: Int
    var maxCons: Int
    var fetched: Date

    var isActive: Bool { status.isEmpty || status.lowercased() == "active" }
    var expired: Bool { (exp.map { $0 < .now } ?? false) || status.lowercased() == "expired" }
    var daysLeft: Int? { exp.map { max(0, Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0) } }
    /// كم مضى من مدة الاشتراك (0…1) — للشريط
    var elapsed: Double? {
        guard let s = created, let e = exp, e > s else { return nil }
        return min(1, max(0, Date.now.timeIntervalSince(s) / e.timeIntervalSince(s)))
    }

    static func load(_ id: String) -> AccountInfo? { Persist.load("acctInfo:\(id)") }
    func save(_ id: String) { Persist.save("acctInfo:\(id)", self) }
}
