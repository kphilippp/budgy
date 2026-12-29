import SwiftUI

/// One paycheck, given its jobs in order: savings first, then bills, and the rest is yours.
struct PaydayStreams: Equatable {
    enum Step: Int, CaseIterable { case arrived, saving, bills, room }

    var paycheck: Double
    var savings: Double
    var bills: Double
    var step: Step
    /// You've moved the savings, so its stream turns solid.
    var hasMoved: Bool

    var saved: Double { min(max(savings, 0), paycheck) }
    /// The part of the bills this paycheck can cover once savings are out.
    var covered: Double { min(max(bills, 0), paycheck - saved) }
    /// Bills this check can't reach. Money already in checking has to.
    var uncovered: Double { max(bills, 0) - covered }
    var rest: Double { max(paycheck - (step.rawValue >= Step.saving.rawValue ? saved : 0) - (step.rawValue >= Step.bills.rawValue ? covered : 0), 0) }

    func scene(_ space: StageSpace) -> StreamScene {
        struct Part { var id: String, name: String, amount: Double, color: Color, isWaiting = false }
        let isLast = step == .room
        var parts: [Part] = []
        if step.rawValue >= Step.bills.rawValue, covered >= 0.5 { parts.append(Part(id: "bills", name: "Bills", amount: covered, color: .streamBills)) }
        if rest >= 0.5 {
            parts.append(Part(id: "rest", name: step == .arrived ? "Just landed" : isLast ? "Left from this check" : "The rest", amount: rest,
                              color: step == .arrived || isLast ? .streamSpending : .streamFree))
        }
        if step.rawValue >= Step.saving.rawValue, saved >= 0.5 {
            parts.append(Part(id: "saving", name: "Savings", amount: saved, color: .streamSaving, isWaiting: !hasMoved))
        }

        let bar = 30.0, y = space.top + bar
        let bend = max(min(space.floor - 44, y + 230), y + 50), tail = max(space.floor - bend, 44)
        let tops = StreamMath.proportional(parts.map(\.amount), start: space.left, width: space.inner)
        let ends = StreamMath.roomy(parts.map(\.amount), start: space.left, width: space.inner, gap: 8, minimum: 84)
        return StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar, title: "Your paycheck", value: paycheck.currencyWhole),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.id, x0: tops[index].start, w0: tops[index].width, y0: y, x1: ends[index].start, w1: ends[index].width, y1: bend, tail: tail,
                       color: part.color, title: part.name, value: part.amount.currencyWhole, labelY: bend + 8,
                       flows: !part.isWaiting, isPale: part.isWaiting || part.color == .streamFree,
                       accessibilityLabel: "\(part.name), \(part.amount.currencyWhole)\(part.isWaiting ? ", not moved yet" : "")",
                       fill: part.isWaiting ? 0 : 1, fitsTitle: true)
            },
            height: space.bottom
        )
    }
}
