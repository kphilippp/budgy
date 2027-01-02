import SwiftUI
import UIKit

/// The color theme in use. Reading any color from a view's body makes that view follow a change.
@Observable
final class StyleStore {
    static let shared = StyleStore()

    private(set) var theme: ColorTheme
    private(set) var palette: ThemePalette
    /// Liquid Glass mode. See Glass.swift.
    var isGlass: Bool { didSet { UserDefaults.standard.set(isGlass, forKey: SettingsKeys.liquidGlass) } }

    private init() {
        let saved = UserDefaults.standard.string(forKey: SettingsKeys.theme).flatMap(ColorTheme.init) ?? .original
        theme = saved
        palette = .of(saved)
        isGlass = UserDefaults.standard.bool(forKey: SettingsKeys.liquidGlass)
    }

    func choose(_ new: ColorTheme) {
        guard new != theme else { return }
        theme = new
        palette = .of(new)
        UserDefaults.standard.set(new.rawValue, forKey: SettingsKeys.theme)
    }
}

/// Every color that changes with the theme.
struct ThemePalette {
    let canvas, surface, surfaceRaised, hairline: Color
    let ink, inkSecondary, inkTertiary, accentInk, control: Color
    let bills, spending, saving, free, more: Color
    /// Bills and saving for small marks on the page. Spending's is `control`.
    let billsMark, savingMark: Color
    /// Labels on every stream except `free`, which is pale in all themes.
    let onStream: Color
    let hasDarkLabels: Bool
    /// Streams by stored color name, and the same colors made readable on the page for icons.
    let streams, icons: [String: Color]

    static let darkLabel: UInt32 = 0x14211C
    private static let all = Dictionary(uniqueKeysWithValues: ColorTheme.allCases.map { ($0, $0.recipe.map { ThemePalette($0) } ?? ThemePalette()) })

    /// Worked out once: the theme list draws all of them.
    static func of(_ theme: ColorTheme) -> ThemePalette { all[theme] ?? ThemePalette() }

    private init(_ recipe: ColorTheme.Recipe) {
        let light = OKLCH(recipe.page.light), dark = OKLCH(recipe.page.dark)
        let label = (light: recipe.hasDarkLabels ? Self.darkLabel : 0xFFFFFF, dark: recipe.hasDarkLabels || recipe.flipsAtNight ? Self.darkLabel : 0xFFFFFF)

        /// The page's own hue at another lightness.
        func tint(_ lightness: Double, _ darkness: Double, strength: Double = 1) -> Color {
            Color(light: OKLCH(lightness: lightness, chroma: min(light.chroma * strength, 0.05), hue: light.hue).hex,
                  dark: OKLCH(lightness: darkness, chroma: min(dark.chroma * strength, 0.05), hue: dark.hue).hex)
        }
        func stream(_ hex: UInt32) -> (light: UInt32, dark: UInt32) {
            var night = OKLCH(hex)
            // Deep streams would sink into a dark page.
            if recipe.flipsAtNight { night.lightness = 1.1 - night.lightness } else if !recipe.hasDarkLabels { night.lightness = max(night.lightness + 0.04, 0.42 + (night.lightness - 0.2) * 0.4) }
            return (OKLCH(hex).readable(against: label.light, 4.6).hex, night.readable(against: label.dark, 4.6).hex)
        }
        func onPage(_ hex: UInt32, _ ratio: Double) -> Color {
            let tones = stream(hex)
            return Color(light: OKLCH(tones.light).readable(against: surfaceHex.light, ratio).hex, dark: OKLCH(tones.dark).readable(against: surfaceHex.dark, ratio).hex)
        }
        func color(_ hex: UInt32) -> Color { Color(light: stream(hex).light, dark: stream(hex).dark) }

        let surfaceHex = (light: OKLCH(lightness: light.lightness - 0.022, chroma: light.chroma * 1.3, hue: light.hue).hex,
                          dark: OKLCH(lightness: max(dark.lightness + 0.05, 0.2), chroma: dark.chroma, hue: dark.hue).hex)
        canvas = Color(light: recipe.page.light, dark: recipe.page.dark)
        surface = Color(light: surfaceHex.light, dark: surfaceHex.dark)
        surfaceRaised = tint(min(light.lightness + 0.02, 1), max(dark.lightness + 0.08, 0.24))
        hairline = tint(light.lightness - 0.075, max(dark.lightness + 0.12, 0.3), strength: 1.5)
        ink = tint(0.23, 0.96, strength: 1.5)
        inkSecondary = tint(0.46, 0.75, strength: 1.5)
        inkTertiary = tint(0.58, 0.61, strength: 1.5)
        accentInk = onPage(recipe.spending, 4.6)
        control = onPage(recipe.spending, 3)
        billsMark = onPage(recipe.bills, 3)
        savingMark = onPage(recipe.saving, 3)
        bills = color(recipe.bills)
        spending = color(recipe.spending)
        saving = color(recipe.saving)
        more = color(recipe.more)
        free = Color(light: recipe.free, dark: recipe.free)
        onStream = Color(light: label.light, dark: label.dark)
        hasDarkLabels = recipe.hasDarkLabels
        let named = Array(zip(BudgyColor.palette, recipe.groups)) + [("gray", recipe.more)]
        streams = Dictionary(uniqueKeysWithValues: named.map { ($0, color($1)) })
        icons = Dictionary(uniqueKeysWithValues: named.map { ($0, onPage($1, 4.6)) })
    }

    /// The colors Budgy was designed with, by hand.
    private init() {
        canvas = Color(light: 0xFFFFFF, dark: 0x0F1714)
        surface = Color(light: 0xF6F9F7, dark: 0x18231E)
        surfaceRaised = Color(light: 0xFFFFFF, dark: 0x1E2B25)
        hairline = Color(light: 0xE1E8E4, dark: 0x26332D)
        ink = Color(light: 0x15211C, dark: 0xEDF3EF)
        inkSecondary = Color(light: 0x5A6862, dark: 0x9CAAA3)
        inkTertiary = Color(light: 0x7C8983, dark: 0x74827B)
        accentInk = Color(light: 0x2E6E5E, dark: 0x4E9F88)
        bills = Color(light: 0x7A3E2E, dark: 0xA4573F)
        spending = Color(light: 0x0F5A48, dark: 0x1B7A62)
        control = spending
        saving = Color(light: 0x2C4A86, dark: 0x4167B5)
        billsMark = bills
        savingMark = saving
        free = Color(light: 0xA8D5C4, dark: 0xA8D5C4)
        more = Color(light: 0x66756E, dark: 0x4D5C55)
        onStream = .white
        hasDarkLabels = false
        streams = [
            "green": Color(light: 0x2F7A52, dark: 0x3B9163), "teal": Color(light: 0x1F6F7A, dark: 0x2B8794),
            "blue": Color(light: 0x2C5F8A, dark: 0x3F79AD), "indigo": Color(light: 0x4A5F9A, dark: 0x5F78BB),
            "purple": Color(light: 0x6B5A9A, dark: 0x8370B8), "pink": Color(light: 0x8A3F5C, dark: 0xA8557A),
            "red": Color(light: 0x9A4A3A, dark: 0xB26150), "orange": Color(light: 0x8A5A1C, dark: 0xA06F2C),
            "yellow": Color(light: 0x6F6A1C, dark: 0x857F35), "mint": Color(light: 0x3F6B5F, dark: 0x528576),
            "cyan": Color(light: 0x2A6B86, dark: 0x38849F), "brown": Color(light: 0x7A5A48, dark: 0x93705C)
        ]
        icons = [
            "blue": .lake, "green": .moss, "orange": .ochre, "pink": .rosehip, "purple": .heather, "teal": .eucalyptus, "indigo": .dusk,
            "red": .clay, "yellow": .wheat, "mint": .sage, "cyan": .glacier, "brown": .bark, "gray": .stone
        ]
    }
}

/// A color by lightness, strength and hue, the way eyes see them: same lightness, same contrast, whatever the hue.
struct OKLCH {
    var lightness, chroma, hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    init(_ hex: UInt32) {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(16), g = linear(8), b = linear(0)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let c = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let degrees = atan2(c, a) * 180 / .pi
        self.init(lightness: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, chroma: hypot(a, c), hue: degrees < 0 ? degrees + 360 : degrees)
    }

    func turned(to hue: Double, chroma: Double? = nil) -> OKLCH { OKLCH(lightness: lightness, chroma: chroma ?? self.chroma, hue: hue) }

    /// How bright it looks, from 0 to 1.
    private var luminance: Double { zip(OKLCH(hex).linear, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + min(max($1.0, 0), 1) * $1.1 } }

    /// The same color, made darker or lighter only until it stands out from `other` by `ratio`.
    func readable(against other: UInt32, _ ratio: Double) -> OKLCH {
        let behind = OKLCH(other).luminance, step = behind > 0.18 ? -0.005 : 0.005
        var color = self
        func contrast() -> Double {
            let own = color.luminance
            return (max(own, behind) + 0.05) / (min(own, behind) + 0.05)
        }
        while contrast() < ratio, (0.02...0.99).contains(color.lightness) { color.lightness += step }
        return color
    }

    /// The closest color a screen can show: strength gives way, never lightness or hue.
    var hex: UInt32 {
        var color = self
        while color.chroma > 0, color.linear.contains(where: { $0 < -0.0005 || $0 > 1.0005 }) { color.chroma = max(color.chroma - 0.002, 0) }
        return color.linear.reduce(0) { hex, value in
            let value = min(max(value, 0), 1), encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return hex << 8 | UInt32((encoded * 255).rounded())
        }
    }

    private var linear: [Double] {
        let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        ]
    }
}
