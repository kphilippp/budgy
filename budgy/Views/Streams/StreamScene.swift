import SwiftUI

/// One stream: a ribbon that leaves an edge at the top, curves, and lands on an edge below.
/// Coordinates are points in the field's own space.
struct Ribbon: Identifiable, Equatable {
    /// Where a split leaves its parent, as fractions of the parent's width.
    struct Branch: Equatable {
        var parent: String
        var start: Double
        var width: Double
    }

    var id: String
    var x0 = 0.0, w0 = 0.0, y0 = 0.0
    /// From its top edge to its end.
    var length: Double { y1 + tail - y0 }
    var x1 = 0.0, w1 = 0.0, y1 = 0.0
    /// Straight run below the curve.
    var tail = 0.0
    var color: Color
    var branch: Branch?
    var title = ""
    /// Shown above the title on the wide top streams.
    var value: String?
    var labelY = 0.0
    /// Moving white lines. Off for streams with nothing in them.
    var flows = true
    /// Labels are `onStream` unless the stream is pale.
    var isPale = false
    /// The part of this stream that ran past its plan, 0 to 1.
    var overFraction = 0.0
    var accessibilityLabel = ""
    var isSelected = false

    /// How far down the stream is solid, 0 to 1. The rest is a faint outline of the plan.
    var fill = 1.0
    /// Fits the name to the stream's width instead of trusting it to fit.
    var fitsTitle = false
    /// Labels sit at the wide end the stream starts from.
    var labelsAtTop = false
    /// Labels sit below the stream, on the page.
    var labelsBelow = false
    var isValueNegative = false
    /// Off while another stream has the room.
    var showsLabel = true
    /// The amount stays one size however wide the stream gets.
    var hasFixedValue = false
    /// A short amount on the stream itself, near its top.
    var topValue: String?
    /// What the stream pours into.
    var tank: Tank?
    /// Follows a finger: its top edge goes exactly where it's put.
    var isHeld = false
    /// Small words on the page under the stream, like the day a bill lands.
    var caption: Caption?
    /// An amount in a dark pill over the stream's end.
    var tag: String?
    /// Once it's gone from the scene, how long it waits before draining.
    var drainDelay = 0.0
    /// Splits without needing more room: it stops here once its splits have opened, and they carry on below.
    var splitsAt: Double?
    /// Opens out of its parent where it is: it starts as part of the parent, then parts from its neighbors and takes on its own color.
    var opensInPlace = false
    /// The icon over the amount on a split that opens in place, or a few letters if there isn't one.
    var symbol: String?
    /// Its name stands on its side once it's too slim to hold it.
    var turnsWhenSlim = false
    /// How quickly it gets to a new place.
    var stiffness = StreamMath.stiffness

    /// A container that fills up as a goal is saved.
    struct Tank: Equatable {
        var width: Double
        var height: Double
        /// 0 to 1.
        var level: Double
        var color: Color
    }

    struct Caption: Equatable {
        var text: String
        var y: Double
        var isStrong = false
    }

    var bottom: Double { y1 + tail }
    private var reach: Double { caption.map { max($0.y + 10, bottom) } ?? (labelsBelow ? labelY + 24 : tank.map { y1 + $0.height } ?? bottom) }

    /// Whether a touch lands on the stream, following its curve.
    func contains(_ point: CGPoint) -> Bool {
        guard point.y >= y0, point.y <= reach + 4 else { return false }
        let along = y1 > y0 ? StreamMath.smooth((point.y - y0) / (y1 - y0)) : 1
        var left = x0 + (x1 - x0) * along, width = w0 + (w1 - w0) * along
        if let tank, point.y >= y1 { left += (width - tank.width) / 2; width = tank.width }
        return point.x >= left - 4 && point.x <= left + width + 4
    }
}

/// The bar the streams pour out of.
struct StreamSource: Equatable {
    var x = 0.0, width = 0.0, y = 0.0, height = 28.0
    var title = ""
    var value = ""
    /// How much of the bar income really covers. Less than 1 means the plan is short.
    var covered = 1.0
    var shortLabel = ""
    /// Follows a finger: goes exactly where it's put.
    var isHeld = false

    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// Everything a stream field should show right now. The simulation carries the picture there.
struct StreamScene: Equatable {
    var source = StreamSource()
    var ribbons: [Ribbon] = []
    var height = 0.0
    /// A dashed line across the streams: where even spending would be today.
    var pace: Pace?
    /// A dashed line down between two streams: today, among bills.
    var marker: Marker?

    struct Marker: Equatable {
        var x: Double
        var top: Double
        var bottom: Double
        var label: String
    }

    struct Pace: Equatable {
        var y: Double
        var label: String
    }
}

// MARK: - Sharing out width

enum StreamMath {
    static let stiffness = 11.5

    struct Span: Equatable {
        var start: Double
        var width: Double
    }

    /// Splits `width` in proportion to `values`, with `gap` between.
    static func proportional(_ values: [Double], start: Double, width: Double, gap: Double = 0) -> [Span] {
        let total = values.reduce(0) { $0 + max($1, 0) }
        let free = width - gap * Double(max(values.count - 1, 0))
        var x = start
        return values.map { value in
            let share = total > 0 ? free * max(value, 0) / total : free / Double(values.count)
            defer { x += share + gap }
            return Span(start: x, width: share)
        }
    }

    /// Like `proportional`, but everything gets at least `minimum`, so its name always has room.
    static func roomy(_ values: [Double], start: Double, width: Double, gap: Double, minimum: Double) -> [Span] {
        guard !values.isEmpty else { return [] }
        let count = Double(values.count)
        let available = width - gap * (count - 1)
        let floor = min(minimum, available / count)
        let extra = proportional(values, start: 0, width: available - floor * count)
        var x = start
        return extra.map { span in
            defer { x += floor + span.width + gap }
            return Span(start: x, width: floor + span.width)
        }
    }

    /// When there are more items than fit, shows some and gathers the rest. `page` picks which.
    static func page<Item>(_ items: [Item], limit: Int, page: Int) -> (shown: [Item], rest: [Item]) {
        guard items.count > limit, limit > 1 else { return (items, []) }
        let size = limit - 1
        let pages = (items.count + size - 1) / size
        let start = (page % pages) * size
        let range = start..<min(start + size, items.count)
        return (Array(items[range]), Array(items[..<range.lowerBound] + items[range.upperBound...]))
    }

    /// One step of a critically damped spring: no bounce, and the same path at any frame rate.
    static func spring(_ value: inout Double, _ velocity: inout Double, to target: Double, stiffness: Double, dt: Double) {
        let distance = value - target
        let momentum = (velocity + stiffness * distance) * dt
        let decay = exp(-stiffness * dt)
        velocity = (velocity - stiffness * momentum) * decay
        value = target + (distance + momentum) * decay
    }

    /// Evenly scattered lanes in a fixed order (van der Corput): lane `index` never moves as more appear.
    static func lane(_ index: Int) -> Double {
        var result = 0.0, fraction = 0.5, n = index + 1
        while n > 0 {
            result += fraction * Double(n & 1)
            n >>= 1
            fraction /= 2
        }
        return result
    }

    /// How open a split is at one height, from `up` 0 at its bottom to 1 where it leaves its stream. The bottom goes first.
    static func zip(_ progress: Double, up: Double) -> Double {
        let softness = 0.7
        return smooth((progress * (1 + softness) - up) / softness)
    }

    static func smooth(_ value: Double) -> Double {
        let v = min(max(value, 0), 1)
        return v * v * (3 - 2 * v)
    }
}
