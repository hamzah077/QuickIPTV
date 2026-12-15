import SwiftUI

// 0.5s: a deep red-to-black light field with a single glass card floating in it — a cinema lobby, not a form.
// User: just installed URROX, has an Xtream subscription (or a 3-digit code from their provider), wants to watch in < 1 minute.
// Feeling: calm confidence. One primary action. Password manager autofill works.

struct LoginScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var m
    @State private var form: AccountFormModel
    @State private var showPassword = false
    @FocusState private var focus: Field?
    private let isSheet: Bool

    enum Field: Hashable { case name, user, pass, server }

    init(editing: Account? = nil, isSheet: Bool = false) {
        _form = State(initialValue: AccountFormModel(editing: editing))
        self.isSheet = isSheet
    }

    var body: some View {
        ZStack {
            LoginBackdrop()
            GeometryReader { g in
                ScrollView {
                    VStack(spacing: 28) {
                        header
                        card
                        actions
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, isSheet ? 24 : 56)
                    .frame(maxWidth: 480)
                    .frame(maxWidth: .infinity)
                    // Centered in the window (iPad / landscape), still scrolls when the keyboard needs room.
                    .frame(minHeight: g.size.height)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .environment(\.colorScheme, .dark)
        .alert("Restore Backup", isPresented: Binding(get: { form.picked != nil }, set: { if !$0 { form.picked = nil } }), presenting: form.picked) { b in
            Button((b.password ?? "").isEmpty ? String(localized: "Fill In Details") : String(localized: "Restore and Sign In")) {
                Task {
                    if await form.usePicked(model: model) { finish() } else if form.password.isEmpty { focus = .pass }
                }
            }
            Button("Cancel", role: .cancel) { form.picked = nil }
        } message: { b in
            Text(backupSummary(b))
        }
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Text("URROX")
                .font(.system(size: 44, weight: .black, design: .default))
                .kerning(6)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(form.editing == nil ? LocalizedStringKey("Sign in with your Xtream Codes account.") : LocalizedStringKey("Edit your account details."))
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .padding(.top, focus == nil ? 24 : 0)
        .animation(Motion.standard, value: focus == nil)
    }

    private var card: some View {
        VStack(spacing: 0) {
            row("Name", icon: "person.crop.circle", field: .name) {
                TextField("Any name (shown in greetings)", text: $form.name)
                    .textContentType(.name)
                    .submitLabel(.next)
                    .onSubmit { focus = .user }
                    .accessibilityIdentifier("login.name")
            }
            Divider().padding(.leading, 52)
            row("Username", icon: "person", field: .user) {
                TextField("Username", text: $form.username)
                    .textContentType(.username)
                    .submitLabel(.next)
                    .onSubmit { focus = .pass }
                    .accessibilityIdentifier("login.user")
                    .environment(\.layoutDirection, .leftToRight)
            }
            Divider().padding(.leading, 52)
            row("Password", icon: "lock", field: .pass) {
                HStack {
                    Group {
                        if showPassword { TextField("Password", text: $form.password) }
                        else { SecureField("Password", text: $form.password) }
                    }
                    .textContentType(.password)
                    .submitLabel(.next)
                    .onSubmit { focus = .server }
                    .accessibilityIdentifier("login.pass")
                    .environment(\.layoutDirection, .leftToRight)
                    Button {
                        showPassword.toggle(); focus = .pass
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showPassword ? Text("Hide Password") : Text("Show Password"))
                }
            }
            Divider().padding(.leading, 52)
            row("Server", icon: "globe", field: .server) {
                TextField("Server address, code or subscription link", text: $form.server)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { submit() }
                    .accessibilityIdentifier("login.server")
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
    }

    private func row<C: View>(_ title: LocalizedStringKey, icon: String, field: Field, @ViewBuilder content: () -> C) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(focus == field ? Palette.brand : .secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            content()
                .focused($focus, equals: field)
                .accessibilityLabel(Text(title))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .contentShape(.rect)
        .onTapGesture { focus = field }
    }

    private var actions: some View {
        VStack(spacing: 14) {
            if let e = form.error {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            Button(action: submit) {
                HStack(spacing: 10) {
                    if form.busy { ProgressView().tint(.black) }
                    Text(form.editing == nil ? LocalizedStringKey("Sign In") : LocalizedStringKey("Save"))
                }
                .font(.headline)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(.white, in: .capsule)
            }
            .buttonStyle(.lift)
            .accessibilityIdentifier("login.submit")
            .disabled(form.busy)
            .opacity(form.canSubmit || form.busy ? 1 : 0.6)
            .sensoryFeedback(.error, trigger: form.error)

            if form.busy {
                Text("Trying every server address at once…")
                    .font(.footnote).foregroundStyle(.white.opacity(0.6))
            }
            if form.editing == nil {
                Button {
                    focus = nil
                    FilePicker.pick { url in if let url { form.importBackup(url) } }
                } label: {
                    Label("Restore from Backup", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.glass)
            }
        }
        .animation(Motion.standard, value: form.error)
        .animation(Motion.standard, value: form.busy)
    }

    private func submit() {
        focus = nil
        Task { if await form.submit(model: model) { finish() } }
    }

    private func finish() { if isSheet { dismiss() } }

    private func backupSummary(_ b: HistoryBackup) -> String {
        var s = String(localized: "Username: \(b.username ?? "—")") + "\n"
        s += String(localized: "Server: \(b.server ?? "—")") + "\n"
        s += String(localized: "\(b.history.count) in history · \(b.favs?.count ?? 0) favorites")
        if (b.password ?? "").isEmpty { s += "\n\n" + String(localized: "This backup has no password. Enter it, then sign in.") }
        return s
    }
}

/// Slow-moving brand light field behind the login card (static under Reduce Motion).
private struct LoginBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { ctx in
            let t = reduceMotion ? 0 : Float(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) / 60 * 2 * .pi)
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.5 + 0.12 * sin(t), 0.45 + 0.1 * cos(t)], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1]
            ], colors: [
                .black, Color(hue: 0.97, saturation: 0.8, brightness: 0.35), .black,
                Color(hue: 0.95, saturation: 0.7, brightness: 0.25), Color(hue: 0.98, saturation: 0.85, brightness: 0.55), Color(hue: 0.02, saturation: 0.7, brightness: 0.22),
                .black, Color(hue: 0.97, saturation: 0.6, brightness: 0.15), .black
            ])
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
