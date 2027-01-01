import SwiftUI

/// The pictures behind first-run setup. The same few streams carry through every step, so each answer
/// bends the water that's already there.
enum SetupStreams {
    private static let bar = 30.0
    // The three streams on Today, by the same names.
    private static let bills = TodayStreams.Branch.bills.rawValue
    private static let spending = TodayStreams.Branch.spending.rawValue
    private static let saving = TodayStreams.Branch.saving.rawValue

    // MARK: Welcome

    static func welcome(_ space: StageSpace) -> StreamScene {
        let tops = StreamMath.proportional([1.94, 1.96, 0.9], start: space.left, width: space.inner)
        let ends = StreamMath.proportional([1.1, 1.5, 1], start: -10, width: space.width + 20, gap: 10)
        let y = space.top + bar, bend = y + min(210, (space.bottom - y) * 0.55)
        let names = [(bills, "Bills", Color.streamBills), (spending, "Spending", .streamSpending), (saving, "Saving", .streamSaving)]
        return StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar),
            ribbons: names.enumerated().map { index, name in
                Ribbon(id: name.0, x0: tops[index].start, w0: tops[index].width, y0: y, x1: ends[index].start, w1: ends[index].width, y1: bend,
                       tail: space.bottom - bend, color: name.2, title: name.1, labelY: bend + 6)
            },
            height: space.bottom
        )
    }

    /// Everything running together into one stream that fills the bottom of the screen.
    private static func gathered(from y: Double, x: Double, width: Double, in space: StageSpace) -> Ribbon {
        let bend = y + min(170, max(space.bottom - y, 0) * 0.5)
        return Ribbon(id: spending, x0: x, w0: width, y0: y, x1: -10, w1: space.width + 20, y1: bend, tail: space.bottom - bend, color: .streamSpending)
    }

    static func account(_ space: StageSpace) -> StreamScene {
        StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar, title: "Your budget"),
            ribbons: [gathered(from: space.top + bar, x: space.left, width: space.inner, in: space)],
            height: space.bottom
        )
    }

    // MARK: Banks

    struct Bank: Equatable {
        var id: String
        var name: String
    }

    private static let bankColors = ["teal", "blue", "purple", "indigo"].map { Color.stream(named: $0) }

    /// Each bank pours into one bar. Before there are any, two empty channels show where they'll go.
    static func banks(_ banks: [Bank], found: String, _ space: StageSpace) -> StreamScene {
        let y = space.top + max(min((space.floor - space.top) * 0.5, 190), 90)
        let (shown, rest) = StreamMath.page(banks, limit: 4, page: 0)
        var columns = shown
        if !rest.isEmpty { columns.append(Bank(id: TodayStreams.moreID, name: "\(rest.count) more")) }
        let isEmpty = columns.isEmpty
        if isEmpty { columns = [Bank(id: "checking", name: "Checking"), Bank(id: "card", name: "Credit card")] }

        let even = Array(repeating: 1.0, count: columns.count)
        let tops = StreamMath.proportional(even, start: space.left + 14, width: space.inner - 28, gap: 26)
        let ends = StreamMath.proportional(even, start: space.left, width: space.inner)
        var ribbons = columns.enumerated().map { index, bank in
            Ribbon(id: "bank-\(bank.id)", x0: tops[index].start, w0: tops[index].width, y0: space.top, x1: ends[index].start, w1: ends[index].width, y1: y + 1,
                   color: isEmpty ? .hairline : bankColors[index % bankColors.count], title: bank.name, labelY: space.top + 26,
                   flows: !isEmpty, isPale: isEmpty, accessibilityLabel: isEmpty ? "" : "\(bank.name), connected", fitsTitle: true, labelsAtTop: true)
        }
        if !isEmpty { ribbons.append(gathered(from: y + bar, x: space.left, width: space.inner, in: space)) }
        return StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: y, height: bar, title: isEmpty ? "Nothing connected yet" : "Found", value: found),
            ribbons: ribbons, height: space.bottom
        )
    }

    // MARK: Pay

    /// The deposit that's picked, about to become the stream on the next step.
    static func source(_ source: PaySource?, _ space: StageSpace) -> StreamScene {
        StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar, title: source?.name ?? "Pick a deposit", value: source?.usual.currencyWhole ?? ""),
            ribbons: [gathered(from: space.top + bar, x: space.left, width: space.inner, in: space)],
            height: space.bottom
        )
    }

    static let payRange = 200.0...12_000.0

    /// Where an amount sits between the smallest and largest paycheck, 0 to 1. Each inch is the same
    /// percentage change, so small checks are as easy to set as big ones.
    static func position(ofPay amount: Double) -> Double {
        let low = log(payRange.lowerBound), high = log(payRange.upperBound)
        return min(max((log(max(amount, 1)) - low) / (high - low), 0), 1)
    }

    /// The round amount at a position.
    static func pay(at position: Double) -> Double {
        let low = log(payRange.lowerBound), high = log(payRange.upperBound)
        let amount = exp(low + (high - low) * min(max(position, 0), 1))
        let step: Double = amount < 1_000 ? 10 : amount < 4_000 ? 25 : 50
        return (amount / step).rounded() * step
    }

    /// The stream gets wider with the paycheck. `position` is where the finger has it, before rounding.
    static func pay(position: Double, monthly: Double, checks: Int, isSet: Bool, isHeld: Bool, _ space: StageSpace) -> StreamScene {
        let width = 90 + (space.inner - 90) * min(max(position, 0), 1), x = (space.width - width) / 2
        var stream = gathered(from: space.top + bar, x: x, width: width, in: space)
        stream.isHeld = isHeld
        stream.title = isSet ? "a month, from \(checks) \(checks == 1 ? "paycheck" : "paychecks")" : "Drag left or right"
        stream.value = isSet ? monthly.currencyWhole : nil
        stream.labelY = stream.y1 + 14
        return StreamScene(source: StreamSource(x: x, width: width, y: space.top, height: bar, isHeld: isHeld), ribbons: [stream], height: space.bottom)
    }

    // MARK: What you keep

    /// One month's income split three ways.
    struct Split: Equatable {
        var income: Double
        var bills: Double
        /// Share of income kept, 0 to 1.
        var rate: Double

        var hasIncome: Bool { income > 0 }
        var held: Double { min(max(bills, 0), income) }
        /// Most of it could be kept, but never money that bills need.
        var limit: Double { hasIncome ? max(min(0.6, 1 - held / income), 0) : 0 }
        func limited(_ rate: Double) -> Double { min(max(rate, 0), limit) }
        var kept: Double { income * limited(rate) }
        var left: Double { max(income - held - kept, 0) }
    }

    static func split(_ split: Split, title: String = "Each month", isHeld: Bool = false, _ space: StageSpace) -> StreamScene {
        let all = [(bills, "Bills", split.held, Color.streamBills), (spending, "Spending", split.left, .streamSpending), (saving, "Saving", split.kept, .streamSaving)]
        // A paycheck with no bills yet shows two streams; saving always stays, so there's something to drag.
        // Before there's any income, all three show at the same size.
        let parts = split.hasIncome ? all.filter { $0.0 == saving || $0.2 >= 0.5 } : all
        let y = space.top + bar
        let bend = max(min(space.floor - 40, y + 230), y + 50), tail = max(space.floor - bend, 40)
        let tops = StreamMath.proportional(parts.map(\.2), start: space.left, width: space.inner)
        let ends = StreamMath.roomy(parts.map(\.2), start: space.left, width: space.inner, gap: 8, minimum: 66)
        return StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar, title: split.hasIncome ? title : "Your month", value: split.hasIncome ? split.income.currencyWhole : ""),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: y, x1: ends[index].start, w1: ends[index].width, y1: bend, tail: tail,
                       color: part.3, title: part.1, value: split.hasIncome ? part.2.currencyWhole : nil, labelY: bend + 8,
                       accessibilityLabel: split.hasIncome ? "\(part.1), \(part.2.currencyWhole)" : "", isHeld: isHeld, stiffness: isHeld ? 36 : StreamMath.stiffness)
            },
            height: space.bottom
        )
    }

    /// Before anything is kept: bills, and the rest still in one piece.
    static func month(_ split: Split, _ space: StageSpace) -> StreamScene {
        var scene = self.split(Split(income: split.income, bills: split.bills, rate: 0), title: "Each month", space)
        let y = space.top + bar, parts = split.held >= 0.5 ? [split.held, split.left] : [split.left]
        let tops = StreamMath.proportional(parts, start: space.left, width: space.inner)
        let ends = StreamMath.roomy(parts, start: space.left, width: space.inner, gap: 8, minimum: 66)
        scene.ribbons = scene.ribbons.filter { $0.id != saving && (parts.count == 2 || $0.id != bills) }.enumerated().map { index, ribbon in
            var ribbon = ribbon
            (ribbon.x0, ribbon.w0, ribbon.x1, ribbon.w1, ribbon.y0) = (tops[index].start, tops[index].width, ends[index].start, ends[index].width, y)
            if ribbon.id == spending { ribbon.title = "To keep or spend" }
            return ribbon
        }
        return scene
    }

    /// How Safe to Spend comes out of checking. Without a result it's only the idea, with no amounts;
    /// the last step fills in the same picture, so the streams add up to the number above them.
    static func safe(_ result: SafeToSpendResult?, _ space: StageSpace) -> StreamScene {
        let y = space.top + bar, bend = max(min(space.floor - 52, y + 230), y + 50)
        let all = [
            (bills, "Bills and cards", result.map { $0.cardOwed + $0.billReserve } ?? 1, Color.streamBills),
            (spending, "Safe to spend", result.map { max($0.amount, 0) } ?? 1.3, .streamSpending),
            (saving, "Savings", result?.savingsReserve ?? 1, .streamSaving),
            ("cushion", "Cushion", result?.checkingBuffer ?? 0.8, .streamMore)
        ]
        let parts = all.filter { $0.2 >= 0.5 }
        let short = max(-(result?.amount ?? 0), 0), have = result.map { $0.cash + $0.expectedIncome } ?? 1
        let tops = StreamMath.proportional(parts.map(\.2), start: space.left, width: space.inner)
        let ends = StreamMath.roomy(parts.map(\.2), start: space.left, width: space.inner, gap: 8, minimum: 72)
        return StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar,
                                 title: (result?.expectedIncome ?? 0) >= 0.5 ? "Checking and next pay" : "In checking", value: result == nil ? "" : have.currencyWhole,
                                 covered: short >= 0.5 ? max(have, 0) / (max(have, 0) + short) : 1, shortLabel: "\(short.currencyWhole) short"),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: y, x1: ends[index].start, w1: ends[index].width, y1: bend, tail: max(space.floor - bend, 40),
                       color: part.3, title: part.1, value: result == nil ? nil : part.2.currencyWhole, labelY: bend + 2,
                       accessibilityLabel: result == nil ? "" : "\(part.1), \(part.2.currencyWhole)", fitsTitle: true)
            },
            height: space.bottom
        )
    }

    /// Checking, with what's owed on cards already out of it.
    static func card(cash: Double, owed: Double, _ space: StageSpace) -> StreamScene {
        let held = min(max(owed, 0), max(cash, 0)), y = space.top + bar
        let bend = max(min(space.floor - 40, y + 230), y + 50)
        let parts = [(bills, "For your cards", held, Color.streamBills), (spending, "Everything else", max(cash - held, 0), .streamSpending)].filter { $0.2 >= 0.5 }
        let tops = StreamMath.proportional(parts.map(\.2), start: space.left, width: space.inner)
        let ends = StreamMath.roomy(parts.map(\.2), start: space.left, width: space.inner, gap: 8, minimum: 104)
        return StreamScene(
            source: StreamSource(x: space.left, width: space.inner, y: space.top, height: bar, title: "In checking", value: cash.currencyWhole),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: y, x1: ends[index].start, w1: ends[index].width, y1: bend, tail: max(space.floor - bend, 40),
                       color: part.3, title: part.1, value: part.2.currencyWhole, labelY: bend + 8, accessibilityLabel: "\(part.1), \(part.2.currencyWhole)")
            },
            height: space.bottom
        )
    }

    /// How full each card is, with the line to stay under.
    static func credit(_ plans: [CardPlan], _ space: StageSpace) -> StreamScene {
        CreditStreams(plans: plans).scene(left: space.left, width: space.inner, top: space.top, bottom: max(min(space.floor - 44, space.top + 260), space.top + 90), height: space.bottom)
    }

    /// The edge between spending and saving, where the grip sits.
    static func edge(_ split: Split, _ space: StageSpace) -> CGPoint {
        let share = split.kept / max(split.held + split.left + split.kept, 1)
        return CGPoint(x: space.left + space.inner * (1 - share), y: space.top + bar + 10)
    }
}
