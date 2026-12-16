import SwiftUI

@main
struct GPTApp: App {
    @State private var library = LibraryStore()
    @AppStorage("language") private var language = "en"
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(\.locale, Locale(identifier: language))
                .environment(\.layoutDirection, language == "ar" ? .rightToLeft : .leftToRight)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .tint(Brand.accent)
        }
    }
}

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    var body: some View {
        Group {
            if store.account == nil { LoginScreen() }
            else { MainNavigation().id(store.account?.id) }
        }
        .task(id: store.account?.id) { await store.restoreCatalog() }
    }
}
