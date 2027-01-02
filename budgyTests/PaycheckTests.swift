import Foundation
import Testing
@testable import budgy

@Suite("Finding paychecks")
struct PaycheckTests {
    private func pay(_ data: Fixture, _ amounts: [Double], name: String = "ACME CORP PAYROLL", every days: Int = 14, plaid: String = "INCOME_WAGES", kind: TransactionKind = .income) {
        for (index, amount) in amounts.enumerated() {
            let date = Calendar.current.date(byAdding: .day, value: -days * index, to: day(12, 11)) ?? data.now
            data.charge(name, -amount, date, kind: kind, plaid: plaid)
        }
    }

    @Test("A $1 deposit and interest never lower the paycheck")
    func ignoresSmallDeposits() throws {
        let data = try Fixture()
        pay(data, [2_400, 2_400, 2_400])
        data.charge("ACME CORP PAYROLL", -1, day(10, 20), kind: .income, plaid: "INCOME_WAGES")
        data.charge("Interest Paid", -1, day(12, 1), kind: .income, plaid: "INCOME_INTEREST_EARNED")
        data.charge("Ally Interest", -80, day(12, 2), kind: .income, plaid: "INCOME_INTEREST_EARNED")
        let engine = try data.engine()
        #expect(engine.basePaycheck == 2_400)
        #expect(engine.paychecks.count == 3)
    }

    @Test("Overtime and a short week are still paychecks, and neither moves the usual")
    func shortAndLongChecks() throws {
        let data = try Fixture()
        pay(data, [1_650, 2_400, 2_980, 2_400, 2_410, 2_400])
        let engine = try data.engine()
        #expect(engine.paychecks.count == 6)
        #expect(engine.basePaycheck == 2_400)
        #expect(engine.insights().contains { $0.kind == .shortCheck && $0.title.contains("$750") })
    }

    @Test("A setup that took interest for pay fixes itself")
    func repairs() throws {
        let data = try Fixture()
        pay(data, [2_400, 2_350, 2_400, 2_400])
        data.charge("Interest Paid", -1, day(12, 1), kind: .income, plaid: "INCOME_INTEREST_EARNED")
        data.context.insert(PaySchedule(employerName: "Interest Paid", frequency: .weekly, anchorPayDate: day(12, 1), estimatedAmount: 1, matchText: "interest paid"))
        #expect(try data.engine().basePaycheck == 2_400, "Right even before the repair")
        #expect(SyncService.inferPaySchedule(context: data.context, engine: try data.engine()))
        let schedule = try #require(try data.engine().schedule)
        #expect(schedule.matchText == "acme corp payroll")
        #expect(schedule.frequency == .biweekly)
        #expect(!SyncService.inferPaySchedule(context: data.context, engine: try data.engine()), "Leaves a working setup alone")
    }

    @Test("Pay the bank calls a transfer counts once you pick it, and so does the next one")
    func pickingTransfer() throws {
        let data = try Fixture()
        pay(data, [900, 1_050, 980], name: "ZELLE PAYMENT FROM ANA LOPEZ 8837", plaid: "TRANSFER_IN", kind: .transfer)
        pay(data, [40, 60, 75], name: "ZELLE PAYMENT FROM BEN KIM 1192", plaid: "TRANSFER_IN", kind: .transfer)
        #expect(try data.engine().needsPaycheckChoice)
        let source = try #require(try data.engine().paySources.first { $0.rule.contains("ana") })
        SyncService.usePaycheck(source, context: data.context)
        let engine = try data.engine()
        #expect(engine.paychecks.count == 3)
        #expect(engine.basePaycheck == 980)
        #expect(!engine.needsPaycheckChoice)
        let next = Categorizer(categories: [], rules: [], schedule: engine.schedule)
            .categorize(name: "ZELLE PAYMENT FROM ANA LOPEZ 9001", merchant: "", amount: -400, plaidPrimary: "TRANSFER_IN", plaidDetailed: "", accountKind: .checking)
        #expect(next.kind == .income)
        #expect(!PaycheckRule.matches(name: "ZELLE PAYMENT FROM BEN KIM", merchant: "", rule: source.rule))
    }

    @Test("An amount you typed always wins")
    func typedAmount() throws {
        let data = try Fixture()
        data.paySchedule()
        pay(data, [2_000, 2_000, 2_000])
        #expect(try data.engine().basePaycheck == 2_000)
        try #require(try data.engine().schedule).baseAmountOverride = 1_800
        #expect(try data.engine().basePaycheck == 1_800)
    }

    @Test("A check that lands two days early moves the next payday with it")
    func earlyCheck() throws {
        let data = try Fixture()
        data.paySchedule()
        data.charge("Acme payroll", -2_400, day(12, 2), kind: .income, plaid: "INCOME_WAGES")
        #expect(try data.engine().nextPayday == day(12, 16))
    }
}

@Suite("What Budgy notices")
struct InsightTests {
    @Test("Groups are compared over the same days of earlier months")
    func pace() throws {
        let data = try Fixture()
        data.paySchedule()
        let dining = data.group("Dining", budget: 300)
        for month in 9...11 {
            data.charge("Cafe", 100, day(month, 5), category: dining)
            data.charge("Cafe", 400, day(month, 25), category: dining)
        }
        data.charge("Cafe", 190, day(12, 8), category: dining)
        let engine = try data.engine(), pace = try #require(engine.groupPaces().first { $0.category.id == dining.id })
        #expect(pace.soFar == 190 && pace.usual == 100)
        #expect(!engine.insights().contains { $0.title.contains("Dining") }, "The group itself already shows it's over")
    }

    @Test("Recent transactions finish the last day they show")
    func recent() throws {
        let data = try Fixture()
        data.charge("Today", 5, day(12, 14))
        for amount in 1...4 { data.charge("Busy \(amount)", Double(amount), day(12, 13)) }
        data.charge("Older", 9, day(12, 10))
        let all = try data.engine().includedTransactions
        #expect(TransactionDays.latest(3, of: all).map(\.name).sorted() == ["Busy 1", "Busy 2", "Busy 3", "Busy 4", "Today"])
        #expect(TransactionDays.latest(10, of: all).count == 6)
    }

    @Test("Twice in a day is flagged, fares and coffee aren't")
    func twice() throws {
        let data = try Fixture()
        data.paySchedule()
        data.charge("Target", 54.20, day(12, 9)); data.charge("Target", 54.20, day(12, 9))
        data.charge("Bart", 12, day(12, 9), plaid: "TRANSPORTATION_PUBLIC_TRANSIT"); data.charge("Bart", 12, day(12, 9), plaid: "TRANSPORTATION_PUBLIC_TRANSIT")
        data.charge("Shop", 30, day(12, 1)); data.charge("Shop", 30, day(12, 8))
        #expect(try data.engine().insights().filter { $0.kind == .chargedTwice }.map(\.title) == ["Did Target charge you twice?"])
    }

    @Test("A couple of dollars of interest isn't worth a card; real fees are")
    func fees() throws {
        let data = try Fixture()
        data.charge("Interest Charge", 2.07, day(12, 1), plaid: "BANK_FEES_INTEREST_CHARGE")
        #expect(try data.engine().insights().isEmpty)
        data.charge("Overdraft fee", 35, day(12, 3), plaid: "BANK_FEES_OVERDRAFT_FEES")
        #expect(try data.engine().insights().map(\.kind) == [.fees])
    }
}

@Suite("Ask Budgy")
struct AskTests {
    private let groups = ["Groceries", "Dining Out", "Shopping"]

    @Test("Understands how people ask", arguments: [
        ("Can I spend $400 on a trip this month?", MoneyQuestion.afford(400)),
        ("can i get new shoes for 120", .afford(120)), ("Can I afford a 1.5k laptop", .afford(1_500)), ("What if it's $800?", .afford(800)),
        ("Where did most of my money go?", .spending(group: nil, period: nil)), ("is it dumb to get a ps5 for 500", .afford(500)), ("can I buy an iphone 17 for 900", .afford(900)), ("should i put $200 on a trip in 3 months", .afford(200)), ("am i gonna make it to friday", .overview), ("what's eating all my cash", .spending(group: nil, period: nil)), ("why am i broke", .spending(group: nil, period: nil)),
        ("How much did I spend on groceries last month?", .spending(group: "Groceries", period: "lastMonth")),
        ("Am I spending too much on eating out?", .spending(group: "Dining Out", period: nil)),
        ("Which subscriptions cost me the most?", .subscriptions), ("Plan my next paycheck", .plan),
        ("How do I pay off my cards faster?", .payoff(added: 100)), ("What if I pay $50 extra on my debt", .payoff(added: 50)),
        ("how much should i put in my roth", .retirement), ("How much can I spend today?", .overview), ("What bills are due?", .bills), ("How are my savings goals?", .goals)
    ])
    func understands(text: String, expected: MoneyQuestion) {
        #expect(MoneyQuestion(text, groups: groups) == expected)
    }

    @Test("Says so when it can't tell")
    func unclear() { #expect(MoneyQuestion("tell me a joke", groups: groups) == nil) }

    @Test("The answer uses the same Safe to Spend as Today")
    func affordable() throws {
        let data = try Fixture()
        data.paySchedule()
        data.context.insert(Account(name: "Checking", kind: .checking, balance: 1_500))
        let engine = try data.engine(), finance = engine.advisorContext(rothLimit: 7_500)
        #expect(engine.monthlySpend().left == 1_000)
        #expect(MoneyAnswer(to: .afford(400), finance).headline == "Yes. You'd still have $600.")
        #expect(MoneyAnswer(to: .afford(1_300), finance).headline == "Not yet. You'd be $300 short.")
    }

    @Test("Every question gets an answer, even with nothing set up")
    func empty() throws {
        let finance = try Fixture().engine().advisorContext(rothLimit: 7_500)
        for question in [MoneyQuestion.afford(50), .spending(group: nil, period: nil), .spending(group: "Dining", period: nil), .subscriptions, .bills, .goals, .plan, .credit, .retirement, .overview, .payoff(added: 100)] {
            #expect(!MoneyAnswer(to: question, finance).headline.isEmpty)
        }
    }

    @Test("A paycheck plan funds dates first and never spends more than there is")
    func plan() throws {
        let data = try Fixture()
        data.paySchedule(savingsRate: 0.25)
        data.goal("Laptop", perPaycheck: 100, target: 1_500)
        data.goal("Italy", perPaycheck: 100, target: 1_200).deadline = day(2, 1, year: 2027)
        let plan = try #require(MoneyAnswer(to: .plan, try data.engine().advisorContext(rothLimit: 7_500)).plan)
        #expect(plan.allocations.map(\.goalName) == ["Italy", "Laptop"])
        #expect(plan.allocations[0].amountPerPaycheck == 300)
        #expect(plan.allocations.reduce(0) { $0 + $1.amountPerPaycheck } == 600)
    }

    @Test("Safe to Spend counts down to payday, not to the end of the budget month")
    func countsToPayday() throws {
        let data = try Fixture()
        data.paySchedule()
        data.context.insert(Account(name: "Checking", kind: .checking, balance: 1_900))
        var month = try data.engine().monthlySpend()
        #expect(month.safeUntilDate == day(12, 18) && month.period.end == day(1, 1, year: 2027))
        #expect(month.left == 1_400)
        #expect(month.pace(from: day(12, 14)) == "$350 a day")
        #expect(month.pace(from: day(12, 17)) == "payday tomorrow")
        month.cash = 0
        #expect(month.pace(from: day(12, 14)) == "payday in 4 days")
        #expect(month.pace(from: day(12, 17)) == "payday tomorrow")
    }
}
