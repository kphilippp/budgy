import SwiftUI

/// The color themes you can choose in Settings. A theme changes every color except the ones that mean something
/// (over, close to a limit, on track). It has nothing to do with the Home Screen icon, which is `LogoStyle`.
nonisolated enum ColorTheme: String, CaseIterable, Identifiable, Sendable {
    case original, fresh, miami, sunset, ocean, citrus, sorbet, neon, newsprint
    // From palettes on coolors.co.
    case canyon, olive, regatta, mauve, berry
    case matcha, seashell, espresso, peacock, poolside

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
        case .canyon: "Terracotta, teal and sand"
        case .olive: "Olive, cream and caramel"
        case .regatta: "Navy, deep red and steel blue"
        case .mauve: "Dusty rose and quiet violet"
        case .berry: "Raspberry, wine and peach"
        case .matcha: "Soft green tea and oat"
        case .seashell: "Pale teal and coral"
        case .espresso: "Coffee, leather and cream"
        case .peacock: "Deep teal into plum"
        case .poolside: "Sky blue and marigold"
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
        // coolors.co/palette/264653-2a9d8f-e9c46a-f4a261-e76f51
        case .canyon: Recipe(
            page: (0xFBF5EA, 0x14202A), bills: 0xC4512F, spending: 0x1F7A70, saving: 0x264653, free: 0xF3DDA0, more: 0x7A7568,
            groups: [0x2F6277, 0x4F7A4A, 0xB5651D, 0xB04A5A, 0x6D5470, 0x1F7A70, 0x3D5273, 0xB8432A, 0x8F6A14, 0x3E7F66, 0x2B7C8C, 0x85583A])
        // coolors.co/palette/606c38-283618-fefae0-dda15e-bc6c25
        case .olive: Recipe(
            page: (0xFCFAEC, 0x1B1F12), bills: 0xA4581A, spending: 0x606C38, saving: 0x283618, free: 0xEBCB9A, more: 0x7D7A62,
            groups: [0x4F6B6A, 0x4B6B2F, 0xB0651F, 0xA0563F, 0x6E5360, 0x3F6B52, 0x4C5740, 0x8F3F1F, 0x857016, 0x6F7F4A, 0x5A7560, 0x7A5230])
        // coolors.co/palette/780000-c1121f-fdf0d5-003049-669bbc
        case .regatta: Recipe(
            page: (0xF3F7FA, 0x081B2A), bills: 0x9B1420, spending: 0x003049, saving: 0x3F7299, free: 0xF3DFB5, more: 0x6F7780,
            groups: [0x3F7299, 0x3F6F5E, 0xA8542A, 0xA83A4A, 0x5A4A78, 0x2C6E7F, 0x2B4A7A, 0x9B1420, 0x8A6A1F, 0x4A7F7A, 0x2F7FA6, 0x74503F])
        // coolors.co/palette/22223b-4a4e69-9a8c98-c9ada7-f2e9e4
        case .mauve: Recipe(
            page: (0xF5EEEA, 0x1D1C2B), bills: 0x8C5F63, spending: 0x4A4E69, saving: 0x7A6A86, free: 0xDCC7C1, more: 0x77707A,
            groups: [0x566A8A, 0x5F7466, 0x96694F, 0x96607A, 0x77649A, 0x54717A, 0x55598A, 0x8F5255, 0x7D7048, 0x63807A, 0x5D7D94, 0x7D665C])
        // coolors.co/palette/f9dbbd-ffa5ab-da627d-a53860-450920
        case .berry: Recipe(
            page: (0xFFF1EC, 0x2A0A18), bills: 0x5C1030, spending: 0xB03A63, saving: 0xC4604A, free: 0xFFC3BE, more: 0x8C6670,
            groups: [0x7A4A78, 0x7A6038, 0xC0603A, 0xC7446F, 0x8A3F72, 0x5F5468, 0x643A6A, 0xA82838, 0x96692A, 0x8A5F5A, 0x96557F, 0x7A4438])
        // coolors.co/palette/f0ead2-dde5b6-adc178-a98467-6c584c
        case .matcha: Recipe(
            page: (0xF7F4E4, 0x1A1C12), bills: 0xC79F80, spending: 0xADC178, saving: 0xDCC9A3, free: 0xE9EDC9, more: 0xBDB8A4,
            groups: [0xA9C0C4, 0xADC178, 0xDDB07A, 0xDDB0A0, 0xC2B2BC, 0x9CC0A6, 0xB0B6C0, 0xD09A80, 0xDCCF7E, 0xC4D6A0, 0xB0CFC0, 0xC09C7E],
            hasDarkLabels: true)
        // coolors.co/palette/006d77-83c5be-edf6f9-ffddd2-e29578
        case .seashell: Recipe(
            page: (0xEDF6F9, 0x0C2226), bills: 0xE29578, spending: 0x83C5BE, saving: 0xFFC9B5, free: 0xD3EAE7, more: 0xB7C4C6,
            groups: [0x93BFD6, 0x9CCBA4, 0xF0AE84, 0xF5B3B0, 0xC6B8DA, 0x6DBDB6, 0xA9B9DD, 0xEC9583, 0xEBCF95, 0xB2DDCB, 0x96D3DC, 0xD0AC98],
            hasDarkLabels: true)
        // coolors.co/palette/6f1d1b-bb9457-432818-99582a-ffe6a7
        case .espresso: Recipe(
            page: (0xF8EFDD, 0x1E130C), bills: 0x6F1D1B, spending: 0x99582A, saving: 0x432818, free: 0xFFE6A7, more: 0x80705E,
            groups: [0x5B6670, 0x6B6B34, 0xA85F22, 0x99505A, 0x6B4653, 0x566A5C, 0x54485A, 0x8A2A20, 0x8C6A1C, 0x74754F, 0x6B7A78, 0x6A4426])
        // coolors.co/palette/006466-065a60-0b525b-144552-1b3a4b-212f45-272640-312244-3e1f47-4d194d
        case .peacock: Recipe(
            page: (0xF1F1F7, 0x14182A), bills: 0x5A1E5A, spending: 0x006466, saving: 0x3B3468, free: 0xA9D6D3, more: 0x66707E,
            groups: [0x2A5680, 0x1F6E54, 0x8A5A3C, 0x8C3A72, 0x6A3A86, 0x0B6E70, 0x3E4A86, 0x8A2F4E, 0x6F6A34, 0x2F7F78, 0x1B6A86, 0x6A4A5C])
        // coolors.co/palette/8ecae6-219ebc-023047-ffb703-fb8500
        case .poolside: Recipe(
            page: (0xF1FAFE, 0x021B29), bills: 0xFB8500, spending: 0x3FB0CF, saving: 0xFFB703, free: 0xCDE9F5, more: 0xB4C3CC,
            groups: [0x7DB8E8, 0x8CCF9E, 0xFFA040, 0xFF9F95, 0xB9B4EC, 0x4FC3BE, 0x94A8E8, 0xFF8061, 0xFFC933, 0xA5DFC8, 0x8ECAE6, 0xDDB283],
            hasDarkLabels: true)
        }
    }
}
