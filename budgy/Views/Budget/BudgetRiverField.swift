import SwiftUI
import UIKit

/// Draws the month's river. Pinch to stretch it into days and back; drag along the days; tap a week to open it.
struct BudgetRiverField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var simulation = BudgetRiverSimulation()
    @State private var isVisible = false
    @State private var isOnScreen = true
    /// With Reduce Motion nothing runs by itself, so each touch asks for its own redraw.
    @State private var redraws = 0
    /// Two fingers are down. Nothing else moves until they lift.
    @State private var isPinching = false

    static let height = 264.0

    /// The month, or the one group that's open.
    var river: BudgetRiver
    @Binding var isDaily: Bool
    /// Stretched taller, to see into thin streams.
    @Binding var isTall: Bool
    @Binding var day: Int?

    var body: some View {
        let isPaused = reduceMotion || !isVisible || !isOnScreen || scenePhase != .active, shape = river.shape
        GeometryReader { proxy in
            TimelineView(.animation(paused: isPaused)) { timeline in
                Canvas { context, size in
                    _ = redraws
                    simulation.step(to: river, shape: shape, day: day, width: size.width, at: timeline.date, animated: !reduceMotion)
                    simulation.draw(river, in: context, size: size)
                }
            }
            // A new timeline for each start: one that begins paused can miss being started. See StreamField.
            .id(isPaused)
            .transition(.identity)
            .contentShape(.rect)
            .onTapGesture { tap(at: $0.x) }
            .background(RiverPinch(isDown: $isPinching, onBegan: { isUpright, point in
                if isUpright { simulation.height.beginPinch(at: point.y) } else { simulation.lens?.beginPinch(at: point.x) }
            }, onChange: { isUpright, scale, point in
                if isUpright { simulation.height.pinch(scale: scale, at: point.y) } else { simulation.lens?.pinch(scale: scale, at: point.x) }
                changed()
            }, onEnd: { isUpright, speed in
                if isUpright { simulation.height.endPinch() } else { simulation.lens?.endPinch(speed: speed) }
                changed()
            }))
            .gesture(RiverRise(isEnabled: isTall && !isPinching, canMove: { simulation.height.canMove($0) }, onBegan: { simulation.height.beginDrag() }, onChange: { moved in
                guard !isPinching else { return }
                simulation.height.drag(by: moved)
                changed()
            }, onEnd: { speed in
                guard !isPinching else { return }
                simulation.height.endDrag(speed: speed)
                changed()
            }))
            .gesture(SidewaysPan(isEnabled: isDaily && !isPinching, onChange: { moved in
                guard !isPinching else { return }
                if simulation.lens?.isHeld == false { simulation.lens?.beginDrag() }
                simulation.lens?.drag(by: moved.width)
                changed()
            }, onSpeed: { simulation.lastSpeed = $0 }, onEnd: { moved in
                guard !isPinching else { return }
                simulation.lens?.endDrag(speed: moved == nil ? 0 : simulation.lastSpeed)
                changed()
            }))
            .accessibilityChildren { spoken }
        }
        .frame(height: Self.height)
        .overlay(alignment: .topTrailing) {
            if isTall {
                Button("Zoom out", systemImage: "arrow.down.right.and.arrow.up.left") { isTall = false }
                    .font(.fixedFigtree(13, weight: .bold))
                    .foregroundStyle(.canvas)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Color.ink, in: .capsule)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
                    .padding(.trailing, 30)
                    .transition(.opacity)
            }
        }
        .animation(Motion.animation(Motion.quick, reduceMotion: reduceMotion), value: isTall)
        // Words under a river have only a day's width. The list below repeats a day's purchases at any size.
        .dynamicTypeSize(.large)
        .sensoryFeedback(.selection, trigger: isDaily)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .onChange(of: isDaily) { _, daily in
            // The button was used, rather than fingers.
            if simulation.lens?.isDaily != daily { simulation.lens?.show(daily: daily, from: river.elapsed == 0 ? 0 : river.elapsed - 4) }
            if !daily { day = nil }
            if reduceMotion { redraws += 1 }
        }
        .onChange(of: isTall) { _, tall in
            if !tall, simulation.height.isTall { simulation.height.reset() }
            if reduceMotion { redraws += 1 }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            guard let page = proxy.bounds(of: .scrollView(axis: .vertical))?.height, proxy.size.height > 0 else { return true }
            let frame = proxy.frame(in: .scrollView(axis: .vertical))
            return frame.maxY > -40 && frame.minY < page + 40
        } action: { isOnScreen = $0 }
    }

    private func changed() {
        if let lens = simulation.lens, lens.isDaily != isDaily { isDaily = lens.isDaily }
        if simulation.height.isTall != isTall { isTall = simulation.height.isTall }
        if reduceMotion { redraws += 1 }
    }

    private func tap(at x: Double) {
        guard let lens = simulation.lens else { return }
        let index = Int(lens.day(at: x).rounded(.down))
        guard (0..<river.dayCount).contains(index) else { day = nil; return }
        if isDaily { choose(index) } else { open(index / BudgetRiver.weekLength * BudgetRiver.weekLength) }
    }

    private func open(_ first: Int) {
        simulation.lens?.show(daily: true, from: first)
        changed()
    }

    private func choose(_ index: Int) {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { day = day == index ? nil : index }
    }

    @ViewBuilder private var spoken: some View {
        if isDaily {
            ForEach(0..<river.dayCount, id: \.self) { index in
                Button(river.label(index..<index + 1)) { choose(index) }.accessibilityAddTraits(day == index ? .isSelected : [])
            }
        } else {
            ForEach(river.weeks, id: \.self) { week in
                Button(river.label(week)) { open(week.lowerBound) }.accessibilityHint("Shows it day by day")
            }
        }
    }
}

/// The moving state behind the river. A class, so a frame can advance it without redrawing any views.
final class BudgetRiverSimulation {
    var lens: RiverLens?
    var height = RiverHeight(middle: middle, half: tallest / 2)
    var lastSpeed = 0.0

    private var id: String?
    private var shape: BudgetRiver.Shape?
    private var speeds: [Double] = []
    private var time = 0.0, lastDate: Date?
    private var poured = 0.0, pourSpeed = 0.0
    /// How far the moving lines have been carried by pinching and dragging, so they stay with the water.
    private var carried = 0.0
    private var chosen: Int?, chosenFade = 0.0

    private static let middle = 110.0, tallest = 204.0

    func step(to river: BudgetRiver, shape target: BudgetRiver.Shape, day: Int?, width: Double, at date: Date, animated: Bool) {
        let dt = min(max(date.timeIntervalSince(lastDate ?? date), 0), 0.05)
        lastDate = date
        time += dt
        guard width > 0 else { return }

        if lens == nil || lens?.dayCount != river.dayCount {
            let daily = lens?.isDaily ?? false
            lens = RiverLens(width: width, dayCount: river.dayCount)
            if daily { lens?.show(daily: true); lens?.finish() }
        }
        lens?.width = width
        if animated { height.step(dt) } else if !height.isHeld { height.finish() }
        let middle = width / 2, before = lens?.day(at: middle) ?? 0
        if animated { lens?.step(dt) } else if lens?.isHeld == false { lens?.finish() }
        carried += (lens?.x(before) ?? middle) - middle

        if id != river.id || shape?.values.count != target.values.count || !animated {
            if id != river.id { poured = animated ? 0 : 1; pourSpeed = 0 }
            id = river.id
            shape = target
            speeds = target.values.map { _ in 0 }
        } else if var now = shape, now != target {
            // One step of the shared spring for every number, with the slow part worked out once.
            let stiffness = StreamMath.stiffness, decay = exp(-stiffness * dt)
            var isMoving = false
            for index in now.values.indices {
                let goal = target.values[index], distance = now.values[index] - goal
                guard distance != 0 || speeds[index] != 0 else { continue }
                let momentum = (speeds[index] + stiffness * distance) * dt
                speeds[index] = (speeds[index] - stiffness * momentum) * decay
                now.values[index] = goal + (distance + momentum) * decay
                if abs(now.values[index] - goal) > 0.005 { isMoving = true }
            }
            shape = isMoving ? now : target
        }
        if animated { StreamMath.spring(&poured, &pourSpeed, to: 1, stiffness: 5.5, dt: dt) } else { poured = 1 }

        if let day { chosen = day }
        let goal = day == nil ? 0.0 : 1
        chosenFade = animated ? goal + (chosenFade - goal) * exp(-dt * 14) : goal
    }

    /// Where everything goes at this moment, so the drawing can ask for any part of it.
    private struct Layout {
        var lens: RiverLens, shape: BudgetRiver.Shape
        var elapsed: Double
        var zoom = 0.0, openness = 0.0, middle = 0.0, points = 0.0, tallest = 0.0
        var first = 0.0, last = 0.0, today = 0.0
        /// Half the distance between the banks, and half the river still to come.
        var bank = 0.0, ahead = 0.0

        /// Across the river at one place: how wide each group is.
        func widths(at x: Double) -> [Double] {
            let day = min(lens.day(at: x), elapsed)
            let widths = (0..<shape.groupCount).map { max(shape.rate($0, at: day, zoom: zoom, openness: openness), 0) * points }
            let total = widths.reduce(0, +), fit = total > tallest ? tallest / total : 1
            return widths.map { $0 * fit }
        }
    }

    private func layout(_ river: BudgetRiver, width: Double) -> Layout? {
        guard let lens, let shape else { return nil }
        var layout = Layout(lens: lens, shape: shape, elapsed: Double(river.elapsed))
        layout.zoom = min(max(lens.detail, 0), 1)
        layout.openness = height.openness
        layout.middle = height.center
        layout.tallest = Self.tallest * height.scale
        layout.first = max(lens.x(0), 0)
        layout.last = min(lens.x(Double(river.dayCount)), width)
        layout.today = min(lens.x(Double(river.elapsed)), layout.last)
        guard layout.last > layout.first else { return nil }

        // Points per dollar a day. A rare huge day is cut off at the tallest rather than squashing every other day flat.
        // Weeks are there to be compared, so they keep their true sizes unless the banks would all but touch.
        func scale(_ widest: Double, thinnestBanks: Double) -> Double {
            guard widest > 0 else { return 0 }
            return max(Self.tallest / widest, shape.evenDay > 0 ? thinnestBanks / shape.evenDay : 0)
        }
        let wide = scale(shape.widestMonth, thinnestBanks: 10)
        layout.points = (wide + (scale(shape.widestDay, thinnestBanks: 30) - wide) * layout.zoom) * height.scale
        layout.bank = shape.evenDay * layout.points / 2
        layout.ahead = min(shape.dayAhead * layout.points, layout.tallest) / 2
        return layout
    }

    func draw(_ river: BudgetRiver, in base: GraphicsContext, size: CGSize) {
        guard let layout = layout(river, width: size.width) else { return }
        let lens = layout.lens, zoom = layout.zoom, middle = layout.middle, window = Self.middle * 2
        let first = layout.first, last = layout.last, today = layout.today, bank = layout.bank, ahead = layout.ahead

        var context = base
        context.clip(to: Path(CGRect(x: 0, y: 0, width: first + (last - first) * poured, height: height.scale > 1.001 ? window : size.height)))
        if bank > 0.5 { context.fill(Path(CGRect(x: first, y: middle - bank, width: last - first, height: bank * 2)), with: .color(.hairline.opacity(0.5))) }
        func widths(at x: Double) -> [Double] { layout.widths(at: x) }

        var edge = 0.0
        if today > first + 1, river.elapsed > 0 {
            let steps = max(Int(((today - first) / 3).rounded(.up)), 2)
            // The river drawing runs down the page, so lay it on its side: along is x, across is y.
            let levels = (0...steps).map { step in
                let x = first + (today - first) * Double(step) / Double(steps), across = widths(at: x)
                return River.level(y: x, x: middle - across.reduce(0, +) / 2, widths: across)
            }
            edge = levels.last.map { (($0.edges.last ?? 0) - ($0.edges.first ?? 0)) / 2 } ?? 0
            var sideways = context
            sideways.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0))
            sideways.draw(River(colors: river.groups.map(\.color), levels: levels, isCurved: false), time: time, origin: -carried, visible: 0...window, spacing: 15 * max(height.scale / 2.5, 1))

            if bank > 0.5, let widest = levels.map({ ($0.edges.last ?? 0) - ($0.edges.first ?? 0) }).max(), widest > bank * 2 + 1 {
                // Past the banks the river gets a red edge. The streams keep their own colors, since that's where the money went.
                var outside = sideways
                outside.clip(to: Path { path in
                    path.addRect(CGRect(x: -1_000, y: first, width: middle - bank + 1_000, height: today - first))
                    path.addRect(CGRect(x: middle + bank, y: first, width: 1_000, height: today - first))
                })
                for (side, gap) in [(0, -3.5), (river.groups.count, 3.5)] {
                    outside.stroke(Path { path in
                        path.addLines(levels.map { CGPoint(x: $0.edges[side] + gap, y: $0.y) })
                    }, with: .color(.negative), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                }
            }
        }

        if river.daysLeft > 0, last > today {
            let start = max(today, first)
            if ahead > 0.3 {
                let bend = river.elapsed > 0 ? 34.0 : 0.001
                func half(_ x: Double) -> Double { edge + (ahead - edge) * StreamMath.smooth((x - lens.x(Double(river.elapsed))) / bend) }
                context.fill(Path { path in
                    let places = Array(stride(from: start, to: last, by: 4)) + [last]
                    for (index, x) in places.enumerated() {
                        let point = CGPoint(x: x, y: middle - half(x))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    for x in places.reversed() { path.addLine(to: CGPoint(x: x, y: middle + half(x))) }
                    path.closeSubpath()
                }, with: .color(.ink.opacity(0.16)))
            } else {
                context.stroke(Path { $0.move(to: CGPoint(x: start + 6, y: middle)); $0.addLine(to: CGPoint(x: last, y: middle)) },
                               with: .color(river.left < -0.5 ? .negative : .inkTertiary), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [4, 6]))
            }
        }

        // Weeks are always marked. Days come in as it opens up.
        for day in 1..<max(river.dayCount, 2) {
            let isWeek = day.isMultiple(of: BudgetRiver.weekLength), x = lens.x(Double(day))
            guard x > first, x < last, isWeek || zoom > 0.02 else { continue }
            context.fill(Path(CGRect(x: x - (isWeek ? 1 : 0.5), y: 4, width: isWeek ? 2 : 1, height: window - 8)), with: .color(.canvas.opacity(isWeek ? 1 : zoom)))
        }
        if bank > 0.5 {
            for y in [middle - bank, middle + bank] {
                context.stroke(Path { $0.move(to: CGPoint(x: first, y: y)); $0.addLine(to: CGPoint(x: last, y: y)) }, with: .color(.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        let progress = min(max(lens.zoom, 0), 1)
        // Weeks' names leave before days' names arrive, which is once they have room not to touch.
        let weeks = 1 - StreamMath.smooth((progress - 0.35) / 0.3), days = StreamMath.smooth((progress - 0.68) / 0.24)

        // How much went to each group, on its own stream wherever there's room.
        func amounts(_ span: Range<Int>, opacity: Double) {
            let known = span.clamped(to: 0..<river.elapsed)
            guard opacity > 0, !known.isEmpty else { return }
            let from = lens.x(Double(known.lowerBound)), to = lens.x(Double(known.upperBound)), x = (from + to) / 2
            guard to > first, from < last else { return }
            let across = widths(at: x)
            var top = middle - across.reduce(0, +) / 2, context = context
            for (group, width) in zip(river.groups, across) {
                defer { top += width }
                // A stream that runs past the window keeps its amount in the part you can see.
                let low = max(top, 0), high = min(top + width, window)
                // Fades in as its stream gets thick enough to hold it.
                let room = StreamMath.smooth((high - low - 14) / 5)
                guard room > 0.01 else { continue }
                context.opacity = opacity * room
                let y = (low + high) / 2
                let text = context.resolve(Text(known.reduce(0) { $0 + group.days[$1] }.currencyWhole).font(.fixedFigtree(12, weight: .bold)).monospacedDigit().foregroundStyle(Color.onStream))
                let size = text.measure(in: CGSize(width: 200, height: 40))
                guard size.width + 8 <= to - from else { continue }
                // Clears the moving lines, and a bank, from behind the figures.
                let plate = CGRect(x: x - size.width / 2 - 3, y: y - size.height / 2, width: size.width + 6, height: size.height)
                context.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(group.color))
                context.draw(text, at: CGPoint(x: x, y: y))
            }
        }
        // One group on its own already has its amount underneath.
        if river.groups.count(where: { group in group.days.contains { $0 > 0 } }) > 1 {
            if weeks > 0 { for week in river.weeks { amounts(week, opacity: weeks) } }
            if days > 0 { for day in 0..<river.elapsed { amounts(day..<day + 1, opacity: days) } }
        }

        if let chosen, chosenFade > 0.01 {
            let from = lens.x(Double(chosen)), to = lens.x(Double(chosen + 1))
            for rect in [CGRect(x: 0, y: 0, width: max(from, 0), height: window), CGRect(x: to, y: 0, width: max(size.width - to, 0), height: window)] {
                context.fill(Path(rect), with: .color(.canvas.opacity(0.62 * chosenFade)))
            }
        }

        if weeks > 0 { for week in river.weeks { label(week, river, lens, opacity: weeks * poured, isDay: false, in: base, width: size.width) } }
        if days > 0 { for day in 0..<river.dayCount { label(day..<day + 1, river, lens, opacity: days * poured, isDay: true, in: base, width: size.width) } }
    }

    /// The amount, and which week or day it's for.
    private func label(_ days: Range<Int>, _ river: BudgetRiver, _ lens: RiverLens, opacity: Double, isDay: Bool, in base: GraphicsContext, width: Double) {
        let x = (lens.x(Double(days.lowerBound)) + lens.x(Double(days.upperBound))) / 2
        guard x > -30, x < width + 30 else { return }
        var context = base
        context.opacity = opacity
        let isAhead = river.isAhead(days.lowerBound), isToday = isDay && days.lowerBound == river.elapsed - 1 && river.daysLeft > 0
        let date = river.date(days.lowerBound)
        if !isAhead || river.budget > 0 {
            context.draw(Text(river.amount(in: days).currencyWhole).font(.fixedFigtree(14, weight: .bold)).monospacedDigit()
                .foregroundStyle(river.isOver(days) ? Color.negative : isAhead ? .inkSecondary : .ink), at: CGPoint(x: x, y: Self.middle * 2 + 14))
        }
        let name = isDay ? "\(date.formatted(.dateTime.weekday(.abbreviated))) \(date.formatted(.dateTime.day()))" : date.formatted(.dateTime.month(.abbreviated).day())
        context.draw(Text(name).font(.fixedFigtree(12, weight: isToday ? .bold : .medium)).foregroundStyle(isToday ? Color.ink : .inkSecondary), at: CGPoint(x: x, y: Self.middle * 2 + 31))
    }
}

/// Two fingers on the river: moving apart sideways stretches it into days, moving apart up and down makes it thicker.
/// Each pinch does one or the other. The page holds still while they're down.
///
/// Sits behind the river and listens to the whole window, because the river is short and one of the fingers often lands
/// outside it. SwiftUI's own way of adding a recognizer hears only the river, and can't reach the page to hold it.
private struct RiverPinch: UIViewRepresentable {
    /// From the second finger landing until the pinch is over.
    @Binding var isDown: Bool
    /// Whether the fingers are moving up and down, and where the middle of them is.
    var onBegan: (Bool, CGPoint) -> Void
    /// How much wider the fingers are than when they began.
    var onChange: (Bool, Double, CGPoint) -> Void
    /// How fast they were moving, as a share of the size each second.
    var onEnd: (Bool, Double) -> Void

    func makeUIView(context: Context) -> Area { Area() }

    func updateUIView(_ area: Area, context: Context) {
        area.onDown = { if isDown != $0 { isDown = $0 } }
        area.onBegan = onBegan
        area.onChange = onChange
        area.onEnd = onEnd
    }

    static func dismantleUIView(_ area: Area, coordinator: ()) { area.detach() }

    /// Marks where the river is.
    final class Area: UIView, UIGestureRecognizerDelegate {
        var onDown: (Bool) -> Void = { _ in }
        var onBegan: (Bool, CGPoint) -> Void = { _, _ in }
        var onChange: (Bool, Double, CGPoint) -> Void = { _, _, _ in }
        var onEnd: (Bool, Double) -> Void = { _, _ in }

        private let pinch = Recognizer()
        private var point = CGPoint.zero
        /// The pinch being followed, once it's clear which way it's going.
        private var isUpright: Bool?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            pinch.area = self
            pinch.delegate = self
            pinch.addTarget(self, action: #selector(pinched))
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// The page the river is on.
        var page: UIScrollView? {
            var above = superview
            while let next = above, !(next is UIScrollView) { above = next.superview }
            return above as? UIScrollView
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(pinch)
        }

        func detach() { pinch.view?.removeGestureRecognizer(pinch) }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func pinched() {
            // With one finger left, the middle would jump to it.
            if pinch.numberOfTouches > 1 { point = pinch.location(in: self) }
            switch pinch.state {
            case .began, .changed:
                guard let upright = pinch.direction.isUpright else { return }
                if isUpright == nil {
                    isUpright = upright
                    onBegan(upright, point)
                }
                onChange(upright, pinch.scale, point)
            case .ended, .cancelled, .failed:
                guard let upright = isUpright else { return }
                isUpright = nil
                onEnd(upright, pinch.state == .ended && pinch.scale > 0 ? pinch.velocity / pinch.scale : 0)
            default: break
            }
        }
    }

    /// Watches both fingers from the moment the second one lands, before a pinch has officially begun.
    final class Recognizer: UIPinchGestureRecognizer {
        weak var area: Area?
        private(set) var direction = PinchDirection()
        /// What else was following these fingers: the page's scrolling, and any row one of them landed on. Off until the pinch is over.
        private var others: [UIGestureRecognizer] = []
        private var fingers: Set<UITouch> = []
        private var isOnRiver = false

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            guard let area, let scroll = area.page else { state = .failed; return }
            // One finger on the river is enough. A sheet over the page doesn't count.
            if touches.contains(where: { area.bounds.contains($0.location(in: area)) && $0.view?.isDescendant(of: scroll) == true }) { isOnRiver = true }
            fingers.formUnion(touches)
            guard numberOfTouches == 2, others.isEmpty else { return }
            guard isOnRiver else { state = .failed; return }
            measure()
            others = fingers.flatMap { $0.gestureRecognizers ?? [] }.filter { $0 !== self && $0.isEnabled && !($0.view is UIWindow) }
            if !others.contains(scroll.panGestureRecognizer) { others.append(scroll.panGestureRecognizer) }
            hold()
            area.onDown(true)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            // Before the pinch hears of it, so it already knows which way it's going.
            measure()
            hold()
            super.touchesMoved(touches, with: event)
        }

        override func reset() {
            super.reset()
            direction = PinchDirection()
            isOnRiver = false
            fingers = []
            guard !others.isEmpty else { return }
            for other in others { other.isEnabled = true }
            others = []
            area?.onDown(false)
        }

        /// Turning one off drops the finger it was following. SwiftUI may turn it back on, so this is repeated.
        private func hold() {
            for other in others where other.isEnabled { other.isEnabled = false }
        }

        private func measure() {
            guard numberOfTouches > 1 else { return }
            let a = location(ofTouch: 0, in: nil), b = location(ofTouch: 1, in: nil)
            _ = direction.move(across: abs(a.x - b.x), down: abs(a.y - b.y))
        }
    }
}

/// One finger up or down a river that's been made taller. At its edge the page scrolls instead.
private struct RiverRise: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    /// Whether there's more to see that way: 1 for a finger moving down, -1 for up.
    var canMove: (Double) -> Bool
    var onBegan: () -> Void
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canMove: (Double) -> Bool = { _ in false }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: nil)
            return abs(speed.y) > abs(speed.x) && canMove(speed.y < 0 ? -1 : 1)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        update(pan, context.coordinator)
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { update(pan, context.coordinator) }

    private func update(_ pan: UIPanGestureRecognizer, _ coordinator: Coordinator) {
        coordinator.canMove = canMove
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began:
            onBegan()
            onChange(pan.translation(in: nil).y)
        case .changed: onChange(pan.translation(in: nil).y)
        case .ended: onEnd(pan.velocity(in: nil).y)
        case .cancelled, .failed: onEnd(0)
        default: break
        }
    }
}
