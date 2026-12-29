import SwiftUI

/// The month's spending money split into groups. Each stream is as wide as its budget and solid as far down as it's spent.
struct BudgetStreams {
    static let moreID = "more"
    static let limit = 5
    static let unsortedID = "unsorted"

    var plan: StreamPlan
    var selection: StreamPlan.Stream.ID?
    var page: Int
    /// The even-pace line only means something in the month you're living in.
    var isCurrentMonth: Bool

    /// Biggest first, so the ones that matter most show before "more".
    var groups: [StreamPlan.Stream] { Self.ordered(plan) }
    static func ordered(_ plan: StreamPlan) -> [StreamPlan.Stream] {
        plan.spending.filter { $0.amount > 0.5 }.sorted { $0.amount > $1.amount }
    }

    var budgeted: Double { plan.spending.reduce(0) { $0 + $1.planned } }
    var left: Double { budgeted - plan.spent }

    /// Which page a group's stream is on.
    static func page(of id: StreamPlan.Stream.ID, in plan: StreamPlan) -> Int {
        let groups = ordered(plan)
        guard groups.count > limit, let index = groups.firstIndex(where: { $0.id == id }) else { return 0 }
        return index / (limit - 1)
    }

    /// Ahead of or behind spending the same amount every day.
    static func paceText(_ group: StreamPlan.Stream, pace: Double) -> String {
        guard group.planned > 0 else { return "No budget" }
        if group.isOver { return "\((-group.left).currencyWhole) over" }
        let ahead = group.planned * pace - group.actual
        if abs(ahead) < 1 { return "On pace" }
        return ahead > 0 ? "\(ahead.currencyWhole) under pace" : "\((-ahead).currencyWhole) over pace"
    }

    private static let top = 28.0, bottom = 206.0

    /// The list below names the open group, so there's nothing under the streams until it closes.
    var height: Double { selection == nil ? 254 : Self.bottom + 4 }

    /// The open group gets about half the room, or more if it already had that. The others share the rest.
    private static func landings(_ sizes: [Double], open: Int, start: Double, width: Double) -> [StreamMath.Span] {
        guard sizes.count > 1 else { return StreamMath.proportional(sizes, start: start, width: width) }
        let gap = 7.0, share = sizes[open] / max(sizes.reduce(0, +), 1)
        let openWidth = width * max(0.5, min(share + 0.15, 0.8))
        var others = sizes
        others.remove(at: open)
        var widths = StreamMath.roomy(others, start: 0, width: width - openWidth - gap, gap: gap, minimum: 24).map(\.width)
        widths.insert(openWidth, at: open)
        var x = start
        return widths.map { width in
            defer { x += width + gap }
            return StreamMath.Span(start: x, width: width)
        }
    }

    func scene(width fullWidth: Double) -> StreamScene {
        let left = 24.0, width = fullWidth - 48
        let (shown, rest) = StreamMath.page(groups, limit: Self.limit, page: page)

        struct Column { var id: String; var name: String; var planned: Double; var actual: Double; var color: Color; var isMore = false }
        var columns = shown.map { Column(id: $0.id, name: $0.name, planned: $0.planned, actual: $0.actual, color: .stream(named: $0.colorName)) }
        if !rest.isEmpty {
            columns.append(Column(id: Self.moreID, name: "\(rest.count) more", planned: rest.reduce(0) { $0 + $1.planned },
                                  actual: rest.reduce(0) { $0 + $1.actual }, color: .streamMore, isMore: true))
        }

        let sizes = columns.map { max($0.planned, $0.actual) }
        let tops = StreamMath.proportional(sizes, start: left, width: width)
        let open = columns.firstIndex { $0.id == selection }
        let landings = open.map { Self.landings(sizes, open: $0, start: left, width: width) }
            ?? StreamMath.roomy(sizes, start: left, width: width, gap: 8, minimum: 58)
        let ribbons = columns.enumerated().map { index, column in
            let remaining = column.planned - column.actual, isOver = remaining < -0.005
            let hasBudget = column.planned > 0
            return Ribbon(
                id: column.id,
                x0: tops[index].start, w0: tops[index].width, y0: Self.top,
                x1: landings[index].start, w1: landings[index].width, y1: 106, tail: Self.bottom - 106,
                color: column.color, title: column.name,
                value: hasBudget ? abs(remaining).currencyWhole : column.actual.currencyWhole, labelY: 224,
                overFraction: isOver && hasBudget ? -remaining / column.actual : 0,
                accessibilityLabel: column.isMore ? "\(column.name), show the next ones"
                    : hasBudget ? "\(column.name), \(abs(remaining).currencyWhole) \(isOver ? "over" : "left") of \(column.planned.currencyWhole)"
                    : "\(column.name), \(column.actual.currencyWhole) spent, no budget",
                isSelected: column.id == selection,
                fill: hasBudget ? min(max(column.actual, 0) / column.planned, 1) : 1,
                fitsTitle: true, labelsBelow: true, isValueNegative: isOver && hasBudget,
                showsLabel: open == nil, hasFixedValue: true
            )
        }
        return StreamScene(
            source: StreamSource(x: left, width: width, y: 0, height: Self.top,
                                 title: budgeted > 0 ? (isCurrentMonth ? "To spend this month" : "To spend") : "No budgets yet",
                                 value: budgeted > 0 ? budgeted.currencyWhole : ""),
            ribbons: ribbons, height: height,
            pace: isCurrentMonth && budgeted > 0 ? .init(y: Self.top + (Self.bottom - Self.top) * plan.pace, label: "Even pace") : nil
        )
    }
}
