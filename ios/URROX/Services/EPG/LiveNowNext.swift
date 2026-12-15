import SwiftUI
import UserNotifications

/// البرنامج الحالي والتالي من الدليل (بدون طلبات على السيرفر)
struct LiveNowNext {
    let now: EpgItem?
    let next: EpgItem?
    let all: [EpgItem]

    @MainActor init(_ ch: Channel) {
        let p = Guide.shared.programs(for: ch) ?? []
        let n = Date()
        let cur = p.first { $0.isNow }
        let after = cur?.end ?? n
        all = p
        now = cur
        next = p.first { $0.start >= after }
    }

    /// "باقي ٢٥ د" / "باقي ١ س ٢٠ د"
    static func remaining(_ end: Date) -> String {
        let m = max(0, Int((end.timeIntervalSinceNow + 59) / 60))
        if m < 1 { return String(localized: "ينتهي الآن") }
        if m < 60 { return String(localized: "باقي \(m) د") }
        if m % 60 == 0 { return String(localized: "باقي \(m / 60) س") }
        return String(localized: "باقي \(m / 60) س \(m % 60) د")
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
}

/// التنبيه يطلع حتى والتطبيق مفتوح
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotifications()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
