import Foundation

/// The numbers Ask Budgy answers from, worked out once when it opens.
struct FinanceContext {
    struct GoalInfo { var name: String; var saved: Double; var target: Double; var perPaycheck: Double; var deadline: Date?; var neededPerPaycheck: Double? }
    struct RecurringInfo { var name: String; var kind: RecurringKind; var amount: Double; var monthly: Double; var frequency: Frequency; var nextDate: Date; var priceIncreasedFrom: Double? }
    struct SpendingInfo { var category: String; var amount: Double }
    struct GroupInfo { var name: String; var budget: Double; var spent: Double; var usual: Double? }

    var today: Date
    var safeToSpendUntilPayday: Double
    var nextPayday: Date
    var followingPayday: Date
    var perDay: Double
    var basePaycheck: Double
    var goals: [GoalInfo]
    var recurring: [RecurringInfo]
    var spendingByPeriod: [String: [SpendingInfo]]
    /// This budget month, with what each group usually costs by this day.
    var groups: [GroupInfo]
    /// Once the next check lands, held until the one after it.
    var safeToSpendAfterPayday: Double
    var rothYTD: Double
    var rothLimit: Double
    var monthlySubscriptions: Double

    struct CardInfo { var name: String; var balance: Double; var limit: Double; var payBeforeStatement: Double; var statementDate: Date?; var dueDate: Date? }
    var cards: [CardInfo]
    var cardsMissingLimit: Int
    var overallUtilization: Double?
    var emergencyFundMonths: Double
    var savingsRate: Double

    struct Part: Equatable { var name: String; var amount: Double; var colorName: String }
    /// The month's streams, for the picture beside an answer.
    var planBills: [Part]
    var planTotals: (bills: Double, spending: Double, saving: Double)
    var groupColors: [String: String]
    var debts: [DebtPayoff.Card]
    var debtExtra: Double
}

extension FinanceEngine {
    func advisorContext(rothLimit: Double) -> FinanceContext {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        let thisMonth = budgetMonthBreakdown(), paces = groupPaces()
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
        let plan = streamPlan()
        let terms = DebtTerms.saved()

        return FinanceContext(
            today: today,
            safeToSpendUntilPayday: monthly.left,
            nextPayday: nextPayday,
            followingPayday: payCycle.nextPayday(after: nextPayday),
            perDay: monthly.perDay,
            basePaycheck: basePaycheck,
            goals: goals.filter { !$0.isArchived }.map {
                .init(name: $0.name, saved: $0.savedAmount, target: $0.targetAmount, perPaycheck: $0.contributionPerPaycheck,
                      deadline: $0.deadline, neededPerPaycheck: requiredPerPaycheck(for: $0))
            },
            recurring: recurring.filter { $0.isActive && (!$0.needsReview || $0.kind != .payYourselfFirst) }.map {
                // Found bills are held back from Safe to Spend, so the Advisor has to know about them.
                .init(name: $0.needsReview ? "\($0.name) (found, not confirmed yet)" : $0.name, kind: $0.kind, amount: $0.amount, monthly: $0.monthlyCost, frequency: $0.frequency,
                      nextDate: $0.nextDueDate, priceIncreasedFrom: $0.hasPriceIncrease ? $0.previousAmount : nil)
            },
            spendingByPeriod: spending,
            groups: thisMonth.categories.map { line in
                .init(name: line.name, budget: line.planned, spent: line.actual, usual: paces.first { $0.category.name == line.name }?.usual)
            },
            safeToSpendAfterPayday: safeToSpend(until: payCycle.nextPayday(after: nextPayday)).amount,
            rothYTD: rothContributionsThisYear,
            rothLimit: rothLimit,
            monthlySubscriptions: subscriptionsMonthlyTotal,
            cards: credit.cards.map {
                .init(name: $0.name, balance: $0.balance, limit: $0.creditLimit, payBeforeStatement: $0.utilizationPaymentNeeded,
                      statementDate: $0.nextStatementClosingDate(after: now), dueDate: $0.nextPaymentDueDate(after: now))
            },
            cardsMissingLimit: credit.cardsMissingLimit,
            overallUtilization: credit.overallUtilization,
            emergencyFundMonths: fund.monthsCovered,
            savingsRate: schedule?.savingsRate ?? 0,
            planBills: plan.bills.map { .init(name: $0.name, amount: $0.amount, colorName: $0.colorName) },
            planTotals: (plan.billsTotal, plan.spendingTotal, plan.savingTotal),
            groupColors: Dictionary(categories.map { ($0.name, $0.colorName) }) { first, _ in first },
            debts: includedAccounts.filter { $0.kind == .creditCard && $0.balance > 0 }.map { DebtPayoff.Card(account: $0, terms: terms[$0.id.uuidString]) },
            debtExtra: UserDefaults.standard.object(forKey: DebtTerms.extraKey) as? Double ?? 200
        )
    }
}

/// What an answer was about, so the picture beside it always shows the same numbers.
enum AdvisorTopic: Equatable {
    case month, spending(String), goals, bills, retirement, credit
    case afford(amount: Double)
    case payoff(added: Double)
}
