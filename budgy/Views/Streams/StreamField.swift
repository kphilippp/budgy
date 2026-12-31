import SwiftUI

/// Draws a `StreamScene` and keeps it moving. Change the scene and the streams flow to their new places;
/// streams that leave drain away, and new ones pour in.
struct StreamField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.self) private var environment
    /// Read on its own: a change of appearance doesn't always refresh `\.self`, and colors would stay behind.
    @Environment(\.colorScheme) private var colorScheme
    @State private var simulation = StreamSimulation()
    @State private var isVisible = false
    /// Streams scrolled out of sight stop moving, to save battery.
    @State private var isOnScreen = true

    @Environment(Opening.self) private var opening: Opening?

    var height: Double
    /// The logo turns into this field's bar when Budgy opens.
    var landsOpening = false
    var scene: (_ width: Double) -> StreamScene
    var onTap: (Ribbon.ID) -> Void
    /// A tap that misses every stream.
    var onTapOutside: () -> Void = {}

    var body: some View {
        // Read here, not inside the reader: a change that lands mid-layout is lost in there, and the stream never starts.
        let isPaused = isPaused
        GeometryReader { proxy in
            let target = scene(proxy.size.width)
            let environment = colors
            Group {
                // Nothing pours until the logo has landed.
                if opening?.isDone ?? true {
                    TimelineView(.animation(paused: isPaused)) { timeline in
                        Canvas { context, _ in
                            simulation.step(to: target, at: timeline.date, environment: environment, animated: !reduceMotion)
                            simulation.draw(in: &context, scene: target)
                        }
                    }
                    // A paused timeline can miss being started again while the page is still laying out, which left
                    // streams blank. A new one always runs, and the simulation carries on where it was.
                    .id(isPaused)
                    .transition(.identity)
                } else {
                    Color.clear
                }
            }
            .onChange(of: landing(target, in: proxy), initial: true) { _, bar in
                if let bar { opening?.landing = bar }
            }
            .contentShape(.rect)
            .onTapGesture { location in
                // Splits sit in front of the streams they hang from.
                if let hit = target.ribbons.last(where: { $0.contains(location) }) { onTap(hit.id) } else { onTapOutside() }
            }
            .accessibilityChildren {
                ForEach(target.ribbons.filter { !$0.accessibilityLabel.isEmpty }) { ribbon in
                    Button(ribbon.accessibilityLabel) { onTap(ribbon.id) }
                        .accessibilityAddTraits(ribbon.isSelected ? .isSelected : [])
                }
            }
        }
        .frame(height: height)
        // Words inside a stream have only the stream's width. The list below repeats them at any size.
        .dynamicTypeSize(.large)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        // Measured rather than onScrollVisibilityChange, which can miss a change when the page shifts and leave a stream stopped.
        .onGeometryChange(for: Bool.self) { proxy in
            guard let page = proxy.bounds(of: .scrollView(axis: .vertical))?.height, proxy.size.height > 0 else { return true }
            let frame = proxy.frame(in: .scrollView(axis: .vertical))
            return frame.maxY > -40 && frame.minY < page + 40
        } action: { isOnScreen = $0 }
    }

    private var isPaused: Bool { reduceMotion || !isVisible || !isOnScreen || scenePhase != .active }

    private var colors: EnvironmentValues {
        var values = environment
        values.colorScheme = colorScheme
        return values
    }

    private func landing(_ scene: StreamScene, in proxy: GeometryProxy) -> CGRect? {
        guard landsOpening, let opening, !opening.isDone, scene.source.width > 0 else { return nil }
        let origin = proxy.frame(in: .global).origin
        return scene.source.frame.offsetBy(dx: origin.x, dy: origin.y)
    }
}

/// How far a new stream has poured. When it has splits the water doesn't stop at its end: it runs on into them, in one motion.
struct StreamPour {
    /// Where the water ends up, in lengths of the stream. Past 1 is in the splits.
    var reach = 1.0
    private(set) var front = 0.0
    private var speed = 0.0

    init(reach: Double = 1) { self.reach = reach }

    /// Streams that arrive together share this, so they come down side by side.
    static func reach(of new: [Ribbon], in scene: StreamScene) -> Double {
        new.reduce(1) { most, split in
            guard let branch = split.branch, let parent = scene.ribbons.first(where: { $0.id == branch.parent }), parent.length > 0 else { return most }
            return max(most, 1 + split.length / parent.length)
        }
    }

    mutating func step(_ dt: Double) {
        // Further to go, and slow enough to see one lead to the other.
        StreamMath.spring(&front, &speed, to: reach, stiffness: StreamMath.stiffness / pow(reach, 1.3), dt: dt)
    }

    mutating func finish() { front = reach; speed = 0 }

    /// How much of the stream itself is there. One with splits lets the water through at full speed; the others ease to a stop.
    func shown(runsOn: Bool) -> Double {
        let slows = 0.6
        guard reach > 1, !runsOn, front > slows else { return min(front, 1) }
        return 1 - (1 - slows) * pow(max(1 - (front - slows) / (reach - slows), 0), (reach - slows) / (1 - slows))
    }

    /// How much of a split is there, once the water is past the end of its parent.
    func past(_ length: Double, into split: Double) -> Double { split > 0 ? min(max((front - 1) * length / split, 0), 1) : 1 }
}

/// The moving state behind a stream field. A class, so a frame can advance it without redrawing any views.
final class StreamSimulation {
    private struct Stream {
        var target: Ribbon
        /// x0, w0, y0, x1, w1, y1, tail, fill, tank level
        var shape: [Double]
        var speed = [Double](repeating: 0, count: 9)
        var color: SIMD4<Double>
        /// How much of it is there, 0 to 1.
        var poured = 0.0
        var pour: StreamPour
        /// A split that arrives with its parent: it's the same water running on, so it has no pour of its own.
        var followsParent = false
        /// How visible its words are, 0 to 1.
        var label = 1.0
        var startsAt: Double
        var drainsFrom: Double?
        var order: Int

        var x0: Double { shape[0] }
        var w0: Double { shape[1] }
        var y0: Double { shape[2] }
        var x1: Double { shape[3] }
        var w1: Double { shape[4] }
        var y1: Double { shape[5] }
        var tail: Double { shape[6] }
        var fill: Double { shape[7] }
        var level: Double { shape[8] }
    }

    private static let stiffness = StreamMath.stiffness
    private static let drainTime = 0.36

    private var streams: [String: Stream] = [:]
    private var drawOrder: [String] = []
    private var lastDate: Date?
    private var time = 0.0
    private var source = StreamSource()
    private var sourceSpeed = [0.0, 0.0, 0.0]
    private var coveredSpeed = 0.0
    private var paceY: Double?
    private var paceSpeed = 0.0
    private var markerX: Double?
    private var markerSpeed = 0.0
    private var labels: [String: (lines: [String], size: Double)] = [:]

    // MARK: Moving

    func step(to scene: StreamScene, at date: Date, environment: EnvironmentValues, animated: Bool) {
        let isFirst = lastDate == nil
        let dt = min(max(date.timeIntervalSince(lastDate ?? date), 0), 0.05)
        lastDate = date
        time += dt

        let wanted = Set(scene.ribbons.map(\.id))
        for id in streams.keys where !wanted.contains(id) {
            if !animated { streams[id] = nil; continue }
            let started = streams[id]?.drainsFrom ?? time + (streams[id]?.target.drainDelay ?? 0)
            streams[id]?.drainsFrom = started
            if time - started > Self.drainTime { streams[id] = nil }
        }

        let reach = StreamPour.reach(of: scene.ribbons.filter { streams[$0.id] == nil }, in: scene)
        var newcomers = 0
        for (order, ribbon) in scene.ribbons.enumerated() {
            let resolved = ribbon.color.resolve(in: environment)
            let color = SIMD4(Double(resolved.red), Double(resolved.green), Double(resolved.blue), Double(resolved.opacity))
            let level = ribbon.tank?.level ?? 0
            var goal = [ribbon.x0, ribbon.w0, ribbon.y0, ribbon.x1, ribbon.w1, ribbon.y1, ribbon.tail, ribbon.fill, level]
            guard var stream = streams[ribbon.id], stream.drainsFrom == nil, animated else {
                // New streams pour in where they belong, after the old ones have begun to drain.
                let delay = isFirst ? 0.1 : 0.13
                var stream = Stream(target: ribbon, shape: goal, color: color, pour: StreamPour(reach: ribbon.branch == nil ? reach : 1), startsAt: time + delay + Double(newcomers) * 0.03, order: order)
                stream.label = ribbon.showsLabel ? 1 : 0
                if let branch = ribbon.branch, let parent = streams[branch.parent] {
                    stream.followsParent = parent.pour.reach > 1 && parent.pour.front < 1
                }
                if animated { stream.shape[8] = 0 } else { stream.poured = 1; stream.pour.finish() }
                newcomers += 1
                streams[ribbon.id] = stream
                continue
            }
            stream.target = ribbon
            stream.order = order
            // A tank starts to fill once its stream has almost reached it.
            if stream.poured < 0.7 { goal[8] = 0 }
            for index in goal.indices {
                if ribbon.isHeld, index < 2 {
                    stream.shape[index] = goal[index]
                    stream.speed[index] = 0
                } else {
                    StreamMath.spring(&stream.shape[index], &stream.speed[index], to: goal[index], stiffness: ribbon.stiffness, dt: dt)
                }
            }
            stream.label += ((ribbon.showsLabel ? 1 : 0) - stream.label) * (1 - exp(-12 * dt))
            stream.color += (color - stream.color) * (1 - exp(-10 * dt))
            let parent = ribbon.branch.flatMap { streams[$0.parent] }
            if stream.followsParent, let parent {
                stream.poured = max(parent.pour.past(parent.target.length, into: ribbon.length), stream.poured)
            } else if time >= stream.startsAt, (parent?.poured ?? 1) > 0.97 {
                // A split never shows before there's a stream for it to leave.
                stream.pour.step(dt)
                stream.poured = stream.pour.shown(runsOn: scene.ribbons.contains { $0.branch?.parent == ribbon.id })
            }
            streams[ribbon.id] = stream
        }

        let wasSource = source
        source = scene.source
        if animated && !isFirst {
            source.covered = wasSource.covered
            if source.isHeld {
                sourceSpeed = [0, 0, 0]
            } else {
                (source.x, source.y, source.width) = (wasSource.x, wasSource.y, wasSource.width)
                StreamMath.spring(&source.x, &sourceSpeed[0], to: scene.source.x, stiffness: Self.stiffness, dt: dt)
                StreamMath.spring(&source.y, &sourceSpeed[1], to: scene.source.y, stiffness: Self.stiffness, dt: dt)
                StreamMath.spring(&source.width, &sourceSpeed[2], to: scene.source.width, stiffness: Self.stiffness, dt: dt)
            }
            StreamMath.spring(&source.covered, &coveredSpeed, to: scene.source.covered, stiffness: Self.stiffness, dt: dt)
        }

        if let pace = scene.pace {
            var y = paceY ?? pace.y
            if animated { StreamMath.spring(&y, &paceSpeed, to: pace.y, stiffness: Self.stiffness, dt: dt) } else { y = pace.y }
            paceY = y
        } else {
            paceY = nil
        }
        if let marker = scene.marker {
            var x = markerX ?? marker.x
            if animated { StreamMath.spring(&x, &markerSpeed, to: marker.x, stiffness: Self.stiffness, dt: dt) } else { x = marker.x }
            markerX = x
        } else {
            markerX = nil
        }

        // A split hangs from its parent, so it follows wherever the parent goes.
        for (id, stream) in streams {
            guard let branch = stream.target.branch, let parent = streams[branch.parent] else { continue }
            streams[id]?.shape[0] = parent.x1 + parent.w1 * branch.start
            streams[id]?.shape[1] = parent.w1 * branch.width
        }
        // Draining first, then parents, then the splits in front.
        drawOrder = streams.keys.sorted {
            guard let a = streams[$0], let b = streams[$1] else { return false }
            return (a.drainsFrom == nil ? 1 : 0, a.target.branch == nil ? 0 : 1, a.order) < (b.drainsFrom == nil ? 1 : 0, b.target.branch == nil ? 0 : 1, b.order)
        }
    }

    // MARK: Drawing

    func draw(in context: inout GraphicsContext, scene: StreamScene) {
        for id in drawOrder {
            if let stream = streams[id] {
                drawTank(stream, water: false, in: context)
                draw(stream, in: context)
                drawTank(stream, water: true, in: context)
            }
        }
        drawSource(in: context)
        if let pace = scene.pace, let paceY { drawPace(pace, y: paceY, in: context) }
        for id in drawOrder {
            if let stream = streams[id] {
                drawLabel(stream, in: context)
                drawCaption(stream, in: context)
            }
        }
        for id in drawOrder {
            if let stream = streams[id] { drawTag(stream, in: context) }
        }
        if let marker = scene.marker, let markerX { drawMarker(marker, x: markerX, in: context) }
    }

    /// Words appear once a stream has nearly landed, and go first when it leaves.
    private func labelOpacity(_ stream: Stream) -> Double {
        stream.label * StreamMath.smooth((stream.poured - 0.75) / 0.25) * (stream.drainsFrom.map { 1 - StreamMath.smooth((time - $0) / 0.12) } ?? 1)
    }

    private func drawCaption(_ stream: Stream, in base: GraphicsContext) {
        guard let caption = stream.target.caption else { return }
        var context = base
        context.opacity = labelOpacity(stream)
        context.draw(Text(caption.text).font(.fixedFigtree(12, weight: caption.isStrong ? .bold : .medium)).monospacedDigit()
            .foregroundStyle(caption.isStrong ? .ink : .inkSecondary), at: CGPoint(x: stream.x1 + stream.w1 / 2, y: caption.y))
    }

    private func drawTag(_ stream: Stream, in base: GraphicsContext) {
        guard let tag = stream.target.tag else { return }
        var context = base
        context.opacity = labelOpacity(stream)
        let text = context.resolve(Text(tag).font(.fixedFigtree(14, weight: .bold)).monospacedDigit().foregroundStyle(.canvas))
        let width = text.measure(in: CGSize(width: 1_000, height: 100)).width + 18
        let x = min(max(stream.x1 + stream.w1 / 2, source.x + width / 2), max(source.x + source.width - width / 2, source.x + width / 2))
        let pill = CGRect(x: x - width / 2, y: stream.y1 + stream.tail - 9, width: width, height: 24)
        context.fill(Path(roundedRect: pill, cornerRadius: 12), with: .color(.ink))
        context.draw(text, at: CGPoint(x: pill.midX, y: pill.midY))
    }

    private func drawMarker(_ marker: StreamScene.Marker, x: Double, in context: GraphicsContext) {
        let line = Path { path in
            path.move(to: CGPoint(x: x, y: marker.top))
            path.addLine(to: CGPoint(x: x, y: marker.bottom))
        }
        context.stroke(line, with: .color(.canvas), style: StrokeStyle(lineWidth: 3))
        context.stroke(line, with: .color(.ink), style: StrokeStyle(lineWidth: 1.4, dash: [3, 4]))
        let text = context.resolve(Text(marker.label).font(.fixedFigtree(12, weight: .bold)).foregroundStyle(.canvas))
        let width = text.measure(in: CGSize(width: 1_000, height: 100)).width + 18
        let middle = min(max(x, source.x + width / 2), max(source.x + source.width - width / 2, source.x + width / 2))
        let pill = CGRect(x: middle - width / 2, y: marker.top - 14, width: width, height: 20)
        context.fill(Path(roundedRect: pill, cornerRadius: 10), with: .color(.ink))
        context.draw(text, at: CGPoint(x: pill.midX, y: pill.midY))
    }

    private func outline(_ s: Stream) -> Path {
        let middle = (s.y0 + s.y1) / 2, bottom = s.y1 + s.tail
        return Path { path in
            path.move(to: CGPoint(x: s.x0, y: s.y0))
            path.addCurve(to: CGPoint(x: s.x1, y: s.y1), control1: CGPoint(x: s.x0, y: middle), control2: CGPoint(x: s.x1, y: middle))
            path.addLine(to: CGPoint(x: s.x1, y: bottom))
            path.addLine(to: CGPoint(x: s.x1 + s.w1, y: bottom))
            path.addLine(to: CGPoint(x: s.x1 + s.w1, y: s.y1))
            path.addCurve(to: CGPoint(x: s.x0 + s.w0, y: s.y0), control1: CGPoint(x: s.x1 + s.w1, y: middle), control2: CGPoint(x: s.x0 + s.w0, y: middle))
            path.closeSubpath()
        }
    }

    private func draw(_ stream: Stream, in base: GraphicsContext) {
        guard stream.w0 + stream.w1 > 0.6 else { return }
        let length = stream.y1 + stream.tail - stream.y0
        let drained = stream.drainsFrom.map { Self.ease((time - $0) / Self.drainTime) } ?? 0
        let from = stream.y0 + length * drained, to = stream.y0 + length * min(stream.poured, 1)
        guard to - from > 0.5 else { return }

        var context = base
        context.clip(to: Path(CGRect(x: -20, y: from, width: 10_000, height: to - from)))
        let shape = outline(stream)
        let color = Self.color(stream.color)
        if stream.fill < 0.999 {
            context.fill(shape, with: .color(color.opacity(0.2)))
            context.clip(to: Path(CGRect(x: -20, y: stream.y0 - 1, width: 10_000, height: length * max(stream.fill, 0) + 1)))
        }
        context.fill(shape, with: .color(color))

        if stream.target.overFraction > 0 {
            // The part past the plan gets its own capped edge.
            let width = stream.w1 * min(stream.target.overFraction, 1)
            let band = CGRect(x: stream.x1 + stream.w1 - width, y: stream.y1 + stream.tail - 5, width: width, height: 5)
            context.fill(Path(band.insetBy(dx: 0, dy: -1.5)), with: .color(.canvas))
            context.fill(Path(band), with: .color(.negative))
        }
        guard stream.target.flows else { return }
        context.clip(to: shape)
        drawLines(stream, in: context)
    }

    private static func color(_ value: SIMD4<Double>) -> Color {
        Color(.sRGB, red: value.x, green: value.y, blue: value.z, opacity: value.w)
    }

    /// The container under a goal's stream: a faint shape behind the stream, then the water in front of it.
    private func drawTank(_ stream: Stream, water: Bool, in base: GraphicsContext) {
        guard let tank = stream.target.tank else { return }
        var context = base
        context.opacity = StreamMath.smooth(stream.poured / 0.5) * (stream.drainsFrom.map { 1 - StreamMath.smooth((time - $0) / Self.drainTime) } ?? 1)
        let frame = CGRect(x: stream.x1 + (stream.w1 - tank.width) / 2, y: stream.y1, width: tank.width, height: tank.height)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 4).path(in: frame)
        guard water else { return context.fill(shape, with: .color(tank.color.opacity(0.16))) }

        let level = min(max(stream.level, 0), 1), surface = frame.maxY - frame.height * level
        if level > 0.004 {
            var inside = context
            inside.clip(to: shape)
            let wave = min(2.2, frame.height * level / 4)
            let path = Path { path in
                path.move(to: CGPoint(x: frame.minX, y: frame.maxY))
                for x in stride(from: 0, through: frame.width + 4, by: 4) {
                    path.addLine(to: CGPoint(x: frame.minX + x, y: surface + sin(x * 0.09 + time * 2.2 + Double(stream.order)) * wave))
                }
                path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
                path.closeSubpath()
            }
            inside.fill(path, with: .color(tank.color))
        }
        // How full it is: in the water once it's deep enough, resting on top of it until then.
        let isDeep = frame.height * level > 34
        let text = context.resolve(Text(tank.level.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down)))
            .font(.fixedFigtree(16, weight: .bold)).monospacedDigit().foregroundStyle(isDeep ? .onStream : Color.ink))
        let center = CGPoint(x: frame.midX, y: isDeep ? frame.maxY - 17 : surface - 17)
        if !isDeep {
            let size = text.measure(in: CGSize(width: 1_000, height: 100))
            let pill = CGRect(x: center.x - size.width / 2 - 7, y: center.y - 11, width: size.width + 14, height: 22)
            context.fill(Path(roundedRect: pill, cornerRadius: 11), with: .color(.canvas))
        }
        context.draw(text, at: center)
    }

    private func drawPace(_ pace: StreamScene.Pace, y: Double, in context: GraphicsContext) {
        let line = Path { path in
            path.move(to: CGPoint(x: source.x, y: y))
            path.addLine(to: CGPoint(x: source.x + source.width, y: y))
        }
        context.stroke(line, with: .color(.canvas.opacity(0.7)), style: StrokeStyle(lineWidth: 4))
        context.stroke(line, with: .color(.ink), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        let label = context.resolve(Text(pace.label).font(.fixedFigtree(12, weight: .semibold)).foregroundStyle(.canvas))
        let width = label.measure(in: CGSize(width: 1_000, height: 100)).width + 18
        let pill = CGRect(x: source.x + source.width - width, y: y - 11, width: width, height: 22)
        context.fill(Path(roundedRect: pill, cornerRadius: 11), with: .color(.ink))
        context.draw(label, at: CGPoint(x: pill.midX, y: pill.midY))
    }

    /// White lines run in fixed lanes. A lane never changes place; it fades in as its stream gets wide
    /// enough. A split carries its parent's lanes straight on, so no line ever breaks at the join.
    private func drawLines(_ stream: Stream, in context: GraphicsContext) {
        let strength = stream.target.isPale || StyleStore.shared.palette.hasDarkLabels ? 0.7 : 0.4
        if let branch = stream.target.branch, let parent = streams[branch.parent], branch.width > 0 {
            for index in 0..<Self.laneCount(parent) {
                let fraction = StreamMath.lane(index)
                let within = (fraction - branch.start) / branch.width
                guard within >= 0, within < 1 else { continue }
                var path = curve(parent, at: fraction)
                let middle = (stream.y0 + stream.y1) / 2
                let start = parent.x1 + parent.w1 * fraction
                let end = stream.x1 + stream.w1 * (0.07 + 0.86 * within)
                path.addCurve(to: CGPoint(x: end, y: stream.y1), control1: CGPoint(x: start, y: middle), control2: CGPoint(x: end, y: middle))
                path.addLine(to: CGPoint(x: end, y: stream.y1 + stream.tail))
                stroke(path, lane: index, stream: parent.order, opacity: strength * Self.laneOpacity(parent, index), in: context)
            }
            // A split that's wider than its share of the parent picks up a few lines of its own.
            let extra = (stream.w1 - stream.w0) / 24
            guard extra > 0 else { return }
            for index in 0..<Int(extra.rounded(.up)) {
                let opacity = strength * StreamMath.smooth(extra - Double(index))
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [.white.opacity(0), .white.opacity(opacity)]),
                    startPoint: CGPoint(x: 0, y: stream.y0 + 14), endPoint: CGPoint(x: 0, y: stream.y0 + 62)
                )
                context.stroke(curve(stream, at: 0.12 + 0.76 * StreamMath.lane(index + 1)), with: shading, style: dash(lane: index, stream: stream.order + 3))
            }
        } else {
            for index in 0..<Self.laneCount(stream) {
                stroke(curve(stream, at: StreamMath.lane(index)), lane: index, stream: stream.order, opacity: strength * Self.laneOpacity(stream, index), in: context)
            }
        }
    }

    private static func laneCount(_ stream: Stream) -> Int { max(Int((max(stream.w0, stream.w1) / 15).rounded(.up)), 0) }
    private static func laneOpacity(_ stream: Stream, _ index: Int) -> Double { StreamMath.smooth(max(stream.w0, stream.w1) / 15 - Double(index)) }

    private func curve(_ s: Stream, at fraction: Double) -> Path {
        let middle = (s.y0 + s.y1) / 2
        let start = s.x0 + s.w0 * fraction, end = s.x1 + s.w1 * fraction
        return Path { path in
            path.move(to: CGPoint(x: start, y: s.y0))
            path.addCurve(to: CGPoint(x: end, y: s.y1), control1: CGPoint(x: start, y: middle), control2: CGPoint(x: end, y: middle))
            path.addLine(to: CGPoint(x: end, y: s.y1 + s.tail))
        }
    }

    private func stroke(_ path: Path, lane: Int, stream: Int, opacity: Double, in context: GraphicsContext) {
        context.stroke(path, with: .color(.white.opacity(opacity)), style: dash(lane: lane, stream: stream))
    }

    private func dash(lane: Int, stream: Int) -> StrokeStyle {
        let on = Double(13 + (lane * 7 + stream * 3) % 4 * 7), off = Double(56 + (lane * 5 + stream) % 5 * 14)
        let speed = Double(32 + (lane + stream) % 4 * 9)
        let phase = (time * speed + Double(lane * 37 + stream * 19)).truncatingRemainder(dividingBy: on + off)
        return StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [on, off], dashPhase: -phase)
    }

    private func drawSource(in context: GraphicsContext) {
        guard source.width > 0 else { return }
        let covered = source.width * min(max(source.covered, 0), 1)
        let bar = CGRect(x: source.x, y: source.y, width: covered, height: source.height)
        context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(.ink))
        let middle = source.y + source.height / 2

        let short = source.width - covered
        if short > 1 {
            // Nothing is really there: an outline, not a bar.
            let gap = CGRect(x: bar.maxX + 3, y: source.y, width: max(short - 3, 0), height: source.height).insetBy(dx: 0.75, dy: 0.75)
            context.stroke(Path(roundedRect: gap, cornerRadius: 2), with: .color(.negative), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            let label = context.resolve(Text(source.shortLabel).font(.fixedFigtree(13, weight: .bold)).foregroundStyle(.negative))
            if label.measure(in: CGSize(width: 1_000, height: 100)).width < gap.width - 8 {
                context.draw(label, at: CGPoint(x: gap.midX, y: middle))
            }
        }
        let value = context.resolve(Text(source.value).font(.fixedFigtree(14, weight: .bold)).foregroundStyle(.canvas))
        let title = context.resolve(Text(source.title).font(.fixedFigtree(14, weight: .semibold)).foregroundStyle(.canvas))
        let space = CGSize(width: 1_000, height: 100)
        let valueWidth = value.measure(in: space).width
        if valueWidth + 24 < covered { context.draw(value, at: CGPoint(x: bar.maxX - 12, y: middle), anchor: .trailing) }
        if valueWidth + title.measure(in: space).width + 40 < covered {
            context.draw(title, at: CGPoint(x: bar.minX + 12, y: middle), anchor: .leading)
        }
    }

    private func drawLabel(_ stream: Stream, in base: GraphicsContext) {
        let ribbon = stream.target
        guard !ribbon.title.isEmpty else { return }
        var context = base
        context.opacity = labelOpacity(stream)
        guard context.opacity > 0.01 else { return }
        let onPale = Color(light: ThemePalette.darkLabel, dark: ThemePalette.darkLabel)
        let ink: Color = ribbon.labelsBelow ? .ink : ribbon.isPale ? (ribbon.flows ? onPale : .ink) : .onStream
        let width = ribbon.labelsAtTop ? stream.w0 : ribbon.tank?.width ?? stream.w1
        let center = ribbon.labelsAtTop ? stream.x0 + stream.w0 / 2 : stream.x1 + stream.w1 / 2
        let nameWidth = (ribbon.labelsAtTop ? ribbon.w0 : ribbon.tank?.width ?? ribbon.w1) - 4

        if let value = ribbon.topValue {
            let text = context.resolve(Text(value).font(.fixedFigtree(13, weight: .bold)).monospacedDigit().foregroundStyle(ribbon.isPale ? (ribbon.flows ? onPale : .ink) : .onStream))
            if text.measure(in: CGSize(width: 1_000, height: 100)).width + 6 < stream.w0 {
                let along = 0.24
                context.draw(text, at: CGPoint(x: (stream.x0 + stream.w0 / 2) * (1 - along) + center * along, y: stream.y0 + 32))
            }
        }

        if let value = ribbon.value {
            // The amount grows with its stream. Scaling the drawing keeps the growth smooth.
            let growth = ribbon.hasFixedValue ? 0.4 : StreamMath.smooth((width - 75) / 70)
            var figure = context
            figure.translateBy(x: center, y: ribbon.labelY - 5 - 4 * growth)
            let number = context.resolve(Text(value).font(.fixedFigtree(19, weight: .bold)).monospacedDigit().foregroundStyle(ribbon.isValueNegative ? .negative : ink))
            let fit = min((13 + 6 * growth) / 19, max(width - 6, 1) / max(number.measure(in: CGSize(width: 1_000, height: 100)).width, 1))
            figure.scaleBy(x: fit, y: fit)
            figure.draw(number, at: .zero)
            if ribbon.fitsTitle {
                let name = fitted(ribbon.title, width: nameWidth, in: context)
                for (index, line) in name.lines.enumerated() {
                    context.draw(Text(line).font(.fixedFigtree(name.size, weight: .semibold)).foregroundStyle(ink), at: CGPoint(x: center, y: ribbon.labelY + 11 + Double(index) * 13))
                }
            } else {
                context.draw(Text(ribbon.title).font(.fixedFigtree(13, weight: .bold)).foregroundStyle(ink), at: CGPoint(x: center, y: ribbon.labelY + 11))
            }
            return
        }
        let label = fitted(ribbon.title, width: nameWidth - 2, in: context)
        for (index, line) in label.lines.enumerated() {
            let offset = label.lines.count > 1 ? (index == 0 ? -6.5 : 6.5) : 0
            context.draw(Text(line).font(.fixedFigtree(label.size, weight: .semibold)).foregroundStyle(ink), at: CGPoint(x: center, y: ribbon.labelY + offset))
        }
    }

    /// Two lines if the name has two words, a little smaller if it's long, cut only as a last resort.
    private func fitted(_ name: String, width: Double, in context: GraphicsContext) -> (lines: [String], size: Double) {
        let key = "\(name)|\(Int(width))"
        if let known = labels[key] { return known }
        func fits(_ text: String, _ size: Double) -> Bool {
            context.resolve(Text(text).font(.fixedFigtree(size, weight: .semibold))).measure(in: CGSize(width: 1_000, height: 100)).width <= width
        }
        var result = (lines: [name], size: 12.0)
        if !fits(name, 12) {
            if let space = name.lastIndex(of: " ") {
                result.lines = [String(name[..<space]), String(name[name.index(after: space)...])]
            }
            result.size = [12, 11.5, 11, 10.5].first { size in result.lines.allSatisfy { fits($0, size) } } ?? 10.5
            result.lines = result.lines.map { line in
                guard !fits(line, result.size) else { return line }
                var cut = line
                while cut.count > 1, !fits(cut + "…", result.size) { cut.removeLast() }
                return cut.trimmingCharacters(in: .whitespaces) + "…"
            }
        }
        labels[key] = result
        return result
    }

    private static func ease(_ value: Double) -> Double {
        let v = min(max(value, 0), 1)
        return v < 0.5 ? 4 * v * v * v : 1 - pow(2 - 2 * v, 3) / 2
    }
}
