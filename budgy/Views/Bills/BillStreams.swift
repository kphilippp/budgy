import SwiftUI

/// This month's bills in the order they're due: solid once paid, pale while still to come.
struct BillStreams {
    enum Filter: Hashable, CaseIterable {
        case all, bills, subscriptions, transfers

        var title: String {
            switch self {
            case .all: "All"
            case .bills: "Bills"
            case .subscriptions: "Subscriptions"
            case .transfers: "To savings"
            }
        }
        var kind: RecurringKind {
            switch self {
            case .all, .bills: .bill
            case .subscriptions: .subscription
            case .transfers: .payYourselfFirst
            }
        }
        func includes(_ kind: RecurringKind) -> Bool { self == .all ? kind != .payYourselfFirst : kind == self.kind }
    }

    static let height = 178.0
    static let paleness = 0.42
    private static let landing = 118.0, floor = 160.0

    var bills: [StreamPlan.Stream]
    private var kinds: [UUID: RecurringKind]
    private var filter: Filter

    init(plan: StreamPlan, items: [RecurringItem], filter: Filter) {
        let kinds = Dictionary(items.map { ($0.id, $0.kind) }) { first, _ in first }
        self.kinds = kinds
        self.filter = filter
        bills = (filter == .transfers ? plan.saving : plan.bills).filter { stream in
            guard stream.amount > 0.5 else { return false }
            guard let kind = stream.sourceID.flatMap({ kinds[$0] }) else {
                // Known only by their group: no item, and no due date.
                return filter == .all || (filter != .transfers && stream.name == (filter == .bills ? "Other bills" : "Other subscriptions"))
            }
            return filter.includes(kind)
        }
        .sorted { ($0.due ?? .distantFuture, $1.amount) < ($1.due ?? .distantFuture, $0.amount) }
    }

    var total: Double { bills.reduce(0) { $0 + $1.amount } }
    var left: Double { bills.filter { $0.status != .paid && $0.due != nil }.reduce(0) { $0 + max($1.left, 0) } }
    var next: StreamPlan.Stream? { bills.filter { $0.status != .paid && $0.due != nil }.min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) } }
    var groups: [StreamPlan.Stream] { bills.filter { $0.due == nil } }

    func color(_ bill: StreamPlan.Stream) -> Color {
        let kind = bill.sourceID.flatMap { kinds[$0] }
        return kind == .bill || (kind == nil && bill.name == "Other bills") ? .streamBills : .streamSaving
    }

    func scene(width fullWidth: Double) -> StreamScene { scene(width: fullWidth, now: .now) }

    func scene(width fullWidth: Double, now: Date) -> StreamScene {
        let width = fullWidth - 48, gap = bills.count > 10 ? 3.0 : 6
        let tops = StreamMath.proportional(bills.map(\.amount), start: 24, width: width)
        let landings = StreamMath.proportional(bills.map { _ in 1 }, start: 24, width: width, gap: gap)
        let ribbons = bills.enumerated().map { index, bill in
            let isPaid = bill.status == .paid || bill.due == nil, slot = landings[index]
            return Ribbon(
                id: bill.id, x0: tops[index].start, w0: tops[index].width, y0: 28, x1: slot.start, w1: slot.width, y1: Self.landing, tail: Self.floor - Self.landing,
                color: isPaid ? color(bill) : color(bill).opacity(Self.paleness), title: bills.count < 7 ? bill.name : "", labelY: 140,
                flows: isPaid, isPale: !isPaid,
                accessibilityLabel: "\(bill.name), \(bill.amount.currencyWhole), \(isPaid ? "paid" : bill.due.map { "due \($0.formatted(.dateTime.month(.wide).day()))" } ?? "")",
                fitsTitle: true,
                caption: slot.width >= 13 ? bill.due.map { .init(text: $0.formatted(.dateTime.day()), y: 170, isStrong: !isPaid) } : nil
            )
        }
        // Today falls between what's behind you and what's ahead.
        let today = Calendar.current.startOfDay(for: now)
        let ahead = bills.firstIndex { ($0.due ?? .distantPast) >= today && $0.status != .paid } ?? 0
        let marker = ahead > 0 ? StreamScene.Marker(x: landings[ahead].start - gap / 2, top: 106, bottom: Self.floor, label: "Today") : nil
        return StreamScene(
            source: StreamSource(x: 24, width: width, y: 0, title: filter == .transfers ? "Moves this month" : "Leaves this month", value: total.currencyWhole),
            ribbons: ribbons, height: Self.height, marker: marker
        )
    }
}
