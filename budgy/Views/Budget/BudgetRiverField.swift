import SwiftUI
import UIKit

/// Draws the month's river. Pinch to stretch it into days and back; drag along the days; tap a week to open it.
struct BudgetRiverField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(BudgetFlow.self) private var flow: BudgetFlow?
    @State private var simulation = BudgetRiverSimulation()
    @State private var isVisible = false
    @State private var isOnScreen = true
    /// With Reduce Motion nothing runs by itself, so each touch asks for its own redraw.
    @State private var redraws = 0
    /// Two fingers are down. Nothing else moves until they lift.
    @State private var isPinching = false
    @State private var height = RiverHeight()

    /// The month, or the one group that's open.
    var river: BudgetRiver
    @Binding var isDaily: Bool
    @Binding var day: Int?
    /// The first day showing while it's dragged along.
    @State private var passing: Int?
    /// Pinched as tall or as short as it goes.
    @State private var isAtLimit = false

    var body: some View {
        let isPaused = reduceMotion || !isVisible || !isOnScreen || scenePhase != .active, shape = river.shape
        RiverWindow(scale: height.scale, room: height.room) { scale in
            TimelineView(.animation(paused: isPaused)) { timeline in
                Canvas { context, size in
                    _ = redraws
                    simulation.step(to: river, shape: shape, day: day, width: size.width, at: timeline.date, animated: !reduceMotion)
                    simulation.draw(river, in: context, size: size, scale: scale)
                }
            }
            // A new timeline for each start: one that begins paused can miss being started. See StreamField.
            .id(isPaused)
            .transition(.identity)
            .contentShape(.rect)
            .onTapGesture { tap(at: $0.x) }
            .background(RiverPinch(isDown: $isPinching, height: height.points, onBegan: { isUpright, middle, room in
                if isUpright { height.beginPinch(room: room) } else { simulation.lens?.beginPinch(at: middle.x) }
            }, onChange: { isUpright, scale, middle in
                if isUpright {
                    height.pinch(scale: scale)
                    if height.isPastEnd != isAtLimit { isAtLimit = height.isPastEnd }
                } else { simulation.lens?.pinch(scale: scale, at: middle.x) }
                changed()
                return height.points
            }, onEnd: { isUpright, speed in
                isAtLimit = false
                if isUpright { settle { $0.endPinch() } } else { simulation.lens?.endPinch(speed: speed) }
                changed()
            }))
            .gesture(SidewaysPan(isEnabled: isDaily && !isPinching, onChange: { moved in
                guard !isPinching else { return }
                if simulation.lens?.isHeld == false { simulation.lens?.beginDrag() }
                simulation.lens?.drag(by: moved.width)
                // A tick for each day that goes by under the finger.
                if let first = simulation.lens.map({ Int($0.offset.rounded()) }), first != passing { passing = first }
                changed()
            }, onSpeed: { simulation.lastSpeed = $0 }, onEnd: { moved in
                guard !isPinching else { return }
                passing = nil
                simulation.lens?.endDrag(speed: moved == nil ? 0 : simulation.lastSpeed)
                changed()
            }))
            .accessibilityChildren { spoken }
        }
        .overlay(alignment: .topTrailing) {
            // Only the button fades: the river's height has to keep up with the fingers.
            ZStack {
                if height.isTall {
                    Button("Zoom out", systemImage: "arrow.down.right.and.arrow.up.left") { settle { $0.reset() } }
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
            .animation(Motion.animation(Motion.quick, reduceMotion: reduceMotion), value: height.isTall)
        }
        // Words under a river have only a day's width. The list below repeats a day's purchases at any size.
        .dynamicTypeSize(.large)
        .sensoryFeedback(.selection, trigger: isDaily)
        .sensoryFeedback(.selection, trigger: passing) { old, new in old != nil && new != nil }
        .sensoryFeedback(.selection, trigger: day) { _, day in day != nil }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: isAtLimit) { _, isAtLimit in isAtLimit }
        .onAppear {
            isVisible = true
            flow?.river = simulation
            flow?.isBudgetShowing = true
        }
        .onDisappear {
            isVisible = false
            flow?.isBudgetShowing = false
        }
        .onGeometryChange(for: BudgetFlow.Place.self) { BudgetFlow.Place($0) } action: { flow?.budget = $0 }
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

    private func settle(_ change: (inout RiverHeight) -> Void) {
        withAnimation(reduceMotion ? nil : Motion.standard) { change(&height) }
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

/// Gives the river its room, and passes along how closely it's looked at, so both settle together.
private struct RiverWindow<Content: View>: View, Animatable {
    var scale: Double
    var room: Double
    @ViewBuilder var content: (_ scale: Double) -> Content

    var animatableData: Double {
        get { scale }
        set { scale = newValue }
    }

    var body: some View { content(scale).frame(height: RiverHeight.points(scale: scale, room: room)) }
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

    private static let captions = RiverHeight.captions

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

    /// Where everything goes at this moment, so the drawing can ask for any part of it.
    private struct Layout {
        var lens: RiverLens, shape: BudgetRiver.Shape
        var elapsed: Double
        var zoom = 0.0, scale = 1.0, middle = 0.0, tallest = 0.0
        /// How much of the widest stretch a dollar a day is.
        var share = 0.0
        var first = 0.0, last = 0.0, today = 0.0
        /// Half the distance between the banks, and half the river still to come.
        var bank = 0.0, ahead = 0.0
        /// Half the river at today's edge.
        var edge = 0.0

        /// How thick a rate is drawn. The river, its banks and what's to come all go by this, so over is always outside.
        func thickness(_ rate: Double) -> Double { RiverHeight.thickness(rate * share, scale: scale, space: tallest) }

        /// Across the river at one place: how wide each group is.
        func widths(at x: Double) -> [Double] {
            let day = min(lens.day(at: x), elapsed)
            let rates = (0..<shape.groupCount).map { max(shape.rate($0, at: day, zoom: zoom, openness: RiverHeight.openness(scale)), 0) }
            let total = rates.reduce(0, +), fit = total > 0 ? thickness(total) / total : 0
            return rates.map { $0 * fit }
        }

        /// Half of the river still to come, easing out of today's width.
        func half(ahead x: Double) -> Double { edge + (ahead - edge) * StreamMath.smooth((x - lens.x(elapsed)) / (elapsed > 0 ? 34 : 0.001)) }
    }

    private func layout(_ river: BudgetRiver, size: CGSize, scale stretch: Double) -> Layout? {
        guard let lens, let shape else { return nil }
        var layout = Layout(lens: lens, shape: shape, elapsed: Double(river.elapsed))
        layout.zoom = min(max(lens.detail, 0), 1)
        let width = size.width
        layout.scale = stretch
        layout.middle = (size.height - Self.captions) / 2
        layout.tallest = size.height - Self.captions - (RiverHeight.normal - Self.captions - RiverHeight.river)
        layout.first = max(lens.x(0), 0)
        layout.last = min(lens.x(Double(river.dayCount)), width)
        layout.today = min(lens.x(Double(river.elapsed)), layout.last)
        guard layout.last > layout.first else { return nil }

        // A rare huge day is cut off at the tallest rather than squashing every other day flat.
        // Weeks are there to be compared, so none is cut off unless the banks would all but touch.
        func scale(_ widest: Double, thinnestBanks: Double) -> Double {
            guard widest > 0 else { return 0 }
            return max(1 / widest, shape.evenDay > 0 ? thinnestBanks / RiverHeight.river / shape.evenDay : 0)
        }
        let wide = scale(shape.widestMonth, thinnestBanks: 10)
        layout.share = wide + (scale(shape.widestDay, thinnestBanks: 30) - wide) * layout.zoom
        layout.bank = layout.thickness(shape.evenDay) / 2
        layout.ahead = layout.thickness(shape.dayAhead) / 2
        if layout.today > layout.first + 1, river.elapsed > 0 { layout.edge = layout.widths(at: layout.today).reduce(0, +) / 2 }
        return layout
    }

    private var drawn: (river: BudgetRiver, size: CGSize, scale: Double)?

    /// Where the river runs, for water on its way there from Today. Nil until it has been drawn.
    func course() -> RiverCourse? {
        guard let drawn, let layout = layout(drawn.river, size: drawn.size, scale: drawn.scale) else { return nil }
        let count = max(Int(((layout.last - layout.first) / RiverCourse.step).rounded(.up)), 1)
        let halves = (0...count).map { index in
            let x = min(layout.first + Double(index) * RiverCourse.step, layout.last)
            return x <= layout.today && drawn.river.elapsed > 0 ? layout.widths(at: x).reduce(0, +) / 2 : layout.half(ahead: x)
        }
        return RiverCourse(first: layout.first, last: layout.last, middle: layout.middle, halves: halves, groupCount: drawn.river.groups.count)
    }

    /// The river as it was last drawn, with its colors only as far along as they've got.
    func draw(arriving: RiverArrival, in context: GraphicsContext) {
        if let drawn { draw(drawn.river, in: context, size: drawn.size, scale: drawn.scale, arriving: arriving) }
    }

    /// The river just as it was last drawn.
    func drawAgain(in context: GraphicsContext) {
        if let drawn { draw(drawn.river, in: context, size: drawn.size, scale: drawn.scale) }
    }

    /// `arriving` is how far it has got while Today's stream runs into it. Otherwise it fills by itself.
    func draw(_ river: BudgetRiver, in base: GraphicsContext, size: CGSize, scale stretch: Double, arriving: RiverArrival? = nil) {
        drawn = (river, size, stretch)
        let poured = arriving == nil ? poured : 1
        guard let layout = layout(river, size: size, scale: stretch) else { return }
        let lens = layout.lens, zoom = layout.zoom, middle = layout.middle, window = size.height - Self.captions
        let first = layout.first, last = layout.last, today = layout.today, bank = layout.bank, ahead = layout.ahead

        var context = base
        /// How far the lines and words have got. They follow the last color in.
        let settled = arriving?.settled ?? .infinity
        context.clip(to: Path(CGRect(x: 0, y: 0, width: arriving == nil ? first + (last - first) * poured : size.width, height: window)))
        /// Words come in as the water passes them.
        func shown(_ days: Range<Int>) -> Double {
            arriving == nil ? poured : StreamMath.smooth((settled + 16 - (lens.x(Double(days.lowerBound)) + lens.x(Double(days.upperBound))) / 2) / 60)
        }
        let reached = min(last, settled)
        if bank > 0.5, reached > first { context.fill(Path(CGRect(x: first, y: middle - bank, width: reached - first, height: bank * 2)), with: .color(.hairline.opacity(0.5))) }
        func widths(at x: Double) -> [Double] { layout.widths(at: x) }

        if today > first + 1, river.elapsed > 0 {
            let steps = max(Int(((today - first) / 3).rounded(.up)), 2)
            // The river drawing runs down the page, so lay it on its side: along is x, across is y.
            let levels = (0...steps).map { step in
                let x = first + (today - first) * Double(step) / Double(steps), across = widths(at: x)
                return River.level(y: x, x: middle - across.reduce(0, +) / 2, widths: across)
            }
            var sideways = context
            sideways.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0))
            if let arriving {
                // Each color fills its own band behind a long rounded front. The plain water under it goes first.
                let fronts = arriving.fronts(levels)
                sideways.clip(to: fronts)
                sideways.fill(fronts, with: .color(.canvas))
                if bank > 0.5 { sideways.fill(Path(CGRect(x: middle - bank, y: first, width: bank * 2, height: today - first)), with: .color(.hairline.opacity(0.5))) }
            }
            sideways.draw(River(colors: river.groups.map(\.color), levels: levels, isCurved: false), time: time, origin: -carried, visible: 0...window, spacing: WaterLine.spacing * max(stretch / 2.5, 1))

            if bank > 0.5, let widest = levels.map({ ($0.edges.last ?? 0) - ($0.edges.first ?? 0) }).max(), widest > bank * 2 + 1 {
                // Past the banks the river gets a red edge. The streams keep their own colors, since that's where the money went.
                var outside = context
                outside.clip(to: Path(CGRect(x: 0, y: -50, width: max(settled, 0), height: window + 100)))
                outside.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0))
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
                let front = arriving?.ahead ?? .infinity
                func half(_ x: Double) -> Double { layout.half(ahead: x) * RiverArrival.nose(at: x, front: front) }
                let still = Path { path in
                    let end = max(min(last, front), start), places = Array(stride(from: start, to: end, by: front < last + RiverArrival.nose ? 1.5 : 4)) + [end]
                    for (index, x) in places.enumerated() {
                        let point = CGPoint(x: x, y: middle - half(x))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    for x in places.reversed() { path.addLine(to: CGPoint(x: x, y: middle + half(x))) }
                    path.closeSubpath()
                }
                if arriving != nil {
                    // Over the plain water, on the same ground it has once everything has settled. That keeps its gray from jumping at the end.
                    context.fill(still, with: .color(.canvas))
                    if bank > 0.5 {
                        var ground = context
                        ground.clip(to: still)
                        ground.fill(Path(CGRect(x: first, y: middle - bank, width: last - first, height: bank * 2)), with: .color(.hairline.opacity(0.5)))
                    }
                }
                context.fill(still, with: .color(.ink.opacity(0.16)))
            } else if settled > last {
                context.stroke(Path { $0.move(to: CGPoint(x: start + 6, y: middle)); $0.addLine(to: CGPoint(x: last, y: middle)) },
                               with: .color(river.left < -0.5 ? .negative : .inkTertiary), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [4, 6]))
            }
        }

        // Weeks are always marked. Days come in as it opens up.
        for day in 1..<max(river.dayCount, 2) {
            let isWeek = day.isMultiple(of: BudgetRiver.weekLength), x = lens.x(Double(day))
            guard x > first, x < last, isWeek || zoom > 0.02 else { continue }
            let arrived = arriving == nil ? 1 : StreamMath.smooth((settled - x) / 44)
            guard arrived > 0 else { continue }
            context.fill(Path(CGRect(x: x - (isWeek ? 1 : 0.5), y: 4, width: isWeek ? 2 : 1, height: window - 8)), with: .color(.canvas.opacity((isWeek ? 1 : zoom) * arrived)))
        }
        let ends = min(last, settled + RiverArrival.nose * 0.5)
        if bank > 0.5, ends > first {
            for y in [middle - bank, middle + bank] {
                context.stroke(Path { $0.move(to: CGPoint(x: first, y: y)); $0.addLine(to: CGPoint(x: ends, y: y)) }, with: .color(.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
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
            for (index, (group, width)) in zip(river.groups, across).enumerated() {
                defer { top += width }
                // Lands once its own color has gone by.
                let landed = arriving.map { StreamMath.smooth(($0.groups[index] - RiverArrival.nose * 0.55 - x) / 34) } ?? 1
                // Fades in as its stream gets thick enough to hold it.
                let room = StreamMath.smooth((width - 14) / 5) * landed
                guard room > 0.01 else { continue }
                context.opacity = opacity * room
                let y = top + width / 2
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

        if weeks > 0 { for week in river.weeks { label(week, river, lens, opacity: weeks * shown(week), isDay: false, in: base, size: size) } }
        if days > 0 { for day in 0..<river.dayCount { label(day..<day + 1, river, lens, opacity: days * shown(day..<day + 1), isDay: true, in: base, size: size) } }
    }

    /// The amount, and which week or day it's for.
    private func label(_ days: Range<Int>, _ river: BudgetRiver, _ lens: RiverLens, opacity: Double, isDay: Bool, in base: GraphicsContext, size: CGSize) {
        let x = (lens.x(Double(days.lowerBound)) + lens.x(Double(days.upperBound))) / 2
        guard x > -30, x < size.width + 30 else { return }
        var context = base
        context.opacity = opacity
        let isAhead = river.isAhead(days.lowerBound), isToday = isDay && days.lowerBound == river.elapsed - 1 && river.daysLeft > 0
        let date = river.date(days.lowerBound)
        if !isAhead || river.budget > 0 {
            context.draw(Text(river.amount(in: days).currencyWhole).font(.fixedFigtree(14, weight: .bold)).monospacedDigit()
                .foregroundStyle(river.isOver(days) ? Color.negative : isAhead ? .inkSecondary : .ink), at: CGPoint(x: x, y: size.height - Self.captions + 14))
        }
        let name = isDay ? "\(date.formatted(.dateTime.weekday(.abbreviated))) \(date.formatted(.dateTime.day()))" : date.formatted(.dateTime.month(.abbreviated).day())
        context.draw(Text(name).font(.fixedFigtree(12, weight: isToday ? .bold : .medium)).foregroundStyle(isToday ? Color.ink : .inkSecondary), at: CGPoint(x: x, y: size.height - Self.captions + 31))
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
    /// The river's height on the page.
    var height: Double
    /// Whether the fingers are moving up and down, where the middle of them is, and how much of the page the river could fill.
    var onBegan: (Bool, CGPoint, Double) -> Void
    /// How much wider the fingers are than when they began. Answers with the river's new height.
    var onChange: (Bool, Double, CGPoint) -> Double
    /// How fast they were moving, as a share of the size each second.
    var onEnd: (Bool, Double) -> Void

    func makeUIView(context: Context) -> Area { Area() }

    func updateUIView(_ area: Area, context: Context) {
        area.onDown = { if isDown != $0 { isDown = $0 } }
        area.height = height
        area.onBegan = onBegan
        area.onChange = onChange
        area.onEnd = onEnd
    }

    static func dismantleUIView(_ area: Area, coordinator: ()) { area.detach() }

    /// Marks where the river is.
    final class Area: UIView, UIGestureRecognizerDelegate {
        var onDown: (Bool) -> Void = { _ in }
        var height = 0.0
        var onBegan: (Bool, CGPoint, Double) -> Void = { _, _, _ in }
        var onChange: (Bool, Double, CGPoint) -> Double = { _, _, _ in 0 }
        var onEnd: (Bool, Double) -> Void = { _, _ in }

        private let pinch = Recognizer()
        private var middle = CGPoint.zero
        /// When the pinch began: how far the page was scrolled, the river's height, and how far down the river the fingers were.
        private var start = (scroll: 0.0, height: 0.0, held: 0.0)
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

        /// From the top of the river down to the end of what's on screen, with the page scrolled to its start.
        private var room: Double {
            guard let page else { return .infinity }
            return page.bounds.height - page.adjustedContentInset.top - page.adjustedContentInset.bottom - convert(bounds.origin, to: page).y - 12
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
            if pinch.numberOfTouches > 1 { middle = pinch.location(in: self) }
            switch pinch.state {
            case .began, .changed:
                guard let upright = pinch.direction.isUpright else { return }
                if isUpright == nil {
                    isUpright = upright
                    start = (Double(page?.contentOffset.y ?? 0), height, min(max(middle.y / max(height, 1), 0), 1))
                    onBegan(upright, middle, room)
                }
                let now = onChange(upright, pinch.scale, middle)
                guard upright, let page else { return }
                let change = max(now, RiverHeight.normal) - start.height
                let scroll = max(RiverHeight.scroll(from: start.scroll, held: start.held, grownBy: change), min(-page.adjustedContentInset.top, start.scroll))
                if abs(page.contentOffset.y - scroll) > 0.1 { page.contentOffset.y = scroll }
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
