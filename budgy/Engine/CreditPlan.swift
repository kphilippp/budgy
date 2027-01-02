import Foundation

/// What to pay on one card, and when, so the balance its bank reports is easy on your credit score.
/// See .claude/skills/budgy-finance/SKILL.md for the reasoning behind every threshold here.
struct CardPlan: Identifiable {
    /// Under 30% is the must-do. A point under it leaves room for rounding.
    static let target = 0.29
    /// Under 10% is where the best scores are.
    static let stretch = 0.09
    /// Payments take a few days to show up on the card.
    static let daysEarly = 3

    var card: Account
    /// What's owed, less any payment already on its way.
    var owed: Double
    /// Spending to expect on this card before the statement closes.
    var likely = 0.0
    var closes: Date?
    var payBy: Date?
    var due: Date?
    /// What's left of the last statement, if the bank says what it was.
    var statementLeft: Double?
    /// To report 29%. Zero when it's already on track.
    var amount = 0.0
    /// How much of `amount` is there after bills, savings and the cushion.
    var canPay = 0.0
    /// To report 9%, if there's enough for it.
    var stretchAmount: Double?

    var id: UUID { card.id }
    var limit: Double { card.creditLimit }
    /// Used right now, 0 to 1.
    var used: Double { limit > 0 ? max(owed, 0) / limit : 0 }
    /// What the bank will report if nothing is paid early.
    var reports: Double { reports(paying: 0) }
    func reports(paying payment: Double) -> Double { limit > 0 ? max(owed + likely - payment, 0) / limit : 0 }
    var needsPayment: Bool { amount >= 1 }
    /// To pay by the due date so there's no interest.
    var dueAmount: Double { max(statementLeft ?? owed, 0) }

    // MARK: Words

    static func percent(_ ratio: Double) -> String { ratio.formatted(.percent.precision(.fractionLength(0))) }
    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

    var headline: String {
        if limit <= 0 { return "Add this card's limit" }
        guard needsPayment else { return "No early payment needed" }
        guard canPay >= 1 else { return "Nothing to spare for this yet" }
        return "Pay \(canPay.currencyWhole)" + (payBy.map { " by \(Self.day($0))" } ?? " before the statement closes")
    }

    var detail: String {
        if limit <= 0 { return "Then Budgy can tell you what to pay, and when." }
        guard needsPayment else {
            return closes.map { "It's on track to report \(Self.percent(reports)) when the statement closes \(Self.day($0))." }
                ?? "It's at \(Self.percent(used)). Add the day the statement closes to keep it that way."
        }
        let when = closes.map { "Your statement closes \(Self.day($0))" }
        if canPay < 1 {
            return [when, "it's heading for \(Self.percent(reports))"].compactMap(\.self).joined(separator: ", and ").capitalizedFirst + ". Bills and your cushion come first."
        }
        var text = [when, "this gets you to \(Self.percent(reports(paying: canPay)))"].compactMap(\.self).joined(separator: ", and ").capitalizedFirst + "."
        if canPay < amount - 0.5 { text += " \(amount.currencyWhole) would get you to \(Self.percent(reports(paying: amount))), but bills and your cushion come first." }
        if likely >= 1 { text += " Counts about \(likely.currencyWhole) you'll likely spend by then." }
        return text
    }

    var stretchText: String? {
        stretchAmount.map { "Optional: \($0.currencyWhole) gets you to \(Self.percent(reports(paying: $0))). The best scores are usually under 10%." }
    }
}

extension FinanceEngine {
    /// A plan for each card, the fullest first: each card counts on its own as well as the total.
    var cardPlans: [CardPlan] {
        let cards = includedAccounts.filter { $0.kind == .creditCard }
        guard !cards.isEmpty else { return [] }
        let payments = cardPayments
        var plans = cards.map { plan(for: $0, payments: payments) }.sorted { $0.reports > $1.reports }

        let safe = safeToSpend()
        var spare = max(safe.cash - safe.billReserve - safe.goalReserve - safe.checkingBuffer, 0)
        for index in plans.indices {
            plans[index].canPay = min(plans[index].amount, spare.rounded(.down))
            spare -= plans[index].canPay
        }
        for index in plans.indices where plans[index].limit > 0 && plans[index].reports >= 0.095 {
            let amount = min((plans[index].owed + plans[index].likely - plans[index].limit * CardPlan.stretch).rounded(.up), plans[index].owed)
            let extra = amount - plans[index].canPay
            guard extra >= 1, extra <= spare else { continue }
            plans[index].stretchAmount = amount
        }
        return plans
    }

    private func plan(for card: Account, payments: [CardPayment]) -> CardPlan {
        let today = calendar.startOfDay(for: now)
        let onTheWay = payments.filter { $0.card.id == card.id && $0.state == .leftChecking }.reduce(0) { $0 + $1.amount }
        var plan = CardPlan(card: card, owed: max(card.balance - onTheWay, 0))
        plan.closes = card.nextStatementClosingDate(after: now, calendar: calendar)
        plan.due = card.nextPaymentDueDate(after: now, calendar: calendar)
        if let closes = plan.closes {
            plan.payBy = max(calendar.date(byAdding: .day, value: -CardPlan.daysEarly, to: closes) ?? closes, today)
            plan.likely = dailySpending(on: card) * Double(calendar.dateComponents([.day], from: today, to: closes).day ?? 0)
            if card.statementBalance > 0, let opened = calendar.date(byAdding: .month, value: -1, to: closes) {
                let paid = (card.transactions ?? []).filter { $0.kind == .creditCardPayment && $0.amount < 0 && $0.date > opened }.reduce(0) { $0 - $1.amount }
                plan.statementLeft = min(max(card.statementBalance - paid - onTheWay, 0), plan.owed)
            }
        }
        // 29.5% would read as 30%, so it counts as over.
        if plan.limit > 0, plan.reports >= 0.295 {
            plan.amount = min((plan.owed + plan.likely - plan.limit * CardPlan.target).rounded(.up), plan.owed)
        }
        return plan
    }

    /// Usual spending on a card each day over the last two months. Zero until there's two weeks to go on.
    private func dailySpending(on card: Account) -> Double {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -60, to: today) else { return 0 }
        let recent = (card.transactions ?? []).filter { $0.date >= start && $0.date <= now }
        guard let first = recent.map(\.date).min(), let days = calendar.dateComponents([.day], from: first, to: today).day, days >= 14 else { return 0 }
        return max(recent.reduce(0) { $0 + $1.spendingAmount }, 0) / Double(days)
    }
}
