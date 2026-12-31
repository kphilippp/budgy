import CoreGraphics
import Testing
@testable import budgy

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
        #expect(pinched(to: 20).scale == RiverHeight.most)
        let barely = pinched(to: 1.05)
        #expect(barely.scale == 1 && !barely.isTall && barely.center == 110)
        // The spot under the fingers holds still.
        #expect(abs(pinched(to: 2, at: 60).center - 160) < 0.001)
    }

    @Test("A slanted pinch goes the way the fingers move")
    func slantedPinches() {
        var up = PinchDirection()
        #expect(up.move(across: 60, down: 50) == nil)
        #expect(up.move(across: 62, down: 53) == nil, "Too little to tell")
        // Side by side to begin with, but parting upward.
        #expect(up.move(across: 66, down: 62) == true)
        #expect(up.move(across: 200, down: 62) == true, "Doesn't switch partway")
        var sideways = PinchDirection()
        _ = sideways.move(across: 40, down: 90)
        #expect(sideways.move(across: 60, down: 98) == false)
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
