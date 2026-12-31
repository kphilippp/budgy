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
        #expect(tops.filter(\.isSelected).allSatisfy { $0.w1 > 240 })
        #expect(tops.filter { !$0.isSelected }.allSatisfy { $0.w1 >= 26 })
        #expect(try streams(nil).scene(width: 402).ribbons.allSatisfy { !$0.opensInPlace })
    }

    @Test("Setting off, the stream is exactly where Today left it, and it ends off screen with the river full")
    func ends() {
        func turn(_ time: Double) -> FlowTurn {
            FlowTurn(time: time, today: CGRect(x: 0, y: 238, width: 402, height: 160), top: 228, budgetTop: 190, spending: (60, 261), page: 402)
        }
        let start = turn(0), end = turn(FlowTurn.duration)
        #expect(start.lift == 0 && start.fade == 1)
        #expect(start.front == 321, "Nothing has run past Spending's own edge")
        #expect(end.fade == 0 && end.meets < RiverLens.inset && end.tail >= RiverLens.inset && end.front >= 402)
        #expect(398 - end.lift < end.edge, "Today's picture is out of sight")
    }

    @Test("It only ever moves forward")
    func forward() {
        let turns = stride(from: 0.0, through: 1.3, by: 0.01).map {
            FlowTurn(time: $0, today: CGRect(x: 0, y: 238, width: 402, height: 160), top: 228, budgetTop: 190, spending: (60, 261), page: 402)
        }
        #expect(zip(turns, turns.dropFirst()).allSatisfy { $1.lift >= $0.lift && $1.fade <= $0.fade && $1.tail >= $0.tail && $1.meets <= $0.meets + 0.001 })
    }
}
