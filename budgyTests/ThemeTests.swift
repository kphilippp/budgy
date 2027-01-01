import SwiftUI
import Testing
import UIKit
@testable import budgy

@Suite("Themes and icons")
struct ThemeTests {
    private func contrast(_ a: Color, _ b: Color, _ mode: UIUserInterfaceStyle) -> Double {
        func luminance(_ color: Color) -> Double {
            var red = 0.0 as CGFloat, green = red, blue = red
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: mode)).getRed(&red, green: &green, blue: &blue, alpha: nil)
            let linear = [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let pair = [luminance(a), luminance(b)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    @Test("Labels and text are readable in every theme, light and dark", arguments: ColorTheme.allCases)
    func readable(theme: ColorTheme) {
        let palette = ThemePalette.of(theme)
        for mode in [UIUserInterfaceStyle.light, .dark] {
            for stream in [palette.bills, palette.spending, palette.saving] { #expect(contrast(palette.onStream, stream, mode) >= 4.5) }
            #expect(contrast(Color(light: ThemePalette.darkLabel, dark: ThemePalette.darkLabel), palette.free, mode) >= 7)
            #expect(contrast(palette.ink, palette.canvas, mode) >= 12)
            #expect(contrast(palette.inkSecondary, palette.canvas, mode) >= 4.5)
            #expect(contrast(palette.accentInk, palette.surface, mode) >= 4.5)
            #expect(contrast(palette.control, palette.canvas, mode) >= 2.9)
            for red in [Color.negative, .caution, .positive] { #expect(contrast(red, palette.canvas, mode) >= 4) }
            // Original's groups were picked by hand and stay as they were.
            guard theme != .original else { continue }
            for name in BudgyColor.palette {
                #expect(contrast(palette.onStream, palette.streams[name] ?? .clear, mode) >= 4.5, "\(name)")
                #expect(contrast(palette.icons[name] ?? .clear, palette.canvas, mode) >= 4.5, "\(name)")
            }
        }
    }

    @Test("The top icons stand out, and words stay readable over the Liquid Glass wash", arguments: ColorTheme.allCases)
    func glass(theme: ColorTheme) {
        let palette = ThemePalette.of(theme)
        for mode in [UIUserInterfaceStyle.light, .dark] {
            func fixed(_ color: Color) -> Color { Color(uiColor: UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: mode))) }
            for mark in [palette.billsMark, palette.control, palette.savingMark] { #expect(contrast(mark, palette.canvas, mode) >= 2.4) }
            for stream in [palette.bills, palette.spending, palette.saving] {
                let wash = fixed(palette.canvas).mix(with: fixed(stream), by: GlassWash.strength(isDark: mode == .dark))
                #expect(contrast(fixed(palette.ink), wash, mode) >= 7)
                #expect(contrast(fixed(palette.inkSecondary).mix(with: fixed(palette.ink), by: 0.35), wash, mode) >= 4.5)
            }
        }
    }

    @Test("Every theme has a color for every group", arguments: ColorTheme.allCases)
    func complete(theme: ColorTheme) {
        #expect(theme.recipe.map(\.groups.count) ?? 12 == BudgyColor.palette.count)
        for name in BudgyColor.palette { #expect(ThemePalette.of(theme).streams[name] != nil && ThemePalette.of(theme).icons[name] != nil) }
    }

    @Test("Every icon is in the app", arguments: LogoStyle.allCases)
    func icons(style: LogoStyle) throws {
        guard let name = style.iconName else { return }
        let icons = try #require(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
        #expect((icons["CFBundleAlternateIcons"] as? [String: Any])?[name] != nil)
    }

    @Test("Turning a color and back changes nothing")
    func roundTrip() {
        for hex: UInt32 in [0x0F5A48, 0xA8D5C4, 0x4167B5, 0x0F1714, 0xFFFFFF] { #expect(OKLCH(hex).hex == hex) }
    }
}
