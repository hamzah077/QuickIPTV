import SwiftUI

/// Motion presets. Springs are smooth and interruptible; Reduce Motion swaps them for short fades.
enum Motion {
    static let standard = Animation.smooth(duration: 0.35)
    static let snappy = Animation.snappy(duration: 0.25)
    static let hero = Animation.smooth(duration: 0.6)
    static let fade = Animation.easeInOut(duration: 0.25)

    // Measured from the reference recording (120 fps) — see ios/MOTION_REFERENCE.md.
    /// Player cover slides up from the bottom (≈0.22 s) / down on close.
    static let playerPresent = Animation.spring(duration: 0.32, bounce: 0)
    static let playerDismiss = Animation.spring(duration: 0.28, bounce: 0)
    /// Continue Watching expansion inside the player (video + controls move up, list rises): ≈0.25–0.3 s.
    static let playerTray = Animation.spring(duration: 0.3, bounce: 0.06)
    /// Player controls fade in/out.
    static let chrome = Animation.smooth(duration: 0.25)
    /// Hero: teaser reveal only once playing / fade back to art.
    static let teaserReveal = Animation.smooth(duration: 0.6)
    static let teaserHide = Animation.smooth(duration: 0.45)
    /// Hero shading cross-fade while a teaser plays (legacy HeroShade 1.2 s).
    static let heroShade = Animation.easeInOut(duration: 1.2)
    /// Details content fades in once loaded (reference: ≈0.25 s after the zoom settles).
    static let contentReveal = Animation.easeOut(duration: 0.25)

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
