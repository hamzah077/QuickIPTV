import SwiftUI

struct LoginScreen: View {
    @Environment(LibraryStore.self) private var store
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 24) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 64)).foregroundStyle(Brand.accent)
                    Text("URROX GPT").font(.largeTitle.bold())
                    Text("Connect your library").foregroundStyle(.secondary)
                    VStack(spacing: 14) {
                        TextField("Server code or URL", text: $server)
                            .textContentType(.URL).keyboardType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Username", text: $username)
                            .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password", text: $password).textContentType(.password)
                    }
                    .textFieldStyle(.roundedBorder)
                    if let error = store.error { Text(error).foregroundStyle(.red).font(.footnote) }
                    Button {
                        Task { await store.signIn(server: server, user: username, password: password) }
                    } label: {
                        HStack {
                            if store.connecting { ProgressView() }
                            Text("Sign in").fontWeight(.semibold)
                        }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.connecting)
                    if !store.accounts.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Saved Accounts").font(.headline)
                            ForEach(store.accounts) { account in
                                Button { store.selectAccount(account.id) } label: {
                                    Label(account.name, systemImage: "person.crop.circle").frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.glass).disabled(store.connecting)
                            }
                        }
                    }
                }
                .padding(30).frame(maxWidth: 440).frame(maxWidth: .infinity)
                .frame(minHeight: g.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background {
            LinearGradient(colors: [Brand.accent.opacity(0.12), Color(uiColor: .systemBackground)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}
