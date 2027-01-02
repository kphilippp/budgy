import SwiftUI

/// The icons at the top of every page, one solid shape in one color, on a 24-point grid. Keep them this plain.
struct BarIcon: View, Animatable {
    enum Kind { case ask, settings, add, undo, pick, cards }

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
            case .pick: drawPick(context)
            case .cards: drawCards(context)
            }
        }
        .accessibilityHidden(true)
    }

    /// Rises and settles over one turn.
    private var swell: Double { sin(turn * .pi) }

    /// A speech bubble.
    private func drawAsk(_ context: GraphicsContext) {
        var context = context
        context.translateBy(x: 12, y: 12)
        context.scaleBy(x: 1 + swell * 0.08, y: 1 + swell * 0.08)
        context.translateBy(x: -12, y: -12)
        let bubble = Path { path in
            path.addRoundedRect(in: CGRect(x: 1.5, y: 2.5, width: 21, height: 16), cornerSize: CGSize(width: 7, height: 7), style: .continuous)
        }
        let tail = Path { path in
            path.move(to: CGPoint(x: 5.5, y: 15))
            path.addLine(to: CGPoint(x: 5.5, y: 22.5))
            path.addLine(to: CGPoint(x: 13, y: 17.5))
            path.closeSubpath()
        }
        context.fill(bubble.union(tail), with: .color(.ink))
    }

    /// Two sliders, set apart.
    private func drawSettings(_ context: GraphicsContext) {
        for (y, place, way) in [(7.0, 14.8, -1.0), (17, 9.2, 1)] {
            let x = place + way * swell * 5
            var line = context
            line.clip(to: Path(ellipseIn: CGRect(x: x - 5.6, y: y - 5.6, width: 11.2, height: 11.2)), options: .inverse)
            line.fill(Path(roundedRect: CGRect(x: 1.5, y: y - 1.35, width: 21, height: 2.7), cornerRadius: 1.35), with: .color(.ink))
            context.fill(Path(ellipseIn: CGRect(x: x - 3.9, y: y - 3.9, width: 7.8, height: 7.8)), with: .color(.ink))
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
        context.stroke(bend, with: .color(.ink), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        let head = Path { path in
            path.move(to: CGPoint(x: 2.2, y: 8))
            path.addLine(to: CGPoint(x: 8.4, y: 3.2))
            path.addLine(to: CGPoint(x: 8.4, y: 12.8))
            path.closeSubpath()
        }
        context.fill(head, with: .color(.ink))
        context.stroke(head, with: .color(.ink), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
    }

    /// Three rows.
    private func drawPick(_ context: GraphicsContext) {
        for y in [5.0, 12, 19] {
            context.fill(Path(ellipseIn: CGRect(x: 1.5, y: y - 2.6, width: 5.2, height: 5.2)), with: .color(.ink))
            context.fill(Path(roundedRect: CGRect(x: 9, y: y - 2, width: 13.5, height: 4), cornerRadius: 2), with: .color(.ink))
        }
    }

    /// A card with another tucked behind it.
    private func drawCards(_ context: GraphicsContext) {
        let front = Path(roundedRect: CGRect(x: 2, y: 8, width: 20, height: 14), cornerRadius: 4, style: .continuous)
        context.fill(front, with: .color(.ink))
        context.fill(Path(roundedRect: CGRect(x: 4.5, y: 2.4, width: 15, height: 3.6), cornerRadius: 1.8), with: .color(.ink))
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
