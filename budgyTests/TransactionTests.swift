import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import budgy

@Suite("Transactions")
struct TransactionTests {
    @Test("Today and Transactions say the same total: bills in, refunds taken off")
    func sameTotal() throws {
        let data = try Fixture()
        data.paySchedule()
        let fun = data.group("Fun", budget: 100), rent = data.bill("Rent", 900, due: day(1, 1, year: 2027))
        data.charge("Shop", 250, day(12, 5), category: fun)
        data.charge("Tickets", -700, day(12, 6), kind: .refund, category: fun)
        data.charge("Rent", 900, day(12, 1), kind: .transfer, item: rent)
        data.charge("To savings", 300, day(12, 1), kind: .transfer)
        let engine = try data.engine(), plan = engine.streamPlan()
        #expect(plan.out == 1_150 && plan.back == 700 && plan.spentWithBills == 450)
        #expect(plan.spent + 900 == plan.spentWithBills)
        #expect(TransactionStreams.parts(of: engine.transactions).map(\.name) == ["Bills", "Fun"])
        #expect(engine.transactions.count { TransactionStreams.id(for: $0) == fun.id.uuidString } == 2, "Filtering a group keeps its refunds")
    }

    @Test("A store refund on a card lowers spending; paying the card off doesn't")
    func cardRefunds() throws {
        let data = try Fixture()
        let shopping = data.group("Shopping", budget: 0)
        let categorizer = Categorizer(categories: [shopping], rules: [MerchantRule(merchantKey: "target", categoryID: shopping.id, kind: .expense)])
        func result(_ name: String, _ primary: String) -> Categorizer.Result {
            categorizer.categorize(name: name, merchant: "", amount: -40, plaidPrimary: primary, plaidDetailed: "", accountKind: .creditCard)
        }
        #expect(result("Amazon", "GENERAL_MERCHANDISE").kind == .refund)
        #expect(result("Amazon", "GENERAL_MERCHANDISE").category === shopping)
        #expect(result("Target", "").kind == .refund, "A place you've sorted")
        for payment in [result("Payment Thank You", "LOAN_PAYMENTS"), result("Payment Thank You", "GENERAL_SERVICES"), result("Online transfer", "TRANSFER_IN"), result("Mystery", "")] {
            #expect(payment.kind == .creditCardPayment)
        }

        let card = Account(name: "Card", kind: .creditCard, balance: 0)
        data.context.insert(card)
        let old = data.charge("Amazon", -40, day(12, 3), kind: .creditCardPayment, plaid: "GENERAL_MERCHANDISE_ONLINE_MARKETPLACES")
        let payment = data.charge("Payment Thank You", -400, day(12, 3), kind: .creditCardPayment, plaid: "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT")
        let sorted = data.charge("Target", -12, day(12, 3), category: shopping)
        for charge in [old, payment, sorted] { charge.plaidTransactionID = charge.displayName; charge.account = card }
        categorizer.fixRefunds(in: [old, payment, sorted])
        #expect(old.kind == .refund && old.category === shopping)
        #expect(payment.kind == .creditCardPayment)
        #expect(sorted.kind == .refund && sorted.spendingAmount == -12)
    }

    @Test("A pending charge pays its bill once, and moves the due date only when it posts")
    func pendingBill() throws {
        let data = try Fixture()
        data.paySchedule()
        let item = data.bill("Rocket Money", 7, due: day(12, 15), kind: .subscription), other = data.group("Other", budget: 50)
        let charge = data.charge("Rocket Money", 7.46, day(12, 13), category: other)
        charge.plaidTransactionID = "p1"
        charge.isPending = true
        RecurringDetector().link([charge], to: [item], categories: [other])
        #expect(charge.recurringItem === item)
        #expect(item.nextDueDate == day(12, 15) && item.amount == 7)
        let plan = try data.engine().streamPlan()
        #expect(plan.spent == 0 && plan.bills.first?.status == .paid)
        #expect(abs(plan.billsTotal - 7.46) < 0.001, "Counted once")

        // The posted one arrives already sorted, because it takes over what the pending one was.
        charge.isPending = false
        for _ in 0..<2 { RecurringDetector().link([charge], to: [item], categories: [other]) }
        #expect(item.nextDueDate == day(1, 15, year: 2027) && item.amount == 7.46)
        #expect(try data.engine().streamPlan().bills.first?.status == .paid)
    }

    @Test("A purchase someone chose not to count stays that way")
    func notCounted() throws {
        let data = try Fixture()
        let item = data.bill("Gym", 40, due: day(12, 20))
        let charge = data.charge("Gym", 40, day(12, 13), kind: .transfer, plaid: "PERSONAL_CARE_GYMS_AND_FITNESS_CENTERS")
        charge.plaidTransactionID = "g1"
        RecurringDetector().link([charge], to: [item], categories: [])
        #expect(charge.recurringItem == nil)
    }

    @Test("Moving changes one purchase, Always changes the place, and Undo puts everything back")
    func moving() throws {
        let data = try Fixture()
        let food = data.group("Food", budget: 0), fun = data.group("Fun", budget: 0, order: 1)
        let first = data.charge("Cuppa", 7, day(12, 1), category: food), second = data.charge("Cuppa", 5, day(12, 2))
        second.needsCategoryReview = true
        data.context.insert(MerchantRule(merchantKey: "cuppa", categoryID: food.id, kind: .expense))
        try data.context.save()
        func rules() throws -> [MerchantRule] { try data.context.fetch(FetchDescriptor<MerchantRule>()) }

        var move = GroupMove(first, to: fun, context: data.context)
        #expect(first.category === fun && second.category == nil)
        move.always(context: data.context)
        #expect(second.category === fun && !second.needsCategoryReview)
        #expect(try rules().map(\.categoryID) == [fun.id])
        move.undo(context: data.context)
        #expect(first.category === food && second.category == nil && second.needsCategoryReview)
        #expect(try rules().map(\.categoryID) == [food.id])
    }

    @Test("The fan offers the other groups, or the most used ones when there are many")
    func choices() throws {
        let data = try Fixture()
        let groups = (0..<9).map { data.group("Group \($0)", budget: 0, order: $0) }
        let purchase = data.charge("Shop", 5, day(12, 1), category: groups[8])
        #expect(MoveMenu.choices(for: purchase, from: Array(groups.suffix(4)), uses: [:]).map(\.name) == ["Group 5", "Group 6", "Group 7"])
        let uses = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($1.id, $0) })
        #expect(MoveMenu.choices(for: purchase, from: groups, uses: uses).map(\.name) == ["Group 3", "Group 4", "Group 5", "Group 6", "Group 7"])
    }

    @Test("Wherever you hold, every choice is on screen, clear of its neighbors, and can be pointed at",
          arguments: [CGPoint(x: 12, y: 500), CGPoint(x: 200, y: 500), CGPoint(x: 396, y: 500), CGPoint(x: 200, y: 190), CGPoint(x: 200, y: 780), CGPoint(x: 396, y: 780)], [1, 3, 4, 6])
    func fan(touch: CGPoint, count: Int) {
        let screen = CGRect(x: 0, y: 60, width: 402, height: 780), row = CGRect(x: 24, y: touch.y - 20, width: 354, height: 40)
        let ring = MoveRing(count: count, row: row, touch: touch, bounds: screen)
        #expect(ring.target(for: touch) == nil)
        for (index, point) in ring.points.enumerated() {
            #expect(CGRect(x: 0, y: 60, width: 402, height: 814).insetBy(dx: 18, dy: 18).contains(point))
            #expect(ring.target(for: point) == index)
            // Part of the way there is enough, unless the finger is on another one by then.
            let partway = CGPoint(x: touch.x + (point.x - touch.x) * 0.5, y: touch.y + (point.y - touch.y) * 0.5)
            let isOnAnother = ring.points.enumerated().contains { $0 != index && hypot($1.x - partway.x, $1.y - partway.y) < 26 }
            #expect(isOnAnother || ring.target(for: partway) == index)
            #expect(ring.title.y < point.y, "The name is always on top")
        }
        for (a, b) in zip(ring.points, ring.points.dropFirst() + ring.points.prefix(count > 2 ? 1 : 0)) { #expect(hypot(a.x - b.x, a.y - b.y) >= MoveRing.size) }
        let gaps = zip(ring.points, ring.points.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
        #expect(gaps.allSatisfy { abs($0 - gaps[0]) < 0.001 }, "Evenly spread")
        #expect(ring.target(for: CGPoint(x: ring.center.x, y: ring.center.y - 200)) == nil, "Far outside cancels")
    }
}
