import Foundation

/// One budget month as streams: income pours in at the top and splits into bills, spending, and saving.
/// Every total on the Streams screens comes from here, so the pages can't disagree.
struct StreamPlan {
    enum Status: Equatable {
        /// Matched to a real charge this month, or ticked off by hand.
        case paid
        /// Still to come, on this day.
        case due(Date)
        /// Its day has passed but no matching charge has shown up.
        case expected(Date)
        /// Not something with a due date (spending groups, goals).
        case open
    }

    struct Stream: Identifiable, Equatable {
        var id: String
        var name: String
        var systemImage: String
        var colorName: String
        /// What this month's plan sets aside.
        var planned: Double
        /// What has actually moved so far.
        var actual: Double
        var status: Status = .open
        /// Budgy found this on its own and you haven't confirmed it.
        var needsReview = false
        /// The bill, group, or goal this stream stands for.
        var sourceID: UUID?
        /// For bills: the day still to be paid, or the last one that was.
        var due: Date?
        /// You ticked this off yourself; no bank charge has matched it.
        var isMarkedPaid = false

        /// How wide the stream is: the plan, or what really went out if that's more.
        var amount: Double { max(planned, actual, 0) }
        var left: Double { planned - actual }
        var isOver: Bool { actual > planned + 0.005 }
    }

    var period: PayPeriod
    var income: Double
    var bills: [Stream]
    var spending: [Stream]
    var saving: [Stream]
    /// How much of the month has gone by, 0 to 1. The "even pace" line.
    var pace: Double
    /// Everything that went out this month, bills included, and what came back from refunds.
    var out = 0.0
    var back = 0.0

    /// What the month has really cost. Today and Transactions both say this number.
    var spentWithBills: Double { out - back }

    var billsTotal: Double { Self.total(bills) }
    var spendingTotal: Double { Self.total(spending) }
    var savingTotal: Double { Self.total(saving) }
    var spent: Double { spending.reduce(0) { $0 + $1.actual } }
    /// Groups, biggest first. Today and Budget list them in this order, so going from one to the other never shuffles them.
    var spendingBySize: [Stream] { spending.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) } }
    /// What groups spent past their own budgets. Room left in other groups doesn't cancel it out, just as in `committed`.
    var pastBudgets: Double { spending.reduce(0) { $0 + max($1.actual - $1.planned, 0) } }

    /// Everything the month's income has to cover.
    var committed: Double { billsTotal + spendingTotal + savingTotal }
    /// Income with no job yet.
    var unplanned: Double { max(income - committed, 0) }
    /// How far the plan (or the spending) runs past income. More than zero means the streams don't fit.
    var overBy: Double { max(committed - income, 0) }

    private static func total(_ streams: [Stream]) -> Double { streams.reduce(0) { $0 + $1.amount } }
}

extension FinanceEngine {
    func streamPlan(offset: Int = 0) -> StreamPlan {
        let period = budgetMonth(offset: offset)
        let inPeriod = includedTransactions.filter { period.contains($0.date) }
        let unlinked = inPeriod.filter { $0.recurringItem == nil }
        let itemized = recurring.compactMap { recurringStream(for: $0, in: period, transactions: inPeriod) }

        func spent(in category: Category) -> Double {
            unlinked.filter { $0.category?.id == category.id }.reduce(0) { $0 + $1.spendingAmount }
        }

        var bills = itemized.filter { $0.kind != .payYourselfFirst }.map(\.stream)
        var spending: [StreamPlan.Stream] = []
        for category in categories.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let actual = spent(in: category)
            var stream = StreamPlan.Stream(
                id: "group-\(category.id)", name: category.name, systemImage: category.systemImage,
                colorName: category.colorName, planned: category.monthlyBudget, actual: actual, sourceID: category.id
            )
            if let kind = Self.recurringKind(forRole: category.systemRole) {
                // Bills Budgy only knows by their group (no repeating charge found) still belong with
                // the bills. The group's budget covers its itemized bills too, so count only the rest.
                let listed = itemized.filter { $0.kind == kind }.reduce(0) { $0 + $1.stream.amount }
                stream.name = kind == .bill ? "Other bills" : "Other subscriptions"
                stream.planned = max(category.monthlyBudget - listed, actual, 0)
                if stream.amount > 0 { bills.append(stream) }
            } else if stream.planned > 0 || actual != 0 {
                spending.append(stream)
            }
        }
        let unsorted = unlinked.filter { $0.category == nil }.reduce(0) { $0 + $1.spendingAmount }
        if unsorted != 0 {
            spending.append(.init(id: "unsorted", name: "To sort", systemImage: "questionmark", colorName: "gray", planned: 0, actual: unsorted))
        }

        let today = calendar.startOfDay(for: now)
        let elapsed = calendar.dateComponents([.day], from: period.start, to: today).day ?? 0
        return StreamPlan(
            period: period,
            income: monthlyIncome,
            bills: bills.sorted { $0.amount > $1.amount },
            spending: spending,
            saving: savingStreams(transfers: itemized.filter { $0.kind == .payYourselfFirst }.map(\.stream)),
            // Today counts as gone by: its spending is already in the totals.
            pace: min(max(Double(elapsed + 1) / Double(period.dayCount), 0), 1),
            out: inPeriod.reduce(0) { $0 + max($1.countedAmount, 0) },
            back: inPeriod.reduce(0) { $0 - min($1.countedAmount, 0) }
        )
    }

    private static func recurringKind(forRole role: String) -> RecurringKind? {
        switch role {
        case CategoryRole.bills: .bill
        case CategoryRole.subscriptions: .subscription
        default: nil
        }
    }

    private func recurringStream(for item: RecurringItem, in period: PayPeriod, transactions: [Transaction]) -> (kind: RecurringKind, stream: StreamPlan.Stream)? {
        guard item.isActive else { return nil }
        let paid = transactions.filter { $0.recurringItem?.id == item.id }
        let paidTotal = paid.reduce(0) { $0 + abs($1.amount) }
        var dates = item.dueDates(from: period.start, to: period.end, includingUnreviewed: true, calendar: calendar)
        // Per-paycheck transfers follow your paychecks: a bonus third paycheck covers its own transfer.
        if item.kind == .payYourselfFirst, item.frequency == (schedule?.frequency ?? .biweekly) {
            dates = Array(dates.prefix(paychecksPerMonth))
        }
        guard !dates.isEmpty || !paid.isEmpty else { return nil }

        // A bill paid somewhere Budgy can't see is ticked off by hand, which only moves its last paid day.
        let marked = item.lastChargedDate.map { last in last >= period.start ? dates.count { $0 <= last } : 0 } ?? 0
        let covered = max(paid.count, marked)
        let actual = paidTotal + Double(covered - paid.count) * item.amount
        let remaining = max(dates.count - covered, 0)
        let unpaid = dates.suffix(remaining)
        let today = calendar.startOfDay(for: now)
        let status: StreamPlan.Status = if let next = unpaid.first {
            next >= today ? .due(next) : .expected(next)
        } else { .paid }
        return (item.kind, StreamPlan.Stream(
            id: "recurring-\(item.id)", name: item.name, systemImage: item.systemImage,
            colorName: item.kind == .payYourselfFirst ? "green" : "orange",
            planned: actual + Double(remaining) * item.amount, actual: actual,
            status: status, needsReview: item.needsReview, sourceID: item.id,
            due: unpaid.first ?? dates.last, isMarkedPaid: covered > paid.count
        ))
    }

    /// Goals and transfers, plus whatever's left of your savings rate that no goal has claimed.
    /// Like Safe to Spend, goals count toward the savings rate rather than on top of it.
    private func savingStreams(transfers: [StreamPlan.Stream]) -> [StreamPlan.Stream] {
        let goalStreams = goals
            .filter { !$0.isArchived && !$0.isComplete && $0.contributionPerPaycheck > 0 }
            .sorted { $0.sortOrder < $1.sortOrder }
            .map { goal in
                StreamPlan.Stream(
                    id: "goal-\(goal.id)", name: goal.name, systemImage: goal.systemImage, colorName: goal.colorName,
                    planned: goal.contributionPerPaycheck * Double(paychecksPerMonth),
                    actual: goal.isFunded(forPeriodStarting: currentPeriod.start) ? goal.contributionPerPaycheck : 0,
                    sourceID: goal.id
                )
            }
        let streams = transfers + goalStreams
        let claimed = streams.reduce(0) { $0 + $1.amount }
        let target = monthlyIncome * min(max(schedule?.savingsRate ?? 0, 0), 1)
        guard target - claimed >= 1 else { return streams }
        return streams + [.init(id: "saving-open", name: "Not assigned yet", systemImage: "tray.fill", colorName: "blue", planned: target - claimed, actual: 0)]
    }
}

extension RecurringItem {
    /// Ticks off one due date for a bill paid where Budgy can't see it: cash, or a bank that isn't connected.
    /// If the real charge turns up later it simply links to this bill, so nothing is counted twice.
    func markPaid(due: Date) {
        lastChargedDate = due
        rollForward(past: due)
    }

    func undoMarkPaid(due: Date, now: Date = .now, calendar: Calendar = .current) {
        lastChargedDate = (transactions ?? []).map(\.date).max()
        if due >= calendar.startOfDay(for: now) { nextDueDate = due }
    }
}
