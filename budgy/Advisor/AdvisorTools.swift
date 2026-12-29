import Foundation
import FoundationModels
import Synchronization

/// An immutable, precomputed picture of your finances that the Advisor's tools read from.
/// Built on the main actor from `FinanceEngine`, then handed to tools that may run anywhere.
nonisolated struct FinanceContext: Sendable {
    struct AccountInfo: Sendable { var name: String; var kind: String; var balance: Double }
    struct GoalInfo: Sendable { var name: String; var saved: Double; var target: Double; var perPaycheck: Double; var deadline: Date?; var neededPerPaycheck: Double? }
    struct RecurringInfo: Sendable { var name: String; var kind: String; var amount: Double; var frequency: String; var nextDate: Date; var priceIncreasedFrom: Double? }
    struct SpendingInfo: Sendable { var category: String; var amount: Double }
    struct BudgetInfo: Sendable { var category: String; var budget: Double; var spent: Double }

    var today: Date
    /// What's left to spend this budget month (card payoff day to card payoff day).
    var safeToSpendUntilPayday: Double
    var nextPayday: Date
    var budgetMonthEnd: Date
    var perDay: Double
    var monthlyIncome: Double
    var basePaycheck: Double
    var payFrequency: String
    var netWorth: Double
    var checking: Double
    var creditCardOwed: Double
    var accounts: [AccountInfo]
    var goals: [GoalInfo]
    var recurring: [RecurringInfo]
    var spendingByPeriod: [String: [SpendingInfo]]
    var budgetThisPaycheck: [BudgetInfo]
    /// Safe to Spend if you were to stop at each of the next 90 days (index = days from today).
    var safeToSpendByDay: [Double]
    var rothYTD: Double
    var rothProjected: Double
    var rothLimit: Double
    var monthlySubscriptions: Double

    struct CardInfo: Sendable { var name: String; var balance: Double; var limit: Double; var payBeforeStatement: Double; var statementDate: Date?; var dueDate: Date? }
    var cards: [CardInfo]
    var cardsMissingLimit: Int
    var overallUtilization: Double?
    var paydownToTenPercent: Double
    var interestPaid90Days: Double
    var lateFees12Months: Double
    var emergencyFundAmount: Double
    var emergencyFundMonths: Double
    var monthlySpending: Double
    var savingsRate: Double
    var nextStepTitle: String
    var nextStepDetail: String

    struct Part: Sendable, Equatable { var name: String; var amount: Double; var colorName: String }
    /// The month's streams, for the picture beside an answer.
    var planBills: [Part]
    var planTotals: (bills: Double, spending: Double, saving: Double)
    var groupColors: [String: String]
    var debts: [DebtPayoff.Card]
    var debtExtra: Double

    func dateString(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    func money(_ value: Double) -> String { value.formatted(.currency(code: "USD")) }

    /// A short summary included directly in the instructions so the model always has the basics.
    var briefing: String {
        """
        Today is \(dateString(today)). Budgets run monthly from the day the credit card is paid off. \
        Safe to Spend for the rest of this budget month (until \(dateString(budgetMonthEnd))): \(money(safeToSpendUntilPayday)), about \(money(perDay)) per day. \
        Monthly income: \(money(monthlyIncome)) (base paycheck \(money(basePaycheck)) \(payFrequency)). Next payday: \(dateString(nextPayday)). \
        Checking: \(money(checking)). Credit card owed: \(money(creditCardOwed)). \
        Net worth: \(money(netWorth)). Subscriptions: \(money(monthlySubscriptions))/month.
        """
    }
}

extension FinanceEngine {
    func advisorContext(rothLimit: Double) -> FinanceContext {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        let thisMonth = budgetMonthBreakdown()
        let monthly = monthlySpend()
        let periods: [(String, Date, Date)] = [
            ("thisPaycheck", currentPeriod.start, day(1)),
            ("lastPaycheck", payCycle.period(offset: -1, from: now).start, currentPeriod.start),
            ("thisMonth", PayPeriod.month(containing: now).start, day(1)),
            ("lastMonth", PayPeriod.month(containing: now, offset: -1).start, PayPeriod.month(containing: now).start),
            ("last90Days", day(-90), day(1))
        ]
        var spending: [String: [FinanceContext.SpendingInfo]] = [:]
        for (key, start, end) in periods {
            spending[key] = self.spending(from: start, to: end).map { .init(category: $0.category, amount: $0.amount) }
        }

        let credit = self.credit
        let fund = emergencyFund
        let step = nextMoneyStep(rothLimit: rothLimit)
        let plan = streamPlan()
        let terms = DebtTerms.saved()

        return FinanceContext(
            today: today,
            safeToSpendUntilPayday: monthly.left,
            nextPayday: nextPayday,
            budgetMonthEnd: monthly.period.end,
            perDay: monthly.perDay,
            monthlyIncome: monthlyIncome,
            basePaycheck: basePaycheck,
            payFrequency: (schedule?.frequency ?? .biweekly).displayName.lowercased(),
            netWorth: netWorth,
            checking: spendableCash,
            creditCardOwed: creditCardOwed,
            accounts: accounts.filter { !$0.isHidden }.map { .init(name: $0.name, kind: $0.kind.displayName, balance: $0.balance) },
            goals: goals.filter { !$0.isArchived }.map {
                .init(name: $0.name, saved: $0.savedAmount, target: $0.targetAmount, perPaycheck: $0.contributionPerPaycheck,
                      deadline: $0.deadline, neededPerPaycheck: requiredPerPaycheck(for: $0))
            },
            recurring: recurring.filter { $0.isActive && (!$0.needsReview || $0.kind != .payYourselfFirst) }.map {
                // Found bills are held back from Safe to Spend, so the Advisor has to know about them.
                .init(name: $0.needsReview ? "\($0.name) (found, not confirmed yet)" : $0.name, kind: $0.kind.displayName, amount: $0.amount, frequency: $0.frequency.displayName,
                      nextDate: $0.nextDueDate, priceIncreasedFrom: $0.hasPriceIncrease ? $0.previousAmount : nil)
            },
            spendingByPeriod: spending,
            budgetThisPaycheck: thisMonth.categories.map { .init(category: $0.name, budget: $0.planned, spent: $0.actual) },
            safeToSpendByDay: (0...90).map { safeToSpend(until: day(max($0, 1))).amount },
            rothYTD: rothContributionsThisYear,
            rothProjected: rothProjectedThisYear,
            rothLimit: rothLimit,
            monthlySubscriptions: subscriptionsMonthlyTotal,
            cards: credit.cards.map {
                .init(name: $0.name, balance: $0.balance, limit: $0.creditLimit, payBeforeStatement: $0.utilizationPaymentNeeded,
                      statementDate: $0.nextStatementClosingDate(after: now), dueDate: $0.nextPaymentDueDate(after: now))
            },
            cardsMissingLimit: credit.cardsMissingLimit,
            overallUtilization: credit.overallUtilization,
            paydownToTenPercent: credit.paydownToTenPercent,
            interestPaid90Days: credit.interestPaid90Days,
            lateFees12Months: credit.lateFees12Months,
            emergencyFundAmount: fund.amount,
            emergencyFundMonths: fund.monthsCovered,
            monthlySpending: fund.monthlySpending,
            savingsRate: schedule?.savingsRate ?? 0,
            nextStepTitle: step.title,
            nextStepDetail: step.detail,
            planBills: plan.bills.map { .init(name: $0.name, amount: $0.amount, colorName: $0.colorName) },
            planTotals: (plan.billsTotal, plan.spendingTotal, plan.savingTotal),
            groupColors: Dictionary(categories.map { ($0.name, $0.colorName) }) { first, _ in first },
            debts: includedAccounts.filter { $0.kind == .creditCard && $0.balance > 0 }.map { DebtPayoff.Card(account: $0, terms: terms[$0.id.uuidString]) },
            debtExtra: UserDefaults.standard.object(forKey: DebtTerms.extraKey) as? Double ?? 200
        )
    }
}

nonisolated struct CreditTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getCreditHealth"
    let description = "Gets credit card utilization (per card and overall), what to pay before each statement closes, due dates, interest paid, and late fees."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        trace.note(.credit)
        guard !finance.cards.isEmpty else {
            return finance.cardsMissingLimit > 0 ? "Credit cards have no limits set, so utilization can't be calculated. Ask the user to add limits in Accounts." : "No credit cards."
        }
        var text = ""
        if let overall = finance.overallUtilization {
            text += "Overall utilization \(overall.formatted(.percent.precision(.fractionLength(0)))). Paying \(finance.money(finance.paydownToTenPercent)) before statements close would bring it under 10%. "
        }
        text += finance.cards.map { card in
            var line = "\(card.name): \(finance.money(card.balance)) of \(finance.money(card.limit)) (\((card.limit > 0 ? card.balance / card.limit : 0).formatted(.percent.precision(.fractionLength(0)))))"
            if card.payBeforeStatement > 0 {
                line += ", pay \(finance.money(card.payBeforeStatement)) before the statement closes" + (card.statementDate.map { " on \(finance.dateString($0))" } ?? "") + " to report under 30%"
            }
            if let due = card.dueDate { line += ", full balance due \(finance.dateString(due))" }
            return line
        }.joined(separator: "; ")
        if finance.interestPaid90Days > 0.5 { text += ". Interest paid in the last 90 days: \(finance.money(finance.interestPaid90Days))" }
        if finance.lateFees12Months > 0 { text += ". Late fees in the last year: \(finance.money(finance.lateFees12Months))" }
        return text + "."
    }
}

nonisolated struct SavingsPlanTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getSavingsPlan"
    let description = "Gets the emergency fund (months of spending covered), the savings rate, and the recommended next step for spare money (cushion, card interest, emergency fund, Roth IRA, or investing)."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        trace.note(.month)
        return """
        Emergency fund: \(finance.money(finance.emergencyFundAmount)), \(finance.emergencyFundMonths.formatted(.number.precision(.fractionLength(1)))) months of \
        \(finance.money(finance.monthlySpending))/month spending (target 3 months, 6 if pay varies). \
        Saving \(finance.savingsRate.formatted(.percent.precision(.fractionLength(0)))) of each base paycheck first. \
        Recommended next step: \(finance.nextStepTitle). \(finance.nextStepDetail) \
        Order used: starter cushion, stop card interest, 401(k) match if offered, 3-month emergency fund, Roth IRA, then invest more.
        """
    }
}

nonisolated struct PayoffTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getCardPayoff"
    let description = "Works out when credit card debt will be paid off and the interest, now and with more paid each month."

    @Generable
    struct Arguments {
        @Guide(description: "Extra dollars a month to compare against what is paid now. Use 100 if the user didn't say.", .range(0...5000))
        var addedPerMonth: Int
    }

    func call(arguments: Arguments) async throws -> String {
        trace.note(.payoff(added: Double(arguments.addedPerMonth)))
        guard !finance.debts.isEmpty else { return "No card debt." }
        func line(_ extra: Double) -> String {
            let plan = DebtPayoff(cards: finance.debts, extra: extra, order: .highestRate)
            guard let date = DebtPayoff.date(after: plan.months) else { return "\(finance.money(plan.monthly)) a month never pays it off" }
            return "\(finance.money(plan.monthly)) a month: debt-free \(date.formatted(.dateTime.month(.wide).year())), \(finance.money(plan.interest)) interest"
        }
        var text = "Owed \(finance.money(finance.debts.reduce(0) { $0 + $1.balance })). Now: \(line(finance.debtExtra)). With \(finance.money(Double(arguments.addedPerMonth))) more: \(line(finance.debtExtra + Double(arguments.addedPerMonth)))."
        if finance.debts.contains(where: \.isEstimated) { text += " Some rates are typical figures, not the user's own; they can enter the real ones in Debt payoff." }
        return text
    }
}

// MARK: - What an answer was about

/// What a tool looked up, so the picture beside an answer always shows the same numbers the answer used.
nonisolated enum AdvisorTopic: Sendable, Equatable {
    case month, spending(String), goals, bills, retirement, credit
    case afford(amount: Double, day: Int)
    case payoff(added: Double)
}

/// Tools can run anywhere, so the last thing they looked at is kept behind a lock.
nonisolated final class ToolTrace: Sendable {
    private let latest = Mutex<AdvisorTopic?>(nil)

    func note(_ topic: AdvisorTopic) {
        latest.withLock { current in
            // The overview is often read on the way to something more specific.
            if topic != .month || current == nil { current = topic }
        }
    }

    func take() -> AdvisorTopic? {
        latest.withLock { current in
            defer { current = nil }
            return current
        }
    }
}

// MARK: - Tools

nonisolated struct OverviewTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getFinancialOverview"
    let description = "Gets account balances, net worth, Safe to Spend, and the next payday."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        trace.note(.month)
        let accounts = finance.accounts.map { "\($0.name) (\($0.kind)): \(finance.money($0.balance))" }.joined(separator: "; ")
        return finance.briefing + " Accounts: " + accounts
    }
}

@Generable
enum SpendingPeriod: String {
    case thisPaycheck, lastPaycheck, thisMonth, lastMonth, last90Days
}

nonisolated struct SpendingTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getSpending"
    let description = "Gets spending totals by category for a period, plus this paycheck's category budgets."

    @Generable
    struct Arguments {
        @Guide(description: "Which period to look at")
        var period: SpendingPeriod
    }

    func call(arguments: Arguments) async throws -> String {
        trace.note(.spending(arguments.period.rawValue))
        let rows = finance.spendingByPeriod[arguments.period.rawValue] ?? []
        let total = rows.reduce(0) { $0 + $1.amount }
        var text = "Spending \(arguments.period.rawValue): total \(finance.money(total)). "
        text += rows.prefix(10).map { "\($0.category) \(finance.money($0.amount))" }.joined(separator: ", ")
        if arguments.period == .thisPaycheck {
            let budgets = finance.budgetThisPaycheck.filter { $0.budget > 0 }
                .map { "\($0.category): spent \(finance.money($0.spent)) of \(finance.money($0.budget))" }
                .joined(separator: "; ")
            text += ". Budgets: " + budgets
        }
        return text
    }
}

nonisolated struct GoalsTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getGoals"
    let description = "Gets savings goals with progress, per-paycheck contributions, and deadlines."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        trace.note(.goals)
        guard !finance.goals.isEmpty else { return "No savings goals yet." }
        return finance.goals.map { goal in
            var line = "\(goal.name): \(finance.money(goal.saved)) of \(finance.money(goal.target)), \(finance.money(goal.perPaycheck)) per paycheck"
            if let deadline = goal.deadline { line += ", deadline \(finance.dateString(deadline))" }
            if let needed = goal.neededPerPaycheck { line += ", needs \(finance.money(needed)) per paycheck to finish on time" }
            return line
        }.joined(separator: ". ")
    }
}

nonisolated struct RecurringTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getBillsAndSubscriptions"
    let description = "Gets recurring bills, subscriptions, and Pay Yourself First transfers with amounts and next dates."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        trace.note(.bills)
        let lines = finance.recurring.map { item in
            var line = "\(item.name) (\(item.kind)) \(finance.money(item.amount)) \(item.frequency.lowercased()), next \(finance.dateString(item.nextDate))"
            if let old = item.priceIncreasedFrom { line += ", price went up from \(finance.money(old))" }
            return line
        }
        return "Subscriptions total \(finance.money(finance.monthlySubscriptions))/month. " + lines.joined(separator: "; ")
    }
}

nonisolated struct AffordabilityTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "checkAffordability"
    let description = "Checks whether a purchase is affordable by comparing it with Safe to Spend on a date."

    @Generable
    struct Arguments {
        @Guide(description: "Purchase amount in dollars")
        var amount: Double
        @Guide(description: "Days from today until the purchase or until money is needed. Use 0 for today.", .range(0...90))
        var daysFromNow: Int
    }

    func call(arguments: Arguments) async throws -> String {
        trace.note(.afford(amount: arguments.amount, day: arguments.daysFromNow))
        let index = min(max(arguments.daysFromNow, 0), finance.safeToSpendByDay.count - 1)
        // Safe to Spend through the payday after the purchase date is the honest comparison.
        let through = min(index + 14, finance.safeToSpendByDay.count - 1)
        let available = finance.safeToSpendByDay[max(index, 1)]
        let laterAvailable = finance.safeToSpendByDay[through]
        let after = available - arguments.amount
        return """
        Safe to Spend through day \(index): \(finance.money(available)). After a \(finance.money(arguments.amount)) purchase: \(finance.money(after)). \
        Two weeks later (including base pay): \(finance.money(laterAvailable - arguments.amount)). \
        \(after >= 0 ? "Affordable without touching bills or goals." : "Not affordable yet without cutting into bills, Roth, or goal money.")
        """
    }
}

nonisolated struct RetirementTool: Tool {
    let finance: FinanceContext
    let trace: ToolTrace
    let name = "getRetirement"
    let description = "Gets Roth IRA contributions this year versus the IRS limit, and retirement balances."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        trace.note(.retirement)
        let balances = finance.accounts.filter { $0.kind == "Roth IRA" || $0.kind == "401(k)" || $0.kind == "Brokerage" }
            .map { "\($0.name) \(finance.money($0.balance))" }.joined(separator: ", ")
        return "Roth IRA contributed this year: \(finance.money(finance.rothYTD)) of \(finance.money(finance.rothLimit)) limit; projected by Dec 31: \(finance.money(finance.rothProjected)). Balances: \(balances)."
    }
}

// MARK: - Structured answers

@Generable
struct AdvisorAnswer {
    @Guide(description: "The direct answer in one plain sentence of at most nine words, like: Yes, you'd still have $180.")
    var headline: String
    @Guide(description: "One to three short sentences with the numbers that explain it. No lists, no markdown, and don't repeat the headline.")
    var explanation: String
}

@Generable
struct PaycheckPlan {
    @Guide(description: "Two or three friendly sentences explaining the plan")
    var summary: String
    @Guide(description: "How much to put toward each existing goal per paycheck", .count(1...6))
    var allocations: [GoalAllocation]
}

@Generable
struct GoalAllocation {
    @Guide(description: "Exact name of one of the user's existing goals")
    var goalName: String
    @Guide(description: "Dollars per paycheck", .range(0...2000))
    var amountPerPaycheck: Int
    @Guide(description: "A short reason")
    var reason: String
}
