import SwiftUI
import UserNotifications

// MARK: - المباشر (الآيفون) بأسلوب تطبيق Apple TV — نفس التصميم المعتمد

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

/// شارة «مباشر» الحمراء
struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(.white).frame(width: 6, height: 6)
            Text("مباشر").font(.caption.weight(.bold))
        }
        .foregroundStyle(.white).fixedSize()
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.red, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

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
        n.body = String(localized: "يبدأ بعد دقيقتين على \(ch.title)")
        n.sound = .default
        let wait = max(5, p.start.addingTimeInterval(-120).timeIntervalSinceNow)
        try? await c.add(UNNotificationRequest(identifier: "live.\(k)", content: n,
                                               trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        keys.insert(k); save()
        return true
    }

    private func save() { UserDefaults.standard.set(Array(keys), forKey: Self.store) }
}

/// التنبيه يطلع حتى والتطبيق مفتوح
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotifications()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
