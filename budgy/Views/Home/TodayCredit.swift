import SwiftData
import SwiftUI

/// Every card's level, the next thing to pay, and your score, in one place on Today.
struct TodayCredit: View {
    var plans: [CardPlan]
    @Query(sort: \CreditScore.date) private var scores: [CreditScore]
    @State private var page = 0
    @State private var isOpen = false
    @State private var isAddingScore = false

    var body: some View {
        let streams = CreditStreams(plans: plans, page: page)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: "Credit")
                Button { isOpen = true } label: {
                    Text("See all").font(.subheadline.weight(.medium)).padding(.vertical, 12).padding(.leading, 24).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.accentInk)
                .padding(.vertical, -12)
            }
            // The header brings its own small inset; the rows below don't.
            .padding(.leading, -4)
            if let overall = streams.overall { levels(streams, overall: overall) }
            if let next { row(next) }
            scoreRow
        }
        .padding(.horizontal, 8)
        .navigationDestination(isPresented: $isOpen) { CreditView() }
        .sheet(isPresented: $isAddingScore) { ScoreEditor() }
    }

    @ViewBuilder private func levels(_ streams: CreditStreams, overall: Double) -> some View {
        let used = streams.cards.reduce(0) { $0 + $1.used * $1.limit }, limits = streams.cards.reduce(0) { $0 + $1.limit }
        VStack(alignment: .leading, spacing: 2) {
            Text("\(CardPlan.percent(overall)) used")
                .scaledFont(size: 25, weight: .bold, relativeTo: .title2)
                .contentTransition(.numericText())
            Text("\(used.currencyWhole) of \(limits.currencyWhole)\(streams.cards.count > 1 ? " across \(streams.cards.count) cards" : "")")
                .font(.subheadline)
                .foregroundStyle(.inkSecondary)
        }
        .monospacedDigit()
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        StreamField(height: 214) { streams.scene(left: 0, width: $0, top: 0, bottom: 166, height: 214) } onTap: { id in
            if id == CreditStreams.moreID { page += 1 } else { isOpen = true }
        }
    }

    // MARK: What to pay

    private struct Next {
        var name: String
        var note: String
        var value = ""
        var dot: Color
    }

    /// The early payment that helps your score, or else the next one due.
    private var next: Next? {
        func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
        if let plan = plans.first(where: \.needsPayment) {
            guard plan.canPay >= 1 else { return Next(name: "\(plan.card.name) is high", note: "It's heading for \(CardPlan.percent(plan.reports)). Bills and your cushion come first.", dot: .streamBills) }
            return Next(name: plan.payBy.map { "Pay by \(day($0))" } ?? "Pay before the statement closes",
                        note: "\(plan.card.name), gets it to \(CardPlan.percent(plan.reports(paying: plan.canPay)))", value: plan.canPay.currencyWhole, dot: .streamBills)
        }
        if let plan = plans.first(where: { $0.limit <= 0 }) { return Next(name: "Add a limit for \(plan.card.name)", note: "Then Budgy can tell you what to pay, and when.", dot: .hairline) }
        let owing = plans.filter { $0.dueAmount >= 1 && $0.due != nil }
        if let plan = owing.min(by: { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }), let due = plan.due {
            return Next(name: "Pay by \(day(due))", note: "\(plan.card.name), so there's no interest", value: plan.dueAmount.currencyWhole, dot: .streamSpending)
        }
        return plans.isEmpty ? nil : Next(name: "No early payment needed", note: "Every card is under 30%.", dot: .streamSpending)
    }

    private func row(_ next: Next) -> some View {
        Button { isOpen = true } label: {
            LedgerRow(name: next.name, note: next.note, dot: next.dot, value: next.value, showsChevron: true)
        }
        .buttonStyle(.pressable)
    }

    // MARK: Score

    @ViewBuilder private var scoreRow: some View {
        let history = CreditHistory(scores: scores, cards: [])
        Button { if history.latest == nil { isAddingScore = true } else { isOpen = true } } label: {
            if let latest = history.latest {
                LedgerRow(name: "Credit score", note: "\(CreditHistory.band(latest.score)), \(latest.date.formatted(.dateTime.month(.abbreviated).day()))",
                          dot: .streamSaving, value: latest.score.formatted(.number.grouping(.never)),
                          valueNote: history.change.map { $0.points == 0 ? "no change" : "\($0.points > 0 ? "up" : "down") \(abs($0.points))" } ?? "",
                          showsChevron: true, showsDivider: false)
            } else {
                LedgerRow(name: "Add your credit score", note: "Type it in once a month to see it move.", dot: .streamSaving, showsChevron: true, showsDivider: false)
            }
        }
        .buttonStyle(.pressable)
    }
}
