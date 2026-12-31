import AuthenticationServices
import SwiftData
import SwiftUI

/// Each card as a stream as wide as its limit and solid as far down as it's used, with a line at 30%.
struct CreditStreams {
    static let moreID = "more"
    static let limit = 4
    static let height = 254.0

    struct Card: Equatable {
        var id: String
        var name: String
        var limit: Double
        var used: Double
    }

    var cards: [Card]
    var page = 0

    init(plans: [CardPlan], page: Int = 0) {
        cards = plans.filter { $0.limit > 0 }.map { Card(id: $0.id.uuidString, name: $0.card.name, limit: $0.limit, used: $0.used) }
        self.page = page
    }

    /// Of all limits together, 0 to 1. Nil without any limits.
    var overall: Double? {
        let limits = cards.reduce(0) { $0 + $1.limit }
        return limits > 0 ? cards.reduce(0) { $0 + $1.used * $1.limit } / limits : nil
    }

    func scene(width: Double) -> StreamScene { scene(left: 24, width: width - 48, top: 0, bottom: 206, height: Self.height) }

    func scene(left: Double, width: Double, top: Double, bottom: Double, height: Double) -> StreamScene {
        let bar = 28.0, start = top + bar, bend = start + (bottom - start) * 0.44
        let (shown, rest) = StreamMath.page(cards, limit: Self.limit, page: page)
        var columns = shown
        if !rest.isEmpty {
            let limits = rest.reduce(0) { $0 + $1.limit }
            columns.append(Card(id: Self.moreID, name: "\(rest.count) more", limit: limits, used: rest.reduce(0) { $0 + $1.used * $1.limit } / max(limits, 1)))
        }
        let tops = StreamMath.proportional(columns.map(\.limit), start: left, width: width)
        let landings = StreamMath.roomy(columns.map(\.limit), start: left, width: width, gap: 8, minimum: 70)
        return StreamScene(
            source: StreamSource(x: left, width: width, y: top, height: bar, title: "All limits", value: cards.reduce(0) { $0 + $1.limit }.currencyWhole),
            ribbons: columns.enumerated().map { index, card in
                let isOver = card.used >= 0.295
                return Ribbon(
                    id: card.id, x0: tops[index].start, w0: tops[index].width, y0: start,
                    x1: landings[index].start, w1: landings[index].width, y1: bend, tail: bottom - bend,
                    color: card.id == Self.moreID ? .streamMore : isOver ? .streamBills : .streamSpending,
                    title: card.name, value: CardPlan.percent(card.used), labelY: bottom + 18,
                    accessibilityLabel: "\(card.name), \(CardPlan.percent(card.used)) of its limit used",
                    fill: min(max(card.used, 0), 1), fitsTitle: true, labelsBelow: true, isValueNegative: isOver, hasFixedValue: true
                )
            },
            height: height,
            pace: cards.isEmpty ? nil : .init(y: start + (bottom - start) * 0.3, label: "30%")
        )
    }
}

/// Credit: how full each card is, what to pay before its statement, and what to pay by the due date.
struct CreditView: View {
    var body: some View { CreditPage() }
}

/// Apart from `CreditView` so navigation can rebuild that freely. See `FoundView`.
private struct CreditPage: View {
    @Query private var banks: [PlaidItem]
    @Query(sort: \CreditScore.date) private var scores: [CreditScore]

    var body: some View {
        EngineReader { engine in
            let plans = engine.cardPlans
            CreditContent(plans: plans, credit: engine.credit, banks: banks, history: CreditHistory(scores: scores, cards: plans.map(\.card), now: engine.now, calendar: engine.calendar))
        }
            .budgyCanvas()
            .navigationTitle("Credit")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CreditContent: View {
    var plans: [CardPlan]
    var credit: CreditSnapshot
    var banks: [PlaidItem]
    var history: CreditHistory
    @State private var page = 0
    @State private var editing: Account?
    @State private var isAddingScore = false

    var body: some View {
        let streams = CreditStreams(plans: plans, page: page)
        StreamPage(facts: facts) {
            DetailHeader(
                title: streams.overall.map { "\(CardPlan.percent($0)) used" } ?? (plans.isEmpty ? "No cards yet" : "Your cards"),
                detail: plans.count > 1 ? "across \(plans.count) cards" : "",
                note: plans.isEmpty ? "" : "Banks report this once a month, when your statement closes. Lower is better, and under 30% is the goal."
            )
        } stage: {
            if !streams.cards.isEmpty {
                StreamField(height: CreditStreams.height, scene: streams.scene) { id in
                    if id == CreditStreams.moreID { page += 1 } else { editing = plans.first { $0.id.uuidString == id }?.card }
                }
            }
        } listHeader: {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if plans.isEmpty { ListNote("Connect a credit card, or add one by hand in Accounts, to see what to pay and when.") }
                CreditScoreSection(history: history) { isAddingScore = true }
                ForEach(plans) { plan in CardPlanSection(plan: plan) { editing = plan.card } }
                CardDatesOffer(banks: banks.filter { $0.cardDetails == "available" })
                if !plans.isEmpty { howItWorks }
            }
            .padding(.horizontal, 8)
        }
        .sheet(item: $editing) { AccountEditor(account: $0) }
        .sheet(isPresented: $isAddingScore) { ScoreEditor() }
    }

    @ViewBuilder private var howItWorks: some View {
        LedgerHeading(title: "What counts most")
        LedgerRow(name: "Paying on time", note: "The biggest part of a score. Set up autopay for at least the minimum, so nothing is ever 30 days late.")
        LedgerRow(name: "Using less of your limits", note: "Next biggest. It resets with every statement, so one high month doesn't last.")
        LedgerRow(name: "Time", note: "Keep old cards open. Closing one shrinks your limits, and new ones each cost you a little.")
        LedgerRow(name: "You don't need to hit 0%", note: "A small balance that you pay in full does just as well, and there's never a reason to pay interest.", showsDivider: false)
        ListNote("Paying a card early doesn't change Safe to Spend: that money was already set aside.")
    }

    private var facts: [Fact] {
        guard !plans.isEmpty else { return [] }
        func day(_ date: Date?) -> String { date?.formatted(.dateTime.month(.abbreviated).day()) ?? "Not set" }
        let closes = plans.compactMap(\.closes).min(), due = plans.filter { $0.dueAmount >= 1 }.compactMap(\.due).min()
        return [
            Fact(title: "Next statement", value: day(closes), detail: closes?.relativeDayText ?? "tap a card to add it"),
            Fact(title: "Payment due", value: due.map { day($0) } ?? (plans.allSatisfy { $0.dueAmount < 1 } ? "Nothing" : "Not set"), detail: due?.relativeDayText ?? ""),
            credit.lateFees12Months > 0
                ? Fact(title: "Late fees", value: credit.lateFees12Months.currencyWhole, detail: "past 12 months")
                : Fact(title: "Interest", value: credit.interestPaid90Days.currencyWhole, detail: "past 90 days")
        ]
    }
}

/// One card: the early payment that helps your score, then the one that's due.
private struct CardPlanSection: View {
    var plan: CardPlan
    var edit: () -> Void

    var body: some View {
        LedgerHeading(title: plan.card.name, trailing: plan.limit > 0 ? "\(plan.owed.currencyWhole) of \(plan.limit.currencyWhole)" : plan.owed.currencyWhole)
        Button(action: edit) {
            LedgerRow(name: plan.headline, note: plan.detail, dot: plan.needsPayment ? .streamBills : .streamSpending, showsChevron: true)
        }
        .buttonStyle(.pressable)
        if let stretch = plan.stretchText { ListNote(stretch) }
        Button(action: edit) {
            LedgerRow(
                name: plan.dueAmount < 1 ? "Nothing due" : plan.statementLeft == nil ? "Pay it in full" : "Pay the rest of your statement",
                note: plan.due.map { "Due \($0.formatted(.dateTime.month(.abbreviated).day())). Paying in full by then means no interest." } ?? "Add the day it's due, so Budgy can remind you.",
                dot: .hairline, value: plan.dueAmount < 1 ? "" : plan.dueAmount.currencyWhole, showsChevron: true, showsDivider: false
            )
        }
        .buttonStyle(.pressable)
    }
}

/// Lets a bank that's already connected fill in the statement and due dates by itself.
struct CardDatesOffer: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    var banks: [PlaidItem]
    @State private var working: String?
    @State private var problem: String?

    var body: some View {
        ForEach(banks) { bank in
            Button { Task { await ask(bank) } } label: {
                LedgerRow(name: working == bank.itemID ? "Asking \(bank.institutionName)…" : "Get dates from \(bank.institutionName)",
                          note: "Sign in once more, and your statement and due dates fill in and stay right.", showsChevron: true)
            }
            .buttonStyle(.pressable)
            .disabled(working != nil)
        }
        if let problem { Text(problem).font(.footnote).foregroundStyle(.negative) }
    }

    private func ask(_ bank: PlaidItem) async {
        working = bank.itemID
        problem = nil
        defer { working = nil }
        do {
            let connected = try await sync.connectBank(investments: false, reconnecting: bank.itemID, cardDetails: true, context: context) { url in
                _ = try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "budgy")
            }
            if connected == nil { problem = "\(bank.institutionName) didn't share the dates. You can type them in instead." }
        } catch {
            problem = error.localizedDescription
        }
    }
}
