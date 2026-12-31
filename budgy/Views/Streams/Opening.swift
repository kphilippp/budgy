import SwiftUI

/// Budgy opening: the logo's two bars run together into the bar that money pours from.
@Observable
final class Opening {
    /// Where that bar is on screen, once the first page knows.
    var landing: CGRect?
    /// The logo has landed, so the streams can pour.
    private(set) var isDone = false

    func finish() { isDone = true }
}

/// Covers the first page while the logo turns into its bar.
struct OpeningView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Opening.self) private var opening
    /// Waits behind the lock screen.
    var canStart: Bool
    @State private var progress = 0.0
    @State private var isThemed = false

    var body: some View {
        ZStack {
            // The launch screen is the same in every theme, so the theme's page fades in over it.
            Color.canvas.overlay(Color(.launchCanvas).opacity(isThemed ? 0 : 1)).opacity(1 - progress)
            BudgyMark(progress: progress, landing: opening.landing)
                .opacity(opening.landing == nil || reduceMotion ? 1 - progress : 1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { withAnimation(Motion.quick) { isThemed = true } }
        .onChange(of: canStart, initial: true) { _, canStart in
            guard canStart else { return }
            // Long enough to recognize, short enough never to wait for.
            let animation = reduceMotion ? Motion.reducedFade : Motion.gentle.delay(0.3)
            withAnimation(animation, completionCriteria: .logicallyComplete) { progress = 1 } completion: { opening.finish() }
        }
    }
}

/// Budgy's mark: two slanted bars, like water running downhill. At `progress` 1 it has become the bar at `landing`.
struct BudgyMark: View {
    var progress = 0.0
    var landing: CGRect?

    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { index in
                let bar = MarkBar(index: index, landing: landing, progress: progress)
                bar.fill(Color.ink)
                bar.stroke(Color.ink, style: StrokeStyle(lineWidth: MarkBar.edge, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct MarkBar: Shape {
    static let edge = 6.0
    var index: Int
    var landing: CGRect?
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY), top = index == 0 ? -58.0 : 0
        let logo = [(-58.0, 37.0), (58, 0), (58, 40), (-58, 77)].map { CGPoint(x: center.x + $0.0, y: center.y + $0.1 + top - 9) }
        var points = logo
        if let landing {
            // The rounded edge is drawn outside the shape, so aim just inside. The second bar tucks into the first.
            var bar = landing.insetBy(dx: Self.edge / 2, dy: Self.edge / 2)
            if index == 1 { bar = CGRect(x: bar.minX, y: bar.maxY - 5, width: bar.width, height: 5) }
            let corners = [CGPoint(x: bar.minX, y: bar.minY), CGPoint(x: bar.maxX, y: bar.minY), CGPoint(x: bar.maxX, y: bar.maxY), CGPoint(x: bar.minX, y: bar.maxY)]
            points = zip(logo, corners).map { CGPoint(x: $0.x + ($1.x - $0.x) * progress, y: $0.y + ($1.y - $0.y) * progress) }
        }
        return Path { path in
            path.addLines(points)
            path.closeSubpath()
        }
    }
}
