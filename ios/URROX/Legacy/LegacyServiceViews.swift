import SwiftUI
import UIKit

struct DownloadButton: View {
    @Environment(Downloads.self) private var dl
    let req: () -> PlayRequest?
    let key: String
    var size: CGFloat = 50

    var body: some View {
        let it = dl.item(key)
        Button {
            switch it?.status {
            case "running": dl.pause(key)
            case "paused": dl.resume(key)
            case "done": break
            default: if let r = req() { dl.start(r) }
            }
        } label: {
            ZStack {
                switch it?.status {
                case "running":
                    if it?.sizeUnknown == true {
                        ProgressView().frame(width: size * 0.5)            // الحجم مو معروف: دائرة تدور بدل النسبة
                    } else {
                        Circle().stroke(.primary.opacity(0.25), lineWidth: 3).frame(width: size * 0.5)
                        Circle().trim(from: 0, to: it?.frac ?? 0).stroke(.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: size * 0.5)
                    }
                    Image(systemName: "pause.fill").font(.system(size: size * 0.18))
                case "paused": Image(systemName: "arrow.down.circle")
                case "done": Image(systemName: "checkmark.circle.fill")
                default: Image(systemName: "arrow.down.to.line")
                }
            }
            .font(.system(size: size * 0.4))
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        // قارئ الشاشة: حالة التحميل بالعربي (قبل: يقرا اسم الأيقونة بالإنجليزي)
        .accessibilityLabel(Self.label(it?.status, frac: it?.frac ?? 0))
    }

    static func label(_ status: String?, frac: Double) -> String {
        switch status {
        case "running": return String(localized: "جار التحميل، اضغط للإيقاف")
        case "paused": return String(localized: "التحميل متوقف، اضغط للإكمال")
        case "done": return String(localized: "محمل")
        default: return String(localized: "تحميل")
        }
    }
}

struct DownloadsView: View {
    @Environment(Downloads.self) private var dl
    @Environment(PlayerController.self) private var pc

    var body: some View {
        List {
            if dl.items.isEmpty {
                ContentUnavailableView("لا توجد تحميلات", systemImage: "arrow.down.circle",
                                       description: Text("اضغط زر التحميل في صفحة أي فيلم أو حلقة لمشاهدته دون إنترنت"))
                    .listRowBackground(Color.clear)
            }
            ForEach(dl.items) { it in
                Button { play(it) } label: {
                    HStack(spacing: 12) {
                        Poster(url: it.image, radius: 8).frame(width: 96, height: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(it.title).lineLimit(1)
                            if !it.sub.isEmpty { Text(it.sub).font(.caption).foregroundStyle(Theme.muted) }
                            switch it.status {
                            case "done": Text("جاهز · \(ByteCountFormatter.string(fromByteCount: it.total, countStyle: .file))").font(.caption).foregroundStyle(.green.opacity(0.8))
                            case "failed": Text("فشل — اضغط إعادة المحاولة المحاولة المحاولة").font(.caption).foregroundStyle(Theme.red)
                            default:
                                if !it.sizeUnknown { ProgressView(value: it.frac).tint(Color.primary) }
                                Text(it.status == "paused" ? String(localized: "متوقف · \(it.progressText)") : it.progressText).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                            }
                        }
                        Spacer()
                        if it.status != "done" {
                            Button { it.status == "running" ? dl.pause(it.key) : dl.resume(it.key) } label: {
                                Image(systemName: it.status == "running" ? "pause.circle" : "arrow.clockwise.circle").font(.title2)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .accessibilityLabel(it.status == "running" ? String(localized: "إيقاف التحميل مؤقتا") : String(localized: "إكمال التحميل"))
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions { Button("حذف", role: .destructive) { dl.remove(it.key) }.tint(.red) }     // أحمر (لون التطبيق العام كان يخليه أبيض)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("التحميلات")
    }

    private func play(_ it: Downloads.Item) {
        guard it.status == "done", let u = dl.localURL(it.key) else { return }
        pc.queue = nil
        pc.watchVod = nil; pc.watchLive = nil; pc.mini = false
        pc.play(PlayRequest(url: u, key: it.key, title: it.title, sub: it.sub, type: it.type, image: it.image,
                            seriesId: it.seriesId, season: it.season, epNum: it.epNum, start: AppModel.shared.resumePoint(it.key)))
        withAnimation(.calm(.default)) { pc.fullscreen = true }
    }
}
/// صفوف الخطوات الثلاث
struct UpdateRows: View {
    @Environment(AppModel.self) private var model
    var big = false

    var body: some View {
        VStack(spacing: 8) {
            ForEach(model.updSteps) { s in
                HStack(spacing: 10) {
                    icon(s)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(s.title).font((big ? Font.body : .subheadline).weight(.semibold))
                            Spacer()
                            Text(label(s)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.1))
                                Capsule().fill(Theme.red).frame(width: g.size.width * (s.state >= 2 ? 1 : s.frac))
                            }
                        }
                        .frame(height: 4)
                        .environment(\.layoutDirection, AppLang.direction)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .animation(.calm(.linear(duration: 0.2)), value: s.frac)
            }
        }
    }

    private func icon(_ s: AppModel.UpdStep) -> some View {
        let (t, fg, bg): (String, Color, Color) = switch s.state {
        case 2: ("checkmark", Color.green, Color.green.opacity(0.18))
        case 1: ("arrow.triangle.2.circlepath", Color.primary, Color.primary.opacity(0.12))
        case 3: ("exclamationmark", Theme.red, Theme.red.opacity(0.2))
        default: ("circle.fill", Theme.muted, Color.primary.opacity(0.05))
        }
        return Image(systemName: t).font(.system(size: s.state == 0 ? 5 : 12, weight: .bold)).foregroundStyle(fg)
            .frame(width: 30, height: 30).background(bg, in: Circle())
    }

    private func label(_ s: AppModel.UpdStep) -> String {
        switch s.state {
        case 2: return String(localized: "\(s.count.formatted()) \(s.unit)")
        case 1:
            if s.frac >= 0.9 { return String(localized: "جار الترتيب…") }
            if s.bytes > 0 { return String(format: String(localized: "%.1f م.ب"), Double(s.bytes) / 1_048_576) }
            return s.frac > 0 ? String(localized: "\(Int(s.frac / 0.9 * 100))٪") : String(localized: "جار الاتصال…")
        case 3: return String(localized: "تعذر — سيستخدم الموجود")
        default: return String(localized: "في الانتظار")
        }
    }
}

/// أول دخول: صفحة كاملة، ولما تخلص تدخل التطبيق لحالها
struct UpdateFullView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Text("\(model.updating ? model.updTotal : 100)٪").font(.system(size: 48, weight: .bold).monospacedDigit())
                .contentTransition(.numericText()).animation(.calm(.default), value: model.updTotal)
                .padding(.top, 70)
            Text(model.updating ? String(localized: "جار تجهيز قوائمك…") : String(localized: "جاهز")).foregroundStyle(Theme.muted).padding(.top, 4).padding(.bottom, 28)
            UpdateRows(big: true)
            Spacer()
            // السيرفر بطيء؟ تقدر تدخل والتحديث يكمل بالخلفية
            Button("تخط — أكمل في الخلفية") { model.updFull = false }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Color.primary.opacity(0.1), in: Capsule())
                .padding(.bottom, 10)
            Text("في المرة الأولى فقط — بعدها يفتح مباشرة").font(.footnote).foregroundStyle(Theme.muted).padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .environment(\.layoutDirection, AppLang.direction)
    }
}

/// من الإعدادات: نافذة منبثقة (إخفاء = يكمل بالخلفية)
struct UpdatePopup: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Text("تحديث القوائم").font(.headline)
                    Spacer()
                    Text("\(model.updating ? model.updTotal : 100)٪").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                }
                UpdateRows()
                Button { model.updPopup = false } label: {
                    Text(model.updating ? String(localized: "إخفاء") : String(localized: "تم")).font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(Color.primary.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(maxWidth: 380)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))     // يتبع الفاتح/الليلي
            .padding(.horizontal, 16)
            .environment(\.layoutDirection, AppLang.direction)
        }
        .foregroundStyle(.primary)
    }
}
struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var pending: HistoryBackup?
    @State private var message: String?
    /// النسخة تشمل كلمة المرور (تقدر ترجع الحساب كامل من شاشة الدخول)
    @AppStorage("backupWithAcc") private var withAccount = true

    var body: some View {
        List {
            SwiftUI.Section {
                LabeledContent("سجل المشاهدة", value: String(localized: "\(model.history.count) عنصر"))
                LabeledContent("المفضلة", value: String(localized: "\(model.favs.count) عنصر"))
                Toggle("مع بيانات الحساب", isOn: $withAccount).tint(.green)
            }
            SwiftUI.Section {
                if let u = exportURL {
                    ShareLink(item: u) {
                        Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up").foregroundStyle(Theme.muted)
                }
                Button { FilePicker.pick { url in if let url { importFile(url) } } } label: {
                    Label("استيراد من ملف…", systemImage: "square.and.arrow.down")
                }
            }
        }
        .navigationTitle("النسخة الاحتياطية")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(model.history.count)-\(model.favs.count)-\(withAccount)") { makeFile() }
        .modifier(RestoreAlert(pending: $pending) { b in
            let n = model.applyBackup(b)
            message = n > 0 ? String(localized: "أضيف \(n) عنصر إلى سجلك") : String(localized: "سجلك يحتوي على كل ما في النسخة")
        })
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("تم", role: .cancel) { message = nil }
        }
    }

    /// يجهز ملف النسخة (اسمه فيه التاريخ) عشان زر المشاركة يكون جاهز
    private func importFile(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = AppModel.readPicked(url), let b = AppModel.readHistoryBackup(d) else {
            message = String(localized: "هذا الملف ليس نسخة سجل مشاهدة من URROX")
            return
        }
        pending = b
    }

    private func makeFile() {
        guard let d = model.historyBackupData(withAccount: withAccount) else { exportURL = nil; return }
        let day = Date().formatted(.iso8601.year().month().day())
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("URROX-backup-\(day).json")
        do { try d.write(to: u, options: .atomic); exportURL = u } catch { exportURL = nil }
    }
}

/// تنبيه الاسترجاع: iOS 27 يستخدم alert(item:) الجديد، والأقدم نفس الطريقة السابقة
private struct RestoreAlert: ViewModifier {
    @Binding var pending: HistoryBackup?
    let restore: (HistoryBackup) -> Void

    private func info(_ b: HistoryBackup) -> Text {
        Text("نسخة \(b.created.formatted(date: .abbreviated, time: .shortened)) · \(b.history.count) عنصر\nتدمج مع سجلك الحالي (لن يحذف شيء)")
    }

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            content.alert("استرجاع سجل المشاهدة؟", item: $pending) { b in
                Button("استرجاع") { restore(b) }
                Button("إلغاء", role: .cancel) {}
            } message: { b in
                info(b)
            }
        } else {
            legacy(content)
        }
        #else
        legacy(content)
        #endif
    }

    private func legacy(_ content: Content) -> some View {
        content.alert("استرجاع سجل المشاهدة؟", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("استرجاع") {
                if let b = pending { restore(b) }
                pending = nil
            }
            Button("إلغاء", role: .cancel) { pending = nil }
        } message: {
            if let b = pending { info(b) }
        }
    }
}
struct SyncSettingsSection: View {
    @Bindable private var sync = SyncService.shared
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        SwiftUI.Section {
            Toggle(isOn: $sync.on) { SettingsLabel("مزامنة السجل والمفضلة", "arrow.triangle.2.circlepath", .cyan) }
                .tint(.green)
                .onChange(of: sync.on) { _, v in if v { Task { await sync.run() } } }
            // رابط المزامنة مخفي (يبقى المحفوظ يشتغل)
            Button { Task { await sync.run() } } label: {
                HStack {
                    SettingsLabel("المزامنة الآن", "arrow.clockwise", .cyan)
                    Spacer()
                    if sync.busy { ProgressView() }
                    else if sync.failed { Text("تعذرت المزامنة").font(.footnote).foregroundStyle(.red) }
                    else if let d = sync.lastSync { Text(d, style: .relative).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .disabled(sync.busy || sync.url.isEmpty || !sync.on)
        } header: {
            Text("المزامنة")
        }
        .alert("رابط المزامنة", isPresented: $editing) {
            TextField(String(localized: "https://urrox-sync.xxx.workers.dev"), text: $text)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("حفظ") {
                sync.url = text.trimmingCharacters(in: .whitespaces)
                if sync.on { Task { await sync.run() } }
            }
            Button("إلغاء", role: .cancel) {}
        }
    }
}
struct EpgSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    private var guide: Guide { Guide.shared }

    var body: some View {
        List {
            SwiftUI.Section {
                let (m, t) = guide.stats(model.channels)
                LabeledContent("القنوات التي تم التعرف عليها") { Text("\(m) من \(t)").monospacedDigit() }
                if !guide.status.isEmpty { Text(guide.status).font(.footnote).foregroundStyle(.secondary) }
            }
            SwiftUI.Section {
                ForEach(guide.urls, id: \.self) { u in
                    Text(u).font(.footnote).lineLimit(2).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                        .swipeActions { Button("حذف", role: .destructive) { guide.remove(u) }.tint(.red) }
                }
                HStack {
                    TextField(String(localized: "https://…/epg.xml"), text: $text)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection, .leftToRight)
                        .onSubmit(add)
                    Button("إضافة", action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("روابط الدليل")
            }
            SwiftUI.Section {
                Button { Task { await guide.load(force: true) } } label: {
                    HStack { Label("تحديث الدليل الآن", systemImage: "arrow.clockwise"); Spacer(); if guide.busy { ProgressView() } }
                }
                .disabled(guide.busy || guide.urls.isEmpty)
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("دليل البرامج")
    }

    private func add() {
        guide.add(text)
        text = ""
    }
}

struct EpgLinkSheet: View {
    let ch: Channel
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    private var guide: Guide { Guide.shared }

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    row(String(localized: "تلقائي"), sub: String(localized: "يتعرف التطبيق على القناة تلقائيا"), on: guide.manual[ch.id] == nil) { guide.link(ch, to: nil) }
                    row(String(localized: "بدون دليل"), sub: nil, on: guide.manual[ch.id] == "") { guide.link(ch, to: "") }
                }
                SwiftUI.Section("قنوات الدليل") {
                    let all = guide.guideChannels
                    let k = Keys.keys(q).0
                    let shown = k.isEmpty ? all : all.filter { Keys.keys($0.name).0.contains(k) || $0.id.lowercased().contains(q.lowercased()) }
                    if all.isEmpty { Text("لا يوجد دليل — أضف رابطا من الإعدادات ← دليل البرامج").foregroundStyle(.secondary) }
                    ForEach(shown, id: \.id) { c in
                        let now = guide.programsOf(c.id).first { $0.isNow }
                        row(c.name, sub: now.map { String(localized: "الآن: \($0.title)") } ?? c.id, on: guide.manual[ch.id] == c.id) { guide.link(ch, to: c.id) }
                    }
                }
            }
            .searchable(text: $q, prompt: "ابحث في قنوات الدليل")
            .navigationTitle(ch.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
    }

    private func row(_ t: String, sub: String?, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { act(); dismiss() } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).foregroundStyle(.primary)
                    if let sub { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
