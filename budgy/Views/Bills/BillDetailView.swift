import SwiftUI
import SwiftData

/// One bill: what it has cost month by month, whether it's paid, and how it's set up.
struct BillDetailView: View {
    @Environment(\.dismiss) private var dismiss
    var item: RecurringItem
    @State private var isEditing = false

    var body: some View {
        EngineReader { engine in
            // Deleting it from the editor leaves nothing to show.
            if item.modelContext != nil, !item.isDeleted {
                BillContent(bill: BillHistory(item: item, engine: engine), edit: { isEditing = true })
            }
        }
        .budgyCanvas()
        .navigationTitle(item.isDeleted ? "" : item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { isEditing = true }.fontWeight(.semibold) }
        .sheet(isPresented: $isEditing, onDismiss: { if item.modelContext == nil || item.isDeleted { dismiss() } }) {
            RecurringEditor(item: item, defaultKind: item.kind)
        }
    }
}

/// A bill's payments, by month and one by one.
struct BillHistory {
    struct Payment: Identifiable {
        var id: UUID
        var date: Date
        var amount: Double
        /// Against the payment before it.
        var change: Double?
    }

    var item: RecurringItem
    var stream: StreamPlan.Stream?
    /// Newest first.
    var payments: [Payment]
    var bars: [HistoryStreams.Bar]
    var account: String?
    var heldBack: Double

    var isPaid: Bool { stream?.status == .paid }
    var paid: Double { payments.reduce(0) { $0 + $1.amount } }
    var usual: Double { payments.isEmpty ? item.amount : paid / Double(payments.count) }

    init(item: RecurringItem, engine: FinanceEngine) {
        self.item = item
        let plan = engine.streamPlan()
        stream = (plan.bills + plan.saving).first { $0.sourceID == item.id }
        let calendar = engine.calendar
        let thisMonth = calendar.dateInterval(of: .month, for: engine.now)?.start ?? engine.now
        let yearAgo = calendar.date(byAdding: .month, value: -11, to: thisMonth) ?? thisMonth

        let charges = (item.transactions ?? []).filter { $0.date >= yearAgo }.sorted { $0.date < $1.date }
        payments = charges.enumerated().map { index, charge in
            Payment(id: charge.id, date: charge.date, amount: abs(charge.amount), change: index > 0 ? abs(charge.amount) - abs(charges[index - 1].amount) : nil)
        }.reversed()
        account = charges.last?.account?.name
        let until = engine.safeToSpend().untilDate
        heldBack = item.kind == .payYourselfFirst ? 0 : Double(item.upcomingDueDates(through: until, includingUnreviewed: true, calendar: calendar).count) * item.amount

        // At least half a year, so a new bill still looks like a history that's filling up.
        let first = charges.first.flatMap { calendar.dateInterval(of: .month, for: $0.date)?.start } ?? thisMonth
        let shown = min(max((calendar.dateComponents([.month], from: first, to: thisMonth).month ?? 0) + 1, 6), 12)
        bars = (0..<shown).compactMap { index -> HistoryStreams.Bar? in
            guard let start = calendar.date(byAdding: .month, value: index - shown + 1, to: thisMonth), let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
            let inMonth = charges.filter { $0.date >= start && $0.date < end }
            var amount: Double? = inMonth.isEmpty ? nil : inMonth.reduce(0) { $0 + abs($1.amount) }
            var isPlanned = false
            if amount == nil {
                if let marked = item.lastChargedDate, marked >= start, marked < end { amount = item.amount }
                else if item.nextDueDate >= start, item.nextDueDate < end { amount = item.amount; isPlanned = true }
            }
            let name = start.formatted(.dateTime.month(.wide))
            return .init(id: "\(calendar.component(.year, from: start))-\(calendar.component(.month, from: start))", amount: amount,
                         caption: shown > 8 ? String(name.prefix(1)) : start.formatted(.dateTime.month(.abbreviated)),
                         label: "\(name), \(amount?.currencyWhole ?? "nothing")\(isPlanned ? " to come" : "")", isPlanned: isPlanned)
        }
    }
}

private struct BillContent: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var bill: BillHistory
    var edit: () -> Void
    @State private var month: String?

    private var item: RecurringItem { bill.item }
    private var isTransfer: Bool { item.kind == .payYourselfFirst }

    var body: some View {
        let open = month ?? bill.bars.last { $0.amount != nil }?.id
        let streams = HistoryStreams(title: isTransfer ? "Moved in the last year" : "Paid in the last year", value: bill.paid.currencyWhole, bars: bill.bars, selection: open, color: item.kind == .bill ? .streamBills : .streamSaving)

        StreamPage(facts: facts) {
            DetailHeader(title: headline, detail: bill.isPaid ? "next on \(short(item.nextDueDate))" : (bill.stream?.due ?? item.nextDueDate).relativeDayText)
        } stage: {
            StreamField(height: HistoryStreams.height, scene: streams.scene) { month = $0 }
                .sensoryFeedback(.selection, trigger: month)
        } listHeader: {
            payButton
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if item.hasPriceIncrease {
                    ListNote("Went up from \(item.previousAmount.currency) to \(item.amount.currency). That's \(((item.amount - item.previousAmount) * item.frequency.occurrencesPerYear).currencyWhole) more a year.")
                }
                LedgerHeading(title: isTransfer ? "About this transfer" : "About this bill")
                setting("Repeats", item.frequency.plain.capitalizedFirst)
                if let account = bill.account { setting(isTransfer ? "Comes from" : "Pays from", account) }
                if !isTransfer {
                    setting("Remind me", item.remindDaysBefore == 0 ? "The same day" : "\(item.remindDaysBefore) \(item.remindDaysBefore == 1 ? "day" : "days") before")
                    LedgerRow(name: "Held back now", value: bill.heldBack > 0 ? bill.heldBack.currency : "Nothing", isQuiet: true, showsDivider: false)
                }
                LedgerHeading(title: isTransfer ? "Transfers" : "Payments")
                if bill.payments.isEmpty { ListNote("None yet. They show up here when your bank sends them.") }
                ForEach(bill.payments) { payment in
                    let change = payment.change ?? 0
                    LedgerRow(name: payment.date.formatted(.dateTime.month(.abbreviated).day()),
                              detail: abs(change) >= 0.01 ? "\(change > 0 ? "Up" : "Down") \(abs(change).currency)" : "",
                              value: payment.amount.currency, showsDivider: payment.id != bill.payments.last?.id)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private var headline: String {
        let amount = item.amount.rounded() == item.amount ? item.amount.currencyWhole : item.amount.currency
        guard bill.isPaid else {
            if case .expected(let date) = bill.stream?.status { return "\(amount) was due \(short(date))" }
            return "\(amount) due \(short(bill.stream?.due ?? item.nextDueDate))"
        }
        return "\(amount) \(isTransfer ? "moved" : "paid")" + (bill.stream?.due.flatMap { $0 > .now ? nil : " \(short($0))" } ?? "")
    }

    @ViewBuilder private var payButton: some View {
        if let stream = bill.stream, let due = stream.due {
            let done = isTransfer ? "Moved" : "Paid"
            Button {
                withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
                    if bill.isPaid { item.undoMarkPaid(due: due) } else { item.markPaid(due: due) }
                }
                try? context.save()
                SyncService.performHousekeeping(context: context)
            } label: {
                HStack(spacing: 8) {
                    if bill.isPaid { Image(systemName: "checkmark").transition(.opacity) }
                    Text(bill.isPaid ? done : isTransfer ? "Mark as moved" : "Mark as paid")
                }
            }
            .buttonStyle(StageButtonStyle(isQuiet: bill.isPaid, height: 46))
            // The bank's word stands; only what you ticked yourself can be unticked.
            .disabled(bill.isPaid && !stream.isMarkedPaid)
            .accessibilityHint(bill.isPaid && stream.isMarkedPaid ? "Marks it as not paid" : "")
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .sensoryFeedback(.success, trigger: bill.isPaid) { _, isPaid in isPaid }
        }
    }

    private func setting(_ name: String, _ value: String) -> some View {
        Button(action: edit) { LedgerRow(name: name, value: value, isQuiet: true, showsChevron: true) }.buttonStyle(.pressable)
    }

    private func short(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

    private var facts: [Fact] {
        let change = (bill.payments.first?.amount ?? 0) - (bill.payments.last?.amount ?? 0)
        let since = bill.payments.last.map { "Since \($0.date.formatted(.dateTime.month(.wide)))" }
        return [
            Fact(title: "A year", value: item.yearlyCost.currencyWhole, detail: "at this rate"),
            Fact(title: "Usual", value: bill.usual.currencyWhole, detail: "each time"),
            Fact(title: since ?? "Changes", value: abs(change) >= 0.5 ? "\(change > 0 ? "Up" : "Down") \(abs(change).currencyWhole)" : "Same price", detail: abs(change) >= 0.5 ? "each time" : "so far")
        ]
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
