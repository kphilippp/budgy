import SwiftUI

/// The color styles you can choose in Settings. Each one recolors the app and has a matching Home Screen icon.
/// `scripts/make-icons.sh` draws the icon files from this same list, so run it after changing a logo color.
nonisolated enum ColorStyle: String, CaseIterable, Identifiable, Sendable {
    case spruce, harbor, dusk, lantern, slate, rosewood
    case cobalt, marigold, terracotta, olive, orchid, ink
    case cherry, walnut, lagoon, violet, lime, ember

    /// The icon: its background and its two bars.
    struct Logo { var background, top, bottom: UInt32 }
    /// A place on the color wheel (0 to 360) and how strong the color is (OKLCH).
    struct Tone { var hue, chroma: Double }
    /// The app's streams. Lightness never changes between styles, so labels stay readable in all of them.
    struct Tones { var spending, bills, saving: Tone }

    var id: String { rawValue }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// Asset name of the matching icon. Nil is the main icon.
    var iconName: String? { self == .spruce ? nil : "AppIcon-\(title)" }

    var logo: Logo {
        switch self {
        case .spruce: Logo(background: 0x0F5A48, top: 0xF6F9F7, bottom: 0xA8D5C4)
        case .harbor: Logo(background: 0x122136, top: 0xFFFFFF, bottom: 0x49C0DF)
        case .dusk: Logo(background: 0x221742, top: 0xFAF2E8, bottom: 0xFD8364)
        case .lantern: Logo(background: 0x0E373A, top: 0xFEF6EA, bottom: 0xF0BE3D)
        case .slate: Logo(background: 0x1F242C, top: 0xFFFFFF, bottom: 0x9DA8F8)
        case .rosewood: Logo(background: 0x3C1626, top: 0xFEEEED, bottom: 0xF6827B)
        case .cobalt: Logo(background: 0x0E265B, top: 0xFFFFFF, bottom: 0x3A89FE)
        case .marigold: Logo(background: 0x0E4D31, top: 0xFEF7E5, bottom: 0xFDC238)
        case .terracotta: Logo(background: 0x582416, top: 0xF9ECDA, bottom: 0xFE9162)
        case .olive: Logo(background: 0x29391E, top: 0xF8F4EB, bottom: 0x9FD462)
        case .orchid: Logo(background: 0x26132F, top: 0xF4E8F9, bottom: 0xD36FFC)
        case .ink: Logo(background: 0x172639, top: 0xFFFFFF, bottom: 0x3169FD)
        case .cherry: Logo(background: 0x49111D, top: 0xFDEFED, bottom: 0xFE535C)
        case .walnut: Logo(background: 0x2E2016, top: 0xFAF5E8, bottom: 0xE69936)
        case .lagoon: Logo(background: 0x0D323D, top: 0xEEF6F9, bottom: 0x2FC0BB)
        case .violet: Logo(background: 0x281239, top: 0xF8F0FD, bottom: 0xA85DFD)
        case .lime: Logo(background: 0x0E321F, top: 0xF1F8F3, bottom: 0xA4E135)
        case .ember: Logo(background: 0x33182C, top: 0xFEEFE8, bottom: 0xFD7924)
        }
    }

    /// Nil keeps the colors Budgy was designed with.
    var tones: Tones? {
        func tones(_ spending: (Double, Double), _ bills: (Double, Double), _ saving: (Double, Double)) -> Tones {
            Tones(spending: Tone(hue: spending.0, chroma: spending.1), bills: Tone(hue: bills.0, chroma: bills.1), saving: Tone(hue: saving.0, chroma: saving.1))
        }
        return switch self {
        case .spruce: nil
        case .harbor: tones((255, 0.09), (35, 0.09), (208, 0.08))
        case .dusk: tones((295, 0.13), (35, 0.12), (250, 0.09))
        case .lantern: tones((200, 0.06), (33, 0.10), (82, 0.085))
        case .slate: tones((262, 0.035), (35, 0.08), (280, 0.13))
        case .rosewood: tones((0, 0.10), (52, 0.085), (275, 0.09))
        case .cobalt: tones((262, 0.16), (35, 0.09), (198, 0.075))
        case .marigold: tones((157, 0.09), (33, 0.10), (84, 0.085))
        case .terracotta: tones((38, 0.11), (345, 0.09), (205, 0.065))
        case .olive: tones((128, 0.085), (35, 0.09), (240, 0.075))
        case .orchid: tones((318, 0.15), (35, 0.09), (270, 0.11))
        case .ink: tones((250, 0.05), (35, 0.09), (264, 0.19))
        case .cherry: tones((18, 0.14), (62, 0.08), (265, 0.10))
        case .walnut: tones((62, 0.06), (12, 0.09), (205, 0.06))
        case .lagoon: tones((200, 0.075), (35, 0.09), (264, 0.11))
        case .violet: tones((298, 0.17), (10, 0.10), (250, 0.09))
        case .lime: tones((142, 0.11), (45, 0.09), (220, 0.07))
        case .ember: tones((47, 0.12), (5, 0.11), (310, 0.08))
        }
    }
}

/// One of the logo's two slanted bars, measured on the 1024-point icon.
nonisolated struct LogoBar: Shape {
    var index: Int

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 1024, drop = Double(index) * 231
        let corners = [(323.0, 372.0), (701, 243), (701, 421), (323, 550)].map {
            CGPoint(x: rect.minX + $0.0 * scale, y: rect.minY + ($0.1 + drop) * scale)
        }
        return Path { path in
            path.move(to: CGPoint(x: (corners[3].x + corners[0].x) / 2, y: (corners[3].y + corners[0].y) / 2))
            for (index, corner) in corners.enumerated() {
                path.addArc(tangent1End: corner, tangent2End: corners[(index + 1) % 4], radius: 36 * scale)
            }
            path.closeSubpath()
        }
    }
}
