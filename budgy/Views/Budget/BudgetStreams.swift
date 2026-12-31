import SwiftUI

/// What Budget says about its groups.
enum BudgetStreams {
    static let unsortedID = "unsorted"

    /// Ahead of or behind spending the same amount every day.
    static func paceText(_ group: StreamPlan.Stream, pace: Double) -> String {
        guard group.planned > 0 else { return "No budget" }
        if group.isOver { return "\((-group.left).currencyWhole) over" }
        let ahead = group.planned * pace - group.actual
        if abs(ahead) < 1 { return "On pace" }
        return ahead > 0 ? "\(ahead.currencyWhole) under pace" : "\((-ahead).currencyWhole) over pace"
    }
}

extension BudgetRiver {
    /// One month's spending groups, biggest first, with each purchase on its day.
    init(plan: StreamPlan, purchases: [Transaction], offset: Int, calendar: Calendar = .current) {
        let count = plan.period.dayCount, start = calendar.startOfDay(for: plan.period.start)
        var days: [UUID?: [Double]] = [:]
        for purchase in purchases {
            let day = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: purchase.date)).day ?? 0
            guard (0..<count).contains(day) else { continue }
            days[purchase.category?.id, default: Array(repeating: 0, count: count)][day] += purchase.spendingAmount
        }
        self.init(
            id: "\(offset)", start: start, dayCount: count,
            elapsed: offset < 0 ? count : offset > 0 ? 0 : min(max(Int((plan.pace * Double(count)).rounded()), 0), count),
            groups: plan.spending.sorted { $0.amount > $1.amount }.map { group in
                Group(id: group.id, color: .stream(named: group.colorName), budget: group.planned, days: days[group.sourceID] ?? Array(repeating: 0, count: count))
            }
        )
    }
}
