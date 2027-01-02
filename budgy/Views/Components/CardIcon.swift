import SwiftUI

/// A tiny card in the real card's colors, drawn like our other icons: flat, one shape on it, and no logos.
struct CardIcon: View {
    @ScaledMetric(relativeTo: .footnote) private var width = 26.0
    /// Nil for a card Budgy doesn't know.
    var product: CardProduct?
    var size = 1.0

    var body: some View {
        // On a 26 by 17 grid.
        Canvas { context, size in
            context.scaleBy(x: size.width / 26, y: size.height / 17)
            draw(context)
        }
        .frame(width: width * size, height: width * size * 17 / 26)
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext) {
        let edge = Path(roundedRect: CGRect(x: 0, y: 0, width: 26, height: 17), cornerRadius: 3.2)
        let color = product.map { Color(hex: $0.color) } ?? .streamMore, second = product.map { Color(hex: $0.second) } ?? Color.onStream.opacity(0.5)
        let mark = product?.mark ?? .plain
        context.fill(edge, with: .color(color))
        var inside = context
        inside.clip(to: edge)
        drawMark(mark, second, in: inside)
        // The chip. A medallion is the whole card, so it goes without.
        if mark != .medallion {
            let chip = product.map { $0.isPale ? Color(hex: 0x6F7376) : Color(hex: 0xE9E3D2) } ?? Color.onStream
            context.fill(Path(roundedRect: CGRect(x: 3.4, y: 6.3, width: 5, height: 4.2), cornerRadius: 1.1), with: .color(chip))
        }
        // Keeps a white card off a white page, and a black one off a dark page.
        context.stroke(Path(roundedRect: CGRect(x: 0.35, y: 0.35, width: 25.3, height: 16.3), cornerRadius: 2.9), with: .color(.ink.opacity(0.22)), lineWidth: 0.7)
    }

    private func drawMark(_ mark: CardProduct.Mark, _ second: Color, in context: GraphicsContext) {
        func line(_ width: Double, _ build: (inout Path) -> Void) {
            context.stroke(Path(build), with: .color(second), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        func shape(_ points: [(Double, Double)]) {
            context.fill(Path { path in path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }); path.closeSubpath() }, with: .color(second))
        }
        switch mark {
        case .plain: break
        case .medallion:
            context.fill(Path(ellipseIn: CGRect(x: 9.2, y: 3.2, width: 7.6, height: 10.6)), with: .color(second))
        case .facet: shape([(12, 17), (22, 0), (26, 0), (26, 17)])
        case .swoosh:
            context.fill(Path { path in
                path.move(to: CGPoint(x: 9, y: 17))
                path.addQuadCurve(to: CGPoint(x: 26, y: 3), control: CGPoint(x: 21, y: 14))
                path.addLine(to: CGPoint(x: 26, y: 10))
                path.addQuadCurve(to: CGPoint(x: 17, y: 17), control: CGPoint(x: 23, y: 15.5))
                path.closeSubpath()
            }, with: .color(second))
        case .rays:
            for start in [11.0, 16, 21] { line(1.5) { $0.move(to: CGPoint(x: start, y: 18)); $0.addLine(to: CGPoint(x: start + 8, y: -1)) } }
        case .waves:
            for y in [3.5, 8.5, 13.5] {
                line(1.4) { $0.move(to: CGPoint(x: 11, y: y + 1.5)); $0.addCurve(to: CGPoint(x: 27, y: y), control1: CGPoint(x: 16, y: y - 3.5), control2: CGPoint(x: 21, y: y + 5)) }
            }
        case .band: shape([(9, 17), (26, 4.5), (26, 9.5), (16, 17)])
        case .ring: context.stroke(Path(ellipseIn: CGRect(x: 13, y: 4, width: 9, height: 9)), with: .color(second), lineWidth: 2)
        case .corner: shape([(17, 0), (26, 0), (26, 9)])
        case .tiles:
            for (x, y) in [(13.0, 2.5), (18, 7), (13, 11.5), (23, 2.5), (23, 11.5)] {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: 3.4, height: 3.4), cornerRadius: 0.7), with: .color(second))
            }
        case .base: context.fill(Path(CGRect(x: 0, y: 12.6, width: 26, height: 4.4)), with: .color(second))
        }
    }
}

extension CardProduct {
    /// Light enough to need a dark chip.
    var isPale: Bool {
        let (r, g, b) = (Double(color >> 16 & 0xFF), Double(color >> 8 & 0xFF), Double(color & 0xFF))
        return 0.299 * r + 0.587 * g + 0.114 * b > 165
    }
}

private extension Color {
    /// The card's own color, the same in light and dark.
    init(hex: UInt32) { self.init(light: hex, dark: hex) }
}
