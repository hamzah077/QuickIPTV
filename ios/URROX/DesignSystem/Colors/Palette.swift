import SwiftUI
import UIKit

// 0.5s: artwork floating on near-black — the screen is the cinema, chrome recedes.
// Seed hue 352° (generate_palette.py, analogous, WCAG AA) — URROX's own brand red, not Apple's.

/// Colors derived from one seed hue. Every color adapts to light / dark automatically.
enum Palette {
    private static func dynamic(_ dark: UIColor, _ light: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    private static func hsb(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat) -> UIColor { UIColor(hue: h, saturation: s, brightness: b, alpha: 1) }

    /// Brand red (play progress, live badge, selection accents).
    static let brand = dynamic(hsb(0.9778, 0.70, 0.83), hsb(0.9778, 0.65, 0.55))
    /// Page background: true black in dark mode (OLED cinema), clean white in light.
    static let canvas = dynamic(.black, .systemBackground)
    /// Raised surfaces (cards, placeholders, grouped rows).
    static let surface = dynamic(hsb(0.9778, 0.05, 0.11), hsb(0.9778, 0.02, 0.96))
    /// Slightly lighter surface for nested elements.
    static let surfaceHigh = dynamic(hsb(0.9778, 0.06, 0.17), hsb(0.9778, 0.03, 0.92))
    /// Artwork placeholder.
    static let placeholder = dynamic(UIColor(white: 0.13, alpha: 1), UIColor(white: 0.90, alpha: 1))
    static let textPrimary = Color.primary
    static let textSecondary = Color.secondary
    /// Live indicator — semantic, always red.
    static let live = Color(hue: 0.0, saturation: 0.78, brightness: 0.90)
    static let success = Color(hue: 0.3889, saturation: 0.65, brightness: 0.70)
    static let warning = Color(hue: 0.1111, saturation: 0.75, brightness: 0.90)
}
