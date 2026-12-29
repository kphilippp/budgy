import SwiftUI

/// One purchase on top, a few groups below, and a stream that bends to whichever group it's headed for.
struct SortStreams {
    struct Lane: Identifiable, Equatable {
        var id: String
        /// Nil for the last lane, which opens every group.
        var groupID: UUID?
        var name: String
        var color: Color
        var spent: Double
    }

    static let allID = "all"
    static let groupLanes = 3

    var purchaseID: UUID?
    var lanes: [Lane]
    var aimed: Int
    /// How far the card has been dragged sideways.
    var drag = 0.0

    /// The groups that get a lane: the ones used most, always including the suggestion, always in the same order.
    static func choose(from groups: [Category], uses: [UUID: Int], including wanted: Category?) -> [Category] {
        // Bills and subscriptions are matched on their own, so everyday groups get the lanes.
        var chosen = Array(groups.filter(\.systemRole.isEmpty).sorted { (uses[$0.id] ?? 0, $1.sortOrder) > (uses[$1.id] ?? 0, $0.sortOrder) }.prefix(groupLanes))
        if let wanted, !chosen.contains(where: { $0.id == wanted.id }) {
            if chosen.count == groupLanes { chosen.removeLast() }
            chosen.append(wanted)
        }
        return chosen.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// Which lane a sideways drag points at, starting from where the stream already was.
    static func lane(from start: Int, drag: Double, count: Int) -> Int {
        min(max(start + Int((drag / 62).rounded()), 0), count - 1)
    }

    static let height = 300.0
    static let cardHeight = 128.0
    private static let landing = 246.0

    /// The card trails the finger a little, so it never leaves the page.
    static func cardOffset(_ drag: Double) -> Double { rubberBand(drag, dimension: 150) }

    func scene(width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48
        let places = StreamMath.proportional(lanes.map { _ in 1 }, start: 24, width: width, gap: 8)
        var ribbons = lanes.enumerated().map { index, lane in
            let isAimed = index == aimed && purchaseID != nil
            return Ribbon(
                id: "lane-\(index)-\(lane.id)", x0: places[index].start, w0: places[index].width, y0: Self.landing,
                x1: places[index].start, w1: places[index].width, y1: Self.landing + 1, tail: Self.height - Self.landing - 1,
                color: isAimed ? lane.color : lane.color.opacity(0.18), title: lane.name,
                value: lane.groupID == nil ? nil : lane.spent.currencyWhole, labelY: lane.groupID == nil ? 273 : 268,
                flows: false, isPale: !isAimed,
                accessibilityLabel: lane.groupID == nil ? "Show every group" : "Put it in \(lane.name)", isSelected: isAimed,
                fitsTitle: true
            )
        }
        if let purchaseID, lanes.indices.contains(aimed) {
            let start = 24 + width / 2 - 52 + Self.cardOffset(drag)
            // Starts behind the card, so it looks poured from it.
            ribbons.append(Ribbon(
                id: "purchase-\(purchaseID)", x0: start, w0: 104, y0: Self.cardHeight - 14,
                x1: places[aimed].start, w1: places[aimed].width, y1: Self.landing + 0.5,
                color: lanes[aimed].color, isHeld: drag != 0, stiffness: drag == 0 ? StreamMath.stiffness : 26
            ))
        }
        return StreamScene(ribbons: ribbons, height: Self.height)
    }
}
