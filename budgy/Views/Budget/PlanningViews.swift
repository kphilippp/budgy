import SwiftUI
import Charts

struct PlanningHubView: View {
    var engine: FinanceEngine

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                PlanningHero()
                NavigationLink {
                    CashFlowForecastView(engine: engine)
                } label: {
                    PlanningDestinationRow(title: "90-Day Cash Flow", detail: "See paychecks, reserves, and future spending room",
                                           systemImage: "chart.xyaxis.line", color: .blue)
                }
                .buttonStyle(.plain)

                NavigationLink {
                    SpendingReportsView(engine: engine)
                } label: {
                    PlanningDestinationRow(title: "Spending Reports", detail: "Explore where your money went by size and period",
                                           systemImage: "square.grid.3x3.fill", color: .purple)
                }
                .buttonStyle(.plain)
            }
            .padding()
        }
        .budgyCanvas()
        .navigationTitle("Plan & Reports")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PlanningHero: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Look forward, not just backward")
                .font(.display(.title2))
            Text("Forecasts use your conservative base paycheck, recurring charges, card balances, goals, and protected buffer.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct PlanningDestinationRow: View {
    var title: String
    var detail: String
    var systemImage: String
    var color: Color

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemImage: systemImage, color: color, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .card()
    }
}

struct CashFlowForecastView: View {
    var engine: FinanceEngine

    private var points: [CashFlowPoint] {
        (0...13).map { week in
            let date = Calendar.current.date(byAdding: .day, value: max(week * 7, 1), to: engine.now) ?? engine.now
            let result = engine.safeToSpend(until: date)
            return CashFlowPoint(date: date, amount: result.amount, income: result.expectedIncome,
                                 reserved: result.cardOwed + result.upcomingTotal + result.goalReserve + result.checkingBuffer)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForecastSummary(points: points)
                ForecastChart(points: points)
                ForecastMilestones(points: points)
                Text("This is a planning forecast, not a bank-balance guarantee. It assumes your base paycheck and known recurring charges continue, and it protects savings and your checking buffer.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
            }
            .padding()
        }
        .budgyCanvas()
        .navigationTitle("90-Day Cash Flow")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CashFlowPoint: Identifiable {
    var id: Date { date }
    var date: Date
    var amount: Double
    var income: Double
    var reserved: Double
}

private struct ForecastSummary: View {
    var points: [CashFlowPoint]

    var body: some View {
        let ending = points.last?.amount ?? 0
        VStack(alignment: .leading, spacing: 8) {
            Text("Projected spending room").font(.subheadline).foregroundStyle(.secondary)
            MoneyText(ending, size: 48)
            Text("at the end of the next 90 days")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct ForecastChart: View {
    var points: [CashFlowPoint]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spending room over time").font(.headline)
            Chart(points) { point in
                AreaMark(x: .value("Date", point.date), y: .value("Available", point.amount))
                    .foregroundStyle(.linearGradient(colors: [.blue.opacity(0.32), .blue.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Date", point.date), y: .value("Available", point.amount))
                    .foregroundStyle(.blue)
                    .lineStyle(.init(lineWidth: 3, lineCap: .round))
                    .interpolationMethod(.catmullRom)
                RuleMark(y: .value("Zero", 0)).foregroundStyle(.red.opacity(0.45)).lineStyle(.init(dash: [4]))
            }
            .chartYAxis { AxisMarks(format: Decimal.FormatStyle.Currency(code: "USD").precision(.fractionLength(0))) }
            .frame(height: 240)
        }
        .card()
    }
}

private struct ForecastMilestones: View {
    var points: [CashFlowPoint]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Milestones").font(.headline)
            ForEach(points.filter { Calendar.current.component(.weekOfYear, from: $0.date).isMultiple(of: 4) }) { point in
                HStack {
                    Text(point.date, format: .dateTime.month(.abbreviated).day())
                    Spacer()
                    Text(point.amount.currencyWhole)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(point.amount >= 0 ? .positive : .negative)
                }
                .font(.subheadline)
            }
        }
        .card()
    }
}

struct SpendingReportsView: View {
    var engine: FinanceEngine
    @State private var days = 30

    private var rows: [SpendingReportItem] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: engine.now) ?? engine.now
        return engine.spending(from: start, to: engine.now.addingTimeInterval(86_400))
            .filter { $0.amount > 0 }
            .map { SpendingReportItem(name: $0.category, amount: $0.amount) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Period", selection: $days) {
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("1 year").tag(365)
                }
                .pickerStyle(.segmented)

                SpendingReportSummary(rows: rows, days: days)
                SpendingTreemap(items: rows)
                SpendingRanking(items: rows)
            }
            .padding()
        }
        .budgyCanvas()
        .navigationTitle("Spending Reports")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SpendingReportItem: Identifiable {
    var id: String { name }
    var name: String
    var amount: Double
}

private struct SpendingReportSummary: View {
    var rows: [SpendingReportItem]
    var days: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Total spent in \(days) days").font(.subheadline).foregroundStyle(.secondary)
            MoneyText(rows.reduce(0) { $0 + $1.amount }, size: 48)
            if let largest = rows.max(by: { $0.amount < $1.amount }) {
                Text("Largest: \(largest.name) at \(largest.amount.currencyWhole)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct SpendingTreemap: View {
    var items: [SpendingReportItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spending map").font(.headline)
            if items.isEmpty {
                Text("No spending in this period.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                GeometryReader { proxy in
                    let tiles = TreemapEngine.layout(items: Array(items.prefix(12)), in: CGRect(origin: .zero, size: proxy.size))
                    ZStack(alignment: .topLeading) {
                        ForEach(tiles) { tile in
                            TreemapTile(tile: tile)
                                .frame(width: max(tile.rect.width - 4, 0), height: max(tile.rect.height - 4, 0))
                                .offset(x: tile.rect.minX + 2, y: tile.rect.minY + 2)
                        }
                    }
                }
                .frame(height: 280)
                .clipShape(.rect(cornerRadius: Radius.field))
            }
        }
        .card()
    }
}

private struct TreemapTileValue: Identifiable {
    var id: String { name }
    var name: String
    var amount: Double
    var rect: CGRect
    var colorIndex: Int
}

private enum TreemapEngine {
    static func layout(items: [SpendingReportItem], in rect: CGRect) -> [TreemapTileValue] {
        let sorted = items.sorted { $0.amount > $1.amount }
        return split(sorted, in: rect, colorOffset: 0)
    }

    private static func split(_ items: [SpendingReportItem], in rect: CGRect, colorOffset: Int) -> [TreemapTileValue] {
        guard let first = items.first else { return [] }
        if items.count == 1 {
            return [TreemapTileValue(name: first.name, amount: first.amount, rect: rect, colorIndex: colorOffset)]
        }

        let total = items.reduce(0) { $0 + $1.amount }
        var running = 0.0
        var splitIndex = 1
        for index in 0..<(items.count - 1) {
            running += items[index].amount
            splitIndex = index + 1
            if running >= total / 2 { break }
        }
        let leading = Array(items[..<splitIndex])
        let trailing = Array(items[splitIndex...])
        let leadingTotal = leading.reduce(0) { $0 + $1.amount }
        let fraction = total > 0 ? leadingTotal / total : 0.5

        let firstRect: CGRect
        let secondRect: CGRect
        if rect.width >= rect.height {
            let width = rect.width * fraction
            firstRect = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
            secondRect = CGRect(x: rect.minX + width, y: rect.minY, width: rect.width - width, height: rect.height)
        } else {
            let height = rect.height * fraction
            firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height)
            secondRect = CGRect(x: rect.minX, y: rect.minY + height, width: rect.width, height: rect.height - height)
        }
        return split(leading, in: firstRect, colorOffset: colorOffset)
            + split(trailing, in: secondRect, colorOffset: colorOffset + leading.count)
    }
}

private struct TreemapTile: View {
    var tile: TreemapTileValue
    private let colors: [Color] = [.blue, .purple, .orange, .mint, .pink, .cyan, .indigo, .green]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tile.name).font(.caption.weight(.semibold)).lineLimit(2)
            Text(tile.amount.currencyWhole).font(.caption2.monospacedDigit())
        }
        .foregroundStyle(.white)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors[tile.colorIndex % colors.count].gradient, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

private struct SpendingRanking: View {
    var items: [SpendingReportItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Categories").font(.headline)
            ForEach(items) { item in
                HStack {
                    Text(item.name).font(.subheadline)
                    Spacer()
                    Text(item.amount.currencyWhole).font(.subheadline.weight(.semibold).monospacedDigit())
                }
            }
        }
        .card()
    }
}
