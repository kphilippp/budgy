import SwiftUI
import UIKit

/// Going from Today to Budget: Spending pours out of Today's picture and becomes Budget's river, while the groups under it travel
/// down and go from what you spent to what's left. It plays the first time each time the app is opened. After that, going between
/// the two either way is a quick wash: the new page's streams run in and take the old picture with them (see `FlowWash`).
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

    enum Style { case pour, wash }

    private(set) var isRunning = false
    /// Goes up each time the water arrives, so it can be felt.
    private(set) var arrivals = 0
    /// Today as it was when you left, fading out over Budget.
    @ObservationIgnored fileprivate var snapshot: UIView?
    @ObservationIgnored private var hasPlayed = false
    @ObservationIgnored fileprivate var style = Style.pour
    @ObservationIgnored fileprivate var from = AppTab.home
    @ObservationIgnored fileprivate var to = AppTab.budget
    /// The page that's on now. It's back to `from` after changing your mind partway.
    @ObservationIgnored fileprivate var heading = AppTab.budget
    /// You went back partway. The rest of the page has already changed, so only the streams and the groups still travel.
    @ObservationIgnored fileprivate var hasTurned = false
    @ObservationIgnored private var waits = 0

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

    fileprivate func place(_ tab: AppTab) -> Place? { tab == .home ? today : budget }
    private func isShowing(_ tab: AppTab) -> Bool { tab == .home ? isTodayShowing : isBudgetShowing }
    fileprivate var hasStarted: Bool { last != nil }

    /// Call just before the tab changes, while the old page is still on screen. False when this change has nothing to play.
    func change(from: AppTab, to: AppTab) -> Bool {
        guard from != to, [from, to].allSatisfy({ $0 == .home || $0 == .budget }) else { return false }
        if isRunning {
            guard style == .wash, hasStarted else { return false }
            // It turns around from wherever it is.
            (heading, hasTurned, snapshot) = (to, true, nil)
            return true
        }
        // It's painted in the flat page color, which would show as patches on Liquid Glass.
        guard !Color.isGlass, isShowing(from), let old = place(from), let window = Self.window,
              old.frame.maxY > old.page.lowerBound + 60, old.frame.minY < window.bounds.height * 0.7,
              let snapshot = window.snapshotView(afterScreenUpdates: false) else { return false }
        // The streams and the groups are drawn live over this, so they're cut out of the picture. Covering them wouldn't do: they'd show through as it fades.
        let picture = UIView(frame: snapshot.frame), cut = CAShapeLayer(), path = UIBezierPath(rect: snapshot.bounds)
        let page = CGRect(x: 0, y: old.page.lowerBound, width: snapshot.bounds.width, height: old.page.upperBound - old.page.lowerBound)
        var holes = [old.frame]
        if lists[from] != nil, let header = headers[from], let rows = rows[from] { holes.append(header.union(rows)) }
        for hole in holes { path.append(UIBezierPath(rect: hole.intersection(page))) }
        cut.path = path.cgPath
        cut.fillRule = .evenOdd
        picture.addSubview(snapshot)
        picture.layer.mask = cut
        self.snapshot = picture
        (asked, last, elapsed, drift, waits) = (.now, nil, 0, 0, 0)
        style = from == .home && !hasPlayed ? .pour : .wash
        (self.from, self.to, heading, hasTurned) = (from, to, to, false)
        if style == .pour { hasPlayed = true }
        isRunning = true
        return true
    }

    func cancel() {
        guard isRunning else { return }
        isRunning = false
        snapshot = nil
    }

    /// The next page's groups, when they're the same ones. Otherwise (bills are open, or nothing is) they just arrive with the page.
    fileprivate var destination: List? {
        guard let from = lists[from], let to = lists[to], from.isGrid == to.isGrid, from.rows.map(\.id) == to.rows.map(\.id) else { return nil }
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
        drift += step * WaterLine.speed
        self.last = date
        // Stays a moment after it's done. What's under it is the same picture, so nothing is seen to change hands.
        if elapsed > FlowWater.seconds + 0.1 { arrive() } else if landing == nil { stop() }
        return FlowWater.moment(elapsed)
    }

    /// How far along the wash is, 0 to 1. It starts once the new page is there, and runs the other way after you turn back.
    fileprivate func progress(at date: Date) -> Double {
        guard isRunning, let asked else { return 0 }
        guard let last else {
            waits += 1
            if isShowing(to), let new = place(to), new.frame.maxY > new.page.lowerBound + 60, to == .home ? streams != nil : river?.course() != nil {
                last = date
            } else if waits > 6, date.timeIntervalSince(asked) > 0.15 { stop() }
            return 0
        }
        let step = min(max(date.timeIntervalSince(last), 0), 1 / 30)
        drift += step * WaterLine.speed
        self.last = date
        elapsed = max(elapsed + (heading == to ? step : -step), 0)
        if heading == to ? elapsed > FlowWash.seconds + 0.04 : elapsed == 0 { stop() }
        return min(elapsed / FlowWash.seconds, 1)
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
                let isWash = flow.style == .wash, time = isWash ? flow.progress(at: timeline.date) : flow.moment(at: timeline.date)
                let gone = isWash ? FlowWater.part(time, 0, 0.3) : FlowWater.part(time, 0, 0.09)
                let here = isWash ? FlowWater.part(time, 0.22, 0.36) : FlowWater.part(time, 0.06, 0.12)
                ZStack(alignment: .topLeading) {
                    // One page leaves before the other arrives, so their words never cross.
                    Color.canvas.opacity(flow.hasTurned ? 0 : 1 - here)
                    Canvas { context, _ in
                        context.translateBy(x: -origin.x, y: -origin.y)
                        // Passing the moment in makes it redraw every frame: the new page's layout can still settle after the first.
                        cover(at: time, in: context)
                    }
                    if let snapshot = flow.snapshot {
                        Snapshot(view: snapshot, origin: origin).opacity(1 - gone).offset(y: (isWash ? -6 : -10) * gone)
                    }
                    FlowRows(flow: flow, time: isWash ? time * FlowWash.listEnd : time, origin: origin)
                    Canvas { context, size in
                        context.translateBy(x: -origin.x, y: -origin.y)
                        if isWash { wash(time, in: context, size: size) } else { draw(at: timeline.date, time: time, in: context, size: size) }
                    }
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The new page's streams running in over the old page's picture, which is only there ahead of them.
    private func wash(_ time: Double, in base: GraphicsContext, size: CGSize) {
        guard let old = flow.place(flow.from), let new = flow.place(flow.to) else { return }
        let wash = FlowWash(progress: time)
        /// Each picture stays on the part of its page that scrolls, and above the groups, which are on their way past.
        func page(_ place: BudgetFlow.Place) -> GraphicsContext {
            var context = base, bottom = place.page.upperBound
            if flow.destination != nil, let header = flow.headers[flow.from], let newHeader = flow.headers[flow.to] {
                bottom = min(bottom, FlowRows.place(header.minY, newHeader.minY, line: 0, of: 0, time: time * FlowWash.listEnd))
            }
            context.clip(to: Path(CGRect(x: 0, y: place.page.lowerBound, width: size.width, height: max(bottom - place.page.lowerBound, 0))))
            return context
        }
        func picture(_ tab: AppTab, at frame: CGRect, in context: GraphicsContext) {
            var context = context
            context.translateBy(x: frame.minX, y: frame.minY)
            if tab == .budget { flow.river?.drawAgain(in: context) } else if let scene = flow.scene { flow.streams?.draw(in: &context, scene: scene) }
        }
        var ahead = page(old), behind = page(new)
        ahead.opacity = 1 - FlowWater.part(time, 0.35, 0.4)
        if flow.to == .budget {
            guard time > 0, let course = flow.river?.course() else { return picture(flow.from, at: old.frame, in: ahead) }
            let arrival = wash.river(from: course.first, to: course.last, groupCount: course.groupCount)
            let front = new.frame.minX + max(arrival.groups.max() ?? 0, arrival.ahead) + 4
            ahead.clip(to: Path(CGRect(x: front, y: 0, width: max(size.width - front, 0), height: 4_000)))
            picture(flow.from, at: old.frame, in: ahead)
            behind.translateBy(x: new.frame.minX, y: new.frame.minY)
            flow.river?.draw(arriving: arrival, in: behind)
        } else {
            guard time > 0, let lanes = flow.streams?.lanes else { return picture(flow.from, at: old.frame, in: ahead) }
            let edge = wash.fall(over: lanes, width: new.frame.width, height: new.frame.height, landing: TodayStreams.landing)
            // The old picture can start higher up than the new one. Then it's let go from its own top.
            let above = min(old.frame.minY - new.frame.minY, 0) * (1 - FlowWater.part(time, 0, 0.3))
            let front = new.frame.minY + above + (edge.map { $0.y }.max() ?? 0) + 3
            ahead.clip(to: Path(CGRect(x: 0, y: front, width: size.width, height: 4_000)))
            picture(flow.from, at: old.frame, in: ahead)
            behind.clip(to: Path { path in
                path.addLines([CGPoint(x: 0, y: -40)] + edge + [CGPoint(x: new.frame.width, y: -40)])
                path.closeSubpath()
            }.offsetBy(dx: new.frame.minX, dy: new.frame.minY))
            picture(flow.to, at: new.frame, in: behind)
        }
    }

    /// Hides the page's own picture and groups, which are drawn here until they've arrived.
    private func cover(at time: Double, in context: GraphicsContext) {
        let tab = flow.heading
        guard time < .infinity, flow.style == .wash ? flow.hasStarted : flow.isBudgetShowing, let place = flow.place(tab) else { return }
        var holes = [place.frame]
        if flow.destination != nil, let header = flow.headers[tab], let rows = flow.rows[tab] { holes.append(header.union(rows)) }
        for hole in holes { context.fill(Path(hole), with: .color(.canvas)) }
        // After turning back, the other picture can still be over words this page has already put there.
        if flow.hasTurned, let other = flow.place(tab == flow.to ? flow.from : flow.to) {
            let still = tab == flow.to ? 1 - FlowWater.part(time, 0.5, 0.4) : FlowWater.part(time, 0, 0.35)
            context.fill(Path(other.frame), with: .color(.canvas.opacity(still)))
        }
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

/// The groups on their way. Each row keeps its place in the list. Going down the lowest leave first, to open up room for the river;
/// going up the highest do.
private struct FlowRows: View {
    var flow: BudgetFlow
    var time: Double
    var origin: CGPoint

    var body: some View {
        if let from = flow.lists[flow.from], let header = flow.headers[flow.from], let rows = flow.rows[flow.from], let old = flow.place(flow.from) {
            // Another month has nothing to travel to. Then they leave with the rest of the page.
            let to = flow.destination
            let newHeader = to.flatMap { _ in flow.headers[flow.to] } ?? header, newRows = to.flatMap { _ in flow.rows[flow.to] } ?? rows
            let lines = from.isGrid ? (from.rows.count + 1) / 2 : from.rows.count
            let end = (to == nil ? nil : flow.place(flow.to)) ?? old
            let bottom = old.page.upperBound + (end.page.upperBound - old.page.upperBound) * FlowWater.part(time, 0, 0.2)
            // Today's groups fade out over its bottom line, until that's gone or once it's back.
            let isFaded = flow.from == .home ? 1 - FlowWater.part(time, 0, 0.1) : FlowWater.part(time, 0.3, 0.14)
            ZStack(alignment: .topLeading) {
                StreamListHeader(title: to?.title ?? from.title, detail: to?.detail ?? from.detail, showsColumns: from.rows.count > 2, isGroups: true,
                                 moment: to.map { _ in HeaderMoment(title: from.title, detail: from.detail, time: time) }) { AddGroupButton {} }
                    .background(Color.canvas)
                    .frame(width: newHeader.width)
                    .offset(x: newHeader.minX, y: Self.place(header.minY, newHeader.minY, line: 0, of: lines, time: time))
                RowsOrColumns(progress: from.isGrid ? 1 : 0, fitsNames: from.rows.allSatisfy { $0.icon != nil }) {
                    ForEach(from.rows.indices, id: \.self) { index in
                        let line = (from.isGrid ? index / 2 : index) + 1, late = Self.late(line, of: lines, isDown: newRows.minY >= rows.minY)
                        StreamRowView(row: still(to?.rows[index] ?? from.rows[index]), isTile: from.isGrid, moment: to.map { _ in
                            RowMoment(from: from.rows[index], swap: FlowWater.part(time, 0.09 + late, 0.15), count: FlowWater.part(time, 0.06 + late, 0.27))
                        })
                        .background(Color.canvas)
                        .offset(y: Self.place(rows.minY, newRows.minY, line: line, of: lines, time: time) - newRows.minY)
                    }
                }
                .frame(width: newRows.width)
                .offset(x: newRows.minX, y: newRows.minY)
            }
            .offset(x: -origin.x, y: -origin.y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(1 - isFaded)], startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
                .frame(height: max(bottom - origin.y, 0))
            }
            .opacity(to == nil && flow.hasStarted ? 1 - FlowWater.part(time, 0, 0.09) : 1)
        }
    }

    private static func late(_ line: Int, of lines: Int, isDown: Bool) -> Double { min(0.018, 0.11 / Double(max(lines, 1))) * Double(isDown ? lines - line : line) }
    static func place(_ from: Double, _ to: Double, line: Int, of lines: Int, time: Double) -> Double {
        from + (to - from) * FlowWater.part(time, 0.02 + late(line, of: lines, isDown: to >= from), 0.27)
    }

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
