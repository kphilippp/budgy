import SwiftUI

/// Monthly saving pouring into goals. Each goal is a tank that fills as it's saved, and the edges
/// between streams can be dragged to move money from one goal to the next.
struct GoalStreams {
    struct Item: Identifiable, Equatable {
        var id: String
        var goalID: UUID?
        var name: String
        var color: Color
        var perPaycheck: Double
        var saved: Double
        var target: Double
        var level: Double { target > 0 ? min(max(saved / target, 0), 1) : 0 }
    }

    /// Money moving across one edge while a finger is on it.
    struct Shift: Equatable {
        var from: Item.ID
        var to: Item.ID
        /// Per paycheck. Positive makes the left stream wider.
        var amount: Double
    }

    /// An edge between two streams that can be dragged.
    struct Handle: Identifiable, Equatable {
        var id: String { "\(left.id)|\(right.id)" }
        var left: Item
        var right: Item
        var x: Double
    }

    static let moreID = "more"
    static let openID = "saving-open"
    static let limit = 4
    /// Dragging moves money in steps this big, per paycheck.
    static let step = 5.0

    private var base: [Item]
    var paychecks: Double
    var page: Int
    var shift: Shift?

    init(goals: [Goal], plan: StreamPlan, paychecks: Int, page: Int = 0, shift: Shift? = nil) {
        self.paychecks = Double(max(paychecks, 1))
        self.page = page
        self.shift = shift
        base = goals.filter { !$0.isArchived }.map { goal in
            Item(id: goal.id.uuidString, goalID: goal.id, name: goal.name, color: .stream(named: goal.colorName),
                 // A finished goal takes no more money, whatever it's still set to.
                 perPaycheck: goal.isComplete ? 0 : max(goal.contributionPerPaycheck, 0), saved: goal.savedAmount, target: goal.targetAmount)
        }
        if let open = plan.saving.first(where: { $0.id == Self.openID }) {
            base.append(Item(id: Self.openID, name: "Not assigned", color: .streamFree, perPaycheck: open.planned / self.paychecks, saved: 0, target: 0))
        }
    }

    /// Goals with any drag in progress already applied.
    var items: [Item] {
        guard let shift else { return base }
        return base.map { item in
            var item = item
            if item.id == shift.from { item.perPaycheck += shift.amount }
            if item.id == shift.to { item.perPaycheck -= shift.amount }
            return item
        }
    }

    var goals: [Item] { items.filter { $0.goalID != nil } }
    var monthly: Double { base.reduce(0) { $0 + $1.perPaycheck } * paychecks }
    func item(for goal: Goal) -> Item? { items.first { $0.goalID == goal.id } }

    private var columns: (shown: [Item], rest: [Item]) {
        let open = items.filter { $0.goalID == nil }
        let (shown, rest) = StreamMath.page(goals, limit: Self.limit - open.count, page: page)
        return (shown + open, rest)
    }

    // MARK: Dragging

    private static let minimum = 40.0
    private func spans(width: Double) -> [StreamMath.Span] {
        let (shown, rest) = columns
        let amounts = shown.map(\.perPaycheck) + (rest.isEmpty ? [] : [rest.reduce(0) { $0 + $1.perPaycheck }])
        return StreamMath.roomy(amounts, start: 24, width: width - 48, gap: 0, minimum: Self.minimum)
    }

    func handles(width: Double) -> [Handle] {
        let shown = columns.shown
        guard monthly > 0, shown.count > 1 else { return [] }
        let spans = spans(width: width)
        return (1..<shown.count).compactMap { index in
            let left = shown[index - 1], right = shown[index]
            // Nothing to move between two goals that both get nothing.
            guard left.perPaycheck + right.perPaycheck > 0 else { return nil }
            return Handle(left: left, right: right, x: spans[index].start)
        }
    }

    /// Dollars per paycheck for each point dragged, so the edge stays under the finger.
    func dollarsPerPoint(width: Double) -> Double {
        let (shown, rest) = columns
        let count = Double(shown.count + (rest.isEmpty ? 0 : 1))
        let flexible = width - 48 - count * min(Self.minimum, (width - 48) / count)
        return flexible > 0 ? monthly / paychecks / flexible : 0
    }

    /// How much can really cross an edge: neither side can go below nothing.
    static func limited(_ amount: Double, left: Double, right: Double) -> Double { min(max(amount, -left), right) }
    static func stepped(_ amount: Double, left: Double, right: Double) -> Double {
        limited((amount / step).rounded() * step, left: left, right: right)
    }

    // MARK: The picture

    static let height = 268.0
    private static let tankTop = 120.0, tankHeight = 112.0

    func scene(width: Double) -> StreamScene {
        let (shown, rest) = columns
        let count = shown.count + (rest.isEmpty ? 0 : 1)
        let tops = spans(width: width)
        let places = StreamMath.proportional(Array(repeating: 1, count: count), start: 24, width: width - 48, gap: 10)
        let isDragging = shift != nil

        func ribbon(_ index: Int, id: String, name: String, color: Color, perPaycheck: Double, level: Double?, label: String) -> Ribbon {
            let month = perPaycheck * paychecks, isPaused = month < 0.5
            let place = places[index]
            // Narrow at the landing for a trickle, the whole width for a big monthly amount.
            let landing = level == nil ? place.width : max(place.width * min(month / 500, 1).squareRoot(), 8)
            let isHeld = isDragging && !isPaused
            return Ribbon(
                id: id, x0: tops[index].start, w0: tops[index].width, y0: 28,
                x1: place.start + (place.width - landing) / 2, w1: landing, y1: Self.tankTop,
                tail: level.map { min(Self.tankHeight * (1 - $0) + 5, Self.tankHeight) } ?? Self.tankHeight,
                color: isPaused ? .hairline : color, title: name, labelY: 248,
                flows: !isPaused, isPale: isPaused || color == .streamFree, accessibilityLabel: label,
                fitsTitle: true, labelsBelow: true, topValue: isPaused ? "$0" : month.currencyWhole,
                tank: level.map { Ribbon.Tank(width: place.width, height: Self.tankHeight, level: $0, color: color) },
                isHeld: isHeld, stiffness: isDragging ? 36 : StreamMath.stiffness
            )
        }

        var ribbons = shown.enumerated().map { index, item in
            ribbon(index, id: item.id, name: item.name, color: item.color, perPaycheck: item.perPaycheck, level: item.goalID == nil ? nil : item.level,
                   label: item.goalID == nil ? "Not assigned to a goal, \((item.perPaycheck * paychecks).currencyWhole) a month"
                       : "\(item.name), \((item.perPaycheck * paychecks).currencyWhole) a month, \(item.level.formatted(.percent.precision(.fractionLength(0)))) saved")
        }
        if !rest.isEmpty {
            let target = rest.reduce(0) { $0 + $1.target }
            ribbons.append(ribbon(shown.count, id: Self.moreID, name: "\(rest.count) more", color: .streamMore, perPaycheck: rest.reduce(0) { $0 + $1.perPaycheck },
                                  level: target > 0 ? min(rest.reduce(0) { $0 + min($1.saved, $1.target) } / target, 1) : 0, label: "\(rest.count) more goals, show the next ones"))
        }
        return StreamScene(
            source: StreamSource(x: 24, width: width - 48, y: 0, height: 28, title: "Into goals each month", value: monthly.currencyWhole),
            ribbons: ribbons, height: Self.height
        )
    }
}
