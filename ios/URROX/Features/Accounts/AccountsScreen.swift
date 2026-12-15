import SwiftUI

/// Accounts: switch, add, edit, remove, and open subscription details.
struct AccountsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Account?
    @State private var adding = false
    @State private var removing: Account?

    var body: some View {
        List {
            Section {
                ForEach(model.accounts) { a in
                    HStack(spacing: 14) {
                        Button {
                            guard a.id != model.current?.id else { return }
                            PlayerController.shared.stop()
                            model.open(a)
                        } label: {
                            HStack(spacing: 14) {
                                AccountAvatar(name: a.name, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.body.weight(.semibold))
                                    Text(verbatim: "\(a.shownUsername) · \(Self.host(a.server))")
                                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                if a.id == model.current?.id {
                                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Palette.brand)
                                        .accessibilityLabel(Text("Current account"))
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        NavigationLink(value: Route.accountDetails(a.id)) { EmptyView() }
                            .frame(width: 20)
                            .accessibilityLabel(Text("Account Details"))
                    }
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = a }
                        Button("Edit", systemImage: "pencil") { editing = a }.tint(.gray)
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editing = a }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = a }
                    }
                }
            } footer: {
                Text("Watch history, favorites and downloads are kept separately for each account.")
            }
            Section {
                Button { adding = true } label: { Label("Add Account", systemImage: "plus.circle.fill") }
            }
        }
        .navigationTitle("Accounts")
        .sheet(item: $editing) { a in NavigationStack { LoginScreen(editing: a, isSheet: true) } }
        .sheet(isPresented: $adding) { NavigationStack { LoginScreen(isSheet: true) } }
        .confirmationDialog("Remove Account", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { a in
            Button("Remove \(a.name)", role: .destructive) {
                if a.id == model.current?.id { PlayerController.shared.stop() }
                model.removeAccount(a)
            }
        } message: { _ in
            Text("Its history and favorites stay on this device in case you add it again.")
        }
    }

    static func host(_ s: String) -> String { URL(string: s)?.host ?? s }
}

/// Monogram avatar on a brand gradient (each account gets a stable hue).
struct AccountAvatar: View {
    let name: String
    var size: CGFloat = 36
    var body: some View {
        let stable = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 997 }) / 997
        let h = (0.93 + stable * 0.14).truncatingRemainder(dividingBy: 1)
        Circle()
            .fill(LinearGradient(colors: [Color(hue: h, saturation: 0.65, brightness: 0.75), Color(hue: h, saturation: 0.8, brightness: 0.45)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Text(String(name.trimmed.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// Subscription status: expiry, connections, trial, created — cached for offline display.
struct AccountDetailsScreen: View {
    let accountId: String
    @Environment(AppModel.self) private var model
    @State private var info: AccountInfo?
    @State private var loading = false
    @State private var failed = false

    private var account: Account? { model.accounts.first { $0.id == accountId } }

    var body: some View {
        List {
            if let a = account {
                Section {
                    HStack(spacing: 16) {
                        AccountAvatar(name: a.name, size: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(a.name).font(.title3.weight(.bold))
                            statusLabel
                        }
                    }
                    .padding(.vertical, 6)
                }
                if let i = info {
                    Section("Subscription") {
                        if let exp = i.exp {
                            LabeledContent("Expires", value: exp.formatted(date: .long, time: .omitted))
                            if let d = i.daysLeft {
                                LabeledContent("Days Left") { Text(d, format: .number).monospacedDigit() }
                            }
                            if let e = i.elapsed {
                                ProgressCapsule(value: e, height: 6, track: .secondary.opacity(0.2), fill: i.expired ? Palette.live : Palette.brand)
                                    .padding(.vertical, 4)
                            }
                        } else {
                            LabeledContent("Expires", value: String(localized: "Never"))
                        }
                        if let c = i.created { LabeledContent("Created", value: c.formatted(date: .long, time: .omitted)) }
                        LabeledContent("Connections") { Text(verbatim: "\(i.activeCons) / \(i.maxCons)").monospacedDigit() }
                        if i.trial { LabeledContent("Type", value: String(localized: "Trial")) }
                    }
                }
                Section("Server") {
                    LabeledContent("Username", value: a.shownUsername)
                    ForEach(a.servers, id: \.self) { s in
                        let idx = a.servers.firstIndex(of: s) ?? 0
                        LabeledContent(idx == 0 ? String(localized: "Primary") : String(localized: "Backup \(idx)"), value: AccountsScreen.host(s))
                    }
                }
                if failed {
                    Section { InlineErrorBanner(message: String(localized: "Couldn't reach the server. Showing saved details.")) { Task { await refresh() } } }
                        .listRowBackground(Color.clear).listRowInsets(.init())
                }
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .overlay { if loading && info == nil { ProgressView() } }
        .task(id: account.map { "\($0.server)|\($0.username)|\($0.password)" }) { await refresh() }
    }

    @ViewBuilder private var statusLabel: some View {
        if let i = info {
            let (text, color): (LocalizedStringKey, Color) = i.expired ? ("Expired", Palette.live) : (i.isActive ? ("Active", Palette.success) : ("Inactive", Palette.warning))
            Label { Text(text) } icon: { Circle().fill(color).frame(width: 8, height: 8) }
                .font(.subheadline.weight(.semibold))
        } else {
            Text("Checking…").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func refresh() async {
        guard let a = account else { return }
        if info == nil { info = AccountInfo.load(a.id) }
        loading = true; defer { loading = false }
        if let i = await AccountInfo.fetch(a) {
            withAnimation(Motion.standard) { info = i }
            failed = false
        } else { failed = true }
    }
}
