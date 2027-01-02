import Foundation
import Testing
@testable import budgy

@Suite("The month as streams")
struct StreamPlanTests {
    @Test("Every dollar of income lands in exactly one stream")
    func incomeIsFullyAccountedFor() throws {
        let data = try Fixture()
        data.paySchedule()
        data.bill("Rent", 1_350, due: day(12, 20))
        data.group("Groceries", budget: 600)
        data.goal("Japan trip", perPaycheck: 100)
        let plan = try data.engine().streamPlan()
        #expect(plan.income == 4_800)
        #expect(plan.billsTotal == 1_350)
        #expect(plan.spendingTotal == 600)
        #expect(plan.savingTotal == 200)
        #expect(plan.billsTotal + plan.spendingTotal + plan.savingTotal + plan.unplanned == plan.income)
        #expect(plan.overBy == 0)
    }

    @Test("Planning more than you earn is reported, not hidden")
    func overIncome() throws {
        let data = try Fixture()
        data.paySchedule()
        data.bill("Rent", 4_000, due: day(12, 20))
        data.group("Groceries", budget: 1_000)
        let plan = try data.engine().streamPlan()
        #expect(plan.overBy == 200)
        #expect(plan.unplanned == 0)
    }

    @Test("Overspending a group widens its stream")
    func overspentGroup() throws {
        let data = try Fixture()
        data.paySchedule()
        let dining = data.group("Dining Out", budget: 100)
        data.charge("Ramen", 160, day(12, 5), category: dining)
        let stream = try #require(data.engine().streamPlan().spending.first)
        #expect(stream.isOver)
        #expect(stream.amount == 160)
        #expect(stream.left == -60)
    }

    @Test("Bills show as paid, due, or expected")
    func billStatus() throws {
        let data = try Fixture()
        data.paySchedule()
        let phone = data.bill("Phone", 65, due: day(1, 3, year: 2027))
        data.charge("Phone", 70, day(12, 3), item: phone)
        data.bill("Electric", 92, due: day(12, 16))
        data.bill("Water", 45, due: day(12, 8))
        let bills = try data.engine().streamPlan().bills
        func bill(_ name: String) throws -> StreamPlan.Stream { try #require(bills.first { $0.name == name }) }
        #expect(try bill("Phone").status == .paid)
        #expect(try bill("Phone").planned == 70, "What was really charged replaces the estimate")
        #expect(try bill("Electric").status == .due(day(12, 16)))
        #expect(try bill("Water").status == .expected(day(12, 8)))
    }

    @Test("Ticking off a bill pays it once, even if the bank charge shows up later")
    func markPaid() throws {
        let data = try Fixture()
        data.paySchedule()
        let rent = data.bill("Rent", 1_350, due: day(12, 20))
        rent.markPaid(due: day(12, 20))
        #expect(rent.nextDueDate == day(1, 20, year: 2027))
        let ticked = try #require(data.engine().streamPlan().bills.first)
        #expect(ticked.status == .paid)
        #expect(ticked.isMarkedPaid)
        #expect(ticked.actual == 1_350)

        data.charge("Rent", 1_350, day(12, 21), item: rent)
        let matched = try #require(data.engine().streamPlan().bills.first)
        #expect(!matched.isMarkedPaid)
        #expect(matched.planned == 1_350)
    }

    @Test("Unticking a bill puts it back as it was")
    func undoMarkPaid() throws {
        let data = try Fixture()
        data.paySchedule()
        let rent = data.bill("Rent", 1_350, due: day(12, 20))
        rent.markPaid(due: day(12, 20))
        rent.undoMarkPaid(due: day(12, 20), now: data.now)
        let bill = try #require(data.engine().streamPlan().bills.first)
        #expect(rent.nextDueDate == day(12, 20))
        #expect(bill.status == .due(day(12, 20)))
        #expect(bill.actual == 0)
    }

    @Test("A bill whose day passed can still be ticked off")
    func markOverdue() throws {
        let data = try Fixture()
        data.paySchedule()
        // Housekeeping has already moved it on to January.
        let water = data.bill("Water", 45, due: day(1, 8, year: 2027))
        #expect(try data.engine().streamPlan().bills.first?.status == .expected(day(12, 8)))
        water.markPaid(due: day(12, 8))
        #expect(try data.engine().streamPlan().bills.first?.status == .paid)
        #expect(water.nextDueDate == day(1, 8, year: 2027))
    }

    @Test("Bills known only by their group still land in Bills, once")
    func billsGroup() throws {
        let data = try Fixture()
        data.paySchedule()
        let bills = data.group("Bills & Utilities", budget: 500, role: CategoryRole.bills)
        let rent = data.bill("Internet", 70, due: day(1, 2, year: 2027))
        data.charge("Internet", 70, day(12, 2), category: bills, item: rent)
        data.charge("One-off phone bill", 80, day(12, 9), category: bills)
        let plan = try data.engine().streamPlan()
        #expect(plan.billsTotal == 500)
        #expect(plan.spending.isEmpty)
        #expect(plan.bills.first { $0.name == "Other bills" }?.actual == 80)
    }

    @Test("Found bills count before you confirm them, and say so")
    func unreviewed() throws {
        let data = try Fixture()
        data.paySchedule()
        data.bill("Netflix", 15, due: day(12, 20), kind: .subscription).needsReview = true
        let stream = try #require(data.engine().streamPlan().bills.first)
        #expect(stream.needsReview)
        #expect(stream.planned == 15)
    }

    @Test("Goals count toward the savings rate, not on top of it")
    func savingsRate() throws {
        let data = try Fixture()
        data.paySchedule(savingsRate: 0.25)
        data.goal("Emergency fund", perPaycheck: 200)
        let plan = try data.engine().streamPlan()
        #expect(plan.savingTotal == 1_200)
        #expect(plan.saving.map(\.name) == ["Emergency fund", "Not assigned yet"])
    }

    @Test("Unsorted purchases get their own stream")
    func unsorted() throws {
        let data = try Fixture()
        data.paySchedule()
        data.charge("Mystery shop", 25, day(12, 10))
        #expect(try data.engine().streamPlan().spending.map(\.name) == ["To sort"])
    }

    @Test("Agrees with the totals Today already shows")
    func matchesMonthlySpend() throws {
        let data = try Fixture()
        data.paySchedule()
        let groceries = data.group("Groceries", budget: 600)
        let bills = data.group("Bills & Utilities", budget: 0, role: CategoryRole.bills)
        data.charge("Costco", 118, day(12, 4), category: groceries)
        data.charge("Phone company", 65, day(12, 5), category: bills)
        data.charge("Costco", -18, day(12, 6), kind: .refund, category: groceries)
        data.bill("Rent", 1_350, due: day(12, 20))
        let engine = try data.engine()
        let plan = engine.streamPlan(), month = engine.monthlySpend()
        #expect(plan.spent + 65 == month.spent)
        #expect(plan.billsTotal - 65 == month.bills + month.subscriptions)
        #expect(plan.income == month.income)
    }

    @Test("An empty account doesn't break anything")
    func empty() throws {
        let plan = try Fixture().engine().streamPlan()
        #expect(plan.committed == 0)
        #expect(plan.overBy == 0)
    }

    @Test("Pace covers the days gone by, today included")
    func pace() throws {
        let data = try Fixture()
        data.paySchedule()
        #expect(try data.engine().streamPlan().pace == 14.0 / 31.0)
    }
}
