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

    @Test("Once it fills the screen only the river keeps growing")
    func filling() {
        var height = RiverHeight()
        height.beginPinch(room: 500)
        height.pinch(scale: 1.8)
        #expect(height.points < 500)
        height.pinch(scale: 4)
        #expect(height.points == 500 && height.scale == 4)
        height.pinch(scale: 1)
        #expect(height.points == RiverHeight.normal)
        height.beginPinch(room: 40)
        height.pinch(scale: 4)
        #expect(height.points == 366, "Little of the page is left, but it still grows some")
    }

    @Test("Thin stretches start 3/5 thicker, and nothing outgrows its space", arguments: [1.0, 2, 4, 6])
    func thickness(scale: Double) {
        let space = min(RiverHeight.river * scale, 440)
        func thick(_ share: Double) -> Double { RiverHeight.thickness(share, scale: scale, space: space) }
        #expect(abs(thick(0.001) / (0.001 * RiverHeight.river * scale) - 1.6) < 0.01)
        #expect(abs(thick(1) - space) < 0.001, "The widest just fits")
        #expect(thick(5) == space && thick(0) == 0)
        #expect(zip([0.1, 0.3, 0.6, 0.9], [0.3, 0.6, 0.9, 1]).allSatisfy { thick($0) < thick($1) }, "Wider stays wider")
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
