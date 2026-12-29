import SwiftUI

/// Every account pours into one bar, everything you have, which then splits into what's yours and what's owed.
struct AccountStreams {
    struct Holding: Identifiable, Equatable {
        var id: String
        var name: String
        var amount: Double
        var color: Color
    }

    static let moreID = "more"
    static let limit = 5

    /// Accounts with money in them, biggest first.
    var holdings: [Holding]
    /// Card balances and overdrawn accounts, as a positive amount.
    var owed: Double
    var page: Int

    init(accounts: [Account], page: Int) {
        holdings = accounts.filter { $0.signedBalance > 0.5 }
            .sorted { $0.signedBalance > $1.signedBalance }
            .map { Holding(id: $0.id.uuidString, name: $0.name, amount: $0.signedBalance, color: Self.color($0.kind)) }
        owed = accounts.reduce(0) { $0 + max(-$1.signedBalance, 0) }
        self.page = page
    }

    var have: Double { holdings.reduce(0) { $0 + $1.amount } }

    static func color(_ kind: AccountKind) -> Color {
        switch kind {
        case .checking: .stream(named: "teal")
        case .savings: .streamSaving
        case .creditCard: .streamBills
        case .retirement401k: .stream(named: "pink")
        case .rothIRA: .stream(named: "purple")
        case .brokerage: .stream(named: "green")
        case .other: .stream(named: "mint")
        }
    }

    static let height = 256.0
    private static let bar = 158.0, barHeight = 30.0

    func scene(width fullWidth: Double) -> StreamScene {
        let left = 24.0, width = fullWidth - 48
        let scale = max(have, owed)
        guard scale > 0 else { return StreamScene(height: Self.height) }
        let covered = have / scale

        let (shown, rest) = StreamMath.page(holdings, limit: Self.limit, page: page)
        var columns = shown
        if !rest.isEmpty {
            columns.append(Holding(id: Self.moreID, name: "\(rest.count) more", amount: rest.reduce(0) { $0 + $1.amount }, color: .streamMore))
        }
        let tops = StreamMath.roomy(columns.map(\.amount), start: left, width: width, gap: 8, minimum: 62)
        let landings = StreamMath.proportional(columns.map(\.amount), start: left, width: width * covered)
        var ribbons = columns.enumerated().map { index, holding in
            Ribbon(
                id: holding.id, x0: tops[index].start, w0: tops[index].width, y0: 0,
                x1: landings[index].start, w1: landings[index].width, y1: Self.bar + 1,
                color: holding.color, title: holding.name, value: holding.amount.currencyWhole, labelY: 26,
                accessibilityLabel: holding.id == Self.moreID ? "\(holding.name), show the next ones" : "\(holding.name), \(holding.amount.currencyWhole)",
                fitsTitle: true, labelsAtTop: true
            )
        }

        // Out of the bar: yours, and what's owed.
        let net = max(have - owed, 0), under = Self.bar + Self.barHeight
        let outs = [("yours", "Yours", net, Color.streamSpending), ("owed", "Owed", owed, Color.streamBills)].filter { $0.2 > 0.5 }
        let starts = StreamMath.proportional(outs.map(\.2), start: left, width: width)
        let ends = StreamMath.roomy(outs.map(\.2), start: left, width: width, gap: 10, minimum: 78)
        for (index, out) in outs.enumerated() {
            ribbons.append(Ribbon(
                id: out.0, x0: starts[index].start, w0: starts[index].width, y0: under,
                x1: ends[index].start, w1: ends[index].width, y1: under + 30, tail: Self.height - under - 30,
                color: out.3, title: out.1, value: out.2.currencyWhole, labelY: 233,
                accessibilityLabel: "\(out.1), \(out.2.currencyWhole)"
            ))
        }
        return StreamScene(
            source: StreamSource(x: left, width: width, y: Self.bar, height: Self.barHeight,
                                 title: "Everything you have", value: have.currencyWhole,
                                 covered: covered, shortLabel: "\((owed - have).currencyWhole) short"),
            ribbons: ribbons, height: Self.height
        )
    }
}
