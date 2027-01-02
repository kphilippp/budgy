import Foundation

/// Everyday spending (not bills) by group, one budget month at a time.
struct SpendingHistory {
    struct Group: Identifiable, Equatable {
        /// Nil gathers every group too small to show on its own.
        var categoryID: UUID?
        var name: String
        var colorName: String
        var id: String { categoryID?.uuidString ?? "else" }
    }

    struct Month: Identifiable, Equatable {
        var period: PayPeriod
        /// In the order of `groups`.
        var amounts: [Double]
        var isCurrent: Bool
        /// Budgy's history starts partway through it.
        var isPartial: Bool
        var id: Date { period.start }
        var total: Double { amounts.reduce(0, +) }
        /// Named for where most of the month falls: one that starts on the 22nd is mostly the next month.
        var middle: Date { period.start.addingTimeInterval(period.end.timeIntervalSince(period.start) / 2) }
    }

    var groups: [Group]
    /// Oldest first; the last one is the month you're in.
    var months: [Month]

    /// Whole months, the only fair ones to compare against.
    var complete: [Month] { months.filter { !$0.isCurrent && !$0.isPartial } }
    var usualTotal: Double? { complete.isEmpty ? nil : complete.reduce(0) { $0 + $1.total } / Double(complete.count) }
    func usual(_ index: Int) -> Double? { complete.isEmpty ? nil : complete.reduce(0) { $0 + $1.amounts[index] } / Double(complete.count) }
}

extension FinanceEngine {
    func spendingHistory(months count: Int = 6, groupLimit: Int = 4) -> SpendingHistory {
        let periods = (0..<count).map { budgetMonth(offset: $0 - count + 1) }
        guard let first = periods.first?.start, let last = periods.last?.end else { return SpendingHistory(groups: [], months: []) }
        let billGroups = Set(categories.filter { !$0.systemRole.isEmpty }.map(\.id))
        let earliest = includedTransactions.map(\.date).min() ?? now

        // One pass: which month, which group, how much.
        var totals = periods.map { _ in [UUID?: Double]() }
        for transaction in includedTransactions where transaction.recurringItem == nil && transaction.date >= first && transaction.date < last {
            let amount = transaction.spendingAmount, group = transaction.category?.id
            if amount == 0 || group.map(billGroups.contains) == true { continue }
            guard let index = periods.firstIndex(where: { $0.contains(transaction.date) }) else { continue }
            totals[index][group, default: 0] += amount
        }

        let overall = totals.reduce(into: [UUID?: Double]()) { sums, month in month.forEach { sums[$0.key, default: 0] += $0.value } }
        let named = categories.filter { (overall[$0.id] ?? 0) > 0 }.sorted { (overall[$0.id] ?? 0, $1.sortOrder) > (overall[$1.id] ?? 0, $0.sortOrder) }
        // One group too many still fits: a stream called "everything else" for a single group would only hide its name.
        let hasUnsorted = (overall[nil] ?? 0) > 0
        let shown = named.count == groupLimit + 1 && !hasUnsorted ? named : Array(named.prefix(groupLimit))
        var groups = shown.map { SpendingHistory.Group(categoryID: $0.id, name: $0.name, colorName: $0.colorName) }
        let shownIDs = Set(shown.map(\.id))
        let hasRest = named.count > shown.count || hasUnsorted
        if hasRest { groups.append(.init(name: named.count == shown.count ? "To sort" : "Everything else", colorName: "gray")) }

        let slack = calendar.date(byAdding: .day, value: -3, to: earliest) ?? earliest
        let result = zip(periods, totals).compactMap { period, sums -> SpendingHistory.Month? in
            guard period.end > earliest else { return nil }
            var amounts = shown.map { max(sums[$0.id] ?? 0, 0) }
            if hasRest { amounts.append(max(sums.filter { key, _ in key.map { !shownIDs.contains($0) } ?? true }.reduce(0) { $0 + $1.value }, 0)) }
            return .init(period: period, amounts: amounts, isCurrent: period.contains(now), isPartial: period.start < slack)
        }
        return SpendingHistory(groups: groups, months: result)
    }

    /// What one group cost in each of the last few budget months, oldest first.
    func monthlySpending(in category: Category, months count: Int = 6) -> [(period: PayPeriod, amount: Double)] {
        let earliest = includedTransactions.map(\.date).min() ?? now
        let own = (category.transactions ?? []).filter { $0.account?.isHidden != true }
        return (0..<count).map { budgetMonth(offset: $0 - count + 1) }.filter { $0.end > earliest }.map { period in
            (period, max(own.filter { period.contains($0.date) }.reduce(0) { $0 + $1.spendingAmount }, 0))
        }
    }
}
