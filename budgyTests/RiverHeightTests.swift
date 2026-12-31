import Testing
@testable import budgy

@Suite("Making Budget's river taller")
struct RiverHeightTests {
    private func pinched(to scale: Double, from height: RiverHeight = RiverHeight()) -> RiverHeight {
        var height = height
        height.beginPinch()
        height.pinch(scale: scale)
        height.endPinch()
        return height
    }

    @Test("Takes up more of the page, up to a limit, and small pinches go back")
    func pinching() {
        #expect(pinched(to: 2).points == RiverHeight.normal + RiverHeight.river)
        #expect(pinched(to: 20).scale == RiverHeight.most)
        #expect(pinched(to: 1.05) == RiverHeight())
        #expect(pinched(to: 0.3).points == RiverHeight.normal)
        #expect(pinched(to: 0.5, from: pinched(to: 3)).scale == 1.5, "Carries on from where it was")
    }

    @Test("Once it fills the screen it stops growing, and what's between your fingers stays there")
    func clipping() {
        var height = RiverHeight()
        height.beginPinch(at: 200, room: 500)
        height.pinch(scale: 1.8, at: 200)
        #expect(height.points < 500 && height.hidden == 0, "Nothing is cut off while there's room")
        for step in 19...40 { height.pinch(scale: Double(step) / 10, at: 200) }
        #expect(height.points == 500 && height.scale == 4)
        #expect(height.hidden > 0 && height.hidden < RiverHeight.whole(4) - 500, "Cut off above and below")
        var top = height
        top.pinch(scale: 4, at: 2_000)
        #expect(top.hidden == 0, "Never goes past its own top")
        height.pinch(scale: 1, at: 200)
        #expect(height.points == RiverHeight.normal && height.hidden == 0)
        height.beginPinch(at: 0, room: 40)
        height.pinch(scale: 4, at: 0)
        #expect(height.points == 366, "Little of the page is left, but it still grows some")
    }

    @Test("Growing leaves the page where it is, and shrinking brings the river back into view")
    func scrolling() {
        #expect(RiverHeight.scroll(from: 80, held: 0.5, grownBy: 300) == 80)
        #expect(RiverHeight.scroll(from: 400, held: 0.5, grownBy: -300) == 250)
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
}
