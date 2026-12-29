import SwiftUI
import UIKit

// Budgy's palette: plain paper, deep green ink, and one deep color per stream.
// Every color resolves separately for light and dark mode. Rules: .claude/skills/budgy-design/SKILL.md

extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Color {
    /// A color with separate light- and dark-mode values.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }

    // MARK: Surfaces

    /// The page: white in light mode, deep green-black in dark mode.
    static let canvas = Color(light: 0xFFFFFF, dark: 0x0F1714)
    /// Panels that sit on the canvas.
    static let surface = Color(light: 0xF6F9F7, dark: 0x18231E)
    /// Things that float above panels (the swipe card, sheets' fields).
    static let surfaceRaised = Color(light: 0xFFFFFF, dark: 0x1E2B25)
    /// Panel edges and dividers.
    static let hairline = Color(light: 0xE1E8E4, dark: 0x26332D)

    // MARK: Ink

    static let ink = Color(light: 0x15211C, dark: 0xEDF3EF)
    static let inkSecondary = Color(light: 0x5A6862, dark: 0x9CAAA3)
    static let inkTertiary = Color(light: 0x7C8983, dark: 0x74827B)

    // MARK: Organic hues (categories, goals, accounts, semantics)

    static let spruce = Color(light: 0x2E6E5E, dark: 0x4E9F88)
    static let moss = Color(light: 0x46784E, dark: 0x8DBF8F)
    static let ochre = Color(light: 0x9C6129, dark: 0xDDA46E)
    static let clay = Color(light: 0xA8472F, dark: 0xE58C76)
    static let lake = Color(light: 0x3B6A8C, dark: 0x86B0CF)
    static let heather = Color(light: 0x6E5A92, dark: 0xB3A3D6)
    static let rosehip = Color(light: 0xA0506A, dark: 0xDE9AAE)
    static let dusk = Color(light: 0x4D5A92, dark: 0x9FA8DE)
    static let wheat = Color(light: 0x857020, dark: 0xD8C27A)
    static let glacier = Color(light: 0x2E7A89, dark: 0x86C4CF)
    static let sage = Color(light: 0x4D7E6C, dark: 0xA3CDB9)
    static let bark = Color(light: 0x7A5A44, dark: 0xC4A189)
    static let eucalyptus = Color(light: 0x2F7A73, dark: 0x7CC2BA)
    static let stone = Color(light: 0x66706C, dark: 0x9CA6A2)

    // MARK: Streams (deep enough in both modes to carry white labels)

    static let streamBills = Color(light: 0x7A3E2E, dark: 0xA4573F)
    static let streamSpending = Color(light: 0x0F5A48, dark: 0x1B7A62)
    static let streamSaving = Color(light: 0x2C4A86, dark: 0x4167B5)
    /// Money with no job yet. Pale: its labels are dark.
    static let streamFree = Color(light: 0xA8D5C4, dark: 0xA8D5C4)
    static let streamMore = Color(light: 0x66756E, dark: 0x4D5C55)

    /// The stream for a group or goal, by its stored color name.
    static func stream(named name: String) -> Color {
        switch name {
        case "green": Color(light: 0x2F7A52, dark: 0x3B9163)
        case "teal": Color(light: 0x1F6F7A, dark: 0x2B8794)
        case "blue": Color(light: 0x2C5F8A, dark: 0x3F79AD)
        case "indigo": Color(light: 0x4A5F9A, dark: 0x5F78BB)
        case "purple": Color(light: 0x6B5A9A, dark: 0x8370B8)
        case "pink": Color(light: 0x8A3F5C, dark: 0xA8557A)
        case "red": Color(light: 0x9A4A3A, dark: 0xB26150)
        case "orange": Color(light: 0x8A5A1C, dark: 0xA06F2C)
        case "yellow": Color(light: 0x6F6A1C, dark: 0x857F35)
        case "mint": Color(light: 0x3F6B5F, dark: 0x528576)
        case "cyan": Color(light: 0x2A6B86, dark: 0x38849F)
        case "brown": Color(light: 0x7A5A48, dark: 0x93705C)
        default: streamMore
        }
    }

    // MARK: Semantics

    /// Money that is safe, saved, or on track.
    static let positive = moss
    /// Approaching a limit, due soon, needs a look.
    static let caution = ochre
    /// Over budget, negative, late.
    static let negative = clay
}

// Dot syntax inside `foregroundStyle(_:)`, `fill(_:)`, `tint(_:)` and other ShapeStyle contexts.
extension ShapeStyle where Self == Color {
    static var canvas: Color { Color.canvas }
    static var surface: Color { Color.surface }
    static var surfaceRaised: Color { Color.surfaceRaised }
    static var hairline: Color { Color.hairline }
    static var ink: Color { Color.ink }
    static var inkSecondary: Color { Color.inkSecondary }
    static var inkTertiary: Color { Color.inkTertiary }
    static var spruce: Color { Color.spruce }
    static var moss: Color { Color.moss }
    static var ochre: Color { Color.ochre }
    static var clay: Color { Color.clay }
    static var lake: Color { Color.lake }
    static var heather: Color { Color.heather }
    static var rosehip: Color { Color.rosehip }
    static var dusk: Color { Color.dusk }
    static var wheat: Color { Color.wheat }
    static var glacier: Color { Color.glacier }
    static var sage: Color { Color.sage }
    static var bark: Color { Color.bark }
    static var eucalyptus: Color { Color.eucalyptus }
    static var stone: Color { Color.stone }
    static var positive: Color { Color.positive }
    static var caution: Color { Color.caution }
    static var negative: Color { Color.negative }
}
