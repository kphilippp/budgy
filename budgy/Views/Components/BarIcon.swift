import SwiftUI

/// The icons at the top of every page, drawn like the tab icons: solid shapes in the theme's stream colors on a 24-point grid.
struct BarIcon: View, Animatable {
    enum Kind { case ask, settings, add, undo }

    var kind: Kind
    /// Goes from 0 to 1 after a tap. Both ends look the same.
    var turn = 1.0

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            switch kind {
            case .ask: drawAsk(context)
            case .settings: drawSettings(context)
            case .add: drawAdd(context)
            case .undo: drawUndo(context)
            }
        }
        .accessibilityHidden(true)
    }

    private var billsMark: Color { StyleStore.shared.palette.billsMark }
    private var savingMark: Color { StyleStore.shared.palette.savingMark }

    /// Rises and settles over one turn.
    private var swell: Double { sin(turn * .pi) }

    /// A four-pointed spark with curved-in sides.
    private func spark(_ x: Double, _ y: Double, _ radius: Double) -> Path {
        Path { path in
            let waist = radius * 0.16
            path.move(to: CGPoint(x: x, y: y - radius))
            path.addQuadCurve(to: CGPoint(x: x + radius, y: y), control: CGPoint(x: x + waist, y: y - waist))
            path.addQuadCurve(to: CGPoint(x: x, y: y + radius), control: CGPoint(x: x + waist, y: y + waist))
            path.addQuadCurve(to: CGPoint(x: x - radius, y: y), control: CGPoint(x: x - waist, y: y + waist))
            path.addQuadCurve(to: CGPoint(x: x, y: y - radius), control: CGPoint(x: x - waist, y: y - waist))
            path.closeSubpath()
        }
    }

    /// A speech bubble with a spark cut out of it, and a second color tucked behind.
    private func drawAsk(_ context: GraphicsContext) {
        func bubble(_ rect: CGRect, tail: Double) -> Path {
            Path { path in
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: 6.4, height: 6.4), style: .continuous)
                path.move(to: CGPoint(x: tail, y: rect.maxY - 3))
                path.addQuadCurve(to: CGPoint(x: tail - 1.2, y: rect.maxY + 3.4), control: CGPoint(x: tail + 0.4, y: rect.maxY + 1.2))
                path.addQuadCurve(to: CGPoint(x: tail + 6.4, y: rect.maxY - 0.6), control: CGPoint(x: tail + 3.6, y: rect.maxY + 2.8))
                path.closeSubpath()
            }
        }
        let front = bubble(CGRect(x: 1.5, y: 5.2, width: 17.6, height: 13.4), tail: 5)
        var back = context
        back.clip(to: front.strokedPath(StrokeStyle(lineWidth: 2.6)).union(front), options: .inverse)
        back.fill(Path(roundedRect: CGRect(x: 9 + swell, y: 1.6 - swell, width: 13.6, height: 12), cornerRadius: 5.6, style: .continuous), with: .color(savingMark))
        var cut = context
        cut.clip(to: spark(10.3, 11.9, 4.9 - swell * 1.6), options: .inverse)
        cut.fill(front, with: .color(.control))
    }

    /// Three streams with their gates, each set to a different height.
    private func drawSettings(_ context: GraphicsContext) {
        for (x, level, color) in [(4.6, 15.4, billsMark), (12, 7.8, .control), (19.4, 13.2, savingMark)] {
            let y = level + (x == 12 ? 1 : -1) * swell * 5
            var line = context
            line.clip(to: Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10)), options: .inverse)
            line.opacity = 0.45
            line.fill(Path(roundedRect: CGRect(x: x - 1.5, y: 2, width: 3, height: 20), cornerRadius: 1.5), with: .color(color))
            context.fill(Path(ellipseIn: CGRect(x: x - 3.4, y: y - 3.4, width: 6.8, height: 6.8)), with: .color(color))
        }
    }

    /// The one that makes something new, so it's the solid one.
    private func drawAdd(_ context: GraphicsContext) {
        var plate = context
        let plus = Path { path in
            path.addRoundedRect(in: CGRect(x: -1.35, y: -5.2, width: 2.7, height: 10.4), cornerSize: CGSize(width: 1.35, height: 1.35))
            path.addRoundedRect(in: CGRect(x: -5.2, y: -1.35, width: 10.4, height: 2.7), cornerSize: CGSize(width: 1.35, height: 1.35))
        }
        let placed = plus.applying(CGAffineTransform(translationX: 12, y: 12).rotated(by: turn * .pi / 2))
        plate.clip(to: placed, options: .inverse)
        plate.fill(Path(roundedRect: CGRect(x: 1, y: 1, width: 22, height: 22), cornerRadius: 8, style: .continuous), with: .color(.ink))
    }

    /// A stream that bends back on itself.
    private func drawUndo(_ context: GraphicsContext) {
        var context = context
        context.translateBy(x: 12, y: 12)
        context.rotate(by: .degrees(-swell * 26))
        context.translateBy(x: -12, y: -12)
        let bend = Path { path in
            path.move(to: CGPoint(x: 7, y: 8))
            path.addLine(to: CGPoint(x: 14.2, y: 8))
            path.addArc(center: CGPoint(x: 14.2, y: 13.6), radius: 5.6, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: 9, y: 19.2))
        }
        context.stroke(bend, with: .color(billsMark), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        let head = Path { path in
            path.move(to: CGPoint(x: 2.2, y: 8))
            path.addLine(to: CGPoint(x: 8.4, y: 3.2))
            path.addLine(to: CGPoint(x: 8.4, y: 12.8))
            path.closeSubpath()
        }
        context.fill(head, with: .color(billsMark))
        context.stroke(head, with: .color(billsMark), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
    }
}

/// One of the buttons at the top of a page.
struct BarButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    var title: String
    var kind: BarIcon.Kind
    var action: () -> Void
    @State private var turn = 1.0

    init(_ title: String, _ kind: BarIcon.Kind, action: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.action = action
    }

    var body: some View {
        Button {
            if !reduceMotion {
                turn = 0
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { turn = 1 }
            }
            action()
        } label: {
            BarIcon(kind: kind, turn: turn)
                .frame(width: 25, height: 25)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .opacity(isEnabled ? 1 : 0.3)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Text(title) }
    }
}
