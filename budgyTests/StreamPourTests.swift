import SwiftUI
import Testing
@testable import budgy

@Suite("Streams pouring in")
struct StreamPourTests {
    private let spending = Ribbon(id: "spending", y0: 28, y1: 146, tail: 32, color: .red)
    private let dining = Ribbon(id: "dining", y0: 177.5, y1: 264, tail: 28, color: .blue, branch: .init(parent: "spending", start: 0, width: 1))

    @Test("Splits start only once their stream has landed, and keep going without a stop")
    func cascade() {
        let scene = StreamScene(source: StreamSource(), ribbons: [spending, dining], height: 292)
        var pour = StreamPour(reach: StreamPour.reach(of: scene.ribbons, in: scene))
        var parent = [0.0], split = [0.0], slowest = Double.infinity, last = 0.0
        for _ in 0..<240 {
            pour.step(1 / 120)
            parent.append(pour.shown(runsOn: true))
            split.append(pour.past(spending.length, into: dining.length))
            if pour.front > 0.9, pour.front < 1.1 { slowest = min(slowest, pour.front - last) }
            last = pour.front
        }
        #expect(zip(parent, split).allSatisfy { $1 == 0 || $0 == 1 })
        #expect(split.contains(0) && (split.last ?? 0) > 0.98)
        #expect(slowest * 120 > 1, "Still moving quickly as it passes from one to the other")
    }

    @Test("A stream without splits eases to its end beside one that has them")
    func beside() {
        var pour = StreamPour(reach: 1.76)
        var last = 0.0
        for _ in 0..<240 {
            pour.step(1 / 120)
            let shown = pour.shown(runsOn: false)
            #expect(shown >= last && shown <= 1)
            last = shown
        }
        #expect(last > 0.98)
        #expect(StreamPour.reach(of: [spending], in: StreamScene(source: StreamSource(), ribbons: [spending], height: 200)) == 1)
    }
}
