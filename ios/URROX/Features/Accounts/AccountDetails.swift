import SwiftUI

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

/// صفحة الحساب (من الإعدادات): الاشتراك ومتى ينتهي، الاتصالات، بيانات الدخول، تعديل وحذف
struct AccountDetailsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let accountId: String
    @State private var info: AccountInfo?
    @State private var loading = false
    @State private var loadFailed = false
    @State private var showPass = false
    @State private var editing = false
    @State private var confirmDelete = false

    /// من القائمة كل مرة: بعد التعديل تطلع البيانات الجديدة على طول
    private var acc: Account? { model.accounts.first { $0.id == accountId } }

    var body: some View {
        Group {
            if let acc { content(acc) } else { Color.clear }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                    .accessibilityLabel("إغلاق")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { editing = true } label: { Label("تعديل", systemImage: "pencil").labelStyle(.titleAndIcon) }
            }
        }
        .sheet(isPresented: $editing) { if let acc { LoginView(edit: acc) } }
        .task(id: acc.map { "\($0.server)|\($0.username)|\($0.password)" }) { await refresh() }
        .onChange(of: acc == nil) { _, gone in if gone { dismiss() } }      // انحذف = الصفحة تتسكر
    }

    private func content(_ a: Account) -> some View {
        List {
            // الاسم والحالة
            Section {
                VStack(spacing: 8) {
                    Text(String(a.name.prefix(1)).uppercased())
                        .font(.title.weight(.semibold))
                        .frame(width: 68, height: 68)
                        .background(Theme.surface, in: Circle())
                        .accessibilityHidden(true)
                    Text(a.name).font(.title2.weight(.bold))
                    statusPill(a)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            // كم باقي
            Section {
                remainingCard
            }

            if let i = info {
                Section("الاشتراك") {
                    LabeledContent("الحالة") { Text(statusText(i)).foregroundStyle(statusColor(i)) }
                    LabeledContent("النوع", value: i.trial ? String(localized: "تجريبي") : String(localized: "مدفوع"))
                    if let c = i.created { LabeledContent("بدأ", value: c.formatted(date: .long, time: .omitted)) }
                    LabeledContent("ينتهي", value: i.exp?.formatted(date: .long, time: .omitted) ?? String(localized: "بدون انتهاء"))
                    if i.maxCons > 0 {
                        LabeledContent("الاتصالات") {
                            HStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    ForEach(0..<min(i.maxCons, 6), id: \.self) { k in
                                        Circle().fill(k < i.activeCons ? Color.green : Color.secondary.opacity(0.35)).frame(width: 9, height: 9)
                                    }
                                }
                                .accessibilityHidden(true)
                                Text("\(i.activeCons) من \(i.maxCons) يعمل").monospacedDigit()
                            }
                        }
                    }
                }
            }

            Section("بيانات الدخول") {
                LabeledContent("اسم المستخدم") { Text(a.username).textSelection(.enabled).environment(\.layoutDirection, .leftToRight) }
                LabeledContent("كلمة المرور") {
                    HStack(spacing: 10) {
                        Text(showPass ? a.password : String(repeating: "•", count: 8)).monospaced()
                            .textSelection(.enabled)
                        Button { showPass.toggle() } label: {
                            Image(systemName: showPass ? "eye.slash" : "eye").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(showPass ? String(localized: "إخفاء كلمة المرور") : String(localized: "إظهار كلمة المرور"))
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
                LabeledContent("الخادم") {
                    Text(URL(string: a.server)?.host.map { h in URL(string: a.server)?.port.map { "\(h):\($0)" } ?? h } ?? a.server)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }

            if a.id != model.currentId {
                Section {
                    Button {
                        model.open(a); Task { await model.loadAll(force: true) }
                    } label: { Label("استخدام هذا الحساب", systemImage: "checkmark.circle") }
                }
            }

            Section {
                Button("حذف الحساب", role: .destructive) { confirmDelete = true }
                    .frame(maxWidth: .infinity)
            } footer: {
                if let i = info, loadFailed {
                    Text("تعذر الوصول إلى الخادم — آخر تحديث \(i.fetched.formatted(.relative(presentation: .named)))")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await refresh() }
        .confirmationDialog("حذف \(a.name)؟", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("حذف الحساب", role: .destructive) { model.removeAccount(a); dismiss() }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("يحذف من التطبيق فقط (لا يتأثر اشتراكك)")
        }
    }

    // MARK: أجزاء

    private func statusPill(_ a: Account) -> some View {
        let current = a.id == model.currentId
        let i = info
        let color = i.map(statusColor) ?? .secondary
        let text = [i.map(statusText), current ? String(localized: "الحساب الحالي") : nil].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text.isEmpty ? (loading ? String(localized: "جار التحقق…") : "—") : text)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(color == .secondary ? Color.secondary : color)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(color.opacity(0.15), in: Capsule())
    }

    @ViewBuilder private var remainingCard: some View {
        if let i = info {
            VStack(alignment: .leading, spacing: 6) {
                Text(i.expired ? "انتهى الاشتراك" : "الاشتراك ينتهي بعد").font(.subheadline).foregroundStyle(Theme.muted)
                if let d = i.daysLeft {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(d.formatted()).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                            .contentTransition(.numericText())
                        Text("يوم").font(.headline).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("بدون انتهاء").font(.title.weight(.bold))
                }
                if let e = i.elapsed {
                    ProgressView(value: e).tint(barColor(i)).scaleEffect(x: 1, y: 1.6, anchor: .center).padding(.vertical, 4)
                }
                if let c = i.created, let x = i.exp {
                    HStack {
                        Text("بدأ \(c.formatted(date: .abbreviated, time: .omitted))")
                        Spacer()
                        Text("ينتهي \(x.formatted(date: .abbreviated, time: .omitted))")
                    }
                    .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        } else if loading {
            HStack { ProgressView(); Text("جار جلب بيانات الاشتراك…").foregroundStyle(Theme.muted) }
        } else {
            Label("تعذر جلب بيانات الاشتراك. اسحب للأسفل وحاول مرة أخرى.", systemImage: "wifi.exclamationmark")
                .foregroundStyle(Theme.muted)
        }
    }

    private func statusText(_ i: AccountInfo) -> String {
        if i.expired { return String(localized: "منتهي") }
        if !i.isActive { return String(localized: "موقوف") }
        return String(localized: "فعال")
    }
    private func statusColor(_ i: AccountInfo) -> Color {
        if i.expired || !i.isActive { return .red }
        if let d = i.daysLeft, d <= 7 { return .orange }
        return .green
    }
    private func barColor(_ i: AccountInfo) -> Color { statusColor(i) }

    // MARK: من السيرفر

    private func refresh() async {
        guard let a = acc else { return }
        if info == nil { info = AccountInfo.load(a.id) }
        loading = true; defer { loading = false }
        guard let ui = try? await Xtream(a).login() else { loadFailed = true; return }
        let e = ui.int("exp_date"), c = ui.int("created_at")
        let i = AccountInfo(status: ui.str("status"),
                            exp: e > 0 ? Date(timeIntervalSince1970: TimeInterval(e)) : nil,
                            created: c > 0 ? Date(timeIntervalSince1970: TimeInterval(c)) : nil,
                            trial: ui.str("is_trial") == "1",
                            activeCons: ui.int("active_cons"), maxCons: ui.int("max_connections"),
                            fetched: .now)
        withAnimation(.calm(.default)) { info = i }
        loadFailed = false
        i.save(a.id)
    }
}
