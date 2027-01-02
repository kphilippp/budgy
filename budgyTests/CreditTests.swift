import Foundation
import SwiftData
import Testing
@testable import budgy

/// $2,400 every two weeks, $3,000 in checking, and a card.
private struct CardFixture {
    let data: Fixture
    let checking = Account(name: "Checking", institution: "Chase", kind: .checking, balance: 3_000)
    let card: Account

    init(owed: Double, limit: Double = 2_000, closes: Int = 0, due: Int = 0) throws {
        data = try Fixture()
        data.paySchedule()
        card = Account(name: "Quicksilver", institution: "Capital One", kind: .creditCard, balance: owed)
        card.creditLimit = limit
        card.statementClosingDay = closes
        card.paymentDueDay = due
        [checking, card].forEach(data.context.insert)
    }

    func snapshot(_ account: Account, _ balance: Double, _ date: Date) {
        let snapshot = BalanceSnapshot(date: date, balance: balance)
        data.context.insert(snapshot)
        snapshot.account = account
    }

    func pay(_ amount: Double, _ date: Date, left: Bool = true, reached: Bool = true, name: String = "CAPITAL ONE MOBILE PMT") {
        if left { data.charge(name, amount, date, kind: .creditCardPayment).account = checking }
        if reached { data.charge("PAYMENT THANK YOU", -amount, date, kind: .creditCardPayment).account = card }
    }

    func safe() throws -> Double { try data.engine().safeToSpend().amount }
}

@Suite("Card payments", .serialized)
struct CardPaymentTests {
    @Test("Safe to Spend is the same before, during and after paying a card")
    func steady() throws {
        let before = try CardFixture(owed: 1_000)
        let start = try before.safe()

        // Left checking, but the card hasn't caught up.
        let during = try CardFixture(owed: 1_000)
        during.checking.balance = 2_500
        during.snapshot(during.card, -1_000, day(12, 12))
        during.pay(500, day(12, 13), reached: false)
        #expect(try during.safe() == start)
        #expect(try during.data.engine().cashForecast().events.first { $0.kind == .card }?.amount == -500)

        let after = try CardFixture(owed: 500)
        after.checking.balance = 2_500
        after.pay(500, day(12, 13))
        #expect(try after.safe() == start)
    }

    @Test("The card catching up first doesn't make Safe to Spend too high")
    func cardFirst() throws {
        let setup = try CardFixture(owed: 500)
        setup.pay(300, day(11, 13))
        setup.snapshot(setup.checking, 3_000, day(12, 12))
        setup.pay(500, day(12, 13), left: false)
        #expect(try setup.data.engine().safeToSpend().cardOwed == 1_000)
    }

    @Test("A balance that already dropped is never counted down twice")
    func alreadyDropped() throws {
        let setup = try CardFixture(owed: 500)
        setup.snapshot(setup.card, -1_000, day(12, 12))
        setup.pay(500, day(12, 13), reached: false)
        #expect(try setup.data.engine().safeToSpend().cardOwed == 500)
    }

    @Test("Paying a card Budgy doesn't know never lowers what another card owes")
    func otherCard() throws {
        let setup = try CardFixture(owed: 1_000)
        setup.snapshot(setup.card, -1_000, day(12, 12))
        setup.pay(500, day(12, 13), reached: false, name: "DISCOVER E-PAYMENT")
        #expect(try setup.data.engine().safeToSpend().cardOwed == 1_000)
        #expect(try setup.data.engine().cardPayments.isEmpty)
    }

    @Test("A payment stops being on its way after a few days")
    func old() throws {
        let setup = try CardFixture(owed: 1_000)
        setup.snapshot(setup.card, -1_000, day(12, 1))
        setup.pay(500, day(12, 3), reached: false)
        #expect(try setup.data.engine().safeToSpend().cardOwed == 1_000)
    }

    @Test("Paying on a different day doesn't move the start of the month")
    func monthStays() throws {
        let setup = try CardFixture(owed: 0)
        let schedule = try #require(try setup.data.context.fetch(FetchDescriptor<PaySchedule>()).first)
        schedule.budgetCycleDay = 0
        setup.pay(400, day(11, 3))
        SyncService.pinMonthStart(engine: try setup.data.engine(), context: setup.data.context)
        #expect(schedule.budgetCycleDay == 3)
        setup.pay(500, day(12, 12))
        SyncService.pinMonthStart(engine: try setup.data.engine(), context: setup.data.context)
        #expect(try setup.data.engine().budgetMonth().start == day(12, 3))
    }
}

@Suite("Credit plans", .serialized)
struct CreditPlanTests {
    private func plan(_ setup: CardFixture) throws -> CardPlan { try #require(try setup.data.engine().cardPlans.first) }

    @Test("$900 on a $2,000 limit: pay $320 three days early to report 29%")
    func example() throws {
        let setup = try CardFixture(owed: 900, closes: 22, due: 17), plan = try plan(setup)
        #expect(plan.amount == 320 && plan.canPay == 320)
        #expect(plan.payBy == day(12, 19) && plan.closes == day(12, 22) && plan.due == day(12, 17))
        #expect(plan.reports(paying: 320) == 0.29)
        #expect(plan.stretchAmount == 720)
        #expect(plan.headline == "Pay $320 by Dec 19")
        #expect(plan.detail == "Your statement closes Dec 22, and this gets you to 29%.")
    }

    @Test("Counts what's likely to be spent before the statement closes")
    func likely() throws {
        let setup = try CardFixture(owed: 500, closes: 24)
        for back in 0..<30 { setup.data.charge("Lunch", 10, Calendar.current.date(byAdding: .day, value: -back, to: day(12, 14))!).account = setup.card }
        let plan = try plan(setup)
        #expect(abs(plan.likely - 103.4) < 0.1, "$300 over 29 days, for 10 more")
        #expect(plan.used < 0.295 && plan.needsPayment)
        #expect(plan.amount == 24)
    }

    @Test("Never asks for more than bills and the cushion leave, and the fullest card goes first")
    func affordable() throws {
        let setup = try CardFixture(owed: 900, closes: 22)
        let full = Account(name: "Full card", kind: .creditCard, balance: 950)
        full.creditLimit = 1_000
        setup.data.context.insert(full)
        setup.checking.balance = 1_500
        setup.data.bill("Rent", 200, due: day(12, 16))
        let plans = try setup.data.engine().cardPlans
        #expect(plans.map(\.card.name) == ["Full card", "Quicksilver"])
        #expect(plans.map(\.canPay) == [660, 140], "1,500 less rent and the 500 cushion is 800")
        #expect(plans.allSatisfy { $0.stretchAmount == nil })
        #expect(plans[1].detail.contains("come first"))
    }

    @Test("Under 30% needs no early payment, and a missing limit asks for one")
    func fine() throws {
        // Each fixture has to outlive the plans made from it.
        let low = try CardFixture(owed: 400, closes: 22), edge = try CardFixture(owed: 595, closes: 22)
        let unlimited = try CardFixture(owed: 900, limit: 0), paid = try CardFixture(owed: 0, closes: 22)
        #expect(try !plan(low).needsPayment)
        #expect(try plan(edge).needsPayment, "29.75% reads as 30%")
        #expect(try plan(unlimited).headline == "Add this card's limit")
        #expect(try plan(paid).dueAmount == 0)
    }

    @Test("What's due is the last statement, less what's been paid since")
    func statement() throws {
        let setup = try CardFixture(owed: 900, closes: 22, due: 17)
        setup.card.statementBalance = 700
        setup.pay(200, day(12, 2))
        #expect(try plan(setup).dueAmount == 500)
    }

    @Test("A payment already on its way isn't asked for again")
    func onTheWay() throws {
        let setup = try CardFixture(owed: 900, closes: 22)
        setup.snapshot(setup.card, -900, day(12, 12))
        setup.pay(400, day(12, 13), reached: false)
        #expect(try !plan(setup).needsPayment)
    }

    @Test("Each card is filled as far as it's used")
    func streams() throws {
        let setup = try CardFixture(owed: 900)
        let streams = CreditStreams(plans: try setup.data.engine().cardPlans)
        #expect(streams.overall == 0.45)
        #expect(streams.scene(width: 390).ribbons.first?.fill == 0.45)
    }
}

@Suite("The walkthrough")
struct TourTests {
    @Test("Next, Back and Skip move through every stop, and cards are only mentioned with a card")
    func moving() throws {
        let tour = Tour()
        #expect(tour.stop == nil)
        tour.start(hasCard: false)
        let count = tour.stops.count
        #expect(!tour.stops.contains { $0.title.contains("credit") })
        tour.back()
        #expect(tour.index == 0)
        for _ in 1..<count { tour.next() }
        #expect(tour.isLast && tour.isActive)
        tour.next()
        #expect(tour.stop == nil)
        tour.start(hasCard: true)
        #expect(tour.index == 0 && tour.stops.count == count + 1)
        tour.end()
        #expect(!tour.isActive)
    }

    @Test("A new page is announced before anything on it is pointed at")
    func changingPages() throws {
        let tour = Tour()
        tour.start(hasCard: false)
        let budget = try #require(tour.stops.firstIndex { $0.tab == .budget })
        for _ in 1..<budget { tour.next() }
        #expect(tour.opening == nil)
        tour.next()
        #expect(tour.opening == .budget)
        let clicks = tour.clicks
        tour.arrive()
        #expect(tour.opening == nil && tour.clicks == clicks + 1)
        tour.back()
        #expect(tour.opening == .home)
    }

    @Test("What's lit is where the page will be, wherever it's scrolled now")
    func scrolling() throws {
        let tour = Tour(), page = NSObject(), id = ObjectIdentifier(page)
        tour.report(CGRect(x: 0, y: 150, width: 400, height: 500), at: .init(tab: .home, part: .viewport), from: id)
        tour.report(CGRect(x: 0, y: 0, width: 400, height: 1200), at: .init(tab: .home, part: .content), from: id, scrolls: true)
        tour.report(CGRect(x: 0, y: 300, width: 400, height: 900), at: .init(tab: .home, part: .list), from: id, scrolls: true)
        tour.start(hasCard: false)
        let index = try #require(tour.stops.firstIndex { $0.parts.first == .list })
        for _ in 0..<index { tour.next() }
        #expect(tour.offset(in: .home) == 300 && tour.offset(in: .budget) == nil)
        #expect(tour.target(of: tour.stops[index])?.frame == CGRect(x: 0, y: 150, width: 400, height: 488))
    }

    @Test("Trying something counts only on the stop that asks for it")
    func trying() throws {
        let tour = Tour()
        tour.start(hasCard: false)
        tour.didTry(.openStream, "Bills")
        #expect(tour.result == nil)
        tour.next()
        tour.didTry(.addBill, "Rent")
        #expect(tour.result == nil)
        tour.didTry(.openStream, "Bills")
        #expect(tour.result == "Bills")
        tour.next()
        #expect(tour.result == nil)
    }

    @Test("Lights the first part that's on the page, and a closed page can't clear the one under it")
    func targets() throws {
        let tour = Tour(), root = NSObject(), pushed = NSObject()
        let list = Tour.Spot(tab: .goals, part: .list), frame = CGRect(x: 0, y: 100, width: 300, height: 200)
        tour.report(CGRect(x: 0, y: 50, width: 300, height: 80), at: list, from: ObjectIdentifier(pushed))
        tour.report(frame, at: list, from: ObjectIdentifier(root))
        tour.report(nil, at: list, from: ObjectIdentifier(pushed))
        tour.start(hasCard: false)
        let goals = try #require(tour.stops.first { $0.tab == .goals })
        #expect(goals.parts.first == .stage)
        #expect(tour.target(of: goals)?.part == .list)
        #expect(tour.target(of: goals)?.frame == frame)
    }

    @Test("With nothing connected, Safe to Spend is $0, not below it")
    func empty() throws {
        let data = try Fixture()
        #expect(try data.engine().safeToSpend().amount == 0)
    }
}

@Suite("Credit score", .serialized)
struct CreditScoreTests {
    @Test("Each month keeps its last score and how full the cards were when it ended")
    func months() throws {
        let setup = try CardFixture(owed: 500)
        setup.snapshot(setup.card, -900, day(10, 5))
        setup.snapshot(setup.card, -200, day(10, 28))
        setup.snapshot(setup.card, -800, day(11, 20))
        for (score, date) in [(690, day(10, 3)), (700, day(10, 30)), (712, day(12, 2))] { CreditScore.record(score, on: date, in: setup.data.context) }
        let scores = try setup.data.context.fetch(FetchDescriptor<CreditScore>())
        let history = CreditHistory(scores: scores, cards: [setup.card], now: setup.data.now)
        #expect(history.months.map(\.id) == (7...12).map { day($0, 1) })
        #expect(history.months.map(\.score) == [nil, nil, nil, 700, nil, 712])
        #expect(history.months.map(\.used) == [nil, nil, nil, 0.1, 0.4, 0.25])
        #expect(history.latest?.score == 712 && history.change?.points == 12)
    }

    @Test("Typing a score again on the same day replaces it")
    func again() throws {
        let data = try Fixture()
        CreditScore.record(700, on: day(12, 1), in: data.context)
        CreditScore.record(706, on: day(12, 1), in: data.context)
        #expect(try data.context.fetch(FetchDescriptor<CreditScore>()).map(\.score) == [706])
        #expect(CreditHistory(scores: [], cards: []).latest == nil)
    }

    @Test("Nothing divides by zero without limits or balances")
    func empty() throws {
        let setup = try CardFixture(owed: 500, limit: 0)
        #expect(CreditHistory(scores: [], cards: [setup.card], now: setup.data.now).months.allSatisfy { $0.used == nil })
    }

    @Test("Score ranges", arguments: [(850, "Exceptional"), (799, "Very good"), (739, "Good"), (669, "Fair"), (579, "Poor")])
    func bands(score: Int, band: String) { #expect(CreditHistory.band(score) == band) }
}

@Suite("Credit on Today")
struct CardSummaryTests {
    private func plan(_ name: String, used: Double, limit: Double = 1_000, mask: String = "") -> CardPlan {
        let card = Account(name: name, kind: .creditCard, balance: used * limit)
        card.creditLimit = limit
        card.mask = mask
        return CardPlan(card: card, owed: limit > 0 ? used * limit : 100)
    }

    @Test("Fullest first, and every card shows when there are four or fewer")
    func order() {
        let summary = CardSummary(plans: [plan("A", used: 0.1), plan("B", used: 0.7), plan("C", used: 0.4), plan("D", used: 0)])
        #expect(summary.shown.map(\.card.name) == ["B", "C", "A", "D"])
        #expect(summary.restText == nil && summary.missingText == nil)
    }

    @Test("More than four show three, and the rest are summed up honestly")
    func many() {
        let low = CardSummary(plans: [0.9, 0.5, 0.2, 0.1, 0.05].map { plan("Card \($0)", used: $0) })
        #expect(low.shown.count == 3 && low.restText == "2 more, all under 30%")
        #expect(CardSummary(plans: [0.9, 0.8, 0.7, 0.6, 0.05].map { plan("Card \($0)", used: $0) }).restText == "2 more, 1 over 30%")
    }

    @Test("A card with no limit is named, not dropped")
    func missing() {
        #expect(CardSummary(plans: [plan("A", used: 0.1), plan("Amazon", used: 0, limit: 0)]).missingText == "Amazon needs a limit")
        #expect(CardSummary(plans: [plan("A", used: 0, limit: 0), plan("B", used: 0, limit: 0)]).missingText == "2 cards need a limit")
    }

    @Test("Cards with the same name are told apart")
    func sameName() {
        let summary = CardSummary(plans: [plan("Visa", used: 0.2, mask: "1111"), plan("Visa", used: 0.1, mask: "2222"), plan("Savor", used: 0, mask: "3333")])
        #expect(summary.shown.map { summary.name(of: $0) } == ["••1111 Visa", "••2222 Visa", "Savor"])
    }

    @Test("The bar's red part is the share that's over, and never too small to see")
    func overBar() {
        #expect(StreamRowView.past(0.8, width: 200) == 0)
        #expect(StreamRowView.past(2, width: 200) == 100)
        #expect(StreamRowView.past(1.001, width: 200) == 5)
        #expect(StreamRowView.past(900, width: 200) == 195)
    }
}
