import SwiftUI

/// The path Budget's river takes, in its own space: where it starts and ends, and half its width all along.
/// Known before any water gets there, so the water runs straight into each week's width and nothing filled ever changes.
struct RiverCourse: Equatable {
    static let step = 3.0
    var first: Double, last: Double, middle: Double
    var halves: [Double]
    var groupCount: Int

    func half(at x: Double) -> Double {
        let at = min(max((x - first) / Self.step, 0), Double(halves.count - 1)), index = min(Int(at), max(halves.count - 2, 0))
        guard halves.count > 1 else { return halves.first ?? 0 }
        return halves[index] + (halves[index + 1] - halves[index]) * (at - Double(index))
    }
}

/// How far each group's color has run down the river, in the river's own space.
struct RiverArrival: Equatable {
    /// How long each color's rounded front is.
    static let nose = 96.0
    var groups: [Double]
    /// The days still to come, which fill last.
    var ahead: Double
    /// Behind this every color has gone by, and lines and words can land.
    var settled: Double { min(groups.min() ?? ahead, ahead) - Self.nose * 0.6 }

    /// How wide a band is near its front: a half circle stretched long, 0 to 1.
    static func nose(at x: Double, front: Double) -> Double {
        let along = min(max((x - front + nose) / nose, 0), 1)
        return max(1 - along * along, 0).squareRoot()
    }

    /// The part of each band its color has reached, lying on its side like the river's levels.
    func fronts(_ levels: [River.Level]) -> Path {
        Path { path in
            for (band, front) in groups.enumerated() {
                let reached = levels.filter { $0.y < front }
                guard let end = reached.last, reached.count > 1, band + 1 < end.edges.count else { continue }
                func edge(_ side: Int) -> [CGPoint] {
                    reached.map { level in
                        let a = level.edges[band], b = level.edges[band + 1], middle = (a + b) / 2
                        return CGPoint(x: middle + ((side == 0 ? a : b) - middle) * Self.nose(at: level.y, front: front), y: level.y)
                    }
                }
                let isLeading = front < (levels.last?.y ?? 0)
                let tip = CGPoint(x: (end.edges[band] + end.edges[band + 1]) / 2, y: front)
                var outline = edge(0) + (isLeading ? [tip] : []) + edge(1).reversed()
                if isLeading { outline = FlowWater.soften(FlowWater.even(outline), 2.2) }
                path.addLines(outline)
                path.closeSubpath()
            }
        }
    }
}

/// One moment of Today turning into Budget, in screen points. Spending is one body of water the whole way: its splits turn its
/// color and close, it pours down behind a loose front, rounds the corner, runs right along the river's course, and lets go of
/// Today. Then each group's color chases it through. Every move is long and overlaps the next, so nothing stops or starts alone.
struct FlowWater {
    /// The last moment, and how many seconds getting there takes.
    static let end = 1.24, seconds = 1.6
    /// It leaves gently, builds, and then keeps its speed. Most of the quickness comes from starting each part sooner,
    /// not from moving the water faster.
    static func moment(_ seconds: Double) -> Double {
        let build = 0.6, first = 0.45, time = max(seconds, 0)
        let speed = end / (build * (1 + first) / 2 + Self.seconds - build)
        return min(speed * (time < build ? time * (first + (1 - first) * time / (2 * build)) : build * (1 + first) / 2 + time - build), end)
    }
    static func part(_ time: Double, _ from: Double, _ length: Double) -> Double { StreamMath.smooth((time - from) / length) }

    /// Spending as Today left it.
    struct Start: Equatable {
        var top: StreamMath.Span, topY: Double
        var landing: StreamMath.Span, landingY: Double
        /// Where it ends on Today.
        var end: Double
    }

    private static let turn = 32.0
    /// When the colors set off after the water.
    private static let chase = 0.5

    let time: Double
    /// The river's course, moved to where it is on screen.
    let course: RiverCourse
    /// Everything is hidden above this.
    let ceiling: Double
    /// How far Today's picture has risen.
    let lift: Double
    private let start: Start
    private let left: Double, right: Double
    private var out: Double { course.last + 90 }

    init(time: Double, start: Start, ceilings: (today: Double, budget: Double), course: RiverCourse) {
        func part(_ from: Double, _ length: Double) -> Double { Self.part(time, from, length) }
        self.time = time
        self.start = start
        self.course = course
        ceiling = ceilings.today + (ceilings.budget - ceilings.today) * part(0, 0.42)
        lift = (start.end - min(ceilings.today, ceilings.budget) + 14) * part(0.02, 0.42)
        // The stream holds its place until the river is running right. Then it slides out to the left.
        let slide = part(0.31, 0.36), a = start.landing.start, b = a + start.landing.width
        left = a + (course.first - 100 - a) * slide
        right = b + (course.first - 60 - b) * slide
    }

    private func part(_ from: Double, _ length: Double) -> Double { Self.part(time, from, length) }
    /// 1 while it's still split up as Today left it, 0 once it's whole.
    var splits: Double { 1 - part(0, 0.24) }

    private var lid: Double { start.topY - lift }
    private var low: Double { start.landingY - lift }
    private var sky: Double { ceiling - 40 }
    private var isHanging: Bool { low > sky }
    private var corner: Double { min(Self.turn, max(ahead(0) - left, 0) * 0.8) }

    /// Each line of the front makes one long move, from where it hangs to past the right side. The lower ones leave first.
    private func ahead(_ line: Double) -> Double {
        let from = left + (right - left) * line
        return from + (out - from) * part(0.03 + 0.17 * line, 0.52)
    }

    private func bottom(_ x: Double) -> Double {
        let radius = corner, into = max(radius - (x - left), 0), goal = course.middle + course.half(at: x)
        return start.end + (goal - start.end) * part(0.03, 0.31) - (radius - max(radius * radius - into * into, 0).squareRoot())
    }

    private func top(_ x: Double) -> Double {
        let goal = course.middle - course.half(at: x), inner = pow(min(max(1 - (x - right) / 52, 0), 1), 2.4)
        return start.end + (goal - start.end) * part(0.03, 0.31) - 26 * part(0.3, 0.2) * inner
    }

    /// The front is one rounded swell that leans forward a little below its middle. 0 is the bottom line of water, 1 the top.
    private func front(_ line: Double) -> CGPoint {
        let turned = part(0.12, 0.4), lean = pow(line, 0.85), swell = (46 * max(1 - pow(2 * lean - 1, 2), 0).squareRoot() - 30) * turned
        let x = ahead(line) + swell, high = top(max(x, right)), deep = bottom(max(x, left))
        let share = pow(1 - line, 1.2) * (1 - turned) + (1 - line) * turned
        return CGPoint(x: x, y: high + (deep - high) * share)
    }

    private func bend(_ from: Double, _ to: Double) -> [CGPoint] {
        (0...16).map { step in
            let u = Double(step) / 16, v = 1 - u, near = v * v * (v + 3 * u), far = u * u * (u + 3 * v)
            return CGPoint(x: from * near + to * far, y: lid * v * v * v + (lid + low) / 2 * 3 * u * v + low * u * u * u)
        }
    }

    /// The whole body of water, as one outline with no corners in it once it's moving.
    func outline() -> [CGPoint] {
        func along(_ from: Double, _ to: Double) -> [Double] { to > from ? Array(stride(from: from, to: to, by: 4)) + [to] : [from] }
        let front = (0...48).map { self.front(Double($0) / 48) }
        var points: [CGPoint] = []
        if isHanging {
            points.append(CGPoint(x: start.top.start, y: lid - 14))
            points += bend(start.top.start, left)
        } else { points.append(CGPoint(x: left, y: sky)) }
        points += along(left, max(front[0].x, left)).map { CGPoint(x: $0, y: bottom($0)) }
        points += front
        points += along(right, max(front[48].x, right)).reversed().map { CGPoint(x: $0, y: top($0)) }
        if isHanging {
            let edge = start.top.start + start.top.width
            points += bend(edge, right).reversed()
            points.append(CGPoint(x: edge, y: lid - 14))
        } else { points.append(CGPoint(x: right, y: sky)) }
        return Self.soften(Self.even(points), 3.2 * part(0.02, 0.14) * (1 - part(0.74, 0.14)))
    }

    /// How far each group's color has got. Each sets off just behind the one above it, and the days to come go last.
    var arrival: RiverArrival? {
        guard time > Self.chase else { return nil }
        func chase(_ late: Double) -> Double {
            let u = min(max((time - Self.chase - late) / 0.62, 0), 1)
            return course.first - 4 + (course.last - course.first + RiverArrival.nose * 1.6 + 60) * (1 - pow(1 - u, 1.7) * (1 + 0.7 * u))
        }
        let apart = 0.11 / Double(max(course.groupCount - 1, 1))
        return RiverArrival(groups: (0..<course.groupCount).map { chase(Double($0) * apart) }, ahead: chase(0.07))
    }

    /// White lines that fall with the stream, round the corner and run with the river. They drift at one speed all the way,
    /// and go quiet while the water itself is moving.
    func drawLines(in context: GraphicsContext, drift: Double) {
        let strength = (StyleStore.shared.palette.hasDarkLabels ? 0.7 : 0.4) * (1 - 0.8 * part(0.02, 0.12)) * (1 - splits)
        guard strength > 0.01 else { return }
        func stroke(_ points: [CGPoint], phase: Double, opacity: Double, from: CGPoint? = nil, to: CGPoint = .zero) {
            guard points.count > 1, opacity > 0.01 else { return }
            let white = Color.white.opacity(opacity)
            let shading: GraphicsContext.Shading = from.map { .linearGradient(Gradient(colors: [.white.opacity(0), white]), startPoint: $0, endPoint: to) } ?? .color(white)
            context.stroke(Path { $0.addLines(points) }, with: shading, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: [18, 62], dashPhase: -phase))
        }
        func length(_ points: [CGPoint]) -> Double { zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
        for index in 0..<7 {
            let line = (Double(index) + 0.5) / 7, x = left + (right - left) * line, tip = front(line)
            func level(_ x: Double) -> Double { bottom(x) + (top(x) - bottom(x)) * line }
            let turning = StreamMath.smooth((tip.x - x) / 60), radius = (Self.turn + (16 - Self.turn) * line) * turning
            let y = tip.y + (level(x + radius) - tip.y) * turning, own = Double(index) * 71
            var fall = isHanging ? bend(start.top.start + start.top.width * line, x) : [CGPoint(x: x, y: sky)]
            let from = isHanging ? low : sky, extra = isHanging ? length(fall) : 0, down = max(y - radius, from)
            fall.append(CGPoint(x: x, y: down))
            let fades = down + radius * 0.6
            stroke(fall, phase: drift + extra - from + own, opacity: strength, from: turning > 0.01 ? CGPoint(x: 0, y: fades) : nil, to: CGPoint(x: 0, y: fades - 44 * turning - 1))
            guard radius > 1 else { continue }
            let arc = (0...8).map { step in
                let angle = Double(step) / 8 * .pi / 2
                return CGPoint(x: x + radius * (1 - cos(angle)), y: down + (y - down) * sin(angle))
            }
            let run = stride(from: x + radius + 4, to: course.last + 10, by: 5).map { CGPoint(x: $0, y: y + (level($0) - y) * StreamMath.smooth(($0 - x - radius) / 40)) }
            let begins = x + radius * 0.4
            // Measured to the far end, so the dashes keep their place on screen while the corner slides.
            stroke(arc + run.filter { $0.x < tip.x }, phase: drift + length(arc + run) + own, opacity: strength * turning, from: CGPoint(x: begins, y: 0), to: CGPoint(x: begins + 44, y: 0))
        }
    }

    /// The same line with its points an even distance apart.
    static func even(_ points: [CGPoint], step: Double = 3) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return points }
        var result = [first], left = step
        for (from, to) in zip(points, points.dropFirst()) {
            var from = from, distance = hypot(to.x - from.x, to.y - from.y)
            while distance >= left {
                let share = left / distance
                from = CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
                result.append(from)
                distance -= left
                left = step
            }
            left -= distance
        }
        return result + [last]
    }

    /// Eases every point toward its neighbors, so no corner survives.
    static func soften(_ points: [CGPoint], _ amount: Double) -> [CGPoint] {
        guard amount > 0.05 else { return points }
        let reach = Int((amount * 2.6).rounded(.up)), weights = (-reach...reach).map { exp(-Double($0 * $0) / (2 * amount * amount)) }
        return points.indices.map { index in
            let near = min(index, points.count - 1 - index, reach)
            var x = 0.0, y = 0.0, sum = 0.0
            for offset in -near...near {
                let weight = weights[offset + reach], point = points[index + offset]
                x += point.x * weight; y += point.y * weight; sum += weight
            }
            return CGPoint(x: x / sum, y: y / sum)
        }
    }
}
