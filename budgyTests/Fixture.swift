import Foundation
import SwiftData
@testable import budgy

func day(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
    Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
}

/// A small in-memory account to test money math against. "Today" is always December 14, 2026.
struct Fixture {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let now = day(12, 14)

    init() throws {
        container = try ModelContainer(for: Schema(BudgySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    @discardableResult
    func charge(_ merchant: String, _ amount: Double, _ date: Date, kind: TransactionKind = .expense, plaid: String = "", category: budgy.Category? = nil, item: RecurringItem? = nil) -> Transaction {
        let transaction = Transaction(name: merchant, merchant: merchant, amount: amount, date: date, kind: kind)
        transaction.plaidCategory = plaid
        context.insert(transaction)
        transaction.category = category
        transaction.recurringItem = item
        return transaction
    }

    @discardableResult
    func group(_ name: String, budget: Double, role: String = "", order: Int = 0) -> budgy.Category {
        let category = budgy.Category(name: name, systemImage: "tag.fill", colorName: "blue", monthlyBudget: budget, sortOrder: order)
        category.systemRole = role
        context.insert(category)
        return category
    }

    @discardableResult
    func bill(_ name: String, _ amount: Double, due: Date, frequency: Frequency = .monthly, kind: RecurringKind = .bill) -> RecurringItem {
        let item = RecurringItem(name: name, amount: amount, frequency: frequency, kind: kind, nextDueDate: due, matchText: name.merchantKey)
        context.insert(item)
        return item
    }

    @discardableResult
    func goal(_ name: String, perPaycheck: Double, target: Double = 5_000) -> Goal {
        let goal = Goal(name: name, systemImage: "star.fill", colorName: "blue", targetAmount: target, contributionPerPaycheck: perPaycheck)
        context.insert(goal)
        return goal
    }

    /// $2,400 every two weeks; the budget month starts on the 1st.
    func paySchedule(savingsRate: Double = 0) {
        let schedule = PaySchedule(employerName: "Acme", frequency: .biweekly, anchorPayDate: day(12, 4), estimatedAmount: 2_400)
        schedule.savingsRate = savingsRate
        schedule.budgetCycleDay = 1
        context.insert(schedule)
    }

    func engine() throws -> FinanceEngine {
        try context.save()
        var engine = FinanceEngine.fetch(from: context)
        engine.now = now
        return engine
    }

    func detected(existing: [RecurringItem] = []) throws -> [RecurringDetector.Candidate] {
        try context.save()
        return RecurringDetector().detect(in: try context.fetch(FetchDescriptor<Transaction>()), existing: existing, now: now)
    }
}
