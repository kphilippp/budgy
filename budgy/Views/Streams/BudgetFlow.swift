import SwiftUI
import UIKit

/// Going from Today to Budget: Spending pours out of Today's picture and becomes Budget's river, while the groups under it travel
/// down and go from what you spent to what's left. It plays the first time each time the app is opened. After that, changing
/// pages is instant.
@Observable
final class BudgetFlow {
    /// A picture's place on screen, and the part of its page that scrolls.
    nonisolated struct Place: Equatable {
        var frame: CGRect
        var page: ClosedRange<Double>

        init(_ proxy: GeometryProxy) {
            frame = proxy.frame(in: .global)
            let top = frame.minY - proxy.frame(in: .scrollView(axis: .vertical)).minY
            page = top...(top + max(proxy.bounds(of: .scrollView(axis: .vertical))?.height ?? 4_000, 0))
        }
    }

    /// The groups on one of the pages.
    struct List {
        var rows: [StreamRow]
        var title: String
        var detail: String
        var isGrid: Bool
    }

    private(set) var isRunning = false
    /// Goes up each time the water arrives, so it can be felt.
    private(set) var arrivals = 0
    /// Today as it was when you left, fading out over Budget.
    @ObservationIgnored fileprivate var snapshot: UIView?
    @ObservationIgnored private var hasPlayed = false

    @ObservationIgnored var today: Place?
    @ObservationIgnored var isTodayShowing = false
    @ObservationIgnored var streams: StreamSimulation?
    @ObservationIgnored var scene: StreamScene?

    @ObservationIgnored var budget: Place?
    @ObservationIgnored var isBudgetShowing = false
    @ObservationIgnored var river: BudgetRiverSimulation?

    @ObservationIgnored var lists: [AppTab: List] = [:]
    @ObservationIgnored var headers: [AppTab: CGRect] = [:]
    @ObservationIgnored var rows: [AppTab: CGRect] = [:]

    @ObservationIgnored private var asked: Date?
    @ObservationIgnored private var last: Date?
    @ObservationIgnored private var elapsed = 0.0
    /// The white lines drift by this.
    @ObservationIgnored fileprivate var drift = 0.0

    /// The app was put away, so the next time it's opened counts as the first again.
    func reset() { hasPlayed = false }

    /// Call just before the tab changes, while Today is still on screen.
    func begin() {
        // It's painted in the flat page color, which would show as patches on Liquid Glass.
        guard !Color.isGlass, !isRunning, !hasPlayed, isTodayShowing, let today, let window = Self.window,
              today.frame.maxY > today.page.lowerBound + 60, today.frame.minY < window.bounds.height * 0.7,
              let snapshot = window.snapshotView(afterScreenUpdates: false) else { return }
        // The streams and the groups are drawn live over this, so they're cut out of the picture. Covering them wouldn't do: they'd show through as it fades.
        let picture = UIView(frame: snapshot.frame), cut = CAShapeLayer(), path = UIBezierPath(rect: snapshot.bounds)
        let page = CGRect(x: 0, y: today.page.lowerBound, width: snapshot.bounds.width, height: today.page.upperBound - today.page.lowerBound)
        var holes = [today.frame]
        if lists[.home] != nil, let header = headers[.home], let rows = rows[.home] { holes.append(header.union(rows)) }
        for hole in holes { path.append(UIBezierPath(rect: hole.intersection(page))) }
        cut.path = path.cgPath
        cut.fillRule = .evenOdd
        picture.addSubview(snapshot)
        picture.layer.mask = cut
        self.snapshot = picture
        (asked, last, elapsed, drift) = (.now, nil, 0, 0)
        hasPlayed = true
        isRunning = true
    }

    func cancel() {
        guard isRunning else { return }
        isRunning = false
        snapshot = nil
    }

    /// Budget's groups, when they're the same ones Today is showing. Otherwise (bills are open, or nothing is) they just arrive with the page.
    fileprivate var destination: List? {
        guard let from = lists[.home], let to = lists[.budget], from.rows.map(\.id) == to.rows.map(\.id) else { return nil }
        return to
    }

    /// Where it's all heading. Nil until Budget is there, or when its river isn't on screen to run into.
    fileprivate var landing: (place: Place, course: RiverCourse, start: FlowWater.Start)? {
        guard let today, isBudgetShowing, let budget, budget.frame.minY > budget.page.lowerBound - 24, var course = river?.course(),
              let spending = streams?.shape(of: TodayStreams.Branch.spending.rawValue), course.halves.contains(where: { $0 > 3 }) else { return nil }
        course.first += budget.frame.minX
        course.last += budget.frame.minX
        course.middle += budget.frame.minY
        func moved(_ span: StreamMath.Span) -> StreamMath.Span { .init(start: span.start + today.frame.minX, width: span.width) }
        return (budget, course, .init(top: moved(spending.top), topY: today.frame.minY + spending.y0, landing: moved(spending.landing), landingY: today.frame.minY + spending.y1, end: today.frame.maxY))
    }

    /// Which moment it is. It waits for Budget to be on screen, and a slow frame holds it up instead of skipping part of it.
    fileprivate func moment(at date: Date) -> Double {
        guard isRunning, let asked else { return 0 }
        guard let last else {
            if landing != nil { last = date } else if date.timeIntervalSince(asked) > 0.6 { stop() }
            return 0
        }
        let step = min(max(date.timeIntervalSince(last), 0), 1 / 30)
        elapsed += step
        drift += step * 46
        self.last = date
        // Stays a moment after it's done. What's under it is the same picture, so nothing is seen to change hands.
        if elapsed > FlowWater.seconds + 0.1 { arrive() } else if landing == nil { stop() }
        return FlowWater.moment(elapsed)
    }

    /// Not in the middle of drawing.
    private func stop() { Task { cancel() } }

    private func arrive() {
        Task {
            // More than one frame can ask before the first gets here.
            guard isRunning else { return }
            arrivals += 1
            cancel()
        }
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }
}

extension View {
    /// The line over a page's groups, so it can travel from Today to Budget.
    func flowHeader(_ tab: AppTab) -> some View { modifier(FlowPart(tab: tab, isHeader: true)) }
    /// A page's groups. Nil while it's showing something else.
    func flowRows(_ tab: AppTab, _ list: BudgetFlow.List?) -> some View { modifier(FlowPart(tab: tab, isHeader: false, list: list)) }
}

private struct FlowPart: ViewModifier {
    @Environment(BudgetFlow.self) private var flow: BudgetFlow?
    var tab: AppTab
    var isHeader: Bool
    var list: BudgetFlow.List?

    func body(content: Content) -> some View {
        let _ = note()
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                if isHeader { flow?.headers[tab] = frame } else { flow?.rows[tab] = frame }
            }
    }

    private func note() { if !isHeader { flow?.lists[tab] = list } }
}

/// Drawn over both pages while one turns into the other.
struct BudgetFlowView: View {
    var flow: BudgetFlow

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            TimelineView(.animation) { timeline in
                let time = flow.moment(at: timeline.date), gone = FlowWater.part(time, 0, 0.09)
                ZStack(alignment: .topLeading) {
                    // One page leaves before the other arrives, so their words never cross.
                    Color.canvas.opacity(1 - FlowWater.part(time, 0.06, 0.12))
                    Canvas { context, _ in
                        context.translateBy(x: -origin.x, y: -origin.y)
                        // Passing the moment in makes it redraw every frame: Budget's layout can still settle after the first.
                        cover(at: time, in: context)
                    }
                    if let snapshot = flow.snapshot {
                        Snapshot(view: snapshot, origin: origin).opacity(1 - gone).offset(y: -10 * gone)
                    }
                    FlowRows(flow: flow, time: time, origin: origin)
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

    /// Hides Budget's own river and groups, which are drawn here until they've arrived.
    private func cover(at time: Double, in context: GraphicsContext) {
        guard time < .infinity, flow.isBudgetShowing, let budget = flow.budget else { return }
        var holes = [budget.frame]
        if flow.destination != nil, let header = flow.headers[.budget], let rows = flow.rows[.budget] { holes.append(header.union(rows)) }
        for hole in holes { context.fill(Path(hole), with: .color(.canvas)) }
    }

    private func draw(at date: Date, time: Double, in base: GraphicsContext, size: CGSize) {
        guard let today = flow.today, let streams = flow.streams else { return }
        let id = TodayStreams.Branch.spending.rawValue
        func picture(_ context: GraphicsContext, lift: Double) -> GraphicsContext {
            var context = context
            context.translateBy(x: today.frame.minX, y: today.frame.minY - lift)
            return context
        }
        guard let landing = flow.landing else {
            // Budget isn't up yet: Today's picture, just as it was.
            var still = base
            still.clip(to: Path(CGRect(x: 0, y: today.page.lowerBound, width: size.width, height: 4_000)))
            still = picture(still, lift: 0)
            if let scene = flow.scene { streams.draw(in: &still, scene: scene) }
            return
        }
        let water = FlowWater(time: time, start: landing.start, ceilings: (today.page.lowerBound, landing.place.frame.minY), course: landing.course)
        var context = base
        context.clip(to: Path(CGRect(x: 0, y: water.ceiling, width: size.width, height: 4_000)))
        let isLeaving = today.frame.maxY - water.lift > water.ceiling
        if isLeaving { streams.draw(without: id, in: picture(context, lift: water.lift)) }

        let arrival = water.arrival, outline = Path { $0.addLines(water.outline()); $0.closeSubpath() }
        // The plain water is let go behind the last color, so none of it shows around the finished river.
        let from = max(landing.course.first, (arrival?.settled ?? -1_000))
        if from < landing.course.last {
            var body = context
            body.clip(to: Path(CGRect(x: from, y: water.ceiling - 50, width: landing.course.last - from, height: 4_000)))
            body.fill(outline, with: .color(.streamSpending))
            body.clip(to: outline)
            if isLeaving { streams.drawSplits(of: id, open: water.splits, in: picture(body, lift: water.lift)) }
            water.drawLines(in: body, drift: flow.drift)
            if isLeaving { streams.drawName(of: id, in: picture(body, lift: water.lift)) }
        }
        if isLeaving { streams.drawSource(in: picture(context, lift: water.lift)) }

        if var arrival {
            // The river draws itself in its own space.
            let frame = landing.place.frame
            arrival.groups = arrival.groups.map { $0 - frame.minX }
            arrival.ahead -= frame.minX
            context.translateBy(x: frame.minX, y: frame.minY)
            flow.river?.draw(arriving: arrival, in: context)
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

/// The groups on their way down. Each row keeps its place in the list, and the lowest leave first to open up room for the river.
private struct FlowRows: View {
    var flow: BudgetFlow
    var time: Double
    var origin: CGPoint

    var body: some View {
        if let from = flow.lists[.home], let header = flow.headers[.home], let rows = flow.rows[.home], let today = flow.today {
            // Another month has nothing to travel to. Then they leave with the rest of Today.
            let to = flow.destination
            let newHeader = to.flatMap { _ in flow.headers[.budget] } ?? header, newRows = to.flatMap { _ in flow.rows[.budget] } ?? rows
            let lines = from.isGrid ? (from.rows.count + 1) / 2 : from.rows.count
            let bottom = today.page.upperBound + ((to == nil ? nil : flow.budget?.page.upperBound) ?? today.page.upperBound) * FlowWater.part(time, 0, 0.2) - today.page.upperBound * FlowWater.part(time, 0, 0.2)
            ZStack(alignment: .topLeading) {
                StreamListHeader(title: to?.title ?? from.title, detail: to?.detail ?? from.detail, showsColumns: from.rows.count > 2, isGroups: true,
                                 moment: to.map { _ in HeaderMoment(title: from.title, detail: from.detail, time: time) }) { AddGroupButton {} }
                    .background(Color.canvas)
                    .frame(width: newHeader.width)
                    .offset(x: newHeader.minX, y: place(header.minY, newHeader.minY, line: 0, of: lines))
                RowsOrColumns(progress: from.isGrid ? 1 : 0, fitsNames: from.rows.allSatisfy { $0.icon != nil }) {
                    ForEach(from.rows.indices, id: \.self) { index in
                        let line = (from.isGrid ? index / 2 : index) + 1, late = late(line, of: lines)
                        StreamRowView(row: still(to?.rows[index] ?? from.rows[index]), isTile: from.isGrid, moment: to.map { _ in
                            RowMoment(from: from.rows[index], swap: FlowWater.part(time, 0.09 + late, 0.15), count: FlowWater.part(time, 0.06 + late, 0.27))
                        })
                        .background(Color.canvas)
                        .offset(y: place(rows.minY, newRows.minY, line: line, of: lines) - newRows.minY)
                    }
                }
                .frame(width: newRows.width)
                .offset(x: newRows.minX, y: newRows.minY)
            }
            .offset(x: -origin.x, y: -origin.y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .mask(alignment: .top) {
                // Today's groups fade out over its bottom line, until that's gone.
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(FlowWater.part(time, 0, 0.1))], startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
                .frame(height: max(bottom - origin.y, 0))
            }
            .opacity(to == nil && flow.isBudgetShowing ? 1 - FlowWater.part(time, 0, 0.09) : 1)
        }
    }

    private func late(_ line: Int, of lines: Int) -> Double { min(0.018, 0.11 / Double(max(lines, 1))) * Double(lines - line) }
    private func place(_ from: Double, _ to: Double, line: Int, of lines: Int) -> Double { from + (to - from) * FlowWater.part(time, 0.02 + late(line, of: lines), 0.27) }

    /// Only a picture of the row: nothing to tap.
    private func still(_ row: StreamRow) -> StreamRow {
        var row = row
        row.destination = nil
        return row
    }
}

// MARK: - Letters

/// What a list's header said on the last page, and how far along the change is.
struct HeaderMoment {
    var title: String
    var detail: String
    var time: Double
}

/// Words that change like a tight reel: each old letter rolls down and out while the new one rolls in from above,
/// one after another from the left. Letters only ever move down, in the place they'll stay.
struct ReelText: View {
    var text: String
    var from: String?
    var time: Double?
    var alignment: Alignment

    var body: some View {
        if let from, let time {
            Text(text)
                .textRenderer(Reel(time: time, isNew: true))
                .overlay(alignment: alignment) { Text(from).fixedSize().textRenderer(Reel(time: time, isNew: false)) }
        } else {
            Text(text)
        }
    }

    private struct Reel: TextRenderer {
        var time: Double
        var isNew: Bool

        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            for line in layout {
                let height = line.typographicBounds.rect.height, left = line.typographicBounds.rect.minX
                for run in line {
                    for letter in run {
                        let u = min(max((time - 0.14 - 0.0008 * (letter.typographicBounds.rect.minX - left)) / 0.2, 0), 1)
                        let rolled = u < 0.5 ? 8 * pow(u, 4) : 1 - 8 * pow(1 - u, 4)
                        var place = context
                        place.opacity = isNew ? StreamMath.smooth(rolled * 1.3 - 0.2) : StreamMath.smooth(1.1 - rolled * 1.3)
                        place.translateBy(x: 0, y: (isNew ? rolled - 1 : rolled) * height)
                        place.draw(letter)
                    }
                }
            }
        }
    }
}
