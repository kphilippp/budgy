import SwiftUI

/// One moment of the quick change between Today and Budget. The new page's streams run in their own direction and take the old
/// picture with them: Budget's river comes in from the left, and Today's streams pour down from the top.
struct FlowWash {
    static let seconds = 0.6
    /// The groups use the first-time change's clock, as far as they need it.
    static let listEnd = 0.47

    /// How far the water has run, 0 to 1. Quickest at the tap, easing to a stop.
    let run: Double

    init(progress: Double) {
        let left = 1 - min(max(progress, 0), 1)
        run = 1 - left * left * (1.35 - 0.35 * left)
    }

    /// How far each color of the river has got. They go almost together, and the days to come just behind.
    func river(from first: Double, to last: Double, groupCount: Int) -> RiverArrival {
        func front(_ late: Double) -> Double { first - 6 + (last - first + RiverArrival.nose + 8) * min(max((run - late) / 0.91, 0), 1) }
        let apart = 0.08 / Double(max(groupCount - 1, 1))
        return RiverArrival(groups: (0..<groupCount).map { front(Double($0) * apart) }, ahead: front(0.05))
    }

    /// The lower edge of Today's streams as they pour: one sheet down to where they part, then each with its own rounded front.
    /// Nothing below it is there yet.
    func fall(over lanes: [StreamMath.Span], width: Double, height: Double, landing: Double) -> [CGPoint] {
        let nose = 34.0, lag = 30.0, sheet = 12.0
        // They part slowly enough that no edge ever pulls back up.
        let depth = (height + nose + lag + 4) * min(run / 0.93, 1), parted = StreamMath.smooth((depth - landing) / 92)
        func rounded(_ x: Double, _ span: StreamMath.Span) -> Double {
            let u = min(max((x - span.start) / max(span.width, 1) * 2 - 1, -1), 1)
            return 1 - (1 - u * u).squareRoot()
        }
        return stride(from: 0, through: width, by: 1.5).map { x in
            let whole = sheet * rounded(x, .init(start: 0, width: width))
            guard let index = lanes.lastIndex(where: { $0.start - 2 <= x }) else { return CGPoint(x: x, y: depth - whole) }
            let own = nose * rounded(x, lanes[index]) + lag * Double(index) / Double(max(lanes.count - 1, 1))
            return CGPoint(x: x, y: depth - whole - (own - whole) * parted)
        } + [CGPoint(x: width, y: depth - sheet - (nose + lag - sheet) * parted)]
    }
}
