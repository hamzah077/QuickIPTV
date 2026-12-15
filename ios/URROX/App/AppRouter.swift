import SwiftUI
import Observation

/// Top-level destinations. On iPhone the first five are the tab bar; the library ones live
/// in the profile sheet. On iPad (sidebar) every destination is a sidebar item.
enum LibraryKind: String, Hashable { case movies, series }

enum AppTab: String, Hashable, CaseIterable {
    case home, live, movies, series, search
    case favorites, history, downloads, settings
}

/// Push destinations inside a tab's NavigationStack (lightweight, Hashable values only).
enum Route: Hashable {
    /// origin: which shelf/grid opened it (keeps zoom-transition sources unique when an item appears twice).
    case vod(Vod, origin: String = "")
    /// Full grid for a library (movies / series), optionally one category.
    case library(LibraryKind, categoryId: String? = nil, title: String = "")
    case channel(Channel)
    case guide(categoryId: String?)
    case accounts
    case accountDetails(String)
    case favorites
    case history
    case downloads
    case settings
    case backup
    case epgSources
}

/// One navigation path per tab, so switching tabs keeps each tab's place.
@MainActor @Observable
final class AppRouter {
    static let shared = AppRouter()
    var tab: AppTab = .home
    var paths: [AppTab: [Route]] = [:]
    /// iPhone: profile / library sheet.
    var showsProfile = false

    func path(_ t: AppTab) -> Binding<[Route]> {
        Binding(get: { self.paths[t] ?? [] }, set: { self.paths[t] = $0 })
    }
    func push(_ r: Route, in t: AppTab? = nil) {
        let target = t ?? tab
        paths[target, default: []].append(r)
        if t != nil { tab = target }
    }
    /// Re-selecting the current tab pops it to the root (standard iOS behavior).
    func select(_ t: AppTab) {
        if t == tab { paths[t] = [] }
        tab = t
    }
}

extension EnvironmentValues {
    /// Namespace of the current tab's NavigationStack, for poster → detail zoom transitions.
    @Entry var zoomNamespace: Namespace.ID? = nil
}

extension View {
    /// Marks a lockup as the zoom source for a Route.vod push.
    @ViewBuilder func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if let ns { matchedTransitionSource(id: id, in: ns) } else { self }
    }
}

private struct ZoomDestination: ViewModifier {
    let id: String
    @Environment(\.zoomNamespace) private var ns
    func body(content: Content) -> some View {
        if let ns { content.navigationTransition(.zoom(sourceID: id, in: ns)) } else { content }
    }
}

extension View {
    /// Destination side of the poster zoom (falls back to the standard push outside a tab stack).
    func zoomDestination(_ id: String) -> some View { modifier(ZoomDestination(id: id)) }
}
