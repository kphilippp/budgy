import Foundation
import SwiftData
import Testing
@testable import budgy

@Suite("Starting over", .serialized)
struct StartOverTests {
    @Test("Keeps banks and what they sent, and erases everything set up by hand")
    func startOver() throws {
        let data = try Fixture()
        let context = data.context
        let old = data.group("My own group", budget: 999)
        data.paySchedule()
        data.goal("Trip", perPaycheck: 50)
        let rent = data.bill("Rent", 1_200, due: day(12, 20))
        context.insert(MerchantRule(merchantKey: "safeway", categoryID: old.id, kind: .expense))
        context.insert(PlaidItem(itemID: "item-1", institutionName: "Chase", isInvestments: false))
        let checking = Account(name: "Checking", kind: .checking, balance: 900)
        checking.plaidAccountID = "account-1"
        checking.plaidItemID = "item-1"
        checking.isHidden = true
        let closed = Account(name: "Closed bank", kind: .checking, balance: 5)
        [checking, closed, Account(name: "Cash", kind: .checking, balance: 40)].forEach(context.insert)

        let groceries = data.charge("Safeway", 60, day(12, 5), plaid: "FOOD_AND_DRINK_GROCERIES", category: old, item: rent)
        groceries.plaidTransactionID = "t1"
        groceries.account = checking
        groceries.notes = "party"
        let past = data.charge("Shell", 30, day(10, 5), plaid: "TRANSPORTATION_GAS", category: old)
        past.plaidTransactionID = "t2"
        past.account = closed
        data.charge("Typed in", 10, day(12, 6), category: old)
        CreditScore.record(700, on: day(12, 1), in: context)
        try context.save()

        StartOver.run(context: context)

        #expect(try context.fetch(FetchDescriptor<PlaidItem>()).map(\.itemID) == ["item-1"])
        #expect(try Set(context.fetch(FetchDescriptor<Account>()).map(\.name)) == ["Checking", "Closed bank"])
        #expect(!checking.isHidden)
        #expect(try Set(context.fetch(FetchDescriptor<Transaction>()).map(\.plaidTransactionID)) == ["t1", "t2"])
        #expect(groceries.category?.name == "Groceries")
        #expect(groceries.recurringItem == nil && groceries.notes.isEmpty)
        #expect(past.category?.name == "Gas & Transportation")
        #expect(try context.fetchCount(FetchDescriptor<Goal>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<CreditScore>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PaySchedule>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<MerchantRule>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RecurringItem>()) == 0)
        #expect(try !context.fetch(FetchDescriptor<budgy.Category>()).contains { $0.name == "My own group" })
    }

    @Test("Plaid's broad category comes from its detailed one", arguments: [
        ("FOOD_AND_DRINK_COFFEE", "FOOD_AND_DRINK"), ("TRANSFER_OUT_SAVINGS", "TRANSFER_OUT"), ("INCOME_WAGES", "INCOME"), ("", ""), ("SOMETHING_NEW", "")
    ])
    func primary(detailed: String, expected: String) {
        #expect(Categorizer.primary(of: detailed) == expected)
    }

    @Test("What a price leaves after Apple, Plaid and the fixed costs")
    func costs() {
        let costs = RunningCosts(price: 10, banksPerPerson: 2, people: 10)
        #expect(abs(costs.kept - 7.90) < 0.001)
        #expect(abs(RunningCosts.fixed - 13.25) < 0.001)
        #expect(abs(costs.profit - 65.75) < 0.001)
        #expect(costs.breakEven == 2)
        #expect(RunningCosts(price: 1.99, banksPerPerson: 10, people: 1).breakEven == nil)
    }
}
