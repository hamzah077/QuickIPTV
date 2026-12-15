import SwiftUI

/// The app's frame. One adaptive TabView:
/// • iPhone / compact width — Liquid Glass tab bar (Home, Live TV, Movies, Series, Search) + profile button for the library.
/// • iPad / regular width — sidebar with the same tabs plus a Library section and Settings.
struct MainShell: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    private let router = AppRouter.shared

    var body: some View {
        @Bindable var router = router
        TabView(selection: Binding(get: { router.tab }, set: { router.select($0) })) {
            Tab("Home", systemImage: "play.house", value: AppTab.home) { stack(.home) }
            Tab("Live TV", systemImage: "dot.radiowaves.left.and.right", value: AppTab.live) { stack(.live) }
            Tab("Movies", systemImage: "film", value: AppTab.movies) { stack(.movies) }
            Tab("Series", systemImage: "tv", value: AppTab.series) { stack(.series) }
            TabSection("Library") {
                Tab("Favorites", systemImage: "heart", value: AppTab.favorites) { stack(.favorites) }
                    .tabPlacement(.sidebarOnly)
                Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) { stack(.history) }
                    .tabPlacement(.sidebarOnly)
                Tab("Downloads", systemImage: "arrow.down.circle", value: AppTab.downloads) { stack(.downloads) }
                    .tabPlacement(.sidebarOnly)
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { stack(.settings) }
                .tabPlacement(.sidebarOnly)
            Tab(value: AppTab.search, role: .search) { stack(.search) }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(isPresented: $router.showsProfile) { ProfileSheet() }
        .onChange(of: sizeClass) { _, c in
            // A sidebar-only destination can't stay selected when the window becomes compact.
            if c == .compact, [.favorites, .history, .downloads, .settings].contains(router.tab) {
                router.tab = .home
                router.showsProfile = true
            }
        }
    }

    private func stack(_ tab: AppTab) -> some View {
        TabStack(tab: tab, compact: sizeClass == .compact)
    }
}

/// One tab: its own NavigationStack, path and zoom namespace.
private struct TabStack: View {
    let tab: AppTab
    let compact: Bool
    @Namespace private var zoom
    private let router = AppRouter.shared

    var body: some View {
        NavigationStack(path: router.path(tab)) {
            TabRootView(tab: tab)
                .navigationDestination(for: Route.self) { RouteView(route: $0) }
                .toolbar {
                    if compact && [.home, .live, .movies, .series].contains(tab) {
                        ToolbarItem(placement: .topBarTrailing) { ProfileButton() }
                    }
                }
        }
        .environment(\.zoomNamespace, zoom)
    }
}

/// Root screen of each tab.
struct TabRootView: View {
    let tab: AppTab
    var body: some View {
        switch tab {
        case .home: HomeScreen()
        case .live: LiveScreen()
        case .movies: LibraryBrowseScreen(kind: .movies)
        case .series: LibraryBrowseScreen(kind: .series)
        case .search: SearchScreen()
        case .favorites: InterimScreen(title: "Favorites")
        case .history: InterimScreen(title: "History")
        case .downloads: InterimScreen(title: "Downloads")
        case .settings: InterimScreen(title: "Settings")
        }
    }
}

/// Every push destination.
struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case .vod(let v, let origin):
            DetailScreen(vod: v)
                .zoomDestination(origin + v.id)
        case .library(let kind, let categoryId, let title): LibraryGridScreen(kind: kind, categoryId: categoryId, title: title)
        case .channel(let ch): ChannelDetailScreen(channel: ch)
        case .guide(let categoryId): GuideScreen(categoryId: categoryId)
        case .accounts: AccountsScreen()
        case .accountDetails(let id): AccountDetailsScreen(accountId: id)
        case .favorites: InterimScreen(title: "Favorites")
        case .history: InterimScreen(title: "History")
        case .downloads: InterimScreen(title: "Downloads")
        case .settings: InterimScreen(title: "Settings")
        }
    }
}

/// Build-stage scaffold, replaced screen by screen (tracked in REBUILD.md; none may remain at merge).
struct InterimScreen: View {
    let title: LocalizedStringKey
    var body: some View { Text(title).font(.largeTitle.bold()).navigationTitle(title) }
}

/// Avatar button (iPhone): opens the profile / library sheet.
struct ProfileButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { AppRouter.shared.showsProfile = true } label: {
            AccountAvatar(name: model.current?.name ?? "U", size: 32)
        }
        .accessibilityLabel(Text("Profile and Library"))
    }
}

/// iPhone library hub: current account, Favorites, History, Downloads, Settings, Accounts.
struct ProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let a = model.current {
                    Section {
                        NavigationLink(value: Route.accountDetails(a.id)) {
                            HStack(spacing: 14) {
                                AccountAvatar(name: a.name, size: 52)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.title3.weight(.bold))
                                    Text(a.username).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                Section {
                    NavigationLink(value: Route.favorites) { Label("Favorites", systemImage: "heart") }
                    NavigationLink(value: Route.history) { Label("Watch History", systemImage: "clock.arrow.circlepath") }
                    NavigationLink(value: Route.downloads) { Label("Downloads", systemImage: "arrow.down.circle") }
                }
                Section {
                    NavigationLink(value: Route.accounts) { Label("Accounts", systemImage: "person.2") }
                    NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape") }
                }
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { RouteView(route: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }
}
