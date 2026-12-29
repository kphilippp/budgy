import Foundation
import Testing
@testable import budgy

@Suite("Laying out streams")
struct StreamMathTests {
    @Test("Widths fill the space exactly", arguments: [[1.0], [5, 0, 3], [0, 0, 0], [900, 1, 1, 1, 1]])
    func fills(values: [Double]) {
        for spans in [StreamMath.proportional(values, start: 24, width: 342, gap: 8), StreamMath.roomy(values, start: 24, width: 342, gap: 8, minimum: 55)] {
            #expect(abs(spans.reduce(0) { $0 + $1.width } + 8 * Double(values.count - 1) - 342) < 0.001)
        }
    }

    @Test("Small streams keep room for their name")
    func minimum() {
        #expect(StreamMath.roomy([10_000, 1, 1, 1], start: 0, width: 342, gap: 6, minimum: 55).allSatisfy { $0.width >= 55 })
    }

    @Test("Tapping through “more” shows every item, and comes back around")
    func paging() {
        let items = Array(1...12)
        let pages = (0..<4).map { StreamMath.page(items, limit: 4, page: $0) }
        #expect(pages.flatMap(\.shown) == items)
        #expect(pages.allSatisfy { $0.shown.count + $0.rest.count == 12 })
        #expect(StreamMath.page(items, limit: 4, page: 4).shown == [1, 2, 3])
        #expect(StreamMath.page([1, 2], limit: 4, page: 9).rest.isEmpty)
    }

    @Test("Moves the same at 60 and 120 frames a second, without overshooting")
    func spring() {
        func run(_ frames: Int) -> Double {
            var value = 0.0, speed = 0.0
            for _ in 0..<frames / 4 {
                StreamMath.spring(&value, &speed, to: 100, stiffness: 11.5, dt: 1 / Double(frames))
                #expect(value <= 100)
            }
            return value
        }
        #expect(abs(run(60) - run(120)) < 0.001)
    }

    @Test("Today's streams: every part hangs inside its parent, and a short plan shows it")
    func today() throws {
        let data = try Fixture()
        data.paySchedule()
        data.bill("Rent", 4_000, due: day(12, 20))
        for index in 0..<9 { data.charge("Shop \(index)", Double(20 + index), day(12, 5), category: data.group("Group \(index)", budget: 200, order: index)) }
        let streams = TodayStreams(plan: try data.engine().streamPlan(), selection: .spending, page: 0)
        let scene = streams.scene(width: 390)
        let parts = scene.ribbons.compactMap(\.branch)
        #expect(streams.shortfall == 1_000)
        #expect(scene.source.covered < 1)
        #expect(parts.count == 5, "Three groups, the rest, and what's free")
        #expect(abs(parts.reduce(0) { $0 + $1.width } - 1) < 0.001)
    }
}
