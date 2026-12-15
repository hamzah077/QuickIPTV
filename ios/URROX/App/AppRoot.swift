import SwiftUI

/// New application root: sign-in → first library build → main shell, with the full-screen player above everything.
struct AppRoot: View {
    @Environment(AppModel.self) private var model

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
        .task(id: model.currentId) { await model.loadAll() }
        .onAppear { KeyboardDismisser.shared.install() }
    }
}
