import Foundation
import Testing
@testable import budgy

@Suite("Finding bills and subscriptions")
struct RecurringDetectorTests {
    @Test("Finds a steady monthly subscription")
    func steadyMonthly() throws {
        let data = try Fixture()
        for month in 9...12 { data.charge("Netflix", 15.49, day(month, 9, year: 2026)) }
        let found = try #require(data.detected().first)
        #expect(found.frequency == .monthly)
        #expect(found.kind == .subscription)
        #expect(found.charges.count == 4)
    }

    @Test("Finds each subscription when one company charges for several")
    func severalFromOneCompany() throws {
        let data = try Fixture()
        for month in 9...12 {
            data.charge("Apple", 2.99, day(month, 3, year: 2026))
            data.charge("Apple", 10.99, day(month, 11, year: 2026))
        }
        data.charge("Apple", 54.13, day(10, 20, year: 2026))
        #expect(try data.detected().map(\.amount).sorted() == [2.99, 10.99])
    }

    @Test("Still finds the second one after the first was added or dismissed", arguments: [true, false])
    func secondAfterFirst(isActive: Bool) throws {
        let data = try Fixture()
        for month in 9...12 {
            data.charge("Apple", 2.99, day(month, 3, year: 2026))
            data.charge("Apple", 10.99, day(month, 11, year: 2026))
        }
        let known = data.bill("Apple", 10.99, due: day(1, 11, year: 2027), kind: .subscription)
        known.isActive = isActive
        #expect(try data.detected(existing: [known]).map(\.amount) == [2.99])
    }

    @Test("Finds a power bill whose amount changes every month")
    func varyingUtility() throws {
        let data = try Fixture()
        for (month, amount) in [(9, 140.0), (10, 82), (11, 64), (12, 118)] {
            data.charge("City Power", amount, day(month, 6, year: 2026), plaid: "RENT_AND_UTILITIES_GAS_AND_ELECTRICITY")
        }
        #expect(try data.detected().map(\.kind) == [.bill])
    }

    @Test("Finds rent sent to a person every month")
    func rentThroughAnApp() throws {
        let data = try Fixture()
        for month in 9...12 {
            data.charge("Zelle to J Smith", 900, day(month, 1, year: 2026), kind: .transfer, plaid: "TRANSFER_OUT_TRANSFER_OUT_FROM_APPS")
        }
        #expect(try data.detected().map(\.kind) == [.bill])
    }

    @Test("Ignores money moved between your own accounts")
    func ownTransfers() throws {
        let data = try Fixture()
        for month in 9...12 {
            data.charge("Transfer to savings", 300, day(month, 2, year: 2026), kind: .transfer, plaid: "TRANSFER_OUT_ACCOUNT_TRANSFER")
        }
        #expect(try data.detected().isEmpty)
    }

    @Test("A weekly coffee is a habit, not a subscription")
    func habits() throws {
        let data = try Fixture()
        for week in 0..<8 {
            data.charge("Corner Coffee", 5.25, day(12, 11).addingTimeInterval(-Double(week) * 7 * 86_400), plaid: "FOOD_AND_DRINK_COFFEE")
        }
        #expect(try data.detected().isEmpty)
    }

    @Test("Uneven charges that only average out to monthly don't count")
    func unevenGaps() throws {
        let data = try Fixture()
        for date in [day(8, 1), day(8, 5), day(9, 4), day(11, 20), day(12, 1)] { data.charge("Hardware Store", 20, date) }
        #expect(try data.detected().isEmpty)
    }

    @Test("Skips something that stopped")
    func stopped() throws {
        let data = try Fixture()
        for month in 1...6 { data.charge("Planet Fitness", 24.99, day(month, 26, year: 2026)) }
        #expect(try data.detected().isEmpty)
    }

    @Test("Remembers the old price after an increase")
    func priceIncrease() throws {
        let data = try Fixture()
        for (month, amount) in [(8, 10.0), (9, 10), (10, 10), (11, 14), (12, 14)] { data.charge("Hulu", amount, day(month, 7, year: 2026)) }
        let found = try #require(data.detected().first)
        #expect(found.amount == 14)
        #expect(found.previousAmount == 10)
    }

    @Test("A new charge goes to the closest price from that company")
    func matchesClosestPrice() throws {
        let data = try Fixture()
        let storage = data.bill("Apple", 9.99, due: day(12, 20), kind: .subscription)
        let music = data.bill("Apple", 10.99, due: day(12, 20), kind: .subscription)
        let charge = data.charge("Apple", 10.99, day(12, 14))
        #expect(RecurringDetector().item(for: charge, in: [storage, music]) === music)
    }

    @Test("A high winter power bill still matches")
    func matchesVaryingBill() throws {
        let data = try Fixture()
        let power = data.bill("City Power", 64, due: day(12, 6))
        let charge = data.charge("City Power", 140, day(12, 6), plaid: "RENT_AND_UTILITIES_GAS_AND_ELECTRICITY")
        #expect(RecurringDetector().item(for: charge, in: [power]) === power)
    }

    @Test("Finds every bill in four months of realistic spending, and nothing else", arguments: [day(12, 14), day(10, 31), day(7, 8), day(3, 2)])
    func demoBank(today: Date) throws {
        let data = try Fixture()
        let categorizer = Categorizer(categories: [], rules: [])
        let dates = ISO8601DateFormatter()
        dates.formatOptions = .withFullDate
        dates.timeZone = .current
        for remote in DemoBankService.generate(through: today) {
            let merchant = remote.merchant_name ?? ""
            let kind = categorizer.categorize(name: remote.name, merchant: merchant, amount: remote.amount, plaidPrimary: remote.category_primary,
                                              plaidDetailed: remote.category_detailed, accountKind: .checking).kind
            data.charge(merchant.isEmpty ? remote.name : merchant, remote.amount, try #require(dates.date(from: remote.date)), kind: kind, plaid: remote.category_detailed)
        }
        let transactions = try data.engine().transactions
        let found = RecurringDetector().detect(in: transactions, existing: [], now: today)
        #expect(found.filter { $0.kind == .payYourselfFirst }.map(\.name) == ["Charles Schwab"])
        #expect(Set(found.filter { $0.kind == .bill }.map(\.name)) == ["Oakwood Apartments", "PG&E", "Verizon", "GEICO"])
        #expect(Set(found.filter { $0.kind == .subscription }.map(\.name)) == ["Netflix", "Spotify", "Apple iCloud", "Hulu", "ChatGPT", "YouTube Premium", "Planet Fitness"])
    }
}
