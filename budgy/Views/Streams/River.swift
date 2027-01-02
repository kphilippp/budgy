import SwiftUI

/// Several streams running side by side down one river, wider or thinner as time goes by.
struct River: Equatable {
    /// The river's edges at one height: one more edge than there are streams.
    struct Level: Equatable {
        var y: Double
        var edges: [Double]
    }

    /// A new id drains the old river and pours the new one.
    var id = ""
    var colors: [Color]
    var levels: [Level]
    /// Eases between levels. Off when levels are so close that straight lines already look smooth.
    var isCurved = true

    var top: Double { levels.first?.y ?? 0 }
    var bottom: Double { levels.last?.y ?? 0 }

    /// Stacks amounts into edges.
    static func level(y: Double, x: Double, widths: [Double]) -> Level {
        Level(y: y, edges: widths.reduce(into: [x]) { $0.append(($0.last ?? x) + max($1, 0)) })
    }

    func widest(_ band: Int) -> Double { levels.reduce(0) { max($0, $1.edges[band + 1] - $1.edges[band]) } }

    /// How far across a point sits, `fraction` of the way over one stream.
    func x(_ band: Int, _ fraction: Double, at y: Double) -> Double {
        func across(_ level: Level) -> Double { level.edges[band] + (level.edges[band + 1] - level.edges[band]) * fraction }
        guard let next = levels.firstIndex(where: { $0.y >= y }) else { return levels.last.map(across) ?? 0 }
        guard next > 0 else { return across(levels[0]) }
        let above = levels[next - 1], below = levels[next]
        let along = below.y > above.y ? (y - above.y) / (below.y - above.y) : 1
        return across(above) + (across(below) - across(above)) * (isCurved ? StreamMath.smooth(along) : along)
    }

    func outline(_ band: Int) -> Path {
        Path { path in
            func trace(_ edge: Int, _ levels: [Level], overlap: Double) {
                for (index, level) in levels.enumerated() {
                    let point = CGPoint(x: level.edges[edge] + overlap, y: level.y)
                    guard index > 0 else {
                        if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
                        continue
                    }
                    guard isCurved else { path.addLine(to: point); continue }
                    // Thirds of the height with flat ends is exactly the easing `x` uses.
                    let from = CGPoint(x: levels[index - 1].edges[edge] + overlap, y: levels[index - 1].y), third = (point.y - from.y) / 3
                    path.addCurve(to: point, control1: CGPoint(x: from.x, y: from.y + third), control2: CGPoint(x: point.x, y: point.y - third))
                }
            }
            trace(band, levels, overlap: 0)
            // A hair of overlap, so no light shows between neighbors.
            trace(band + 1, levels.reversed(), overlap: band + 2 < (levels.first?.edges.count ?? 0) ? 0.4 : 0)
            path.closeSubpath()
        }
    }
}

/// The white lines on moving water, the same on every page: few, faint and slow, so they're felt more than seen.
enum WaterLine {
    /// Points of stream for each line.
    static let spacing = 32.0
    /// Points a second. Every line goes at about this speed.
    static let speed = 13.0

    static var strength: Double { StyleStore.shared.palette.hasDarkLabels ? paleStrength : 0.3 }
    /// On pale water white barely shows.
    static let paleStrength = 0.55

    static func length(lane: Int, stream: Int) -> (on: Double, off: Double) {
        (Double(14 + (lane * 7 + stream * 3) % 4 * 5), Double(104 + (lane * 5 + stream) % 5 * 18))
    }

    /// How far along a line is at a moment. Each starts somewhere else.
    static func moved(_ time: Double, lane: Int, stream: Int) -> Double {
        time * (speed + Double((lane + stream) % 3)) + Double(lane * 53 + stream * 31)
    }
}

extension GraphicsContext {
    /// Draws a river and its moving lines. `origin` is how far down a longer river this piece starts, so
    /// lines run unbroken from one piece to the next.
    func draw(_ river: River, time: Double, origin: Double = 0, widest: Double? = nil, visible: ClosedRange<Double>? = nil, spacing: Double = WaterLine.spacing) {
        guard river.levels.count > 1 else { return }
        for band in river.colors.indices {
            let width = widest ?? river.widest(band)
            guard width > 0.3 else { continue }
            let shape = river.outline(band)
            fill(shape, with: .color(river.colors[band]))
            var inside = self
            inside.clip(to: shape)
            let strength = river.colors[band] == .streamFree ? WaterLine.paleStrength : WaterLine.strength
            for lane in 0..<Int((width / spacing).rounded(.up)) {
                let (on, off) = WaterLine.length(lane: lane, stream: band), length = on + off
                let moved = WaterLine.moved(time, lane: lane, stream: band) - origin
                var start = river.top + (moved - river.top).truncatingRemainder(dividingBy: length)
                while start > river.top - on { start -= length }
                let path = Path { path in
                    while start < river.bottom {
                        let from = start - 2, to = start + on + 2
                        // A river stretched far past its window only draws the lines in view.
                        if let visible, !visible.contains(river.x(band, StreamMath.lane(lane), at: from)), !visible.contains(river.x(band, StreamMath.lane(lane), at: to)) { start += length; continue }
                        for (index, y) in stride(from: from, through: to, by: 5).enumerated() {
                            let point = CGPoint(x: river.x(band, StreamMath.lane(lane), at: y), y: y)
                            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        start += length
                    }
                }
                inside.stroke(path, with: .color(.white.opacity(strength * StreamMath.smooth(width / spacing - Double(lane)))), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Shows a river and carries it to wherever it should be next.
struct RiverField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var simulation = RiverSimulation()
    @State private var isVisible = false
    var river: River
    /// Follows a finger: goes exactly where it's put.
    var isHeld = false

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { timeline in
            Canvas { context, _ in
                simulation.step(to: river, at: timeline.date, isHeld: isHeld, animated: !reduceMotion)
                simulation.draw(in: context)
            }
        }
        .id(isPaused)
        .transition(.identity)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .accessibilityHidden(true)
    }

    /// A new timeline for each start: one that begins paused can miss being started. See StreamField.
    private var isPaused: Bool { reduceMotion || !isVisible || scenePhase != .active }
}

private final class RiverSimulation {
    private var river: River?
    private var next: River?
    private var speeds: [[Double]] = []
    private var time = 0.0
    private var lastDate: Date?
    private var poured = 0.0, pourSpeed = 0.0
    private var drained = 0.0

    func step(to target: River, at date: Date, isHeld: Bool, animated: Bool) {
        let dt = min(max(date.timeIntervalSince(lastDate ?? date), 0), 0.05)
        lastDate = date
        time += dt
        guard animated, var river else { start(target, poured: animated ? 0 : 1); return }
        guard river.id == target.id, river.levels.count == target.levels.count, river.colors.count == target.colors.count else {
            // The old river runs out before the new one comes in.
            drained += dt / 0.28
            if drained >= 1 { start(target, poured: 0) }
            return
        }
        drained = 0
        river.colors = target.colors
        for level in river.levels.indices {
            for index in 0...river.levels[level].edges.count {
                let isY = index == river.levels[level].edges.count
                var value = isY ? river.levels[level].y : river.levels[level].edges[index]
                let goal = isY ? target.levels[level].y : target.levels[level].edges[index]
                if isHeld { value = goal; speeds[level][index] = 0 } else {
                    StreamMath.spring(&value, &speeds[level][index], to: goal, stiffness: StreamMath.stiffness, dt: dt)
                }
                if isY { river.levels[level].y = value } else { river.levels[level].edges[index] = value }
            }
        }
        self.river = river
        StreamMath.spring(&poured, &pourSpeed, to: 1, stiffness: 5.5, dt: dt)
    }

    private func start(_ target: River, poured: Double) {
        river = target
        speeds = target.levels.map { Array(repeating: 0, count: $0.edges.count + 1) }
        self.poured = poured
        pourSpeed = 0
        drained = 0
    }

    func draw(in base: GraphicsContext) {
        guard let river else { return }
        var context = base
        let length = river.bottom - river.top
        let from = river.top + length * StreamMath.smooth(drained), to = river.top + length * poured
        guard to > from else { return }
        context.clip(to: Path(CGRect(x: -100, y: from, width: 10_000, height: to - from)))
        context.draw(river, time: time)
    }
}
