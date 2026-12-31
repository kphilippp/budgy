import SwiftUI
import UIKit

/// Going from Today to Budget: Today's picture lifts away, its spending stream runs on down, turns right,
/// and becomes Budget's river. Everything else on the two pages crossfades.
@Observable
final class BudgetFlow {
    private(set) var isRunning = false
    /// Today as it was when you left, fading out over Budget.
    @ObservationIgnored fileprivate var snapshot: UIView?

    /// Today's picture: where it is on screen, and where the part of the page that scrolls begins.
    @ObservationIgnored var today: (frame: CGRect, top: Double)?
    @ObservationIgnored var isTodayShowing = false
    @ObservationIgnored var streams: StreamSimulation?
    @ObservationIgnored var leaving: ((_ width: Double) -> StreamScene)?

    @ObservationIgnored var budget: (frame: CGRect, top: Double)?
    @ObservationIgnored var isBudgetShowing = false
    @ObservationIgnored var river: BudgetRiverSimulation?

    @ObservationIgnored private var asked: Date?
    @ObservationIgnored private var elapsed = 0.0
    @ObservationIgnored private var last: Date?
    @ObservationIgnored fileprivate private(set) var turn: FlowTurn?

    /// Call just before the tab changes, while Today is still on screen.
    func begin() {
        guard !isRunning, isTodayShowing, let today, let window = Self.window, today.frame.maxY > today.top + 60, today.frame.minY < window.bounds.height * 0.7,
              let snapshot = window.snapshotView(afterScreenUpdates: false) else { return }
        // The streams are drawn live over this, so the picture of them is cut out. Covering it wouldn't do: it shows through as both fade.
        let picture = UIView(frame: snapshot.frame), cut = CAShapeLayer(), path = UIBezierPath(rect: snapshot.bounds)
        path.append(UIBezierPath(rect: today.frame))
        cut.path = path.cgPath
        cut.fillRule = .evenOdd
        picture.addSubview(snapshot)
        picture.layer.mask = cut
        self.snapshot = picture
        (asked, last, elapsed, turn) = (.now, nil, 0, nil)
        isRunning = true
    }

    func cancel() {
        guard isRunning else { return }
        isRunning = false
        snapshot = nil
        turn = nil
    }

    /// Seconds since it set off. It waits for Budget to be on screen, and a slow frame holds it up instead of skipping part of it.
    fileprivate func time(at date: Date) -> Double {
        guard isRunning, let asked else { return 0 }
        guard let last else {
            if isBudgetShowing || date.timeIntervalSince(asked) > 0.5 { last = date }
            return 0
        }
        let step = date.timeIntervalSince(last)
        if step > 0 { elapsed += min(step, 1 / 30); self.last = date }
        return elapsed
    }

    /// Works out this moment once Budget's river is there to run into. Whichever page draws first asks.
    fileprivate func update(at date: Date) {
        guard let today, isBudgetShowing, let budget, budget.frame.minY > budget.top - 24, let river,
              let end = streams?.end(of: TodayStreams.Branch.spending.rawValue) else { turn = nil; return }
        var next = FlowTurn(time: time(at: date), today: today.frame, top: today.top, budgetTop: budget.top, spending: (today.frame.minX + end.x, end.width), page: budget.frame.maxX)
        guard let section = river.section(at: next.meets - budget.frame.minX), section.widths.reduce(0, +) > 6 else { turn = nil; return }
        next.land(on: section, from: budget.frame)
        turn = next
    }

    /// How much of the river has filled, in its own space. Nil when it's not being filled from Today.
    func revealed(at date: Date) -> ClosedRange<Double>? {
        guard isRunning else { return nil }
        // The same moment the stream is drawn at. A frame behind would open a gap where they join.
        update(at: date)
        guard last != nil else { return 0...0 }
        guard let turn, let budget else { return isBudgetShowing && river?.section(at: 40) != nil ? nil : 0...0 }
        let from = turn.meets - budget.frame.minX
        let front = turn.front - budget.frame.minX
        // Still coming down: none of it has reached the river.
        return front > from ? from...front : 0...0
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }
}

/// One moment of the turn, all in screen points. Across the stream, 0 is the river's top edge and 1 its bottom.
struct FlowTurn {
    static let duration = 1.3
    private static let column = 46.0, bend = 16.0, margin = RiverLens.inset

    /// Today, still fading.
    var fade: Double
    /// How far Today's picture has risen, and the edge it goes under.
    var lift: Double, edge: Double
    /// Where the stream leaves Today's picture.
    private var from: (x: Double, width: Double), leaves: Double
    private var columnX: Double, columnWidth: Double
    private var gather: Double
    /// 0 is a square corner, 1 is a full bend.
    private(set) var round: Double
    /// How far right the water has got, and what's left of its tail.
    private(set) var front: Double, tail: Double
    private(set) var section = BudgetRiverSimulation.Section(top: 0, widths: [], colors: [])
    private var bandTop = 0.0, today: CGRect

    init(time: Double, today: CGRect, top: Double, budgetTop: Double, spending: (x: Double, width: Double), page: Double) {
        func part(_ start: Double, _ length: Double) -> Double { StreamMath.smooth((time - start) / length) }
        self.today = today
        fade = 1 - part(0, 0.42)
        edge = top + (budgetTop - top) * part(0, 0.42)
        // Its splits close first.
        let risen = part(0.14, 0.6)
        // Out of sight a little before it stops, so it can let go of the stream unseen.
        lift = risen * (today.maxY - min(top, budgetTop) + 4) / 0.75
        gather = part(0.2, 0.42)
        round = part(0.42, 0.26)
        columnX = spending.x + (Self.margin - spending.x) * gather - 112 * part(0.82, 0.36)
        columnWidth = spending.width + (Self.column - spending.width) * gather
        let released = StreamMath.smooth((risen - 0.75) / 0.25)
        from = (spending.x + (columnX - spending.x) * released, spending.width + (columnWidth - spending.width) * released)
        leaves = today.maxY - lift
        let start = columnX + columnWidth
        // Sets off gently and keeps its speed, like water finding its way.
        front = start + (page + 8 - start) * part(0.44, 0.72)
        tail = -30 + (Self.margin + 30) * part(1.08, 0.2)
    }

    /// Where the bend ends and the river begins.
    var meets: Double { columnX + columnWidth + Self.bend }

    /// How far it runs on over the river. The two pages can draw a moment apart, so it overlaps more while it slides away.
    var overlaps: Double {
        let resting = Self.margin + Self.column + Self.bend
        return max(meets, Self.margin) + 10 + min(max(resting - meets, 0) * 0.8, 24) * StreamMath.smooth((meets + 26) / 50)
    }

    mutating func land(on section: BudgetRiverSimulation.Section, from river: CGRect) {
        self.section = section
        bandTop = river.minY + section.top
    }

    private var total: Double { section.widths.reduce(0, +) }
    private func column(_ across: Double) -> Double { columnX + columnWidth * (1 - across) }

    /// One line of water, from Today's picture to where the river starts.
    func path(_ across: Double, reversed: Bool = false, into path: inout Path) {
        let x = column(across), start = from.x + from.width * (1 - across)
        let y = today.maxY + (bandTop + total * across - today.maxY) * gather
        let above = today.maxY + (bandTop - today.maxY) * gather - Self.bend * round, top = min(leaves, above)
        let middle = (top + above) / 2
        // Each corner sits inside the next, so lines never cross, and a thick river still turns in a round bend.
        let corner = min(Self.bend + across * min(total, Self.column * 1.8), y - above)
        let turnsAt = CGPoint(x: x, y: y - corner * round), out = CGPoint(x: x + (meets - x) * round, y: y), k = 0.5523
        let controls = (CGPoint(x: x, y: turnsAt.y + (y - turnsAt.y) * k), CGPoint(x: out.x - (out.x - x) * k, y: y))
        let end = CGPoint(x: overlaps, y: y)
        if reversed {
            path.addLine(to: end)
            path.addLine(to: out)
            path.addCurve(to: turnsAt, control1: controls.1, control2: controls.0)
            path.addLine(to: CGPoint(x: x, y: above))
            path.addCurve(to: CGPoint(x: start, y: top), control1: CGPoint(x: x, y: middle), control2: CGPoint(x: start, y: middle))
        } else {
            path.move(to: CGPoint(x: start, y: top))
            path.addCurve(to: CGPoint(x: x, y: above), control1: CGPoint(x: start, y: middle), control2: CGPoint(x: x, y: middle))
            path.addLine(to: turnsAt)
            path.addCurve(to: out, control1: controls.0, control2: controls.1)
            path.addLine(to: end)
        }
    }

    /// Spending's color all the way down, then each group's own by the time it meets the river.
    func shading(_ color: Color) -> GraphicsContext.Shading {
        let start = columnX + columnWidth * (1 - 0.6 * round)
        return .linearGradient(Gradient(colors: [.streamSpending, color]), startPoint: CGPoint(x: start, y: 0), endPoint: CGPoint(x: max(meets, start + 1), y: 0))
    }
}

/// Drawn over both pages while the stream runs from one to the other.
struct BudgetFlowView: View {
    @Environment(\.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    var flow: BudgetFlow

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            TimelineView(.animation) { timeline in
                let time = flow.time(at: timeline.date)
                ZStack {
                    if let snapshot = flow.snapshot {
                        Snapshot(view: snapshot, origin: origin).opacity(1 - StreamMath.smooth(time / 0.42))
                    }
                    Canvas { context, size in
                        context.translateBy(x: -origin.x, y: -origin.y)
                        draw(at: timeline.date, time: time, in: context, size: size)
                    }
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(at date: Date, time: Double, in base: GraphicsContext, size: CGSize) {
        if time >= FlowTurn.duration { Task { flow.cancel() } }
        guard let today = flow.today, let streams = flow.streams, let leaving = flow.leaving else { return }
        var values = environment
        values.colorScheme = colorScheme
        let scene = leaving(today.frame.width)
        streams.step(to: scene, at: date, environment: values, animated: true)
        flow.update(at: date)

        let turn = flow.turn, lift = turn?.lift ?? 0, edge = turn?.edge ?? today.top
        var context = base
        context.clip(to: Path(CGRect(x: 0, y: edge, width: size.width, height: 4_000)))
        var picture = context
        // With nowhere to run to, it fades with the rest of the page.
        if turn == nil { picture.opacity = 1 - StreamMath.smooth(time / 0.42) }
        if today.frame.maxY - lift > edge {
            picture.translateBy(x: today.frame.minX, y: today.frame.minY - lift)
            streams.draw(in: &picture, scene: scene)
        }
        guard let turn else { return }

        let reach = min(turn.front, turn.overlaps)
        guard reach > turn.tail else { return }
        context.clip(to: Path(CGRect(x: turn.tail, y: edge, width: reach - turn.tail, height: 4_000)))
        let total = turn.section.widths.reduce(0, +)
        var across = 0.0
        for (width, color) in zip(turn.section.widths, turn.section.colors) where width > 0 {
            let next = across + width / total
            context.fill(Path { path in
                turn.path(across, into: &path)
                turn.path(min(next + 0.004, 1), reversed: true, into: &path)
                path.closeSubpath()
            }, with: turn.shading(color))
            across = next
        }
        for lane in 0..<5 {
            let line = Path { turn.path(0.1 + 0.8 * StreamMath.lane(lane), into: &$0) }
            context.stroke(line, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [18, 62], dashPhase: -(time * 190 + Double(lane) * 37)))
        }
    }

    /// Today's last picture, cut to the part of the screen this covers.
    private struct Snapshot: UIViewRepresentable {
        var view: UIView
        var origin: CGPoint

        func makeUIView(context: Context) -> UIView {
            let holder = UIView()
            holder.clipsToBounds = true
            return holder
        }

        func updateUIView(_ holder: UIView, context: Context) {
            if view.superview !== holder {
                holder.subviews.forEach { $0.removeFromSuperview() }
                holder.addSubview(view)
            }
            view.frame.origin = CGPoint(x: -origin.x, y: -origin.y)
        }
    }
}
