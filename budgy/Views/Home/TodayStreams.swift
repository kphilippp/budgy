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
        /// Nil when a few letters say it better.
        var symbol: String?
        var isPale = false
        var overFraction = 0.0
    }

    static let moreID = "more"

    var plan: StreamPlan
    /// Nothing open shows all of them side by side.
    var selection: Branch?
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

    /// Always the same: a stream that opens grows sideways and splits where it is.
    static let height = 160.0
    /// Where the big streams have finished bending. The open one stops here, and its splits carry on.
    private static let landing = 82.0
    private static let bar = 28.0, splitLanding = 116.0
    /// How wide the others are while one is open.
    private static let slim = 26.0

    // MARK: Parts of the open stream

    var parts: [Part] {
        func parts(_ streams: [StreamPlan.Stream], limit: Int, amount: (StreamPlan.Stream) -> Double, color: (StreamPlan.Stream) -> Color) -> [Part] {
            let sorted = streams.filter { amount($0) > 0.5 }.sorted { amount($0) > amount($1) }
            let (shown, rest) = StreamMath.page(sorted, limit: limit, page: page)
            var parts = shown.map {
                Part(id: $0.id, name: $0.name, amount: amount($0), color: color($0), symbol: $0.systemImage,
                     overFraction: $0.isOver && $0.planned > 0 ? ($0.actual - $0.planned) / $0.actual : 0)
            }
            if !rest.isEmpty {
                parts.append(Part(id: Self.moreID, name: "+\(rest.count)", amount: rest.reduce(0) { $0 + amount($1) }, color: .streamMore))
            }
            return parts
        }

        switch selection {
        case .bills:
            // Most bills share one icon, so the start of the name says more.
            return parts(plan.bills, limit: 5, amount: \.amount) { _ in .streamBills }.map { bill in
                var bill = bill
                bill.symbol = nil
                return bill
            }
        case .spending:
            var result = parts(plan.spending, limit: 4, amount: { max($0.actual, 0) }) { .stream(named: $0.colorName) }
            if stillFree > 0.5 {
                result.append(Part(id: "free", name: "Free", amount: stillFree, color: .streamFree, isPale: true))
            }
            return result
        case .saving:
            return parts(plan.saving, limit: 5, amount: \.amount) { $0.id == "saving-open" ? .streamMore : .stream(named: $0.colorName) }
        case .unplanned, nil:
            return []
        }
    }

    // MARK: The picture

    func scene(width fullWidth: Double) -> StreamScene { scene(width: fullWidth, open: selection, parts: parts) }

    /// Spending on its own and whole again, ready to run on into Budget.
    func leaving(width fullWidth: Double) -> StreamScene { scene(width: fullWidth, open: .spending, parts: []) }

    /// Where the big streams land: side by side, or with nearly all the room given to the open one.
    private func landings(left: Double, width: Double, totals: [Double], open: Branch?) -> [StreamMath.Span] {
        guard let open, branches.contains(open) else { return StreamMath.roomy(totals, start: left, width: width, gap: 8, minimum: 66) }
        let gap = 5.0, rest = Double(branches.count - 1)
        var x = left
        return branches.map { branch in
            let span = StreamMath.Span(start: x, width: branch == open ? width - rest * (Self.slim + gap) : Self.slim)
            x += span.width + gap
            return span
        }
    }

    private func scene(width fullWidth: Double, open: Branch?, parts: [Part]) -> StreamScene {
        let left = 24.0, width = fullWidth - 48
        let totals = branches.map(total)
        let committed = totals.reduce(0, +)
        let bottoms = landings(left: left, width: width, totals: totals, open: open)
        let tops = committed > 0 ? StreamMath.proportional(totals, start: left, width: width) : bottoms

        var ribbons: [Ribbon] = []
        for (index, branch) in branches.enumerated() {
            let isEmpty = totals[index] < 0.5
            ribbons.append(Ribbon(
                id: branch.rawValue,
                x0: tops[index].start, w0: tops[index].width, y0: Self.bar,
                x1: bottoms[index].start, w1: bottoms[index].width, y1: Self.landing, tail: Self.height - Self.landing,
                color: isEmpty ? .hairline : Self.color(branch),
                title: branch.title, value: isEmpty ? "None" : totals[index].currencyWhole, labelY: Self.height - 27,
                flows: !isEmpty, isPale: isEmpty || branch == .unplanned,
                accessibilityLabel: "\(branch.title), \(totals[index].currencyWhole) this month", isSelected: branch == open,
                splitsAt: Self.landing, turnsWhenSlim: true
            ))
        }

        if let open, let parent = zip(branches, bottoms).first(where: { $0.0 == open })?.1 {
            let shares = StreamMath.proportional(parts.map(\.amount), start: 0, width: 1)
            let landings = StreamMath.roomy(parts.map(\.amount), start: parent.start, width: parent.width, gap: 5, minimum: 46)
            for (index, part) in parts.enumerated() {
                ribbons.append(Ribbon(
                    id: "\(open.rawValue)/\(page)/\(part.id)",
                    y0: Self.landing - 0.5, x1: landings[index].start, w1: landings[index].width, y1: Self.splitLanding, tail: Self.height - Self.splitLanding,
                    color: part.color,
                    branch: Ribbon.Branch(parent: open.rawValue, start: shares[index].start, width: shares[index].width),
                    title: part.name.split(separator: " ").first.map(String.init) ?? part.name, value: part.amount.currencyWhole, labelY: 137,
                    isPale: part.isPale, overFraction: part.overFraction,
                    accessibilityLabel: part.id == Self.moreID ? "\(part.name.dropFirst()) more, show the next ones" : "\(part.name), \(part.amount.currencyWhole)",
                    opensInPlace: true, symbol: part.symbol
                ))
            }
        }

        return StreamScene(
            source: StreamSource(
                x: left, width: width, y: 0, height: Self.bar,
                title: hasIncome ? "Income" : "Income not set", value: hasIncome ? plan.income.currencyWhole : "",
                covered: shortfall > 0 ? plan.income / plan.committed : 1,
                shortLabel: "\(shortfall.currencyWhole) short"
            ),
            ribbons: ribbons, height: Self.height
        )
    }

    // MARK: The list

    var listTitle: String { selection?.title ?? "This month" }

    var listDetail: String {
        switch selection {
        case .bills:
            let toGo = plan.bills.reduce(0) { $0 + max($1.left, 0) }
            return plan.bills.isEmpty ? "" : toGo < 0.5 ? "all paid" : "\(toGo.currencyWhole) of \(plan.billsTotal.currencyWhole) to go"
        case .spending: return "\(plan.spentWithBills.currencyWhole) spent with bills"
        case .saving: return "\(plan.savingTotal.currencyWhole) a month"
        case .unplanned: return "this month"
        case nil: return hasIncome ? "\(plan.income.currencyWhole) coming in" : ""
        }
    }
}
