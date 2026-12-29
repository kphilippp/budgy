import SwiftUI
import Testing
import UIKit
@testable import budgy

@Suite("Color styles")
struct ColorStyleTests {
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

    @Test("Labels and text are readable in every style, light and dark", arguments: ColorStyle.allCases)
    func readable(style: ColorStyle) {
        let palette = StylePalette(style)
        for mode in [UIUserInterfaceStyle.light, .dark] {
            for stream in [palette.bills, palette.spending, palette.saving] { #expect(contrast(.white, stream, mode) >= 4.5) }
            #expect(contrast(Color(light: 0x15211C, dark: 0x15211C), palette.free, mode) >= 7)
            #expect(contrast(palette.ink, palette.canvas, mode) >= 12)
            #expect(contrast(palette.inkSecondary, palette.canvas, mode) >= 4.5)
            #expect(contrast(palette.accentInk, palette.surface, mode) >= 4.5)
        }
    }

    @Test("Every style's icon is in the app", arguments: ColorStyle.allCases)
    func icons(style: ColorStyle) throws {
        guard let name = style.iconName else { return }
        let icons = try #require(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
        #expect((icons["CFBundleAlternateIcons"] as? [String: Any])?[name] != nil)
    }

    @Test("Turning a color and back changes nothing")
    func roundTrip() {
        for hex: UInt32 in [0x0F5A48, 0xA8D5C4, 0x4167B5, 0x0F1714, 0xFFFFFF] { #expect(OKLCH(hex).hex == hex) }
    }
}
