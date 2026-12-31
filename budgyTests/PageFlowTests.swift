import CoreGraphics
import Testing
@testable import budgy

@Suite("Turning one page into the next")
struct PageFlowTests {
    private let red = SIMD4<Double>(0.8, 0.1, 0.1, 1), green = SIMD4<Double>(0.1, 0.7, 0.2, 1), blue = SIMD4<Double>(0.1, 0.2, 0.8, 1)

    /// A straight stream down the page.
    private func stream(_ x: Double, _ width: Double, _ color: SIMD4<Double>, kind: WaterBand.Kind = .water) -> WaterBand {
        WaterBand(kind: kind, color: color) { (CGPoint(x: x, y: $0 * 200), CGPoint(x: x + width, y: $0 * 200)) }
    }

    @Test("Every stream on both pages takes part, and lands exactly")
    func everyStream() {
        let old = [stream(0, 100, red), stream(110, 100, green), stream(220, 100, blue)]
        let new = [stream(0, 40, red), stream(50, 40, green), stream(100, 40, green), stream(150, 40, blue), stream(200, 40, blue)]
        for (from, to) in [(old, new), (new, old)] {
            let moves = WaterBand.moves(from: from, to: to)
            #expect(moves.count == 5)
            // Splitting or joining, the water on each side adds up to all there is.
            #expect(abs(moves.reduce(0) { $0 + $1.from.width } - from.reduce(0) { $0 + $1.width }) < 0.01)
            #expect(abs(moves.reduce(0) { $0 + $1.to.width } - to.reduce(0) { $0 + $1.width }) < 0.01)
            #expect(moves.allSatisfy { $0.from.mixed(with: $0.to, 1) == $0.to })
        }
    }

    @Test("A stream splits into the ones that share its color")
    func splitsByColor() {
        let moves = WaterBand.moves(from: [stream(0, 100, red), stream(100, 100, green)], to: [stream(0, 50, red), stream(50, 50, green), stream(100, 50, green), stream(150, 50, green)])
        #expect(moves.map(\.from.color) == [red, green, green, green])
    }

    @Test("Pages with nothing to pour still change")
    func emptyPages() {
        #expect(WaterBand.moves(from: [], to: []).isEmpty)
        let drained = WaterBand.moves(from: [stream(0, 100, red)], to: [])
        #expect(drained.count == 1 && Set(drained[0].to.left.map(\.y)) == [200], "Drains away at its end")
        let faded = WaterBand.moves(from: [stream(0, 100, red, kind: .ink)], to: [])
        #expect(faded[0].to.color.w == 0)
    }

    @Test("A list's bars go to the bar in the same place")
    func bars() {
        func bar(_ y: Double, _ width: Double) -> WaterBand { WaterBand(kind: .bar, color: red, box: CGRect(x: 0, y: y, width: width, height: 4)) }
        let moves = WaterBand.moves(from: [bar(0, 100), bar(50, 80)], to: [bar(10, 60), bar(60, 40), bar(110, 20)])
        #expect(moves.map { $0.to.right.last?.x } == [60, 40, 20])
        #expect(moves[1].from == bar(50, 80))
    }
}

@Suite("Making Budget's river taller")
struct RiverHeightTests {
    private func pinched(to scale: Double, at y: Double = 110) -> RiverHeight {
        var height = RiverHeight(middle: 110, half: 100)
        height.beginPinch(at: y)
        height.pinch(scale: scale, at: y)
        height.endPinch()
        height.finish()
        return height
    }

    @Test("Stretches where the fingers are, up to a limit, and small pinches go back")
    func pinching() {
        #expect(pinched(to: 2).scale == 2)
        #expect(pinched(to: 9).scale == RiverHeight.most)
        let barely = pinched(to: 1.05)
        #expect(barely.scale == 1 && !barely.isTall && barely.center == 110)
        // The spot under the fingers holds still.
        #expect(abs(pinched(to: 2, at: 60).center - 160) < 0.001)
    }

    @Test("A finger moves through it until its edge, then the page scrolls")
    func dragging() {
        #expect(!RiverHeight(middle: 110, half: 100).canMove(1), "At its normal height the page scrolls")
        var height = pinched(to: 2)
        #expect(height.canMove(1) && height.canMove(-1))
        height.beginDrag()
        height.drag(by: 400)
        height.endDrag(speed: 0)
        height.finish()
        #expect(height.center == 210)
        #expect(!height.canMove(1) && height.canMove(-1))
        height.reset()
        height.finish()
        #expect(height.scale == 1 && height.center == 110)
    }
}
