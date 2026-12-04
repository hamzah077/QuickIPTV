import SwiftUI
import UserNotifications

// MARK: - المباشر (الآيفون) بأسلوب تطبيق Apple TV — نفس التصميم المعتمد

/// مكان آخر شعار قناة انضغط (للحركة: المشغل يكبر منه) — يتقرا مرة وحدة وينمسح
@MainActor enum LiveOpen {
    static var source: CGRect?
}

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

/// شعار القناة داخل مستطيل (الشعار بالنص)
struct ChannelLogoTile: View {
    let ch: Channel
    var w: CGFloat
    var h: CGFloat
    var radius: CGFloat = 11
    var on = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.surface)
            .frame(width: w, height: h)
            .overlay { Poster(url: ch.icon, radius: 0, contentMode: .fit).padding(h * 0.16) }
            .overlay {
                if on { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary, lineWidth: 2) }
            }
            .accessibilityHidden(true)
    }
}

/// شارة «مباشر» الحمراء
struct LiveBadge: View {
    var body: some View {
        Text("مباشر").font(.caption2.weight(.bold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Theme.red, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// «تشاهد الآن»: بطاقة كبيرة غامقة فوق صفحة المباشر — القناة الشغالة أو آخر قناة شفتها
struct LiveNowWatchingCard: View {
    let ch: Channel
    /// شغالة الحين (بالمشغل الصغير)؟ = «متابعة» تكبرها بدون إعادة اتصال
    let playing: Bool
    let action: () -> Void
    @State private var box = FrameBox()

    var body: some View {
        let g = LiveNowNext(ch)
        Button { LiveOpen.source = box.rect; action() } label: {
            ZStack(alignment: .bottom) {
                // الخلفية: الشعار كبير ومغبش فوق لون غامق (البث نفسه ما ينعرض هنا = اتصال واحد بالسيرفر)
                Color(red: 0.06, green: 0.08, blue: 0.1)
                Poster(url: ch.icon, radius: 0, contentMode: .fill)
                    .blur(radius: 40).opacity(0.55)
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(playing ? String(localized: "تشاهد الآن · \(ch.name)") : String(localized: "آخر قناة شاهدتها · \(ch.name)"))
                        .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    Text(g.now?.title ?? ch.name).font(.title3.weight(.bold)).foregroundStyle(.white).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 10) {
                        Label(playing ? String(localized: "متابعة") : String(localized: "تشغيل"), systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(.white, in: Capsule())
                        if let now = g.now {
                            ProgressLine(value: ChannelNowLine.progress(now), height: 4).clipShape(Capsule())
                            Text(LiveNowNext.remaining(now.end)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1).fixedSize()
                        } else { Spacer(minLength: 0) }
                    }
                    .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .frame(height: 212)
            .overlay(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.94))
                    .frame(width: 72, height: 42)
                    .overlay { Poster(url: ch.icon, radius: 0, contentMode: .fit).padding(6) }
                    .padding(12)
            }
            .overlay(alignment: .topLeading) { LiveBadge().padding(12) }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
        }
        .buttonStyle(PressCard())
        .accessibilityLabel(Text(ch.name))
        .accessibilityHint(playing ? String(localized: "يكمل القناة") : String(localized: "يشغل القناة"))
    }
}

/// بطاقة قناة عريضة (المفضلة): الشعار بالنص، وتحتها الاسم والبرنامج الحالي وتقدمه
struct LiveWideCard: View {
    let ch: Channel
    let on: Bool
    let action: () -> Void
    @State private var box = FrameBox()

    var body: some View {
        let g = LiveNowNext(ch)
        Button { LiveOpen.source = box.rect; action() } label: {
            VStack(alignment: .leading, spacing: 4) {
                ChannelLogoTile(ch: ch, w: 216, h: 122, radius: 14, on: on)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
                    .overlay(alignment: .topLeading) { LiveBadge().padding(8) }
                Text(ch.name).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.top, 3)
                Text(g.now?.title ?? " ").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                if let now = g.now {
                    ProgressLine(value: ChannelNowLine.progress(now), height: 3).clipShape(Capsule()).padding(.top, 2)
                }
            }
            .frame(width: 216, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
        .accessibilityLabel(ch.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// سطر قناة بالدليل: الشعار، الرقم والاسم، الآن وتقدمه، والتالي بوقته — وقلب المفضلة
struct LiveGuideRow: View {
    @Environment(AppModel.self) private var model
    let ch: Channel
    let on: Bool
    let action: () -> Void
    @State private var box = FrameBox()

    var body: some View {
        let g = LiveNowNext(ch)
        let fav = model.isFav("live:\(ch.id)")
        HStack(spacing: 12) {
            Button { LiveOpen.source = box.rect; action() } label: {
                HStack(spacing: 12) {
                    ChannelLogoTile(ch: ch, w: 92, h: 52, on: on)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.rect = $0 }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if ch.num > 0 { Text(verbatim: "\(ch.num)").font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted) }
                            Text(ch.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if on { Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(Theme.muted) }
                        }
                        if let now = g.now {
                            Text(now.title).font(.footnote).lineLimit(1)
                            HStack(spacing: 8) {
                                ProgressLine(value: ChannelNowLine.progress(now), height: 3).clipShape(Capsule()).frame(width: 54)
                                if let nx = g.next {
                                    Text("التالي \(LiveNowNext.time(nx.start)) · \(nx.title)").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                                } else {
                                    Text(LiveNowNext.remaining(now.end)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                            }
                            .padding(.top, 3)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressCard())
            Button { model.toggleFav("live:\(ch.id)") } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.body)
                    .foregroundStyle(fav ? Color.pink : Theme.muted)
                    .symbolEffect(.bounce, value: fav)
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: fav)
            .accessibilityLabel(fav ? String(localized: "إزالة من المفضلة") : String(localized: "أضف للمفضلة"))
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - صفحة القناة (الجوال): تحت الفيديو — القناة، الآن، ودليل البرامج أو قنوات نفس التصنيف

struct LiveChannelPage: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    let opened: Channel
    @State private var linking: Channel?
    /// 0 = دليل البرامج، 1 = القنوات (nil = الدليل لو موجود، وإلا القنوات)
    @State private var tab: Int?
    @State private var reminderDenied = false
    private var reminders: LiveReminders { LiveReminders.shared }

    /// القناة الحالية فعلا (لو قلبت بالسحب على الفيديو تتغير)
    private var ch: Channel { pc.channels.first { "live:\($0.id)" == pc.req?.key } ?? opened }
    private var catName: String? { model.liveCats.first { $0.id == ch.categoryId }?.name }

    var body: some View {
        let g = LiveNowNext(ch)
        let sel = tab ?? (g.all.isEmpty && !pc.channels.isEmpty ? 1 : 0)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    nowCard(g)
                    if !pc.channels.isEmpty || !g.all.isEmpty { segment(sel) }
                    if sel == 0 { guide(g) } else { channels }
                }
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 40)
            }
            .onChange(of: sel) { _, v in if v == 1 { withAnimation { proxy.scrollTo(ch.id, anchor: .center) } } }
        }
        .sheet(item: $linking) { EpgLinkSheet(ch: $0) }
        .alert("التنبيهات مقفلة", isPresented: $reminderDenied) {
            Button("الإعدادات") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("فعّل التنبيهات للتطبيق من الإعدادات عشان يذكّرك قبل البرنامج")
        }
    }

    // MARK: القناة

    private var header: some View {
        let fav = model.isFav("live:\(ch.id)")
        return HStack(spacing: 12) {
            ChannelLogoTile(ch: ch, w: 64, h: 64, radius: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(ch.name).font(.title3.weight(.bold)).lineLimit(2)
                let sub = [catName ?? "", ch.num > 0 ? String(localized: "القناة \(ch.num)") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !sub.isEmpty { Text(sub).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Button { model.toggleFav("live:\(ch.id)") } label: {
                Image(systemName: fav ? "heart.fill" : "heart").font(.title3)
                    .foregroundStyle(fav ? Color.pink : Color.primary)
                    .frame(width: 46, height: 46).contentShape(Circle())
            }
            .buttonStyle(.plain).glassCircle()
            .accessibilityLabel(fav ? String(localized: "إزالة من المفضلة") : String(localized: "إضافة للمفضلة"))
            .sensoryFeedback(.selection, trigger: fav)
            Menu {
                Button { linking = ch } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") }
                Button { pc.autoFullscreen = false; pc.fullscreen = true } label: { Label("ملء الشاشة", systemImage: "arrow.up.left.and.arrow.down.right") }
            } label: {
                Image(systemName: "ellipsis").font(.title3.weight(.semibold)).foregroundStyle(.primary)
                    .frame(width: 46, height: 46).contentShape(Circle())
            }
            .glassCircle()
            .accessibilityLabel(String(localized: "المزيد"))
        }
    }

    // MARK: الآن

    @ViewBuilder private func nowCard(_ g: LiveNowNext) -> some View {
        if let now = g.now {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("الآن").font(.caption.weight(.bold)).foregroundStyle(Theme.red)
                    Spacer()
                    Text(verbatim: "\(LiveNowNext.time(now.start)) – \(LiveNowNext.time(now.end))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                }
                Text(now.title).font(.headline).lineLimit(2)
                HStack(spacing: 10) {
                    ProgressLine(value: ChannelNowLine.progress(now), height: 4).clipShape(Capsule())
                    Text(LiveNowNext.remaining(now.end)).font(.caption).foregroundStyle(Theme.muted).fixedSize()
                }
                .padding(.top, 6)
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            HStack(spacing: 10) {
                Text("لا يتوفر دليل برامج لهذه القناة").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Button("ربط") { linking = ch }.font(.subheadline.weight(.semibold))
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: التبويب

    private func segment(_ sel: Int) -> some View {
        HStack(spacing: 0) {
            segButton(String(localized: "دليل البرامج"), 0, sel)
            segButton(catName.map { String(localized: "قنوات \($0)") } ?? String(localized: "القنوات"), 1, sel)
        }
        .padding(3)
        .background(Theme.surface, in: Capsule())
    }

    private func segButton(_ t: String, _ i: Int, _ sel: Int) -> some View {
        let on = sel == i
        return Button { withAnimation(.snappy(duration: 0.25)) { tab = i } } label: {
            Text(t).font(.subheadline.weight(on ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(on ? Color.primary : Theme.muted)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background { if on { Capsule().fill(Color.primary.opacity(0.14)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: دليل البرامج

    @ViewBuilder private func guide(_ g: LiveNowNext) -> some View {
        let up = Array(g.all.filter { $0.start > Date() }.prefix(14))
        if up.isEmpty {
            Text(g.all.isEmpty ? "لا توجد برامج لهذه القناة في الدليل" : "لا توجد برامج جاية في الدليل")
                .font(.subheadline).foregroundStyle(Theme.muted).padding(.top, 4)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(up) { p in programRow(p) }
            }
        }
    }

    private func programRow(_ p: EpgItem) -> some View {
        let on = reminders.has(ch, p)
        let mins = Int(p.end.timeIntervalSince(p.start) / 60)
        return HStack(alignment: .top, spacing: 14) {
            Text(LiveNowNext.time(p.start)).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                .frame(width: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                if mins > 0 { Text("\(mins) د").font(.caption).foregroundStyle(Theme.muted) }
            }
            Spacer(minLength: 0)
            Button {
                Task { if await reminders.toggle(ch, p) == nil { reminderDenied = true } }
            } label: {
                Image(systemName: on ? "bell.fill" : "bell").font(.body)
                    .foregroundStyle(on ? Color.primary : Theme.muted)
                    .symbolEffect(.bounce, value: on)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: on)
            .accessibilityLabel(on ? String(localized: "إلغاء التذكير") : String(localized: "ذكّرني"))
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5) }
    }

    // MARK: القنوات (نفس القائمة اللي فتحت منها)

    private var channels: some View {
        LazyVStack(spacing: 2) {
            ForEach(pc.channels) { c in
                row(c).id(c.id)
                    .contextMenu { Button { linking = c } label: { Label("ربط دليل البرامج", systemImage: "list.bullet.rectangle") } }
            }
        }
    }

    private func row(_ c: Channel) -> some View {
        let on = c.id == ch.id
        let now = LiveNowNext(c).now
        return Button { zap(c) } label: {
            HStack(spacing: 12) {
                ChannelLogoTile(ch: c, w: 76, h: 43, radius: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(c.num > 0 ? "\(c.num). " : "")\(c.name)").font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let now { Text(now.title).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if on { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.muted).accessibilityLabel("تعرض الآن") }
            }
            .padding(8)
            .contentShape(Rectangle())
            .background(on ? Theme.current : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressCard())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func zap(_ c: Channel) {
        guard c.id != ch.id, let api = model.api, let u = api.liveURL(c.id) else { return }
        pc.watchLive = c
        pc.play(PlayRequest(url: u, key: "live:\(c.id)", title: c.name, sub: "", type: "live", image: c.icon))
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
        n.body = String(localized: "يبدأ بعد دقيقتين على \(ch.name)")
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
