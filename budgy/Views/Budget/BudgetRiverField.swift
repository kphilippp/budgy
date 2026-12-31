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

    static let height = 264.0

    /// The month, or the one group that's open.
    var river: BudgetRiver
    @Binding var isDaily: Bool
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
            .gesture(RiverPinch(onBegan: { simulation.lens?.beginPinch(at: $0) }, onChange: { scale, x in
                simulation.lens?.pinch(scale: scale, at: x)
                changed()
            }, onEnd: { speed in
                simulation.lens?.endPinch(speed: speed)
                changed()
            }))
            .gesture(SidewaysPan(isEnabled: isDaily, onChange: { moved in
                if simulation.lens?.isHeld == false { simulation.lens?.beginDrag() }
                simulation.lens?.drag(by: moved.width)
                changed()
            }, onSpeed: { simulation.lastSpeed = $0 }, onEnd: { moved in
                simulation.lens?.endDrag(speed: moved == nil ? 0 : simulation.lastSpeed)
                changed()
            }))
            .accessibilityChildren { spoken }
        }
        .frame(height: Self.height)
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
        .onGeometryChange(for: Bool.self) { proxy in
            guard let page = proxy.bounds(of: .scrollView(axis: .vertical))?.height, proxy.size.height > 0 else { return true }
            let frame = proxy.frame(in: .scrollView(axis: .vertical))
            return frame.maxY > -40 && frame.minY < page + 40
        } action: { isOnScreen = $0 }
    }

    private func changed() {
        if let lens = simulation.lens, lens.isDaily != isDaily { isDaily = lens.isDaily }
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

    func draw(_ river: BudgetRiver, in base: GraphicsContext, size: CGSize) {
        guard let lens, let shape else { return }
        let zoom = min(max(lens.detail, 0), 1), middle = Self.middle
        let first = max(lens.x(0), 0), last = min(lens.x(Double(river.dayCount)), size.width), today = min(lens.x(Double(river.elapsed)), last)
        guard last > first else { return }

        // Points per dollar a day. A rare huge day is cut off at the tallest rather than squashing every other day flat.
        // Weeks are there to be compared, so they keep their true sizes unless the banks would all but touch.
        func scale(_ widest: Double, thinnestBanks: Double) -> Double {
            guard widest > 0 else { return 0 }
            return max(Self.tallest / widest, shape.evenDay > 0 ? thinnestBanks / shape.evenDay : 0)
        }
        let wide = scale(shape.widestMonth, thinnestBanks: 10), points = wide + (scale(shape.widestDay, thinnestBanks: 30) - wide) * zoom
        let bank = shape.evenDay * points / 2, ahead = min(shape.dayAhead * points, Self.tallest) / 2

        var context = base
        context.clip(to: Path(CGRect(x: 0, y: 0, width: first + (last - first) * poured, height: size.height)))
        if bank > 0.5 { context.fill(Path(CGRect(x: first, y: middle - bank, width: last - first, height: bank * 2)), with: .color(.hairline.opacity(0.5))) }

        // Across the river at one place: each group's edge, measured from the middle.
        func widths(at x: Double) -> [Double] {
            let day = min(lens.day(at: x), Double(river.elapsed))
            let widths = (0..<shape.groupCount).map { max(shape.rate($0, at: day, zoom: zoom), 0) * points }
            let total = widths.reduce(0, +), fit = total > Self.tallest ? Self.tallest / total : 1
            return widths.map { $0 * fit }
        }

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
            sideways.draw(River(colors: river.groups.map(\.color), levels: levels, isCurved: false), time: time, origin: -carried)

            if bank > 0.5, let widest = levels.map({ ($0.edges.last ?? 0) - ($0.edges.first ?? 0) }).max(), widest > bank * 2 + 1 {
                // Past the banks the river gets a red edge. The streams keep their own colors, since that's where the money went.
                var outside = sideways
                outside.clip(to: Path { path in
                    path.addRect(CGRect(x: -50, y: first, width: middle - bank + 50, height: today - first))
                    path.addRect(CGRect(x: middle + bank, y: first, width: 400, height: today - first))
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
            context.fill(Path(CGRect(x: x - (isWeek ? 1 : 0.5), y: 4, width: isWeek ? 2 : 1, height: middle * 2 - 8)), with: .color(.canvas.opacity(isWeek ? 1 : zoom)))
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
            context.opacity = opacity
            for (group, width) in zip(river.groups, across) {
                defer { top += width }
                guard width >= 17 else { continue }
                let text = context.resolve(Text(known.reduce(0) { $0 + group.days[$1] }.currencyWhole).font(.fixedFigtree(12, weight: .bold)).monospacedDigit().foregroundStyle(Color.canvas))
                let size = text.measure(in: CGSize(width: 200, height: 40))
                guard size.width + 8 <= to - from else { continue }
                // Clears the moving lines, and a bank, from behind the figures.
                let plate = CGRect(x: x - size.width / 2 - 3, y: top + width / 2 - size.height / 2, width: size.width + 6, height: size.height)
                context.fill(Path(roundedRect: plate, cornerRadius: 4), with: .color(group.color))
                context.draw(text, at: CGPoint(x: x, y: top + width / 2))
            }
        }
        // One group on its own already has its amount underneath.
        if river.groups.count(where: { group in group.days.contains { $0 > 0 } }) > 1 {
            if weeks > 0 { for week in river.weeks { amounts(week, opacity: weeks) } }
            if days > 0 { for day in 0..<river.elapsed { amounts(day..<day + 1, opacity: days) } }
        }

        if let chosen, chosenFade > 0.01 {
            let from = lens.x(Double(chosen)), to = lens.x(Double(chosen + 1))
            for rect in [CGRect(x: 0, y: 0, width: max(from, 0), height: middle * 2), CGRect(x: to, y: 0, width: max(size.width - to, 0), height: middle * 2)] {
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

/// Two fingers on the river. The page holds still while they're down.
private struct RiverPinch: UIGestureRecognizerRepresentable {
    var onBegan: (Double) -> Void
    /// How much wider the fingers are than when they began, and where the middle of them is.
    var onChange: (Double, Double) -> Void
    /// How fast they were moving, as a share of the size each second.
    var onEnd: (Double) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var x = 0.0
        weak var page: UIScrollView?

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { other.view is UIScrollView }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ pinch: UIPinchGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        // With one finger left, the middle would jump to it.
        if pinch.numberOfTouches > 1 { coordinator.x = context.converter.localLocation.x }
        switch pinch.state {
        case .began:
            var view = pinch.view
            while let next = view, !(next is UIScrollView) { view = next.superview }
            coordinator.page = view as? UIScrollView
            coordinator.page?.panGestureRecognizer.isEnabled = false
            onBegan(coordinator.x)
            onChange(pinch.scale, coordinator.x)
        case .changed: onChange(pinch.scale, coordinator.x)
        case .ended, .cancelled, .failed:
            coordinator.page?.panGestureRecognizer.isEnabled = true
            onEnd(pinch.state == .ended && pinch.scale > 0 ? pinch.velocity / pinch.scale : 0)
        default: break
        }
    }
}
