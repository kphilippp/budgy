import Foundation

/// How a paycheck could be split across your goals.
struct PaycheckPlan {
    struct Share: Equatable {
        var goalName: String
        var amountPerPaycheck: Int
        var reason: String
    }
    var summary: String
    var allocations: [Share]
}

/// A short answer and the numbers behind it. Every figure is worked out here, never written by a model.
struct MoneyAnswer {
    var headline: String
    var text = ""
    var topic: AdvisorTopic?
    var plan: PaycheckPlan?

    init(_ headline: String, _ text: String = "", _ topic: AdvisorTopic? = nil, plan: PaycheckPlan? = nil) {
        self.headline = headline
        self.text = text
        self.topic = topic
        self.plan = plan
    }

    init(to question: MoneyQuestion, _ finance: FinanceContext) {
        self = switch question {
        case .afford(let amount): Self.afford(amount, finance)
        case .spending(let group?, let period): Self.group(group, period, finance)
        case .spending(nil, let period): Self.spending(period ?? "last90Days", finance)
        case .subscriptions: Self.subscriptions(finance)
        case .bills: Self.bills(finance)
        case .goals: Self.goals(finance)
        case .plan: Self.plan(finance)
        case .payoff(let added): Self.payoff(added, finance)
        case .credit: Self.credit(finance)
        case .retirement: Self.retirement(finance)
        case .overview: Self.overview(finance)
        }
    }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
    private static func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }

    // MARK: Spending money

    private static func afford(_ amount: Double, _ finance: FinanceContext) -> MoneyAnswer {
        let safe = finance.safeToSpendUntilPayday, left = safe - amount, payday = day(finance.nextPayday)
        if left >= 0 {
            return .init("Yes. You'd still have \(left.currencyWhole).",
                         "\(safe.currencyWhole) is safe to spend until \(payday), after bills, cards, savings and your cushion.", .afford(amount: amount))
        }
        let now = safe > 0 ? "Only \(safe.currencyWhole) is safe to spend until \(payday), after bills, cards, savings and your cushion."
            : "Your bills, cards and savings already use what's in checking until \(payday)."
        let later = finance.safeToSpendAfterPayday - amount
        let next = finance.basePaycheck <= 0 ? "" : later >= 0
            ? " Wait for that paycheck and you'd have \(later.currencyWhole) to spare."
            : " The next paycheck won't cover it either, so save toward it as a goal."
        return .init(safe > 0 ? "Not yet. You'd be \((-left).currencyWhole) short." : "Not right now.", now + next, .afford(amount: amount))
    }

    private static func overview(_ finance: FinanceContext) -> MoneyAnswer {
        let safe = finance.safeToSpendUntilPayday, payday = day(finance.nextPayday)
        return safe >= 0
            ? .init("You can spend \(safe.currencyWhole) until \(payday).", "\(finance.perDay < safe ? "That's \(finance.perDay.currencyWhole) a day" : "Payday is tomorrow. That's what's left"), after bills, cards, savings and your cushion.", .month)
            : .init("You're \((-safe).currencyWhole) short until \(payday).", "Your cards, savings, cushion, and the bills due before payday add up to more than you have in checking.", .month)
    }

    private static func spending(_ period: String, _ finance: FinanceContext) -> MoneyAnswer {
        let names = ["thisPaycheck": "since payday", "lastPaycheck": "over your last paycheck", "thisMonth": "this month", "lastMonth": "last month", "last90Days": "in the last 90 days"]
        let when = names[period] ?? "", rows = (finance.spendingByPeriod[period] ?? []).filter { $0.amount > 0 }
        guard let top = rows.first else { return .init("I don't see any spending \(when).") }
        let total = rows.reduce(0) { $0 + $1.amount }
        let rest = rows.dropFirst().prefix(2).map { "\($0.category) at \($0.amount.currencyWhole)" }.joined(separator: " and ")
        return .init("\(top.category) took the most, \(top.amount.currencyWhole).",
                     "That's \(percent(top.amount / total)) of the \(total.currencyWhole) you spent \(when)." + (rest.isEmpty ? "" : " Next came \(rest)."), .spending(period))
    }

    private static func group(_ name: String, _ period: String?, _ finance: FinanceContext) -> MoneyAnswer {
        if let period, period != "thisMonth" {
            let spent = finance.spendingByPeriod[period]?.first { $0.category == name }?.amount ?? 0
            let when = period == "lastMonth" ? "last month" : period == "lastPaycheck" ? "over your last paycheck" : "since payday"
            return .init("You spent \(max(spent, 0).currencyWhole) on \(name) \(when).", "", .spending(period))
        }
        guard let group = finance.groups.first(where: { $0.name == name }) else { return spending(period ?? "last90Days", finance) }
        var parts: [String] = []
        if let usual = group.usual, usual >= 1 {
            let difference = group.spent - usual
            parts.append(abs(difference) < max(10, usual * 0.1) ? "That's about your usual by now."
                : "By this point in a month it's usually \(usual.currencyWhole), so you're \(abs(difference).currencyWhole) \(difference > 0 ? "over" : "under").")
        }
        if group.budget > 0 {
            let left = group.budget - group.spent
            parts.append(left >= 0 ? "\(left.currencyWhole) of its \(group.budget.currencyWhole) budget is left." : "It's \((-left).currencyWhole) past its \(group.budget.currencyWhole) budget.")
        }
        return .init("\(max(group.spent, 0).currencyWhole) on \(name) so far this month.", parts.joined(separator: " "), .spending("thisMonth"))
    }

    // MARK: Bills

    private static func subscriptions(_ finance: FinanceContext) -> MoneyAnswer {
        let all = finance.recurring.filter { $0.kind == .subscription }.sorted { $0.monthly > $1.monthly }
        guard let top = all.first else { return .init("I haven't found any subscriptions.", "They show up here once a charge has repeated a few times.") }
        let total = all.reduce(0) { $0 + $1.monthly }
        var text = all.count == 1 ? "It's your only subscription, \((total * 12).currencyWhole) a year."
            : "Your \(all.count) subscriptions come to \(total.currencyWhole) a month, or \((total * 12).currencyWhole) a year."
        if let raised = all.first(where: { $0.priceIncreasedFrom != nil }), let old = raised.priceIncreasedFrom {
            text += " \(raised.name) went up from \(old.currency) to \(raised.amount.currency)."
        }
        return .init("\(top.name) costs the most, \(top.monthly.currency) a month.", text, .bills)
    }

    private static func bills(_ finance: FinanceContext) -> MoneyAnswer {
        let bills = finance.recurring.filter { $0.kind != .payYourselfFirst && $0.nextDate >= finance.today }.sorted { $0.nextDate < $1.nextDate }
        guard let next = bills.first else { return .init("I don't know about any bills yet.", "Add the ones you pay on Today, and Budgy holds the money back.") }
        let due = bills.filter { $0.nextDate < finance.nextPayday }
        let text = due.isEmpty ? "Nothing is due before payday on \(day(finance.nextPayday))."
            : "\(due.count) \(due.count == 1 ? "charge is" : "charges are") due before payday on \(day(finance.nextPayday)), \(due.reduce(0) { $0 + $1.amount }.currencyWhole) in all."
        return .init("\(next.name) is next, \(next.amount.currency) on \(day(next.nextDate)).", text, .bills)
    }

    // MARK: Saving

    private static func goals(_ finance: FinanceContext) -> MoneyAnswer {
        let cushion = finance.emergencyFundMonths >= 0.1 ? "Your savings would cover about \(finance.emergencyFundMonths.formatted(.number.precision(.fractionLength(1)))) months of spending." : ""
        guard !finance.goals.isEmpty else { return .init("You don't have any goals yet.", [cushion, "Add one on Goals and part of each paycheck goes to it."].filter { !$0.isEmpty }.joined(separator: " ")) }
        let saved = finance.goals.reduce(0) { $0 + $1.saved }, target = finance.goals.reduce(0) { $0 + $1.target }
        let behind = finance.goals.first { ($0.neededPerPaycheck ?? 0) > $0.perPaycheck + 1 }
        let text = behind.map { "\($0.name) needs \(($0.neededPerPaycheck ?? 0).currencyWhole) from each paycheck to make its date. It gets \($0.perPaycheck.currencyWhole) now." }
            ?? "\(finance.goals.reduce(0) { $0 + $1.perPaycheck }.currencyWhole) from each paycheck goes toward them."
        return .init("You've saved \(saved.currencyWhole) of \(target.currencyWhole).", [text, cushion].filter { !$0.isEmpty }.joined(separator: " "), .goals)
    }

    /// Goals with a date get what they need first, soonest first. Whatever's left is shared by the rest.
    private static func plan(_ finance: FinanceContext) -> MoneyAnswer {
        let open = finance.goals.filter { $0.target - $0.saved > 0.5 }
        guard !open.isEmpty else { return .init("Add a goal first.", "Then I can plan your paycheck around it.") }
        let current = open.reduce(0) { $0 + $1.perPaycheck }
        let budget = max(current, finance.basePaycheck * finance.savingsRate).rounded(.down)
        guard budget >= 1 else { return .init("There's nothing set aside for goals yet.", "Choose how much of each paycheck to keep in Settings, and I'll split it.") }

        var left = budget
        var shares: [PaycheckPlan.Share] = []
        var isShort = false
        for goal in open.filter({ $0.deadline != nil }).sorted(by: { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }) {
            let needed = min((goal.neededPerPaycheck ?? 0).rounded(.up), goal.target - goal.saved)
            let share = min(needed, left).rounded(.up)
            if share < needed { isShort = true }
            left = max(left - share, 0)
            shares.append(.init(goalName: goal.name, amountPerPaycheck: Int(share), reason: "\(share < needed ? "Needs \(needed.currencyWhole) for" : "On time for") \(day(goal.deadline ?? .now))"))
        }
        let undated = open.filter { $0.deadline == nil }
        for (index, goal) in undated.enumerated() {
            let share = min((left / Double(undated.count - index)).rounded(.down), (goal.target - goal.saved).rounded(.up))
            left -= share
            let checks = share >= 1 ? Int(((goal.target - goal.saved) / share).rounded(.up)) : 0
            shares.append(.init(goalName: goal.name, amountPerPaycheck: Int(share), reason: share < 1 ? "Waits for the goals with dates" : "Done in \(checks) \(checks == 1 ? "paycheck" : "paychecks")"))
        }
        let total = shares.reduce(0) { $0 + $1.amountPerPaycheck }
        let summary = "\(Double(total).currencyWhole) from each \(finance.basePaycheck.currencyWhole) paycheck." + (isShort ? " That isn't enough for every date, so the soonest comes first." : shares.count > 1 && undated.count < open.count ? " Goals with a date come first." : "")
        return .init("Here's where I'd send it.", summary, plan: .init(summary: summary, allocations: shares))
    }

    private static func retirement(_ finance: FinanceContext) -> MoneyAnswer {
        let room = max(finance.rothLimit - finance.rothYTD, 0)
        return .init(room > 0 ? "You have \(room.currencyWhole) of Roth room left." : "You've filled your Roth for the year.",
                     "I count \(finance.rothYTD.currencyWhole) put in this year, against a \(finance.rothLimit.currencyWhole) limit. If your job matches 401(k) money, get that first.", .retirement)
    }

    // MARK: Cards

    private static func payoff(_ added: Double, _ finance: FinanceContext) -> MoneyAnswer {
        guard !finance.debts.isEmpty else { return .init("You don't owe anything on cards.") }
        let now = DebtPayoff(cards: finance.debts, extra: finance.debtExtra, order: .highestRate)
        let more = DebtPayoff(cards: finance.debts, extra: finance.debtExtra + added, order: .highestRate)
        func month(_ plan: DebtPayoff) -> String? { DebtPayoff.date(after: plan.months)?.formatted(.dateTime.month(.wide).year()) }
        let first = finance.debts.max { $0.rate < $1.rate }?.name ?? ""
        let order = finance.debts.count > 1 ? " Put the extra on \(first) first, it has the highest rate." : ""
        let guess = finance.debts.contains(where: \.isEstimated) ? " Some rates are typical ones. Add yours for exact dates." : ""
        guard let sooner = month(more) else { return .init("That wouldn't pay them off yet.", "Even \(more.monthly.currencyWhole) a month doesn't cover the interest." + guess, .payoff(added: added)) }
        let headline = month(now).map { $0 == sooner ? "You'd be done in \(sooner) either way." : "\(added.currencyWhole) more a month finishes by \(sooner)." } ?? "\(more.monthly.currencyWhole) a month finishes by \(sooner)."
        let saved = now.finishes ? now.interest - more.interest : 0
        let compare = month(now).map { "At \(now.monthly.currencyWhole) a month it's \($0)." + (saved >= 1 ? " The extra saves \(saved.currencyWhole) in interest." : "") } ?? "At \(now.monthly.currencyWhole) a month they never get paid off."
        return .init(headline, compare + order + guess, .payoff(added: added))
    }

    private static func credit(_ finance: FinanceContext) -> MoneyAnswer {
        guard let used = finance.overallUtilization else {
            return finance.cardsMissingLimit > 0 ? .init("I need your card's limit first.", "Add it on Accounts, and I can show how much of your credit you're using.") : .init("I don't see any credit cards.")
        }
        let text = finance.cards.first { $0.payBeforeStatement > 0 }.map { card in
            "Pay \(card.payBeforeStatement.currencyWhole) on \(card.name) \(card.statementDate.map { "before \(day($0))" } ?? "before its statement closes") so it reports under 30%."
        } ?? "Every card is under 30%, which is where you want them. Under 10% is even better."
        return .init("You're using \(percent(used)) of your credit.", text, .credit)
    }
}
