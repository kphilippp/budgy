import Foundation
import Testing
@testable import budgy

@Suite("Budget, Sort, Goals and Accounts streams")
struct StreamPagesTests {
    // MARK: Budget

    @Test("Budget: a stream is solid as far as it's spent, and overspending is marked")
    func budgetFill() throws {
        let data = try Fixture()
        data.paySchedule()
        let food = data.group("Food", budget: 400), fun = data.group("Fun", budget: 100, order: 1)
        data.charge("Store", 100, day(12, 3), category: food)
        data.charge("Show", 125, day(12, 4), category: fun)
        let streams = BudgetStreams(plan: try data.engine().streamPlan(), selection: nil, page: 0, isCurrentMonth: true)
        let ribbons = Dictionary(uniqueKeysWithValues: streams.scene(width: 390).ribbons.map { ($0.title, $0) })
        #expect(streams.left == 275)
        #expect(ribbons["Food"]?.fill == 0.25)
        #expect(ribbons["Food"]?.value == "$300")
        #expect(ribbons["Fun"]?.fill == 1)
        #expect(ribbons["Fun"]?.isValueNegative == true)
        #expect(abs((ribbons["Fun"]?.overFraction ?? 0) - 0.2) < 0.001)
    }

    @Test("Budget: opening any group turns to the page its stream is on")
    func budgetPages() throws {
        let data = try Fixture()
        data.paySchedule()
        for index in 0..<11 { data.group("Group \(index)", budget: Double(100 + index), order: index) }
        let plan = try data.engine().streamPlan()
        for group in plan.spending {
            let streams = BudgetStreams(plan: plan, selection: group.id, page: BudgetStreams.page(of: group.id, in: plan), isCurrentMonth: true)
            let ribbons = streams.scene(width: 390).ribbons
            let open = try #require(ribbons.first { $0.id == group.id && $0.isSelected })
            #expect(abs(open.w1 - 171) < 0.001, "It takes half the room")
            #expect(ribbons.allSatisfy { !$0.showsLabel && $0.w1 >= 24 }, "The list below names it")
            #expect(abs((ribbons.last.map { $0.x1 + $0.w1 } ?? 0) - 366) < 0.001, "The rest fill what's left")
        }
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
