import SwiftData
import SwiftUI

/// What Budgy costs to run and what a price would leave. Only in test builds.
struct RunningCostsView: View {
    @Query(filter: #Predicate<PlaidItem> { !$0.itemID.starts(with: "demo-") }) private var banks: [PlaidItem]

    var body: some View {
        RunningCostsPage(banks: banks.count)
            .budgyCanvas()
            .navigationTitle("Costs and pricing")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RunningCostsPage: View {
    var banks: Int
    @State private var costs = RunningCosts(price: 4.99, banksPerPerson: 2, people: 10)

    var body: some View {
        StreamPage {
            DetailHeader(title: "\(RunningCosts.apple.currency) a month", note: "What Budgy costs you to run today. All of it is Apple's yearly fee.")
        } stage: {
            EmptyView()
        } listHeader: {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                LedgerHeading(title: "Now")
                LedgerRow(name: "Apple Developer", note: "$99 a year", value: RunningCosts.apple.currency)
                LedgerRow(name: "Cloudflare", note: "Server and database, on the free plan", value: 0.0.currency)
                LedgerRow(name: "Plaid", note: "Free trial, up to 10 bank connections ever", value: 0.0.currency, showsDivider: false)
                if banks > 0 {
                    footnote("After the trial, your \(banks) \(banks == 1 ? "bank" : "banks") would cost \((Double(banks) * RunningCosts.plaidPerBank).currency) a month.")
                }

                LedgerHeading(title: "If you charged").padding(.top, 12)
                ControlRow(title: "Price a month") {
                    Picker("Price a month", selection: $costs.price) {
                        ForEach(RunningCosts.prices, id: \.self) { Text($0.currency).tag($0) }
                    }
                    .labelsHidden().fixedSize().tint(.inkSecondary).padding(.trailing, -12)
                }
                ControlRow(title: "Banks per person", note: "\(costs.banksPerPerson)") {
                    Stepper("Banks per person", value: $costs.banksPerPerson, in: 1...10).labelsHidden()
                }
                ControlRow(title: "People paying", note: costs.people.formatted(), showsDivider: false) {
                    Stepper("People paying", value: $costs.people, in: 0...1_000, step: costs.people < 10 ? 1 : 10).labelsHidden()
                }

                StreamField(height: 112) { scene(width: $0) } onTap: { _ in }
                    .padding(.horizontal, -24)
                    .padding(.vertical, 14)

                LedgerRow(name: "You keep per person", note: "After Apple's 15% and Plaid", value: costs.kept.currency, valueColor: costs.kept < 0 ? .negative : .ink)
                LedgerRow(name: "Fixed costs", note: "Apple's fee, plus Cloudflare's $5 plan", value: RunningCosts.fixed.currency)
                LedgerRow(name: costs.profit < 0 ? "You'd be short" : "You'd make", note: "A month, with \(costs.people) paying", value: abs(costs.profit).currency,
                          valueColor: costs.profit < 0 ? .negative : .ink, showsDivider: false)
                footnote(costs.breakEven.map { "\($0) \($0 == 1 ? "person" : "people") paying would cover everything." } ?? "At this price, each person costs more than they pay.")

                LedgerHeading(title: "What others charge a month").padding(.top, 12)
                LedgerRow(name: "YNAB", value: "$14.99")
                LedgerRow(name: "Copilot", value: "About $13")
                LedgerRow(name: "Monarch", note: "$99.99 a year", value: "$8.33")
                LedgerRow(name: "Rocket Money", note: "You pick the price", value: "$6 to $14", showsDivider: false)
                footnote("Checked December 30, 2026. An investment account adds about $0.18 to $0.35 a month at Plaid. People on a free trial cost you too, and taxes aren't counted. Only test builds show this page.")
            }
            .padding(.horizontal, 8)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.inkSecondary).monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 8)
    }

    /// One person's payment, split between everyone who takes a share.
    private func scene(width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48
        let parts = [("Apple", costs.toApple, Color.streamBills), ("Plaid", costs.toPlaid, .streamSaving), ("You", max(costs.kept, 0), .streamSpending)].filter { $0.1 > 0 }
        let tops = StreamMath.proportional(parts.map(\.1), start: 24, width: width)
        let landings = StreamMath.roomy(parts.map(\.1), start: 24, width: width, gap: 8, minimum: 62)
        return StreamScene(
            source: StreamSource(x: 24, width: width, y: 0, height: 30, title: "One person pays", value: costs.price.currency),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: 30, x1: landings[index].start, w1: landings[index].width, y1: 72, tail: 40, color: part.2,
                       title: part.0, value: part.1.currency, labelY: 88, accessibilityLabel: "\(part.0), \(part.1.currency)", fitsTitle: true)
            }, height: 112
        )
    }
}
