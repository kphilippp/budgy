import SwiftUI
import Testing
@testable import budgy

@Suite("Today's streams, splitting and running on into Budget")
struct BudgetFlowTests {
    private func streams(_ open: TodayStreams.Branch?) throws -> TodayStreams {
        let data = try Fixture()
        data.paySchedule()
        data.bill("Rent", 900, due: day(12, 20))
        for index in 0..<6 { data.charge("Shop \(index)", Double(20 + index), day(12, 5), category: data.group("Group \(index)", budget: 90, order: index)) }
        return TodayStreams(plan: try data.engine().streamPlan(), selection: open, page: 0)
    }

    @Test("Opening any stream never makes the picture taller, and its splits stay inside it", arguments: [nil] + TodayStreams.Branch.allCases)
    func height(open: TodayStreams.Branch?) throws {
        let scene = try streams(open).scene(width: 402)
        #expect(scene.height == TodayStreams.height)
        #expect(scene.ribbons.allSatisfy { $0.bottom <= TodayStreams.height + 0.001 && $0.x1 >= 23.999 && $0.x1 + $0.w1 <= 378.001 })
        for split in scene.ribbons where split.opensInPlace {
            let parent = try #require(scene.ribbons.first { $0.id == split.branch?.parent })
            #expect(split.x1 >= parent.x1 - 0.001 && split.x1 + split.w1 <= parent.x1 + parent.w1 + 0.001)
        }
    }

    @Test("The open stream gets most of the room, and the others stay wide enough to tap")
    func grows() throws {
        let scene = try streams(.spending).scene(width: 402)
        let tops = scene.ribbons.filter { !$0.opensInPlace }
        #expect(tops.filter(\.isSelected).allSatisfy { $0.w1 > 200 })
        #expect(tops.filter { !$0.isSelected }.allSatisfy { $0.w1 >= 42 })
        #expect(try streams(nil).scene(width: 402).ribbons.allSatisfy { !$0.opensInPlace })
    }

    @Test("A stream comes apart from the bottom up, and ends fully open")
    func comesApart() {
        for progress in stride(from: 0.0, through: 1, by: 0.05) {
            let open = stride(from: 0.0, through: 1, by: 0.1).map { StreamMath.zip(progress, up: $0) }
            #expect(zip(open, open.dropFirst()).allSatisfy { $0 >= $1 })
        }
        #expect(StreamMath.zip(0, up: 0) == 0 && StreamMath.zip(1, up: 1) == 1)
        #expect(StreamMath.zip(0.4, up: 0) > 0.9 && StreamMath.zip(0.4, up: 1) == 0)
    }

    /// A month with two busy weeks, a quiet one between them, and days still to come.
    private func water(_ time: Double) -> FlowWater {
        let halves = (0...118).map { step in
            let x = Double(step) * 3
            return 50 + 40 * StreamMath.smooth((90 - x) / 30) + 24 * (StreamMath.smooth((x - 150) / 30) - StreamMath.smooth((x - 240) / 30))
        }
        return FlowWater(time: time, start: .init(top: .init(start: 120, width: 130), topY: 266, landing: .init(start: 60, width: 250), landingY: 320, end: 398),
                         ceilings: (228, 232), course: RiverCourse(first: 24, last: 378, middle: 342, halves: halves, groupCount: 6))
    }

    @Test("Setting off, the water is exactly where Today left it")
    func setsOff() {
        let start = water(0), points = start.outline()
        #expect(start.lift == 0 && start.splits == 1 && start.ceiling == 228 && start.arrival == nil)
        #expect(abs((points.map(\.y).max() ?? 0) - 398) < 0.001)
        #expect(points.allSatisfy { $0.x >= 59.999 && $0.x <= 310.001 })
    }

    @Test("It ends with every color through, the plain water let go, and Today out of sight")
    func arrives() throws {
        let end = water(FlowWater.end), arrival = try #require(end.arrival)
        #expect(arrival.settled > 378 && arrival.groups.allSatisfy { $0 > 378 + RiverArrival.nose })
        #expect(398 - end.lift < 228 && end.splits == 0)
        #expect(FlowWater.moment(FlowWater.seconds) == FlowWater.end, "It has time to finish")
        #expect(FlowWater.moment(FlowWater.seconds - 0.1) < FlowWater.end, "And all of it is used")
    }

    @Test("No color shows before there's water under it")
    func colorsFollow() {
        for time in stride(from: 0.0, through: 0.9, by: 0.01) {
            let water = water(time)
            guard let front = water.arrival?.groups.max() else { continue }
            let reached = water.outline().filter { $0.y > 300 }.map(\.x)
            #expect((reached.min() ?? .infinity) <= max(front, 24) + 20 && (reached.max() ?? 0) >= min(front, 378) - 1)
        }
    }

    @Test("Once the river has filled, its width is the week's own and never changes again")
    func width() {
        for time in stride(from: 0.82, through: 1.3, by: 0.04) {
            let water = water(time), points = water.outline()
            for x in [60.0, 130, 200, 290, 350] {
                let near = points.filter { abs($0.x - x) < 2 }.map(\.y), half = water.course.half(at: x)
                #expect(abs((near.max() ?? 0) - (342 + half)) < 3 && abs((near.min() ?? 0) - (342 - half)) < 3)
            }
        }
    }

    @Test("It only ever moves forward, and never jumps")
    func forward() {
        let steps = stride(from: 0.0, through: FlowWater.seconds, by: 1 / 120).map { water(FlowWater.moment($0)) }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $1.lift >= $0.lift && $1.splits <= $0.splits })
        let reach = steps.map { $0.outline().map(\.x).max() ?? 0 }
        #expect(zip(reach, reach.dropFirst()).allSatisfy { $1 >= $0 - 0.5 && $1 - $0 < 9 })
        let colors = steps.compactMap { $0.arrival?.groups }
        #expect(zip(colors, colors.dropFirst()).allSatisfy { zip($0, $1).allSatisfy { $1 >= $0 } })
        #expect(colors.allSatisfy { zip($0, $0.dropFirst()).allSatisfy { $0 >= $1 } }, "Each color stays behind the one above it")
    }

    @Test("In two columns the longer names get more room, and neither column is squeezed")
    func columns() {
        #expect(RowsOrColumns.share([100, 200], room: 340) == 0.42)
        #expect(RowsOrColumns.share([217, 180], room: 340) == 0.48)
        #expect(abs(RowsOrColumns.share([168, 215], room: 340) - 168 / 340) < 0.001)
    }

    @Test("Today and Budget list groups in the same order, biggest first")
    func order() throws {
        let plan = try streams(.spending).plan
        #expect(plan.spendingBySize.map(\.amount) == plan.spending.map(\.amount).sorted(by: >))
        #expect(plan.spendingBySize.count == plan.spending.count)
    }

    @Test("Over your income counts bills and saving too, and spending past budgets is part of it")
    func overIncome() throws {
        let data = try Fixture()
        data.paySchedule()
        data.charge("Store", 400, day(12, 5), category: data.group("Food", budget: 300))
        data.charge("Show", 10, day(12, 5), category: data.group("Fun", budget: 50, order: 1))
        let plan = try data.engine().streamPlan()
        #expect(plan.pastBudgets == 100, "Room left in Fun doesn't hide what Food went over")
        #expect(plan.spent == 410 && plan.spendingTotal == 450)
        #expect(plan.committed == plan.billsTotal + plan.savingTotal + 350 + plan.pastBudgets)
    }
}

@Suite("Quick change between Today and Budget")
struct FlowWashTests {
    private let moments = stride(from: 0.0, through: 1, by: 0.02).map { $0 }
    private let lanes = [(0.0, 58.0), (62, 40), (107, 40), (151, 40), (196, 40), (284, 58)].map { StreamMath.Span(start: $0.0, width: $0.1) }

    @Test("The river starts out of sight, only moves forward, and ends with every color and word there")
    func river() throws {
        let runs = moments.map { FlowWash(progress: $0).river(from: 24, to: 366, groupCount: 7) }
        let first = try #require(runs.first), last = try #require(runs.last)
        #expect(first.groups.allSatisfy { $0 < 24 } && first.ahead < 24)
        for (now, next) in zip(runs, runs.dropFirst()) {
            #expect(next.ahead >= now.ahead && zip(now.groups, next.groups).allSatisfy { $0 <= $1 })
        }
        #expect(last.settled > 366)
        for front in last.groups + [last.ahead] { #expect(RiverArrival.nose(at: 366, front: front) > 0.999) }
    }

    @Test("Today pours from nothing to its full height without ever pulling back up")
    func fall() throws {
        let edges = moments.map { FlowWash(progress: $0).fall(over: lanes, width: 342, height: 160, landing: 81) }
        #expect(try #require(edges.first).allSatisfy { $0.y <= 0 })
        #expect(try #require(edges.last).allSatisfy { $0.y >= 160 })
        for (now, next) in zip(edges, edges.dropFirst()) { #expect(zip(now, next).allSatisfy { $0.y <= $1.y + 0.01 }) }
    }

    @Test("It works with no streams at all, and one group")
    func empty() {
        #expect(!FlowWash(progress: 1).fall(over: [], width: 342, height: 160, landing: 81).isEmpty)
        #expect(FlowWash(progress: 1).river(from: 0, to: 300, groupCount: 1).settled > 300)
    }
}
