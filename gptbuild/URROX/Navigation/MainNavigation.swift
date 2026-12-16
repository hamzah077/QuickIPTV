import SwiftUI

enum Destination: Hashable {
    case detail(Vod, String)
    case category(String, Bool, String)
}

struct MainNavigation: View {
    var body: some View {
        TabView {
            Tab("Home", systemImage: "play.house") { SectionStack { HomeScreen() } }
            Tab("Live TV", systemImage: "dot.radiowaves.left.and.right") { SectionStack { LiveScreen() } }
            Tab("Movies", systemImage: "film") { SectionStack { BrowseScreen(series: false) } }
            Tab("Series", systemImage: "tv") { SectionStack { BrowseScreen(series: true) } }
            Tab("Favorites", systemImage: "heart") { SectionStack { FavoritesScreen() } }
                .tabPlacement(.sidebarOnly)
            Tab("Downloads", systemImage: "arrow.down.circle") { SectionStack { DownloadsScreen() } }
                .tabPlacement(.sidebarOnly)
            Tab("History", systemImage: "clock") { SectionStack { HistoryScreen() } }
                .tabPlacement(.sidebarOnly)
            Tab("Settings", systemImage: "gearshape") { SectionStack { SettingsScreen() } }
                .tabPlacement(.sidebarOnly)
            Tab(role: .search) { SectionStack { SearchScreen() } }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}

private struct ZoomKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var cinemaNamespace: Namespace.ID? {
        get { self[ZoomKey.self] }
        set { self[ZoomKey.self] = newValue }
    }
}

struct SectionStack<Content: View>: View {
    @Namespace private var namespace
    @ViewBuilder var content: () -> Content
    var body: some View {
        NavigationStack {
            content()
                .navigationDestination(for: Destination.self) { route in
                    switch route {
                    case let .detail(vod, source):
                        DetailScreen(vod: vod).navigationTransition(.zoom(sourceID: source, in: namespace))
                    case let .category(id, series, name):
                        CategoryScreen(id: id, series: series, name: name)
                    }
                }
        }
        .environment(\.cinemaNamespace, namespace)
    }
}

struct ContentLink<Label: View>: View {
    @Environment(\.cinemaNamespace) private var namespace
    let vod: Vod
    let origin: String
    @ViewBuilder var label: () -> Label
    private var source: String { origin + ":" + LibraryStore.key(vod) }
    var body: some View {
        NavigationLink(value: Destination.detail(vod, source)) {
            if let namespace { label().matchedTransitionSource(id: source, in: namespace) }
            else { label() }
        }
        .buttonStyle(.plain)
    }
}
