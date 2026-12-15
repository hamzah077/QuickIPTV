import SwiftUI

/// Motion presets. Springs are smooth and interruptible; Reduce Motion swaps them for short fades.
enum Motion {
    static let standard = Animation.smooth(duration: 0.35)
    static let snappy = Animation.snappy(duration: 0.25)
    static let hero = Animation.smooth(duration: 0.6)
    static let fade = Animation.easeInOut(duration: 0.25)

    @MainActor static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// Use for `withAnimation` from non-view code.
    @MainActor static func pick(_ a: Animation) -> Animation { reduceMotion ? fade : a }
}

/// Subtle press-lift for every tappable lockup: scales down a touch, lifts back on release, pointer hover on iPad.
struct LiftButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
            .contentShape(.rect)
            .hoverEffect(.lift)
    }
}

extension ButtonStyle where Self == LiftButtonStyle {
    static var lift: LiftButtonStyle { LiftButtonStyle() }
}
