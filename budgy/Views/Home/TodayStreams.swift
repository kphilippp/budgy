import SwiftUI

/// Turns a month's plan into the streams on Today: income into bills, spending, and saving,
/// and whichever one is open into its parts.
struct TodayStreams {
    enum Branch: String, CaseIterable {
        case bills, spending, saving, unplanned

        var title: String {
            switch self {
            case .bills: "Bills"
            case .spending: "Spending"
            case .saving: "Saving"
            case .unplanned: "No job yet"
            }
        }
    }

    /// One split of the open stream.
    struct Part: Identifiable {
        var id: String
        var name: String
        var amount: Double
        var color: Color
        var isPale = false
        var overFraction = 0.0
    }

    static let moreID = "more"

    var plan: StreamPlan
    var selection: Branch
    /// Which set of parts is showing, when there are more than fit.
    var page: Int

    var hasIncome: Bool { plan.income > 0 }
    /// Only a shortfall when there's an income to fall short of.
    var shortfall: Double { hasIncome && plan.overBy >= 1 ? plan.overBy : 0 }

    var branches: [Branch] {
        plan.unplanned >= 1 ? Branch.allCases : [.bills, .spending, .saving]
    }

    /// What's left in groups that still have room. Overspent groups don't cancel it out.
    var stillFree: Double { plan.spending.reduce(0) { $0 + max($1.left, 0) } }

    func total(_ branch: Branch) -> Double {
        switch branch {
        case .bills: plan.billsTotal
        case .spending: plan.spendingTotal
        case .saving: plan.savingTotal
        case .unplanned: plan.unplanned
        }
    }

    static func color(_ branch: Branch) -> Color {
        switch branch {
        case .bills: .streamBills
        case .spending: .streamSpending
        case .saving: .streamSaving
        case .unplanned: .streamFree
        }
    }

    /// Shorter when the open stream has nothing to split into.
    var height: Double { parts.isEmpty ? 182 : 292 }

    // MARK: Parts of the open stream

    var parts: [Part] {
        func parts(_ streams: [StreamPlan.Stream], limit: Int, amount: (StreamPlan.Stream) -> Double, color: (StreamPlan.Stream) -> Color) -> [Part] {
            let sorted = streams.filter { amount($0) > 0.5 }.sorted { amount($0) > amount($1) }
            let (shown, rest) = StreamMath.page(sorted, limit: limit, page: page)
            var parts = shown.map {
                Part(id: $0.id, name: $0.name, amount: amount($0), color: color($0),
                     overFraction: $0.isOver && $0.planned > 0 ? ($0.actual - $0.planned) / $0.actual : 0)
            }
            if !rest.isEmpty {
                parts.append(Part(id: Self.moreID, name: "\(rest.count) more", amount: rest.reduce(0) { $0 + amount($1) }, color: .streamMore))
            }
            return parts
        }

        switch selection {
        case .bills:
            return parts(plan.bills, limit: 5, amount: \.amount) { _ in .streamBills }
        case .spending:
            var result = parts(plan.spending, limit: 4, amount: { max($0.actual, 0) }) { .stream(named: $0.colorName) }
            if stillFree > 0.5 {
                result.append(Part(id: "free", name: "Still free", amount: stillFree, color: .streamFree, isPale: true))
            }
            return result
        case .saving:
            return parts(plan.saving, limit: 5, amount: \.amount) { $0.id == "saving-open" ? .streamMore : .stream(named: $0.colorName) }
        case .unplanned:
            return []
        }
    }

    // MARK: The picture

    func scene(width fullWidth: Double) -> StreamScene {
        let left = 24.0, width = fullWidth - 48
        let totals = branches.map(total)
        let committed = totals.reduce(0, +)
        let tops = StreamMath.proportional(totals, start: left, width: width)
        let bottoms = StreamMath.roomy(
            zip(branches, totals).map { $0 == selection ? $1 * 1.9 : $1 * 0.62 },
            start: left, width: width, gap: 8, minimum: 66
        )

        var ribbons: [Ribbon] = []
        for (index, branch) in branches.enumerated() {
            let isEmpty = totals[index] < 0.5
            ribbons.append(Ribbon(
                id: branch.rawValue,
                x0: committed > 0 ? tops[index].start : bottoms[index].start, w0: committed > 0 ? tops[index].width : bottoms[index].width, y0: 28,
                x1: bottoms[index].start, w1: bottoms[index].width, y1: 146, tail: 32,
                color: isEmpty ? .hairline : Self.color(branch),
                title: branch.title, value: isEmpty ? "None" : totals[index].currencyWhole, labelY: 151,
                flows: !isEmpty, isPale: isEmpty || branch == .unplanned,
                accessibilityLabel: "\(branch.title), \(totals[index].currencyWhole) this month", isSelected: branch == selection
            ))
        }

        let parts = self.parts
        let shares = StreamMath.proportional(parts.map(\.amount), start: 0, width: 1)
        let landings = StreamMath.roomy(parts.map(\.amount), start: left, width: width, gap: 6, minimum: 55)
        for (index, part) in parts.enumerated() {
            ribbons.append(Ribbon(
                id: "\(selection.rawValue)/\(page)/\(part.id)",
                y0: 177.5, x1: landings[index].start, w1: landings[index].width, y1: 264, tail: 28,
                color: part.color,
                branch: Ribbon.Branch(parent: selection.rawValue, start: shares[index].start, width: shares[index].width),
                title: part.name, labelY: 274,
                isPale: part.isPale, overFraction: part.overFraction,
                accessibilityLabel: part.id == Self.moreID ? "\(part.name), show the next ones" : "\(part.name), \(part.amount.currencyWhole)"
            ))
        }

        return StreamScene(
            source: StreamSource(
                x: left, width: width, y: 0, height: 28,
                title: hasIncome ? "Income" : "Income not set", value: hasIncome ? plan.income.currencyWhole : "",
                covered: shortfall > 0 ? plan.income / plan.committed : 1,
                shortLabel: "\(shortfall.currencyWhole) short"
            ),
            ribbons: ribbons, height: parts.isEmpty ? 182 : 292
        )
    }

    // MARK: The list

    var listTitle: String { selection.title }

    var listDetail: String {
        switch selection {
        case .bills:
            let toGo = plan.bills.reduce(0) { $0 + max($1.left, 0) }
            return plan.bills.isEmpty ? "" : toGo < 0.5 ? "all paid" : "\(toGo.currencyWhole) of \(plan.billsTotal.currencyWhole) to go"
        case .spending: return "\(plan.spentWithBills.currencyWhole) spent with bills"
        case .saving: return "\(plan.savingTotal.currencyWhole) a month"
        case .unplanned: return "this month"
        }
    }
}
