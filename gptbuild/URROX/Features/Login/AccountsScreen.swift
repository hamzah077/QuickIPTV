import SwiftUI

struct AccountsScreen: View {
    @Environment(LibraryStore.self) private var store
    @State private var adding = false
    @State private var removal: Account?
    var body: some View {
        List {
            Section("Accounts") {
                ForEach(store.accounts) { account in
                    Button { store.selectAccount(account.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle").font(.title2)
                            VStack(alignment: .leading) {
                                Text(account.name).font(.headline)
                                Text(URL(string: account.server)?.host ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.account?.id == account.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.accent) }
                        }
                    }.buttonStyle(.plain)
                        .swipeActions { Button(role: .destructive) { removal = account } label: { Label("Remove", systemImage: "trash") } }
                }
                Button { adding = true } label: { Label("Add Account", systemImage: "plus.circle") }
            }
            if let error = store.error { Text(error).foregroundStyle(.secondary) }
        }
        .disabled(store.mediaBusy || store.loading || store.connecting)
        .navigationTitle("Accounts")
        .sheet(isPresented: $adding) { NavigationStack { AddAccountScreen() } }
        .alert("Remove Account?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("Remove", role: .destructive) {
                if let removal { store.removeAccount(removal.id) }
                removal = nil
            }
            Button("Cancel", role: .cancel) { removal = nil }
        } message: { Text("This removes the saved login from this device.") }
    }
}

private struct AddAccountScreen: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var server = ""
    @State private var user = ""
    @State private var password = ""
    var body: some View {
        Form {
            TextField("Account Name", text: $name)
            TextField("Server code or URL", text: $server).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Username", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password)
            if let error = store.error { Text(error).foregroundStyle(.red) }
            Button("Sign in") {
                Task {
                    await store.signIn(server: server, user: user, password: password, displayName: name)
                    if store.error == nil { dismiss() }
                }
            }.disabled(store.connecting || user.isEmpty || password.isEmpty || server.isEmpty)
            if store.connecting { ProgressView() }
        }
        .navigationTitle("Add Account")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(store.connecting) } }
        .interactiveDismissDisabled(store.connecting)
    }
}
