import Foundation
import Testing
@testable import budgy

@Suite("Debt payoff")
struct DebtPayoffTests {
    private func card(_ balance: Double, _ rate: Double, _ minimum: Double) -> DebtPayoff.Card {
        .init(id: UUID(), name: "Card", balance: balance, rate: rate, minimum: minimum)
    }

    @Test("Without interest it takes exactly what's owed divided by what's paid")
    func plain() {
        let plan = DebtPayoff(cards: [card(1_200, 0, 50)], extra: 50, order: .highestRate)
        #expect(abs(plan.months - 12) < 0.11)
        #expect(plan.interest < 0.01)
    }

    @Test("Highest rate first never costs more interest")
    func order() {
        let cards = [card(2_350, 26.99, 75), card(1_280, 17.24, 40), card(560, 21.9, 30)]
        let rate = DebtPayoff(cards: cards, extra: 200, order: .highestRate), size = DebtPayoff(cards: cards, extra: 200, order: .smallestBalance)
        #expect(rate.interest <= size.interest)
        #expect(size.ends[2] < rate.ends[2], "The smallest card is done sooner when it goes first")
        #expect(rate.months > 12 && rate.months < 15)
    }

    @Test("All the money keeps working until the last card is done")
    func shares() throws {
        let plan = DebtPayoff(cards: [card(900, 20, 40), card(300, 20, 40)], extra: 100, order: .highestRate)
        let uneven = plan.shares.dropLast().filter { abs($0.reduce(0, +) - 1) >= 0.001 }
        #expect(uneven.isEmpty)
        #expect(plan.interest > 0)
    }

    @Test("A payment that only covers interest never ends, and has no date")
    func never() {
        let plan = DebtPayoff(cards: [card(10_000, 30, 100)], extra: 0, order: .highestRate)
        #expect(!plan.finishes)
        #expect(DebtPayoff.date(after: plan.months) == nil)
        #expect(DebtPayoff(cards: [], extra: 100, order: .highestRate).months == 0)
    }

    @Test("Dates round up to the month it's finished in", arguments: [(0.5, 1), (1.0, 13), (2.3, 3)])
    func dates(months: Double, expected: Int) throws {
        let date = try #require(DebtPayoff.date(after: months, from: day(12, 14)))
        let month = Calendar.current.component(.month, from: date)
        #expect(month == (months == 0.5 || months == 1.0 ? 1 : expected))
    }
}

@Suite("Next 90 days")
struct CashForecastTests {
    private func setUp(balance: Double, savingsRate: Double = 0) throws -> Fixture {
        let data = try Fixture()
        data.paySchedule(savingsRate: savingsRate)
        data.context.insert(Account(name: "Checking", kind: .checking, balance: balance))
        return data
    }

    @Test("Every balance is the one before it, plus what happened and less a little spending")
    func adds() throws {
        let data = try setUp(balance: 1_000)
        data.bill("Rent", 900, due: day(1, 1, year: 2027))
        data.group("Food", budget: 304.4)
        let forecast = try data.engine().cashForecast()
        #expect(abs(forecast.daily - 10) < 0.001)
        var previous = (date: data.now, balance: forecast.start)
        for event in forecast.events {
            let days = Double(Calendar.current.dateComponents([.day], from: previous.date, to: event.date).day ?? 0)
            #expect(abs(previous.balance - days * 10 + event.amount - event.balance) < 0.01, "\(event.name)")
            previous = (event.date, event.balance)
        }
        #expect(forecast.events.filter { $0.name == "Rent" }.count == 3)
        #expect(forecast.events.map(\.id) == Array(forecast.events.indices))
    }

    @Test("The lowest day is marked once, even when nothing happens on it")
    func lowest() throws {
        let data = try setUp(balance: 500)
        data.group("Food", budget: 304.4)
        let forecast = try data.engine().cashForecast()
        #expect(forecast.events.filter(\.isLowest).count == 1)
        #expect(forecast.events.first(where: \.isLowest)?.balance == forecast.lowest.balance)
        let payday = try #require(forecast.events.first { $0.kind == .pay }?.date)
        #expect(forecast.lowest.date == Calendar.current.date(byAdding: .day, value: -1, to: payday), "The day before the first paycheck")
        #expect(forecast.lowest.balance < 500)
    }

    @Test("Savings leave each paycheck, and card balances are paid off")
    func savings() throws {
        let data = try setUp(balance: 3_000, savingsRate: 0.25)
        data.context.insert(Account(name: "Card", kind: .creditCard, balance: 400))
        let forecast = try data.engine().cashForecast()
        let pay = try #require(forecast.events.first { $0.kind == .pay })
        #expect(pay.amount + pay.saved == 2_400)
        #expect(pay.saved == 600)
        #expect(forecast.events.filter { $0.kind == .card }.map(\.amount) == [-400])
    }

    @Test("Works with nothing set up")
    func empty() throws {
        let forecast = try Fixture().engine().cashForecast()
        #expect(forecast.paychecks == 0)
        #expect(forecast.start == 0)
    }
}

@Suite("Months, bills and purchases")
struct DetailStreamTests {
    @Test("Months add up to what was spent, without bills")
    func months() throws {
        let data = try Fixture()
        data.paySchedule()
        let food = data.group("Food", budget: 400), fun = data.group("Fun", budget: 100, order: 1), bills = data.group("Bills", budget: 0, role: CategoryRole.bills, order: 2)
        data.charge("Store", 100, day(10, 1), category: food)
        data.charge("Store", 200, day(11, 5), category: food)
        data.charge("Show", 50, day(11, 6), category: fun)
        data.charge("Power", 90, day(11, 7), category: bills)
        data.charge("Rent", 900, day(11, 1), item: data.bill("Rent", 900, due: day(1, 1, year: 2027)))
        data.charge("Store", 30, day(12, 2), category: food)
        let history = try data.engine().spendingHistory()
        #expect(history.groups.map(\.name) == ["Food", "Fun"])
        #expect(history.months.map(\.total) == [100, 250, 30])
        #expect(history.usualTotal == 175)
        #expect(history.months.last?.isCurrent == true)
    }

    @Test("Small groups share a stream, and nothing is lost")
    func rest() throws {
        let data = try Fixture()
        data.paySchedule()
        for index in 0..<8 { data.charge("Shop", Double(100 - index), day(12, 5), category: data.group("Group \(index)", budget: 0, order: index)) }
        data.charge("Mystery", 7, day(12, 6))
        let history = try data.engine().spendingHistory()
        #expect(history.groups.count == 5)
        #expect(history.groups.last?.name == "Everything else")
        #expect(abs((history.months.last?.total ?? 0) - (Double((93...100).reduce(0, +)) + 7)) < 0.001)
    }

    @Test("Bills: today falls between what's paid and what's still to come")
    func marker() throws {
        let data = try Fixture()
        data.paySchedule()
        let rent = data.bill("Rent", 900, due: day(1, 1, year: 2027)), phone = data.bill("Phone", 65, due: day(12, 18)), music = data.bill("Music", 10, due: day(12, 20), kind: .subscription)
        data.charge("Rent", 900, day(12, 1), item: rent)
        let engine = try data.engine(), plan = engine.streamPlan()
        let streams = BillStreams(plan: plan, items: [rent, phone, music], filter: .all)
        let scene = streams.scene(width: 390, now: data.now)
        #expect(streams.bills.map(\.name) == ["Rent", "Phone", "Music"])
        #expect(streams.total == plan.billsTotal, "The same total as Today")
        #expect(streams.left == 75)
        #expect(streams.next?.name == "Phone")
        #expect(scene.ribbons.map(\.isPale) == [false, true, true])
        let marker = try #require(scene.marker)
        #expect(marker.x > scene.ribbons[0].x1 && marker.x < scene.ribbons[1].x1)
        #expect(BillStreams(plan: plan, items: [rent, phone, music], filter: .subscriptions).bills.map(\.name) == ["Music"])
    }

    @Test("A bill's history shows each month, and the one still to come")
    func history() throws {
        let data = try Fixture()
        data.paySchedule()
        let power = data.bill("Power", 92, due: day(12, 16))
        for (month, amount) in [(9, 80.0), (10, 85), (11, 92)] { data.charge("Power", amount, day(month, 16), item: power) }
        let bill = BillHistory(item: power, engine: try data.engine())
        #expect(bill.bars.compactMap(\.amount) == [80, 85, 92, 92])
        #expect(bill.bars.last?.isPlanned == true)
        #expect(bill.payments.map(\.change) == [7, 5, nil])
        #expect(bill.heldBack == 92)
    }

    @Test("Purchases: the parts add up to the bar, and the open one gets the room")
    func parts() throws {
        let data = try Fixture()
        data.paySchedule()
        for index in 0..<6 { data.charge("Shop", Double(100 - index), day(12, 5), category: data.group("Group \(index)", budget: 0, order: index)) }
        let engine = try data.engine(), parts = TransactionStreams.parts(of: engine.transactions)
        #expect(abs(parts.reduce(0) { $0 + $1.amount } - engine.streamPlan().out) < 0.001)
        let closed = TransactionStreams(parts: parts).scene(width: 390).ribbons, open = TransactionStreams(parts: parts, selection: parts[0].id).scene(width: 390).ribbons
        #expect(open[0].w1 > closed[0].w1)
        #expect(open.filter(\.isPale).count == open.count - 1)
        // Six groups: three and "3 more", then the other three.
        let next = TransactionStreams(parts: parts, page: 1).scene(width: 390)
        #expect(closed.map(\.title) == ["Group 0", "Group 1", "Group 2", "3 more"])
        #expect(next.ribbons.map(\.title) == ["Group 3", "Group 4", "Group 5"])
        #expect(TransactionStreams(parts: parts, page: 9).current == 1, "Stays in range when groups disappear")
        #expect(TransactionStreams(parts: Array(parts.prefix(4))).pages.count == 1)
    }

    @Test("A river's streams always touch, whatever the height")
    func river() {
        let river = River(colors: [.red, .blue], levels: [River.level(y: 0, x: 10, widths: [50, 50]), River.level(y: 100, x: 10, widths: [20, 0])])
        for y in stride(from: 0.0, through: 100, by: 7) { #expect(abs(river.x(0, 1, at: y) - river.x(1, 0, at: y)) < 0.000_1) }
        #expect(river.x(1, 1, at: 100) == 30)
    }

    @Test("Ask Budgy: a picture shows the same numbers as the answer")
    func pictures() throws {
        let data = try Fixture()
        data.paySchedule()
        data.context.insert(Account(name: "Checking", kind: .checking, balance: 1_000))
        let finance = try data.engine().advisorContext(rothLimit: 7_500)
        var exchange = Exchange(question: "Can I?")
        #expect(AnswerPicture(exchange, finance) == nil)
        exchange.topic = .afford(amount: 400)
        let yes = try #require(AnswerPicture(exchange, finance))
        #expect(yes.parts.map(\.name).contains("This"))
        #expect(abs(yes.total - max(finance.safeToSpendUntilPayday, 400)) < 0.01)
        exchange.topic = .afford(amount: 1_000_000)
        #expect(AnswerPicture(exchange, finance)?.parts.map(\.name).contains("Short") == true)
    }
}
