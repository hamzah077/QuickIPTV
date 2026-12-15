import SwiftUI
import Observation

/// Top-level destinations. On iPhone the first five are the tab bar; the library ones live
/// in the profile sheet. On iPad (sidebar) every destination is a sidebar item.
enum AppTab: String, Hashable, CaseIterable {
    case home, live, movies, series, search
    case favorites, history, downloads, settings
}

/// Push destinations inside a tab's NavigationStack (lightweight, Hashable values only).
enum Route: Hashable {
    case vod(Vod)
    case accounts
    case accountDetails(String)
    case favorites
    case history
    case downloads
    case settings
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
