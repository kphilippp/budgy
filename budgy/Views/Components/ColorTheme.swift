import SwiftUI

/// The color themes you can choose in Settings. A theme changes every color except the ones that mean something
/// (over, close to a limit, on track). It has nothing to do with the Home Screen icon, which is `LogoStyle`.
nonisolated enum ColorTheme: String, CaseIterable, Identifiable, Sendable {
    case original, fresh, miami, sunset, ocean, citrus, sorbet, neon, newsprint

    var id: String { rawValue }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    var detail: String {
        switch self {
        case .original: "Deep greens and earth"
        case .fresh: "Violet, blue and amber"
        case .miami: "Hot pink and turquoise"
        case .sunset: "Crimson, orange and plum"
        case .ocean: "Nothing but blues"
        case .citrus: "Orange, lemon and lime"
        case .sorbet: "Soft pastels"
        case .neon: "Bright, best in the dark"
        case .newsprint: "Black, white and gray"
        }
    }

    /// The colors a theme picks. Everything else, dark mode included, is worked out from these in `ThemePalette`,
    /// which also nudges any stream its labels couldn't be read on.
    struct Recipe {
        var page: (light: UInt32, dark: UInt32)
        var bills, spending, saving, free, more: UInt32
        /// In the order of `BudgyColor.palette`: blue, green, orange, pink, purple, teal, indigo, red, yellow, mint, cyan, brown.
        var groups: [UInt32]
        /// Bright and pastel streams carry dark labels instead of white ones.
        var hasDarkLabels = false
        /// Dark mode is this theme's negative: pale streams with dark labels. For grays, which blur together otherwise.
        var flipsAtNight = false
    }

    /// Nil keeps the colors Budgy was designed with.
    var recipe: Recipe? {
        switch self {
        case .original: nil
        // Keeps Original's groceries, gas, entertainment, health and other.
        case .fresh: Recipe(
            page: (0xFFFFFF, 0x101216), bills: 0x5A3E9B, spending: 0x0A7EA4, saving: 0xB45309, free: 0xBFE3EE, more: 0x68707A,
            groups: [0x2C5F8A, 0x2F7A52, 0x7A4FBF, 0xC13584, 0x6B5A9A, 0x1F6F7A, 0x4A5F9A, 0x9A4A3A, 0x946400, 0x2F8576, 0x0B7FAB, 0x7A5A48])
        case .miami: Recipe(
            page: (0xFFF0F6, 0x1A0B2E), bills: 0xD6246E, spending: 0x007F99, saving: 0x6D3BE0, free: 0x9FEFE6, more: 0x8A6A8F,
            groups: [0x2563EB, 0x00855F, 0xD94A1E, 0xD6247F, 0x8B3FE8, 0x0B7D8C, 0x4F46E5, 0xE11D48, 0xA86500, 0x0E8A75, 0x0284C7, 0x9D4E6B])
        case .sunset: Recipe(
            page: (0xFFF3E8, 0x24101C), bills: 0x9B1C4A, spending: 0xC8400F, saving: 0x7A2E8E, free: 0xFFCF8A, more: 0x8A5A52,
            groups: [0x6B3FA0, 0xA45A00, 0xD1480B, 0xC2185B, 0x8E2A8B, 0x7C3A5E, 0x58308F, 0xB71C2B, 0x946400, 0x9A4F2C, 0xA03070, 0x7A3B22])
        case .ocean: Recipe(
            page: (0xEAF5FB, 0x061A2B), bills: 0x123C73, spending: 0x0077A8, saving: 0x0A7F86, free: 0xA9E3EE, more: 0x56707F,
            groups: [0x1D5FA8, 0x0B7F73, 0x2F6FDB, 0x4A57C4, 0x5B4BB0, 0x2A7D91, 0x27408B, 0x0E4F6E, 0x3B7A57, 0x12857A, 0x0284B8, 0x3F5F7F])
        case .citrus: Recipe(
            page: (0xFFFBE6, 0x17180A), bills: 0xFF8A3D, spending: 0xFFC72E, saving: 0xA3D944, free: 0xE9E3B8, more: 0xC9C3A0,
            groups: [0x7CCBEA, 0x7FCB4B, 0xFF9F45, 0xFF8FA0, 0xC9A0E8, 0x5FD0B0, 0xA6B4F5, 0xFF7A5C, 0xFFD84A, 0xB5E48C, 0x8BDDE0, 0xE0B070],
            hasDarkLabels: true)
        case .sorbet: Recipe(
            page: (0xFDF7FB, 0x1D1924), bills: 0xFFB0A3, spending: 0xA5D8F3, saving: 0xCDB5F7, free: 0xE6E2D3, more: 0xCFC8D6,
            groups: [0x9CCBF2, 0xA9DDB3, 0xFFC89A, 0xFBB1D0, 0xD2B8F5, 0x9FDDD6, 0xB5BEF7, 0xF9A8A0, 0xF3DE8E, 0xBDE8CF, 0xA8E1EE, 0xDEC3AC],
            hasDarkLabels: true)
        case .neon: Recipe(
            page: (0xF6F7F9, 0x000000), bills: 0xFF5CA8, spending: 0x2BE58A, saving: 0x3FC3FF, free: 0xF0F36B, more: 0x9AA3AD,
            groups: [0x4DA3FF, 0x2BE58A, 0xFF9A3D, 0xFF5CA8, 0xC58BFF, 0x1FE0D0, 0x8F9BFF, 0xFF6B6B, 0xF7E83B, 0x7DF5B5, 0x35DAFF, 0xE0A96D],
            hasDarkLabels: true)
        case .newsprint: Recipe(
            page: (0xF7F3EA, 0x121110), bills: 0x1F1D1A, spending: 0x56524B, saving: 0x7A756B, free: 0xD5CEBF, more: 0x8C877C,
            groups: [0x7A756B, 0x4A4741, 0x33302C, 0x1F1D1A, 0x625E56, 0x6B6862, 0x55514A, 0x3A3733, 0x716C62, 0x2B2926, 0x504C45, 0x5E5A52],
            flipsAtNight: true)
        }
    }
}
