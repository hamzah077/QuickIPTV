import SwiftUI
import UserNotifications

// MARK: - تذكير البرامج (جرس الدليل): تنبيه قبل البرنامج بدقيقتين — نفس الأندرويد

@MainActor @Observable final class LiveReminders {
    static let shared = LiveReminders()
    private static let store = "liveReminders"
    private(set) var keys: Set<String>

    private init() {
        let now = Int(Date().timeIntervalSince1970)
        // التذكيرات اللي فات وقتها تنشال
        keys = Set((UserDefaults.standard.stringArray(forKey: Self.store) ?? []).filter { k in
            (k.split(separator: "|").last.flatMap { Int($0) } ?? 0) > now
        })
    }

    private func key(_ ch: Channel, _ p: EpgItem) -> String { "\(ch.id)|\(Int(p.start.timeIntervalSince1970))" }
    func has(_ ch: Channel, _ p: EpgItem) -> Bool { keys.contains(key(ch, p)) }

    /// يشغل/يلغي التذكير — يرجع الحالة الجديدة، أو nil لو التنبيهات مقفلة
    func toggle(_ ch: Channel, _ p: EpgItem) async -> Bool? {
        let k = key(ch, p)
        let c = UNUserNotificationCenter.current()
        if keys.contains(k) {
            keys.remove(k); save()
            c.removePendingNotificationRequests(withIdentifiers: ["live.\(k)"])
            return false
        }
        let ok = (try? await c.requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return nil }
        if c.delegate == nil { c.delegate = ForegroundNotifications.shared }
        let n = UNMutableNotificationContent()
        n.title = p.title
        n.body = String(localized: "Starts in 2 minutes on \(ch.name)")
        n.sound = .default
        let wait = max(5, p.start.addingTimeInterval(-120).timeIntervalSinceNow)
        try? await c.add(UNNotificationRequest(identifier: "live.\(k)", content: n,
                                               trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        keys.insert(k); save()
        return true
    }

    private func save() { UserDefaults.standard.set(Array(keys), forKey: Self.store) }
}

