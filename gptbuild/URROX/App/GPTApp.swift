import SwiftUI

@main
struct GPTApp: App {
    init() { MPVEngine.recoverFromCrash() }
    @State private var library = LibraryStore()
    @State private var playback = PlaybackSession()
    @AppStorage("language") private var language = "en"
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(playback)
                .environment(\.locale, Locale(identifier: language))
                .environment(\.layoutDirection, language == "ar" ? .rightToLeft : .leftToRight)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .tint(Brand.accent)
        }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var playback
    var body: some View {
        Group {
            if store.account == nil { LoginScreen() }
            else { MainNavigation().id(store.account?.id) }
        }
        .overlay {
            if playback.request != nil {
                PlayerScreen().transition(.move(edge: .bottom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(edges: .bottom)
                    .zIndex(10)
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0), value: playback.request != nil)
        .task(id: store.account?.id) { await store.restoreCatalog() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { playback.save() }
        }
        #if DEBUG
        .task {
            guard QAConfiguration.enabled, store.account == nil else { return }
            await store.signIn(server: QAConfiguration.code, user: QAConfiguration.user, password: QAConfiguration.password)
        }
        #endif
    }
}
