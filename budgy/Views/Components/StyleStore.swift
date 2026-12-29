import SwiftUI
import UIKit

/// The color style in use. Reading any color from a view's body makes that view follow a change.
@Observable
final class StyleStore {
    static let shared = StyleStore()

    private(set) var style: ColorStyle
    private(set) var palette: StylePalette

    private init() {
        let saved = UserDefaults.standard.string(forKey: SettingsKeys.colorStyle).flatMap(ColorStyle.init) ?? .spruce
        style = saved
        palette = StylePalette(saved)
    }

    func choose(_ new: ColorStyle) {
        guard new != style else { return }
        style = new
        palette = StylePalette(new)
        UserDefaults.standard.set(new.rawValue, forKey: SettingsKeys.colorStyle)
    }
}

/// Every color that changes with the style: Budgy's own colors, turned to the style's place on the color wheel.
struct StylePalette {
    let canvas, surface, surfaceRaised, hairline: Color
    let ink, inkSecondary, inkTertiary, accentInk: Color
    let bills, spending, saving, free, more: Color

    init(_ style: ColorStyle) {
        let tones = style.tones, page = OKLCH(style.logo.background).hue, accent = OKLCH(style.logo.bottom).hue
        /// `chroma` nil keeps the original's strength, so neutrals stay neutral.
        func color(_ light: UInt32, _ dark: UInt32, _ hue: Double, chroma: Double? = nil) -> Color {
            guard tones != nil else { return Color(light: light, dark: dark) }
            return Color(light: OKLCH(light).turned(to: hue, chroma: chroma).hex, dark: OKLCH(dark).turned(to: hue, chroma: chroma).hex)
        }
        canvas = color(0xFFFFFF, 0x0F1714, page)
        surface = color(0xF6F9F7, 0x18231E, page)
        surfaceRaised = color(0xFFFFFF, 0x1E2B25, page)
        hairline = color(0xE1E8E4, 0x26332D, page)
        ink = color(0x15211C, 0xEDF3EF, page)
        inkSecondary = color(0x5A6862, 0x9CAAA3, page)
        inkTertiary = color(0x7C8983, 0x74827B, page)
        accentInk = color(0x2E6E5E, 0x4E9F88, tones?.spending.hue ?? 0, chroma: tones?.spending.chroma)
        bills = color(0x7A3E2E, 0xA4573F, tones?.bills.hue ?? 0, chroma: tones?.bills.chroma)
        spending = color(0x0F5A48, 0x1B7A62, tones?.spending.hue ?? 0, chroma: tones?.spending.chroma)
        saving = color(0x2C4A86, 0x4167B5, tones?.saving.hue ?? 0, chroma: tones?.saving.chroma)
        free = color(0xA8D5C4, 0xA8D5C4, accent, chroma: 0.07)
        more = color(0x66756E, 0x4D5C55, page)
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
