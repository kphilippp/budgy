import Foundation

/// Something worth knowing that Budgy found in your own transactions, and where to see it.
struct Insight: Identifiable {
    enum Kind: Int {
        // In the order they matter.
        case chargedAfterCancel, chargedTwice, shortCheck, overUsual, priceUp, cardNearLimit, fees, renewing, habit, maybeEnded, underUsual
    }

    enum Target {
        case transaction(Transaction)
        case charges(String)
        case group(Category)
        case recurring(RecurringItem)
        case debt
    }

    var kind: Kind
    var id: String
    var title: String
    var detail: String
    var action: String
    var target: Target
    /// The dollars at stake, to rank two of the same kind.
    var weight: Double
}

/// One group's spending against the same number of days in earlier months.
struct GroupPace {
    var category: Category
    var soFar: Double
    /// By this day of the month, on average.
    var usual: Double
    var months: Int
    var difference: Double { soFar - usual }
}

extension FinanceEngine {
    private static let feeCategory = "BANK_FEES"

    private func ago(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now }
    private func short(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

    /// What needs a look in your last few months, most important first.
    func insights(limit: Int = 6) -> [Insight] {
        let found = subscriptionFindings() + chargedTwice() + [shortCheck(), cardNearLimit(), fees(), habit()].compactMap(\.self) + paceFindings()
        return Array(found.sorted { ($0.kind.rawValue, -$0.weight, $0.id) < ($1.kind.rawValue, -$1.weight, $1.id) }.prefix(limit))
    }

    // MARK: Groups

    /// Compares only the same days of each month, so the 10th is never held up against a whole month.
    func groupPaces() -> [GroupPace] {
        let current = budgetMonth()
        let elapsed = (calendar.dateComponents([.day], from: current.start, to: calendar.startOfDay(for: now)).day ?? 0) + 1
        let earliest = includedTransactions.map(\.date).min() ?? now
        let windows = (0...3).compactMap { back -> PayPeriod? in
            let month = budgetMonth(offset: -back)
            // Budgy has to have seen the whole stretch.
            guard back == 0 || month.start >= earliest else { return nil }
            let end = calendar.date(byAdding: .day, value: elapsed, to: month.start) ?? month.end
            return PayPeriod(start: month.start, end: min(end, month.end))
        }
        guard windows.count > 1 else { return [] }

        var totals = windows.map { _ in [UUID: Double]() }
        for transaction in includedTransactions where transaction.recurringItem == nil && transaction.spendingAmount != 0 {
            guard let group = transaction.category?.id, let index = windows.firstIndex(where: { $0.contains(transaction.date) }) else { continue }
            totals[index][group, default: 0] += transaction.spendingAmount
        }
        return categories.filter { $0.systemRole.isEmpty }.map { category in
            let earlier = totals.dropFirst().map { max($0[category.id] ?? 0, 0) }
            return GroupPace(category: category, soFar: max(totals[0][category.id] ?? 0, 0), usual: earlier.reduce(0, +) / Double(earlier.count), months: earlier.count)
        }
    }

    private func paceFindings() -> [Insight] {
        // The first few days of a month say nothing yet.
        guard now.timeIntervalSince(budgetMonth().start) / 86_400 >= 5 else { return [] }
        let paces = groupPaces().filter { $0.usual > 0 && abs($0.difference) >= max(40, $0.usual * 0.25) }
        func insight(_ pace: GroupPace) -> Insight {
            let isOver = pace.difference > 0
            let earlier = pace.months > 1 ? "By this point in a month you've usually spent \(pace.usual.currencyWhole)." : "By this point last month it was \(pace.usual.currencyWhole)."
            return Insight(
                kind: isOver ? .overUsual : .underUsual, id: "pace-\(pace.category.id)",
                title: "\(pace.category.name) is \(abs(pace.difference).currencyWhole) \(isOver ? "over" : "under") your usual",
                detail: "\(pace.soFar.currencyWhole) so far. \(earlier)", action: "See \(pace.category.name)", target: .group(pace.category), weight: abs(pace.difference)
            )
        }
        let over = paces.filter { $0.difference > 0 }.sorted { $0.difference > $1.difference }.prefix(2)
        let under = paces.filter { $0.difference < 0 }.sorted { $0.difference < $1.difference }.prefix(1)
        return (over + under).map(insight)
    }

    // MARK: Subscriptions

    private func subscriptionFindings() -> [Insight] {
        let review = subscriptionInsights
        var found = review.chargedAfterCancel.map { charge in
            Insight(kind: .chargedAfterCancel, id: "after-\(charge.id)", title: "\(charge.item.name) charged you after you cancelled",
                    detail: "\(charge.transaction.amount.currency) on \(short(charge.transaction.date)). Ask them for it back.",
                    action: "See the charge", target: .transaction(charge.transaction), weight: charge.transaction.amount)
        }
        found += activeSubscriptions.filter(\.hasPriceIncrease).compactMap { item in
            let yearly = (item.amount - item.previousAmount) * item.frequency.occurrencesPerYear
            guard yearly >= 6 else { return nil }
            return Insight(kind: .priceUp, id: "price-\(item.id)", title: "\(item.name) went up \((item.amount - item.previousAmount).currency)",
                           detail: "\(item.previousAmount.currency) to \(item.amount.currency), \(yearly.currencyWhole) more a year.",
                           action: "See \(item.name)", target: .recurring(item), weight: yearly)
        }
        found += review.renewingSoon.map { item in
            Insight(kind: .renewing, id: "renew-\(item.id)", title: "\(item.name) renews \(short(item.nextDueDate))",
                    detail: "\(item.amount.currency) \(item.frequency.plain). Cancel before then if you don't use it.",
                    action: "See \(item.name)", target: .recurring(item), weight: item.amount)
        }
        found += review.noRecentCharge.compactMap { item in
            guard let last = item.lastChargedDate else { return nil }
            return Insight(kind: .maybeEnded, id: "ended-\(item.id)", title: "\(item.name) hasn't charged you lately",
                           detail: "The last one was \(short(last)). If you cancelled, mark it as ended so Budgy stops holding \(item.amount.currency).",
                           action: "See \(item.name)", target: .recurring(item), weight: item.monthlyCost)
        }
        return found
    }

    // MARK: Charges

    /// The same place and the same amount within a day. Fares and coffee repeat honestly, so they don't count.
    private func chargedTwice() -> [Insight] {
        let recent = includedTransactions.filter {
            $0.kind == .expense && !$0.isPending && $0.amount >= 10 && $0.recurringItem == nil && $0.date >= ago(30)
                && !$0.plaidCategory.hasPrefix("TRANSPORTATION") && !$0.plaidCategory.contains("COFFEE")
        }
        return Dictionary(grouping: recent) { "\($0.displayName.merchantKey)|\($0.amount)" }.values.compactMap { group -> Insight? in
            let charges = group.sorted { $0.date < $1.date }
            guard let pair = zip(charges, charges.dropFirst()).first(where: { $1.date.timeIntervalSince($0.date) <= 86_400 * 1.1 }) else { return nil }
            let isSameDay = calendar.isDate(pair.0.date, inSameDayAs: pair.1.date)
            return Insight(kind: .chargedTwice, id: "twice-\(pair.1.id)", title: "Did \(pair.1.displayName) charge you twice?",
                           detail: "Two charges of \(pair.1.amount.currency) on \(short(pair.0.date))\(isSameDay ? "" : " and \(short(pair.1.date))"). If you only bought once, ask for one back.",
                           action: "See the charges", target: .charges(pair.1.displayName), weight: pair.1.amount)
        }
    }

    /// The place you go back to most.
    private func habit() -> Insight? {
        let recent = includedTransactions.filter { $0.kind == .expense && $0.amount > 0 && $0.recurringItem == nil && $0.date >= ago(30) }
        let places = Dictionary(grouping: recent) { $0.displayName.merchantKey }.filter { !$0.key.isEmpty && $0.value.count >= 5 }
        guard let visits = places.values.max(by: { $0.reduce(0) { $0 + $1.amount } < $1.reduce(0) { $0 + $1.amount } }), let first = visits.first else { return nil }
        let total = visits.reduce(0) { $0 + $1.amount }
        guard total >= 30 else { return nil }
        return Insight(kind: .habit, id: "habit-\(first.displayName.merchantKey)", title: "\(first.displayName), \(visits.count) times in 30 days",
                       detail: "\(total.currencyWhole) in all, about \((total / Double(visits.count)).currencyWhole) each time. At that pace it's \((total * 365 / 30).currencyWhole) a year.",
                       action: "See the charges", target: .charges(first.displayName), weight: total)
    }

    private func fees() -> Insight? {
        let charges = includedTransactions.filter {
            $0.date >= ago(90) && $0.amount > 0 && ($0.plaidCategory.hasPrefix(Self.feeCategory) || $0.name.localizedCaseInsensitiveContains("interest charge"))
        }
        let total = charges.reduce(0) { $0 + $1.amount }
        // A couple of dollars isn't worth your attention.
        guard total >= 10, let biggest = charges.max(by: { $0.amount < $1.amount }) else { return nil }
        let detail = charges.count == 1 ? "\(biggest.displayName) on \(short(biggest.date))." : "\(charges.count) charges in 90 days. The biggest was \(biggest.amount.currency), \(biggest.displayName) on \(short(biggest.date))."
        return Insight(kind: .fees, id: "fees", title: "\(total.currencyWhole) went to bank fees and interest", detail: detail,
                       action: "See the biggest", target: .transaction(biggest), weight: total)
    }

    // MARK: Pay and cards

    private func shortCheck() -> Insight? {
        guard let last = paychecks.first, last.date >= ago(14), paychecks.count >= 3 else { return nil }
        let short = basePaycheck + last.amount
        guard short >= max(25, basePaycheck * 0.05) else { return nil }
        return Insight(kind: .shortCheck, id: "short-\(last.id)", title: "Your last check was \(short.currencyWhole) short",
                       detail: "\((-last.amount).currencyWhole) landed \(self.short(last.date)), and your usual is \(basePaycheck.currencyWhole). Safe to Spend already counts the smaller one.",
                       action: "See the check", target: .transaction(last), weight: short)
    }

    private func cardNearLimit() -> Insight? {
        guard let card = credit.cardsOverTarget.first else { return nil }
        let when = card.nextStatementClosingDate(after: now).map { "before \(short($0))" } ?? "before the statement closes"
        return Insight(kind: .cardNearLimit, id: "card-\(card.id)", title: "\(card.name) is \(card.utilization.formatted(.percent.precision(.fractionLength(0)))) full",
                       detail: "Pay \(card.utilizationPaymentNeeded.currencyWhole) \(when) and it reports under 30%, which is easier on your credit score.",
                       action: "Plan a payoff", target: .debt, weight: card.utilizationPaymentNeeded)
    }
}
