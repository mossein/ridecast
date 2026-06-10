import SwiftUI

/// Night Glass — the city after dark. Cool slate-indigo surfaces, a twilight-violet
/// accent (the colour of dusk bleeding into night), Liquid Glass for floating controls.
/// Pair with `.fontDesign(.rounded)` for the friendly geometric type.
///
/// Glass discipline: `.glassEffect` is reserved for the floating control layer over
/// varied content. Sheet and list content uses solid `nightCard` surfaces — never glass.
enum Theme {
    // Surfaces (darkest → most elevated)
    static let night = Color(red: 0.043, green: 0.051, blue: 0.078)     // #0B0D14 app/launch bg
    static let nightRaised = Color(red: 0.071, green: 0.078, blue: 0.122) // #12141F sheets/cards
    static let nightHigh = Color(red: 0.102, green: 0.114, blue: 0.169)   // #1A1D2B rows, console well

    // Twilight violet — THE accent. Must match RideLiveActivity's accent.
    static let accent = Color(red: 0.545, green: 0.486, blue: 0.965)     // #8B7CF6
    static let accentBright = Color(red: 0.655, green: 0.545, blue: 0.980) // #A78BFA
    static let accentDeep = Color(red: 0.388, green: 0.400, blue: 0.945)   // #6366F1 indigo
    static let accentGlow = accent.opacity(0.35)
    static let ember = accent.opacity(0.32)                              // past trails

    /// Indigo → violet sweep, used for the breathing Start button and accent fills.
    static let accentGradient = LinearGradient(
        colors: [accentDeep, accent, accentBright],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    // Text hierarchy on dark
    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.40)
    static let hairline = Color.white.opacity(0.10)

    // Glass tint conventions
    static let glassTintAccent = accent.opacity(0.16)
    static let glassTintNeutral = Color.white.opacity(0.04)

    // Radii scale — chip 12 / card 18 / panel 28. Spacing scale: 4 / 8 / 12 / 16 / 20 / 28.
    enum Radius {
        static let chip: CGFloat = 12
        static let card: CGFloat = 18
        static let panel: CGFloat = 28
    }
}

extension View {
    /// Solid raised card for sheet/list content (NOT for floating controls — those use glass).
    func nightCard(_ corner: CGFloat = Theme.Radius.card) -> some View {
        self
            .background(Theme.nightRaised, in: .rect(cornerRadius: corner))
            .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}
