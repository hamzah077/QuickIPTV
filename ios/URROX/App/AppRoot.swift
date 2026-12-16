import SwiftUI

/// New application root: sign-in → first library build → main shell, with the full-screen player above everything.
struct AppRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var pc
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rootHeight: CGFloat = 1000

    var body: some View {
        Group {
            if model.current == nil {
                LoginScreen()
            } else if model.updFull {
                LibraryRefreshView(fullScreen: true)
            } else {
                MainShell()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas.ignoresSafeArea())
        .providesLayoutMetrics()
        .animation(Motion.standard, value: model.current == nil)
        .animation(Motion.standard, value: model.updFull)
        .sheet(isPresented: Binding(get: { model.updPopup }, set: { model.updPopup = $0 })) {
            LibraryRefreshView(fullScreen: false)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay {
            if pc.req != nil && pc.fullscreen {
                // Reference: a black cover slides up from the bottom edge (≈0.22 s) and back down on close.
                // Offset by the whole screen (+ margin): .move(edge:) moves only the view's own height and
                // left the parts drawn past the safe area visible as a strip (legacy note).
                PlayerScreen()
                    .transition(reduceMotion ? .opacity : .offset(y: rootHeight + 80))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rootHeight = $0 }
        .animation(reduceMotion ? Motion.fade : Motion.playerPresent, value: pc.req != nil && pc.fullscreen)
        .onChange(of: phase) { _, p in
            MediaCoordinator.shared.appActive = p == .active
            if p != .active { MediaCoordinator.shared.stopTrailers() }
            else { Task { await model.refreshIfDue() } }
        }
        .task(id: model.currentId) { await model.loadAll() }
        .onAppear { KeyboardDismisser.shared.install() }
    }
}
