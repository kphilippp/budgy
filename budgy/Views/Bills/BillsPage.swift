import SwiftUI
import SwiftData

/// Bills and subscriptions: this month's, side by side by due date, with everything that repeats listed below.
struct BillsPage: View {
    @State private var filter: BillStreams.Filter = .all
    @State private var isAdding = false

    var body: some View {
        EngineReader { engine in
            BillsContent(data: BillsData(engine: engine), filter: $filter, add: { isAdding = true })
        }
        .budgyCanvas()
        .navigationTitle("Bills")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Add") { isAdding = true }.fontWeight(.semibold) }
        .sheet(isPresented: $isAdding) { RecurringEditor(item: nil, defaultKind: filter.kind) }
    }
}

/// Everything Bills shows, worked out once when the data changes.
private struct BillsData {
    var engine: FinanceEngine
    var plan: StreamPlan
    var items: [RecurringItem]
    var insights: SubscriptionInsights
    var found: Int
    var income: Double

    init(engine: FinanceEngine) {
        self.engine = engine
        plan = engine.streamPlan()
        items = engine.recurring.filter(\.isActive).sorted { $0.nextDueDate < $1.nextDueDate }
        insights = engine.subscriptionInsights
        found = items.count(where: \.needsReview)
        income = engine.monthlyIncome
    }

    func stream(for item: RecurringItem) -> StreamPlan.Stream? { (plan.bills + plan.saving).first { $0.sourceID == item.id } }
    func items(_ filter: BillStreams.Filter) -> [RecurringItem] { items.filter { filter.includes($0.kind) } }
}

private struct BillsContent: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var data: BillsData
    @Binding var filter: BillStreams.Filter
    var add: () -> Void

    @State private var opened: RecurringItem?
    @State private var openedGroup: Category?
    @State private var isReviewing = false

    var body: some View {
        let items = data.items(filter)
        let streams = BillStreams(plan: data.plan, items: data.items, filter: filter)
        let monthly = items.reduce(0) { $0 + $1.monthlyCost }

        StreamPage(facts: facts(streams, monthly: monthly)) {
            DetailHeader(title: "\(monthly.currencyWhole) a month", detail: "\(items.reduce(0) { $0 + $1.yearlyCost }.currencyWhole) a year")
            notice.padding(.top, 4)
        } stage: {
            if !streams.bills.isEmpty {
                StreamField(height: BillStreams.height, scene: streams.scene) { open($0) }
            }
        } listHeader: {
            TextTabs(options: tabs, selection: $filter)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty { ListNote(emptyNote) }
                ForEach(byDate(items)) { item in
                    Button { if item.needsReview { isReviewing = true } else { opened = item } } label: { row(item) }.buttonStyle(.pressable)
                }
                ForEach(streams.groups) { group in
                    Button { open(group.id) } label: { LedgerRow(name: group.name, dot: .streamBills, detail: "No due date", value: group.amount.currencyWhole) }.buttonStyle(.pressable)
                }
                AddRowButton(filter == .subscriptions ? "Add a subscription" : filter == .transfers ? "Add a transfer" : "Add a bill", action: add).padding(.top, 6)
            }
            .padding(.horizontal, 8)
            .id(filter)
            .transition(.opacity)
            worthALook
        }
        .navigationDestination(item: $opened) { BillDetailView(item: $0) }
        .navigationDestination(item: $openedGroup) { GroupDetailView(category: $0) }
        .navigationDestination(isPresented: $isReviewing) { FoundView() }
    }

    // MARK: Pieces

    private var tabs: [(value: BillStreams.Filter, title: String)] {
        BillStreams.Filter.allCases.filter { $0 != .transfers || !data.items(.transfers).isEmpty }.map { ($0, "\($0.title) \(data.items($0).count)") }
    }

    /// The most important thing waiting. The rest are listed under the bills.
    @ViewBuilder private var notice: some View {
        if let charge = data.insights.chargedAfterCancel.first {
            Button { opened = charge.item } label: { NoticeLabel(text: "\(charge.item.name) charged you after you cancelled", trailing: "See it", color: .negative) }.buttonStyle(.pressable)
        } else if data.found > 0 {
            Button { isReviewing = true } label: { NoticeLabel(text: "\(data.found) \(data.found == 1 ? "bill" : "bills") found for you", trailing: "Check") }.buttonStyle(.pressable)
        } else if let item = data.items.first(where: \.hasPriceIncrease) {
            Button { opened = item } label: { NoticeLabel(text: "\(item.name) went up \((item.amount - item.previousAmount).currency)", trailing: "See it", color: .caution) }.buttonStyle(.pressable)
        } else if let item = data.insights.renewingSoon.first {
            Button { opened = item } label: { NoticeLabel(text: "\(item.name) renews \(item.nextDueDate.relativeDayText)", trailing: item.amount.currencyWhole, color: .caution) }.buttonStyle(.pressable)
        }
    }

    private func row(_ item: RecurringItem) -> some View {
        let stream = data.stream(for: item), isPaid = stream?.status == .paid
        let color: Color = item.kind == .bill ? .streamBills : .streamSaving
        var detail = item.nextDueDate.formatted(.dateTime.month(.abbreviated).day()), tone = Color.inkSecondary
        if item.needsReview { detail = "Found for you" }
        else if item.hasPriceIncrease { detail = "Up \((item.amount - item.previousAmount).currency)"; tone = .caution }
        else if isPaid { detail = item.kind == .payYourselfFirst ? "Moved" : "Paid" }
        else if case .expected(let date) = stream?.status { detail = "Was due \(date.formatted(.dateTime.month(.abbreviated).day()))"; tone = .caution }
        return LedgerRow(
            name: item.name, dot: isPaid ? color : color.opacity(BillStreams.paleness), detail: detail, detailColor: tone,
            value: item.amount.currencyWhole, valueNote: item.frequency == .monthly ? "" : item.frequency.plain
        )
    }

    /// What's still to pay comes first, soonest at the top.
    private func byDate(_ items: [RecurringItem]) -> [RecurringItem] {
        let paid = Set(items.filter { data.stream(for: $0)?.status == .paid }.map(\.id))
        return items.filter { !paid.contains($0.id) } + items.filter { paid.contains($0.id) }
    }

    private var emptyNote: String {
        switch filter {
        case .all, .bills: "Add rent, utilities, phone, and insurance, and Budgy holds the money back before you spend it."
        case .subscriptions: "Subscriptions show up here once your bank is connected. You can add one by hand too."
        case .transfers: "Money you move to savings or a Roth IRA on a schedule goes here."
        }
    }

    @ViewBuilder private var worthALook: some View {
        let insights = data.insights, raised = data.items.filter(\.hasPriceIncrease)
        if !insights.isEmpty || !raised.isEmpty {
            PageSection(title: "Worth a look") {
                ForEach(insights.chargedAfterCancel) { charge in
                    ControlRow(title: "\(charge.item.name) charged you after you cancelled", note: "\(charge.transaction.amount.currency) on \(charge.transaction.date.formatted(.dateTime.month(.abbreviated).day())). Ask them to stop it and refund you.") {
                        quietButton("Dismiss") { charge.item.cancelledAt = charge.transaction.date }
                    }
                }
                ForEach(raised) { item in
                    ControlRow(title: "\(item.name) went up", note: "\(item.previousAmount.currency) to \(item.amount.currency), \(((item.amount - item.previousAmount) * item.frequency.occurrencesPerYear).currencyWhole) more a year") {
                        quietButton("Dismiss") { item.previousAmount = 0 }
                    }
                }
                ForEach(insights.renewingSoon) { item in
                    ControlRow(title: "\(item.name) renews \(item.nextDueDate.relativeDayText)", note: "\(item.amount.currency) on \(item.nextDueDate.formatted(.dateTime.month(.abbreviated).day())). Cancel before then if you don't use it.") { EmptyView() }
                }
                ForEach(insights.noRecentCharge) { item in
                    ControlRow(title: "No charge from \(item.name) lately", note: (item.lastChargedDate.map { "Last charged \($0.formatted(.dateTime.month(.abbreviated).day())). " } ?? "") + "If you cancelled it, Budgy can stop holding money for it.") {
                        quietButton("It ended") {
                            item.isActive = false
                            item.cancelledAt = .now
                        }
                    }
                }
            }
        }
    }

    private func quietButton(_ title: String, change: @escaping () -> Void) -> some View {
        Button(title) {
            withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), change)
            try? context.save()
            SyncService.performHousekeeping(context: context)
        }
        .fontWeight(.semibold)
        .frame(minWidth: 44, minHeight: 44)
        .foregroundStyle(.tint)
    }

    private func open(_ id: String) {
        guard let bill = (data.plan.bills + data.plan.saving).first(where: { $0.id == id }) else { return }
        if let item = data.items.first(where: { $0.id == bill.sourceID }) {
            if item.needsReview { isReviewing = true } else { opened = item }
        } else {
            openedGroup = data.engine.categories.first { $0.id == bill.sourceID }
        }
    }

    private func facts(_ streams: BillStreams, monthly: Double) -> [Fact] {
        [
            Fact(title: filter == .transfers ? "Left to move" : "Left to pay", value: streams.left.currencyWhole, detail: "this month"),
            streams.next.map { Fact(title: $0.name, value: $0.left.currencyWhole, detail: $0.due.map { "due \($0.relativeDayText)" } ?? "this month") }
                ?? Fact(title: "Next", value: "All paid", detail: "this month"),
            Fact(title: "Of your income", value: data.income > 0 ? (monthly / data.income).formatted(.percent.precision(.fractionLength(0))) : "Not set", detail: data.income > 0 ? "goes to these" : "add your paycheck")
        ]
    }
}

extension Frequency {
    /// For the end of a line: "every 2 weeks".
    var plain: String {
        switch self {
        case .weekly: "every week"
        case .biweekly: "every 2 weeks"
        case .semimonthly: "twice a month"
        case .monthly: "every month"
        case .quarterly: "every 3 months"
        case .yearly: "every year"
        }
    }
}
