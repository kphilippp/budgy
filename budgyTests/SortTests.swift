import Foundation
import SwiftData
import Testing
@testable import budgy

@MainActor
@Suite("Sort")
struct SortTests {
    private let data: Fixture
    private let food: budgy.Category, fun: budgy.Category

    init() throws {
        data = try Fixture()
        food = data.group("Food", budget: 0, order: 1)
        fun = data.group("Fun", budget: 0, order: 0)
    }

    private func waiting(_ place: String, _ amount: Double, _ date: Date, in group: budgy.Category? = nil) -> Transaction {
        let charge = data.charge(place, amount, date, category: group)
        charge.needsCategoryReview = true
        return charge
    }

    private func rules() throws -> [String: UUID?] {
        Dictionary(uniqueKeysWithValues: try data.context.fetch(FetchDescriptor<MerchantRule>()).map { ($0.merchantKey, $0.categoryID) })
    }

    @Test("Purchases pile up by group, in the groups' order, with the ones that need one last")
    func piles() {
        let all = [waiting("Mystery", 9, day(12, 9)), waiting("Cuppa", 4, day(12, 1), in: food), waiting("Deli", 12, day(12, 5), in: food),
                   waiting("Cuppa", 6, day(12, 8), in: food), waiting("Arcade", 20, day(12, 2), in: fun)]
        let piles = SortPile.all(from: all)
        #expect(piles.map { $0.group?.name } == ["Fun", "Food", nil])
        #expect(piles[1].purchases.map(\.amount) == [6, 4, 12], "A place stays together, newest first")
        #expect(piles[1].places == ["Cuppa", "Deli"] && piles[1].total == 22)
        #expect(SortPile.all(from: []).isEmpty)
    }

    @Test("Moving leaves a purchase waiting, approving files it, and each undo takes back one step")
    func steps() throws {
        let cuppa = waiting("Cuppa", 4, day(12, 1), in: food), deli = waiting("Deli", 12, day(12, 5))
        let all = [cuppa, deli]
        let moved = SortStep.move([deli], to: fun, context: data.context)
        #expect(deli.category === fun && deli.needsCategoryReview)
        let approved = SortStep.approve(all, waiting: all, context: data.context)
        #expect(!cuppa.needsCategoryReview && !deli.needsCategoryReview)
        #expect(try rules() == ["cuppa": food.id, "deli": fun.id])
        approved.undo(context: data.context)
        #expect(cuppa.needsCategoryReview && deli.needsCategoryReview && deli.category === fun)
        #expect(try rules().isEmpty)
        moved.undo(context: data.context)
        #expect(deli.category == nil)
    }

    @Test("Only places that all went one way are remembered")
    func learning() {
        let mixed = [waiting("Shop", 4, day(12, 1), in: food), waiting("Shop", 5, day(12, 2), in: fun)]
        let half = [waiting("Market", 4, day(12, 1), in: food), waiting("Market", 5, day(12, 2))]
        let friend = waiting("VENMO *JORDAN", 30, day(12, 3), in: fun), sure = waiting("Cuppa", 4, day(12, 1), in: food)
        let learned = SortStep.places(toLearnFrom: mixed + [half[0], friend, sure], waiting: mixed + half + [friend, sure])
        #expect(learned.mapValues(\.name) == ["cuppa": "Food"])
    }

    @Test("Undo brings back what a place used to mean")
    func oldRule() throws {
        data.context.insert(MerchantRule(merchantKey: "cuppa", categoryID: fun.id, kind: .expense))
        let cuppa = waiting("Cuppa", 4, day(12, 1), in: food)
        let step = SortStep.approve([cuppa], waiting: [cuppa], context: data.context)
        #expect(try rules() == ["cuppa": food.id])
        step.undo(context: data.context)
        #expect(try rules() == ["cuppa": fun.id])
    }

    @Test("Approving never files a purchase without a group")
    func unplaced() {
        let mystery = waiting("Mystery", 9, day(12, 9))
        _ = SortStep.approve([mystery], waiting: [mystery], context: data.context)
        #expect(mystery.needsCategoryReview)
    }

    @Test("Not spending takes it out of the budget, and undo puts it back in its group")
    func notSpending() {
        let charge = waiting("Cuppa", 4, day(12, 1), in: food)
        let step = SortStep.notSpending(charge, context: data.context)
        #expect(charge.kind == .transfer && charge.category == nil && !charge.needsCategoryReview)
        step.undo(context: data.context)
        #expect(charge.kind == .expense && charge.category === food && charge.needsCategoryReview)
    }
}
