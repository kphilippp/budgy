import SwiftUI

/// Spending by month: one river down the page, as wide as each month was, with a stream for each group.
struct SpendingByMonthView: View {
    var body: some View {
        EngineReader { engine in
            MonthsContent(history: engine.spendingHistory(), categories: engine.categories, day: MonthsContent.day(engine))
        }
        .budgyCanvas()
        .navigationTitle("Spending by month")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MonthsContent: View {
    var history: SpendingHistory
    var categories: [Category]
    /// "day 14 of 31"
    var day: String
    @State private var selection: Date?

    static func day(_ engine: FinanceEngine) -> String {
        let period = engine.budgetMonth()
        let gone = (engine.calendar.dateComponents([.day], from: period.start, to: engine.now).day ?? 0) + 1
        return "day \(gone) of \(period.dayCount)"
    }

    var body: some View {
        let months = history.months
        let open = months.firstIndex { $0.id == selection } ?? months.count - 1
        let hasMoney = months.contains { $0.total > 0.5 }

        StreamPage(facts: hasMoney ? facts : []) {
            if let usual = history.usualTotal {
                DetailHeader(title: "\(usual.currencyWhole) a month", detail: "usual", note: "Over \(history.complete.count) whole \(history.complete.count == 1 ? "month" : "months"), not counting bills.")
            } else {
                DetailHeader(title: "\((months.last?.total ?? 0).currencyWhole) so far", note: "Your usual shows up after one whole month. Bills aren't in here.")
            }
        } stage: {
            if hasMoney { MonthRiver(history: history, open: open) { selection = months[$0].id } }
        } listHeader: {
            if hasMoney, months.indices.contains(open) {
                StreamListHeader(title: "\(name(months[open], .wide))\(months[open].isCurrent ? " so far" : "")",
                                 detail: months[open].isCurrent ? day : months[open].isPartial ? "history starts here" : "against your usual", showsColumns: false)
            }
        } content: {
            Group {
                if hasMoney, months.indices.contains(open) { StreamList(rows: rows(months[open]), columns: false) }
                else { ListNote("Purchases show up here as your bank sends them, one river for every month.") }
            }
            .padding(.horizontal, 8)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func name(_ month: SpendingHistory.Month, _ style: Date.FormatStyle.Symbol.Month) -> String { month.middle.formatted(.dateTime.month(style)) }

    private func rows(_ month: SpendingHistory.Month) -> [StreamRow] {
        history.groups.indices.map { index in
            let group = history.groups[index], amount = month.amounts[index], usual = history.usual(index) ?? 0
            let change = amount - usual
            var detail = "", isHigh = false
            if usual > 1 {
                if month.isCurrent { detail = "\((amount / usual).formatted(.percent.precision(.fractionLength(0)))) of usual"; isHigh = amount > usual * 1.15 }
                else if abs(change) < usual * 0.05 { detail = "as usual" }
                else { detail = "\(abs(change).currencyWhole) \(change > 0 ? "more" : "less")"; isHigh = change > usual * 0.15 }
            }
            let category = categories.first { $0.id == group.categoryID }
            return StreamRow(
                id: group.id, name: group.name, detail: detail, value: amount,
                icon: .init(category?.systemImage ?? "ellipsis", colorName: group.colorName), fraction: usual > 1 ? amount / usual / 1.6 : amount / max(month.total, 1),
                color: .stream(named: group.colorName), isOver: isHigh, destination: category.map { .group($0) }
            )
        }
    }

    private var facts: [Fact] {
        let whole = history.complete
        guard let most = whole.max(by: { $0.total < $1.total }), let least = whole.min(by: { $0.total < $1.total }), let usual = history.usualTotal else { return [] }
        return [
            Fact(title: "Highest", value: name(most, .wide), detail: most.total.currencyWhole),
            Fact(title: "Lowest", value: name(least, .wide), detail: least.total.currencyWhole),
            Fact(title: "Each day", value: (usual / 30.44).currencyWhole, detail: "on average")
        ]
    }
}

private struct MonthRiver: View {
    var history: SpendingHistory
    var open: Int
    var select: (Int) -> Void

    private static let row = 50.0, flat = 22.0

    var body: some View {
        let months = history.months
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10).fill(Color.surface)
                .frame(height: 38)
                .padding(.horizontal, 14)
                .offset(y: Double(open) * Self.row)
                .animation(Motion.standard, value: open)
            GeometryReader { proxy in RiverField(river: river(width: proxy.size.width)) }
            VStack(spacing: 0) {
                ForEach(Array(months.enumerated()), id: \.element.id) { index, month in
                    Button { select(index) } label: {
                        HStack {
                            Text(month.middle.formatted(.dateTime.month(.abbreviated)))
                            Spacer(minLength: 4)
                            Text(month.total.currencyWhole)
                        }
                        .font(.subheadline.weight(index == open ? .bold : .medium))
                        .foregroundStyle(index == open ? Color.ink : .inkSecondary)
                        .monospacedDigit()
                        .frame(width: 100, height: 38)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 24)
                        .frame(height: Self.row, alignment: .top)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(month.middle.formatted(.dateTime.month(.wide))), \(month.total.currencyWhole)")
                    .accessibilityAddTraits(index == open ? .isSelected : [])
                }
            }
        }
        .frame(height: Double(months.count) * Self.row)
        .dynamicTypeSize(.large)
    }

    /// Each month keeps its own width for a moment, then bends into the next.
    private func river(width: Double) -> River {
        let most = max(history.months.map(\.total).max() ?? 1, 1), scale = (width - 48 - 116) / most
        let levels = history.months.enumerated().flatMap { index, month in
            let widths = month.amounts.map { $0 * scale }, top = 8 + Double(index) * Self.row
            return [River.level(y: top, x: 24, widths: widths), River.level(y: top + Self.flat + (index == history.months.count - 1 ? 12 : 0), x: 24, widths: widths)]
        }
        return River(id: history.groups.map(\.id).joined(), colors: history.groups.map { .stream(named: $0.colorName) }, levels: levels)
    }
}
