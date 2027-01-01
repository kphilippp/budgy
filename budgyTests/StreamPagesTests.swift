import Foundation
import Testing
@testable import budgy

@Suite("Budget, Sort, Goals and Accounts streams")
struct StreamPagesTests {
    // MARK: Budget

    private func river(only group: String? = nil) throws -> BudgetRiver {
        let data = try Fixture()
        data.paySchedule()
        let food = data.group("Food", budget: 310), fun = data.group("Fun", budget: 62, order: 1)
        data.charge("Store", 100, day(12, 3), category: food)
        data.charge("Show", 125, day(12, 4), category: fun)
        data.charge("Refund", -20, day(12, 9), kind: .refund, category: food)
        data.charge("Last month", 900, day(11, 30), category: food)
        let engine = try data.engine(), plan = engine.streamPlan()
        let bought = engine.includedTransactions.filter { plan.period.contains($0.date) && $0.recurringItem == nil }
        let river = BudgetRiver(plan: plan, purchases: bought, offset: 0)
        #expect(abs(river.spent - plan.spent) < 0.001, "The river and the page's total agree")
        return river.only(group.flatMap { name in plan.spending.first { $0.name == name }?.id })
    }

    @Test("Budget: the river has every day's spending, and what's left for the days ahead")
    func riverDays() throws {
        let river = try river()
        #expect(river.dayCount == 31)
        #expect(river.elapsed == 14, "Today counts as gone by")
        #expect(river.spent(on: 2) == 100)
        #expect(river.spent(on: 3) == 125)
        #expect(river.spent(on: 8) == -20)
        #expect(river.weeks.map(\.count) == [7, 7, 7, 7, 3])
        #expect(river.isOver(river.weeks[0]) && !river.isOver(river.weeks[1]))
        #expect(abs(river.dayAhead - 167.0 / 17) < 0.001)
        #expect(abs(river.amount(in: river.weeks[2]) - 7 * 167.0 / 17) < 0.001)
        #expect(river.advice == "Keep it to $69 a week, $10 a day")
    }

    @Test("Budget: opening a group leaves only its water, between its own banks")
    func riverGroup() throws {
        let fun = try river(only: "Fun")
        #expect(fun.budget == 62)
        #expect(fun.spent == 125)
        #expect(fun.dayAhead == 0)
        #expect(fun.advice == "$63 over for the month")
        #expect(fun.groups.count == 2, "The other group thins away instead of vanishing")
    }

    @Test("Budget: fully zoomed in, the river is exactly as wide as each day's spending")
    func riverShape() throws {
        let river = try river(), shape = river.shape
        func total(_ day: Double, zoom: Double) -> Double { (0..<shape.groupCount).reduce(0) { $0 + shape.rate($1, at: day, zoom: zoom) } }
        #expect(abs(total(2.5, zoom: 1) - 100) < 0.001)
        #expect(abs(total(3.5, zoom: 1) - 125) < 0.001)
        #expect(total(8.5, zoom: 1) == 0, "A refund never turns the river inside out")
        #expect(total(3.5, zoom: 0) < 100, "Zoomed out, days blend together")
        #expect(shape.evenDay == 12)
    }

    @Test("Budget: zoomed out, each week is one steady width, whatever its days did")
    func riverWeeks() {
        // $140, then $70, then $60 in the three days so far.
        var days = [Double](repeating: 0, count: 31)
        days[1] = 140; days[7] = 10; days[12] = 60; days[15] = 60
        let widths = BudgetRiver.weekly(days, elapsed: 17)
        func width(_ day: Double) -> Double { widths[Int(day * Double(BudgetRiver.detail))] }
        #expect([0, 1.5, 3, 5].allSatisfy { width($0) == 20 }, "A $140 week is $20 a day all the way across")
        #expect([9, 10, 12].allSatisfy { abs(width($0) - 10) < 0.001 })
        #expect(abs(width(16) - 20) < 0.001, "This week is measured over the days it's had")
        #expect(width(7) > 10 && width(7) < 20, "It bends where the weeks meet")
    }

    @Test("Budget: money back in one group narrows the river to what the week really cost")
    func riverRefunds() {
        var dining = [Double](repeating: 0, count: 28), fun = dining
        dining[8] = 1_640; fun[9] = -700; dining[1] = 1_500
        let groups = [BudgetRiver.Group(id: "a", color: .ink, budget: 400, days: dining), .init(id: "b", color: .ink, budget: 200, days: fun)]
        let shape = BudgetRiver(id: "m", start: .now, dayCount: 28, elapsed: 28, groups: groups).shape
        func width(_ day: Double) -> Double { shape.rate(0, at: day, zoom: 0) + shape.rate(1, at: day, zoom: 0) }
        #expect(abs(width(10.5) - 940.0 / 7) < 0.01)
        #expect(width(3) > width(10.5), "A $1,500 week is wider than a $940 one")
    }

    @Test("Budget: small groups get room beside a big one, without changing what the day adds up to")
    func riverSharing() {
        // The day that prompted this: $51 of dining out hid everything else.
        let amounts = [51.0, 9, 8, 3, 0]
        let groups = amounts.enumerated().map { BudgetRiver.Group(id: "\($0)", color: .ink, budget: 100, days: [Double](repeating: $1, count: 7)) }
        let shape = BudgetRiver(id: "m", start: .now, dayCount: 7, elapsed: 7, groups: groups).shape
        for zoom in [0.0, 0.5, 1] {
            for openness in [0.0, 0.5, 1] {
                let widths = amounts.indices.map { shape.rate($0, at: 3.5, zoom: zoom, openness: openness) }
                #expect(abs(widths.reduce(0, +) - 71) < 0.001)
                #expect(widths == widths.sorted(by: >), "Bigger is still bigger")
                #expect(widths[0] < 36 && widths[3] > 7, "Half the day at most, and $3 can be seen")
                #expect(widths[4] == 0)
            }
        }
        #expect(shape.rate(3, at: 3.5, zoom: 1, openness: 1) > 10, "Taller opens the smallest further")
    }

    @Test("Budget: a month with no groups still draws")
    func riverEmpty() {
        let river = BudgetRiver(id: "0", start: day(12, 1), dayCount: 31, elapsed: 14, groups: [])
        #expect(river.shape.widestDay == 0)
        #expect(river.advice.isEmpty)
        #expect(river.label(0..<7) == "December 1 to December 7, $0 spent")
    }

    // MARK: Budget zoom

    private func settled(_ lens: RiverLens) -> RiverLens {
        var lens = lens
        for _ in 0..<240 { lens.step(1 / 60) }
        #expect(lens.isSettled)
        return lens
    }

    @Test("Zoom: the day under the fingers stays under them, and it isn't day by day until they let go")
    func pinchFollows() {
        var lens = RiverLens(width: 402, dayCount: 31)
        #expect(lens.x(0) == 24)
        #expect(abs(lens.x(31) - 378) < 0.001)
        let held = lens.day(at: 200)
        lens.beginPinch(at: 200)
        lens.pinch(scale: 2, at: 210)
        #expect(abs(lens.day(at: 210) - held) < 0.001)
        #expect(lens.zoom > 0.4 && lens.zoom < 0.5)
        #expect(!lens.isDaily)
        lens.endPinch(speed: 0)
        #expect(lens.isDaily)
        lens = settled(lens)
        #expect(lens.zoom == 1)
        #expect(abs(lens.offset - lens.offset.rounded()) < 0.001, "Rests on whole days")
    }

    @Test("Zoom: a small pinch goes back, a fast one carries on, and reaching the end arrives without letting go")
    func pinchCommits() {
        var small = RiverLens(width: 402, dayCount: 31)
        small.beginPinch(at: 200)
        small.pinch(scale: 1.3, at: 200)
        var fast = small
        small.endPinch(speed: 0)
        #expect(!small.isDaily)
        #expect(settled(small).offset == 0)
        fast.endPinch(speed: 3)
        #expect(fast.isDaily)

        var full = RiverLens(width: 402, dayCount: 31)
        full.beginPinch(at: 200)
        full.pinch(scale: 5, at: 200)
        #expect(full.isDaily && full.isHeld)
        full.pinch(scale: 0.9, at: 200)
        #expect(!full.isDaily)
    }

    @Test("Zoom: pinching out does the opposite")
    func pinchOut() {
        var lens = RiverLens(width: 402, dayCount: 31)
        lens.show(daily: true, from: 14)
        lens = settled(lens)
        #expect(abs(lens.offset - 14) < 0.001)
        lens.beginPinch(at: 200)
        lens.pinch(scale: 0.5, at: 200)
        #expect(lens.isDaily)
        lens.endPinch(speed: 0)
        #expect(!lens.isDaily)
        lens = settled(lens)
        #expect(lens.zoom == 0 && lens.offset == 0)
    }

    @Test("Zoom: dragging along the days stops at the month's ends", arguments: [(5_000.0, 0.0), (-5_000, 24), (-101, 16)])
    func dragDays(distance: Double, first: Double) {
        var lens = RiverLens(width: 402, dayCount: 31)
        lens.show(daily: true, from: 14)
        lens = settled(lens)
        lens.beginDrag()
        lens.drag(by: distance)
        lens.endDrag(speed: 0)
        #expect(abs(settled(lens).offset - first) < 0.001)
    }

    @Test("Budget: pace compares with spending the same every day")
    func pace() throws {
        let data = try Fixture()
        data.paySchedule()
        data.charge("Store", 100, day(12, 3), category: data.group("Food", budget: 400))
        let group = try #require(try data.engine().streamPlan().spending.first)
        #expect(BudgetStreams.paceText(group, pace: 0.5) == "$100 under pace")
        #expect(BudgetStreams.paceText(group, pace: 0.1) == "$60 over pace")
        #expect(BudgetStreams.paceText(group, pace: 0.25) == "On pace")
    }

    // MARK: Goals

    private func goals(_ shift: GoalStreams.Shift? = nil) throws -> (streams: GoalStreams, goals: [Goal]) {
        let data = try Fixture()
        data.paySchedule(savingsRate: 0.2)
        let trip = data.goal("Trip", perPaycheck: 100), car = data.goal("Car", perPaycheck: 60)
        car.sortOrder = 1
        let engine = try data.engine()
        return (GoalStreams(goals: engine.goals.sorted { $0.sortOrder < $1.sortOrder }, plan: engine.streamPlan(), paychecks: engine.paychecksPerMonth, shift: shift), [trip, car])
    }

    @Test("Goals: dragging an edge moves money across it without changing the total")
    func shift() throws {
        let before = try goals()
        let left = try #require(before.streams.goals.first), right = try #require(before.streams.goals.last)
        var after = before.streams
        after.shift = .init(from: left.id, to: right.id, amount: 25)
        #expect(after.goals.map(\.perPaycheck) == [125, 35])
        #expect(after.monthly == before.streams.monthly)
        #expect(before.streams.monthly == 960, "20% of $4,800, including what no goal has claimed")
        #expect(after.items.last?.id == GoalStreams.openID)
    }

    @Test("Goals: neither side of an edge can go below nothing", arguments: [(-500.0, -100.0), (500, 60), (13, 15), (-12, -10), (1, 0)])
    func limits(amount: Double, expected: Double) {
        #expect(GoalStreams.stepped(amount, left: 100, right: 60) == expected)
    }

    @Test("Goals: the edge stays under the finger")
    func tracksFinger() throws {
        let (streams, _) = try goals()
        let handle = try #require(streams.handles(width: 390).first)
        var moved = streams
        moved.shift = .init(from: handle.left.id, to: handle.right.id, amount: 20 * streams.dollarsPerPoint(width: 390))
        #expect(abs((moved.handles(width: 390).first?.x ?? 0) - handle.x - 20) < 0.01)
    }

    @Test("Goals: a goal that would take centuries has no date, and answers quickly")
    func farAway() throws {
        let data = try Fixture()
        data.paySchedule()
        let goal = data.goal("House", perPaycheck: 0.01, target: 1_000_000)
        #expect(try data.engine().projectedCompletion(for: goal, perPaycheck: 0.01) == nil)
        #expect(try data.engine().projectedCompletion(for: goal, perPaycheck: 5_000) != nil)
    }

    // MARK: Accounts

    @Test("Accounts: what you have splits exactly into yours and owed")
    func accounts() {
        let streams = AccountStreams(accounts: [
            Account(name: "Checking", kind: .checking, balance: 2_000), Account(name: "Overdrawn", kind: .checking, balance: -100),
            Account(name: "Card", kind: .creditCard, balance: 400)
        ], page: 0)
        let ribbons = streams.scene(width: 390).ribbons
        #expect(streams.have == 2_000)
        #expect(streams.owed == 500)
        #expect(ribbons.first { $0.id == "yours" }?.value == "$1,500")
        #expect(ribbons.first { $0.id == "owed" }?.value == "$500")
    }

    @Test("Accounts: owing more than you have leaves a gap in the bar")
    func underwater() {
        let scene = AccountStreams(accounts: [Account(name: "Checking", kind: .checking, balance: 250), Account(name: "Card", kind: .creditCard, balance: 1_000)], page: 0).scene(width: 390)
        #expect(scene.source.covered == 0.25)
        #expect(scene.source.shortLabel == "$750 short")
        #expect(!scene.ribbons.contains { $0.id == "yours" })
        #expect(AccountStreams(accounts: [], page: 0).scene(width: 390).ribbons.isEmpty)
    }

    // MARK: Sort

    @Test("Sort: the suggestion always gets a lane, and lanes keep their order")
    func lanes() throws {
        let data = try Fixture()
        let groups = (0..<6).map { data.group("Group \($0)", budget: 0, order: $0) }
        let uses = [groups[4].id: 9, groups[1].id: 5, groups[2].id: 3]
        #expect(SortStreams.choose(from: groups, uses: uses, including: nil).map(\.name) == ["Group 1", "Group 2", "Group 4"])
        #expect(SortStreams.choose(from: groups, uses: uses, including: groups[5]).map(\.name) == ["Group 1", "Group 4", "Group 5"])
        #expect(SortStreams.choose(from: [groups[0]], uses: [:], including: nil).count == 1)
    }

    @Test("Sort: a drag points along the lanes and stops at the ends", arguments: [(0.0, 1), (40, 2), (-40, 0), (500, 3), (-500, 0)])
    func aim(drag: Double, lane: Int) {
        #expect(SortStreams.lane(from: 1, drag: drag, count: 4) == lane)
    }
}
