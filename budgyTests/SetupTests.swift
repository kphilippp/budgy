import Foundation
import Testing
@testable import budgy

@Suite("Setup and payday streams")
struct SetupTests {
    private let space = StageSpace(width: 390, top: 300, floor: 700, bottom: 840)

    @Test("Paycheck drag: every round amount survives a trip to its position and back", arguments: [200.0, 850, 1_225, 2_400, 3_975, 6_350, 12_000])
    func payRoundTrip(amount: Double) {
        #expect(SetupStreams.pay(at: SetupStreams.position(ofPay: amount)) == amount)
    }

    @Test("Paycheck drag stops at both ends")
    func payEnds() {
        #expect(SetupStreams.pay(at: -1) == 200)
        #expect(SetupStreams.pay(at: 2) == 12_000)
        #expect(SetupStreams.position(ofPay: 0) == 0)
        #expect(SetupStreams.position(ofPay: 90_000) == 1)
    }

    @Test("Keep: bills, spending and saving always add up to income")
    func splitAddsUp() {
        for rate in [0, 0.2, 0.6, 5] {
            let split = SetupStreams.Split(income: 5_000, bills: 1_500, rate: rate)
            #expect(abs(split.held + split.left + split.kept - 5_000) < 0.001)
        }
    }

    @Test("Keep: never takes money that bills need")
    func splitProtectsBills() {
        #expect(abs(SetupStreams.Split(income: 1_000, bills: 700, rate: 0.6).kept - 300) < 0.001)
        #expect(SetupStreams.Split(income: 1_000, bills: 1_400, rate: 0.5).kept == 0)
        #expect(SetupStreams.Split(income: 0, bills: 1_400, rate: 0.5).kept == 0)
    }

    @Test("Keep: the grip sits on the edge between spending and saving")
    func gripOnEdge() throws {
        let split = SetupStreams.Split(income: 5_000, bills: 1_500, rate: 0.25)
        let saving = try #require(SetupStreams.split(split, space).ribbons.first { $0.id == "saving" })
        #expect(abs(SetupStreams.edge(split, space).x - saving.x0) < 0.001)
    }

    @Test("Last step: the streams add up to checking, and Safe to Spend is the number above them", arguments: [6_000.0, 1_000])
    func lastStepAddsUp(cash: Double) throws {
        let bill = UpcomingCharge(name: "Rent", amount: 900, date: day(12, 16), source: .bill, systemImage: "house")
        let safe = SafeToSpendResult(untilDate: day(12, 18), cash: cash, cardOwed: 600, upcoming: [bill], expectedIncome: 0, paydaysBeforeDate: 0, goalReserve: 400, checkingBuffer: 500)
        let scene = SetupStreams.safe(safe, space), values = Dictionary(uniqueKeysWithValues: scene.ribbons.map { ($0.id, $0.value ?? "") })
        #expect(values["bills"] == 1_500.0.currencyWhole && values["saving"] == 400.0.currencyWhole && values["cushion"] == 500.0.currencyWhole)
        #expect(values["spending"] == (cash == 6_000 ? 3_600.0.currencyWhole : nil))
        #expect(scene.source.covered == (cash == 6_000 ? 1 : 1_000.0 / 2_400))
        #expect(SetupStreams.safe(nil, space).ribbons.allSatisfy { $0.value == nil })
    }

    @Test("Banks: empty channels until one connects, then real streams")
    func banks() {
        let empty = SetupStreams.banks([], found: "", space)
        #expect(empty.ribbons.count == 2 && empty.ribbons.allSatisfy { !$0.flows })
        let many = SetupStreams.banks((0..<6).map { .init(id: "\($0)", name: "Bank \($0)") }, found: "6 accounts", space)
        #expect(many.ribbons.contains { $0.title == "3 more" })
        #expect(!many.ribbons.contains { !$0.flows })
    }

    @Test("Payday: the paycheck is fully split at every step")
    func paydaySplits() {
        for step in PaydayStreams.Step.allCases {
            let streams = PaydayStreams(paycheck: 2_400, savings: 792, bills: 500, step: step, hasMoved: true)
            let top = streams.scene(space).ribbons.reduce(0) { $0 + $1.w0 }
            #expect(abs(top - space.inner) < 0.001)
        }
        #expect(PaydayStreams(paycheck: 2_400, savings: 792, bills: 500, step: .room, hasMoved: true).rest == 1_108)
    }

    @Test("Payday: bills bigger than the check use what's left and say how much isn't covered")
    func paydayShort() {
        let streams = PaydayStreams(paycheck: 1_000, savings: 330, bills: 900, step: .bills, hasMoved: true)
        #expect(streams.covered == 670)
        #expect(streams.uncovered == 230)
        #expect(streams.rest == 0)
    }

    @Test("Bills Budgy found are held back before anyone confirms them, and released if they're not real")
    func foundBills() throws {
        let data = try Fixture()
        data.paySchedule()
        let rent = data.bill("Rent", 1_250, due: day(12, 16))
        data.bill("Phone", 60, due: day(12, 17))
        data.bill("Water", 40, due: day(12, 28)).needsReview = true
        data.bill("Transfer", 100, due: day(12, 16), kind: .payYourselfFirst).needsReview = true
        let confirmed = try data.engine().safeToSpend()

        rent.needsReview = true
        let found = try data.engine().safeToSpend()
        #expect(found.upcoming.map(\.name) == ["Rent", "Phone"], "Water is due after payday; transfers wait for you")
        #expect(found.amount == confirmed.amount, "Confirming a bill doesn't change the number")
        #expect(found.foundReserve == 1_250)
        #expect(confirmed.foundReserve == 0)

        rent.needsReview = false
        rent.isActive = false
        let removed = try data.engine().safeToSpend()
        #expect(removed.amount == found.amount + 1_250)
    }

    @Test("Payday: savings stay an outline until you've moved them")
    func paydayWaiting() throws {
        func saving(_ moved: Bool) throws -> Ribbon {
            try #require(PaydayStreams(paycheck: 2_400, savings: 792, bills: 0, step: .saving, hasMoved: moved).scene(space).ribbons.first { $0.id == "saving" })
        }
        let waiting = try saving(false), moved = try saving(true)
        #expect(waiting.fill == 0)
        #expect(moved.fill == 1)
    }
}
