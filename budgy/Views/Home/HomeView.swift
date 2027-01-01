import SwiftUI
import SwiftData

/// Today: what you can spend, where this month's money is going, and anything that needs a decision.
struct HomeView: View {
    @Environment(\.modelContext) private var context
    @State private var showAddTransaction = false
    @Environment(Tour.self) private var tour
    @State private var paydayPaycheck: Transaction?

    var body: some View {
        NavigationStack {
            EngineReader { engine in
                TodayPage(today: TodayData(engine: engine))
                    // Waits for the walkthrough, and looks again when it ends.
                    .onChange(of: tour.isActive ? nil : engine.savingsTransferDue?.paycheck.id, initial: true) { _, paycheckID in
                        #if DEBUG
                        // `-BudgyNoPayday YES` keeps the payday flow closed for screenshots and design review.
                        if UserDefaults.standard.bool(forKey: "BudgyNoPayday") { return }
                        #endif
                        guard let paycheckID,
                              paydayPaycheck == nil,
                              let paycheck = engine.paychecks.first(where: { $0.id == paycheckID }),
                              // "You just got paid" only while it's true. After that, Today's reminder is enough.
                              paycheck.date > Date.now.addingTimeInterval(-5 * 86_400) else { return }
                        paydayPaycheck = paycheck
                    }
                    .fullScreenCover(item: $paydayPaycheck) { paycheck in
                        if let schedule = engine.schedule {
                            let safe = engine.safeToSpend()
                            PaydayFlowView(
                                schedule: schedule,
                                paycheck: paycheck,
                                savingsAmount: engine.savingsTransferDue?.amount ?? min(engine.basePaycheck, -paycheck.amount) * schedule.savingsRate,
                                reservedCharges: safe.upcoming.filter { $0.source == .bill || $0.source == .subscription },
                                safeToSpend: safe.amount,
                                nextPayday: engine.nextPayday
                            )
                        }
                    }
            }
            .budgyCanvas()
            .navigationTitle("Today")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Transaction", systemImage: "plus") { showAddTransaction = true }
                }
            }
            .budgyToolbar()
            .sheet(isPresented: $showAddTransaction) {
                TransactionEditor(transaction: nil)
            }
        }
    }
}

/// Everything Today shows, worked out once when the data changes, so opening a stream never waits on math.
private struct TodayData {
    struct NextBill {
        var name: String
        var amount: Double
        var date: Date
    }

    var engine: FinanceEngine
    var monthly: MonthlySpendResult
    var plan: StreamPlan
    var insights: [Insight]
    var cardPlans: [CardPlan]
    var needsPaycheck: Bool
    var recent: [Transaction]
    var nextBill: NextBill?
    var cash: Double
    var owed: Double
    var basePaycheck: Double
    var savingsTransfer: (paycheck: Transaction, amount: Double)?
    var extraPay: [(transaction: Transaction, extra: Double)]
    var goalsToFund: [Goal]
    /// Bills Budgy found that nobody has confirmed yet.
    var found: Int
    var isSample: Bool
    var cardPaid: CardPayment?

    init(engine: FinanceEngine) {
        self.engine = engine
        monthly = engine.monthlySpend()
        plan = engine.streamPlan()
        insights = engine.insights()
        cardPlans = engine.cardPlans
        needsPaycheck = engine.needsPaycheckChoice
        recent = TransactionDays.latest(5, of: engine.includedTransactions, calendar: engine.calendar)
        nextBill = plan.bills.compactMap { bill in
            if case .due(let date) = bill.status { NextBill(name: bill.name, amount: bill.left, date: date) } else { nil }
        }.min { $0.date < $1.date }
        cash = engine.spendableCash
        owed = engine.creditCardOwed
        basePaycheck = engine.basePaycheck
        savingsTransfer = engine.savingsTransferDue
        extraPay = engine.unassignedExtraPay
        goalsToFund = engine.unfundedGoalsThisPeriod
        found = engine.recurring.count { $0.isActive && $0.needsReview }
        isSample = engine.accounts.contains(where: \.isSample)
        let recently = engine.calendar.date(byAdding: .day, value: -3, to: engine.calendar.startOfDay(for: engine.now)) ?? engine.now
        cardPaid = engine.cardPayments.first { $0.date >= recently }
    }

    var facts: [Fact] {
        [
            nextBill.map { Fact(value: $0.amount.currencyWhole, detail: $0.name, ending: ", \($0.date.relativeDayText)") }
                ?? Fact(value: "None due", detail: "Bills this month"),
            engine.schedule == nil || basePaycheck <= 0
                ? Fact(value: "No payday", detail: "Add it in Settings")
                : Fact(value: basePaycheck.currencyWhole, detail: "Paycheck ", ending: engine.nextPayday.relativeDayText),
            Fact(value: cash.currencyWhole, detail: "In checking")
        ]
    }
}

private struct TodayPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("streamColumns") private var columns = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(SettingsKeys.groupColumns) private var groupColumns = true
    @Environment(Tour.self) private var tour

    var today: TodayData
    private var engine: FinanceEngine { today.engine }

    @State private var selection: TodayStreams.Branch? = .spending
    @State private var page = 0
    @State private var newBill: NewBill?
    @State private var showNewGroup = false

    struct NewBill: Identifiable {
        var id: String { name }
        var name: String
    }

    var body: some View {
        let plan = today.plan
        // A stream can empty out while it's open (the last unplanned dollar gets a job).
        let open = selection == .unplanned && plan.unplanned < 1 ? .spending : selection
        let streams = TodayStreams(plan: plan, selection: open, page: page)

        StreamPage(facts: today.facts) {
            TodayHeader(monthly: today.monthly, schedule: engine.schedule).tourSpot(.top)
            AttentionBar(today: today, shortfall: streams.shortfall)
            if let payment = today.cardPaid { CardPaidNote(payment: payment) }
        } stage: {
            StreamField(height: TodayStreams.height, landsOpening: true, runsOn: true, scene: streams.scene, onTap: { tap($0, streams: streams) })
                .sensoryFeedback(.selection, trigger: selection)
        } listHeader: {
            StreamListHeader(title: streams.listTitle, detail: streams.listDetail, showsColumns: rows(streams).count > 2, isGroups: streams.selection == .spending) {
                if streams.selection == .spending { AddGroupButton { showNewGroup = true } }
            }
            .flowHeader(.home)
        } content: {
            list(streams)
        }
        .onChange(of: selection) { _, branch in if let branch { tour.didTry(.openStream, branch.title) } }
        .onChange(of: isAddingInTour, initial: true) { _, isAdding in
            if isAdding { show(.bills) }
        }
        // Bills Budgy finds by itself can land at any moment, and those wait to be checked.
        .onChange(of: engine.recurring.filter { $0.isActive && !$0.needsReview }.map(\.id)) { old, new in
            if let id = new.first(where: { !old.contains($0) }), let item = engine.recurring.first(where: { $0.id == id }) { tour.didTry(.addBill, item.name) }
        }
        .sheet(item: $newBill) { RecurringEditor(item: nil, defaultKind: .bill, suggestedName: $0.name) }
        .sheet(isPresented: $showNewGroup) { CategoryEditor(category: nil) }
    }

    private func tap(_ id: Ribbon.ID, streams: TodayStreams) {
        if let branch = TodayStreams.Branch(rawValue: id) {
            // Tapping the open one closes it.
            show(branch == streams.selection && !tour.isActive ? nil : branch)
        } else if id.hasSuffix("/\(TodayStreams.moreID)") {
            page += 1
        }
    }

    private var isAddingInTour: Bool { tour.stop?.action == .addBill }

    private func show(_ branch: TodayStreams.Branch?) {
        guard branch != selection else { return }
        page = 0
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { selection = branch }
    }

    // MARK: List

    @ViewBuilder private func list(_ streams: TodayStreams) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let rows = rows(streams), isGroups = streams.selection == .spending
            StreamList(rows: rows, columns: isGroups ? groupColumns : columns)
                .flowRows(.home, isGroups ? .init(rows: rows, title: streams.listTitle, detail: streams.listDetail, isGrid: groupColumns && typeSize.fitsColumns) : nil)
            ListFooter(streams: streams, isInTour: isAddingInTour, addBill: { newBill = NewBill(name: $0) })
                .tourSpot(.add)
        }
        .padding(.horizontal, 8)
        .id(streams.selection)
        .transition(.opacity)

        TodayCredit(plans: today.cardPlans)
        RecentTransactions(transactions: today.recent)
    }

    private func rows(_ streams: TodayStreams) -> [StreamRow] {
        switch streams.selection {
        case .bills: billsByDue(streams.plan.bills).map(billRow)
        case .spending: streams.plan.spendingBySize.map(spendingRow)
        case .saving: streams.plan.saving.map(savingRow)
        case .unplanned: []
        case nil: streams.branches.map { branch in
            let total = streams.total(branch)
            return StreamRow(id: branch.rawValue, name: branch.title, detail: "", value: total, fraction: streams.plan.income > 0 ? total / streams.plan.income : 0,
                             color: TodayStreams.color(branch), destination: .action { show(branch) })
        }
        }
    }

    /// What's still to pay comes first, soonest at the top.
    private func billsByDue(_ bills: [StreamPlan.Stream]) -> [StreamPlan.Stream] {
        bills.sorted { a, b in
            let aPaid = a.status == .paid, bPaid = b.status == .paid
            return aPaid == bPaid ? (a.due ?? .distantFuture) < (b.due ?? .distantFuture) : bPaid
        }
    }

    private func billRow(_ stream: StreamPlan.Stream) -> StreamRow {
        var row = StreamRow(id: stream.id, name: stream.name, detail: "", value: stream.amount,
                            fraction: stream.planned > 0 ? stream.actual / stream.planned : 0, color: .streamBills)
        switch stream.status {
        case .paid: row.detail = "Paid"
        case .due(let date): row.detail = "Due \(date.relativeDayText)"
        case .expected(let date): row.detail = "Was due \(date.formatted(.dateTime.month(.abbreviated).day()))"
        case .open: row.detail = stream.left > 0.5 ? "\(stream.left.currencyWhole) left" : "Paid"
        }
        guard let item = engine.recurring.first(where: { $0.id == stream.sourceID }) else {
            row.destination = engine.categories.first { $0.id == stream.sourceID }.map { .group($0) }
            return row
        }
        if stream.needsReview {
            row.detail = "Found for you"
            row.destination = .review
            return row
        }
        row.destination = .recurring(item)
        let isPaid = stream.status == .paid
        var toggle: (() -> Void)?
        if let due = stream.due, !isPaid || stream.isMarkedPaid {
            toggle = {
                withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
                    if isPaid { item.undoMarkPaid(due: due) } else { item.markPaid(due: due) }
                }
                try? context.save()
                SyncService.performHousekeeping(context: context)
            }
        }
        row.check = StreamRow.Check(isPaid: isPaid, toggle: toggle)
        return row
    }

    private func spendingRow(_ stream: StreamPlan.Stream) -> StreamRow {
        let color = Color.stream(named: stream.colorName)
        guard let category = engine.categories.first(where: { $0.id == stream.sourceID }) else {
            return StreamRow(id: stream.id, name: stream.name, detail: "Not in a group yet", value: stream.actual, icon: .init(stream.systemImage, colorName: stream.colorName), fraction: 1, color: color, destination: .tab(.sort))
        }
        let hasBudget = stream.planned > 0
        return StreamRow(
            id: stream.id, name: stream.name,
            detail: stream.actual < -0.5 ? "Money back" : !hasBudget ? "No budget" : stream.isOver ? "\((-stream.left).currencyWhole) over" : "\(stream.left.currencyWhole) left",
            value: stream.actual, icon: .init(stream.systemImage, colorName: stream.colorName),
            fraction: hasBudget ? stream.actual / stream.planned : 0, color: color,
            isOver: hasBudget && stream.isOver, destination: .group(category),
            overBy: hasBudget && stream.isOver ? -stream.left : nil
        )
    }

    private func savingRow(_ stream: StreamPlan.Stream) -> StreamRow {
        var row = StreamRow(id: stream.id, name: stream.name, detail: "a month", value: stream.amount, fraction: 0, color: .stream(named: stream.colorName))
        if let goal = engine.goals.first(where: { $0.id == stream.sourceID }) {
            row.detail = "\(goal.progress.formatted(.percent.precision(.fractionLength(0)))) there"
            row.fraction = goal.progress
            row.destination = .goal(goal)
        } else if let item = engine.recurring.first(where: { $0.id == stream.sourceID }) {
            row.detail = stream.needsReview ? "Found for you" : stream.status == .paid ? "Moved" : "\(stream.actual.currencyWhole) moved"
            row.fraction = stream.planned > 0 ? stream.actual / stream.planned : 0
            row.destination = stream.needsReview ? .review : .recurring(item)
        } else {
            row.detail = "Pick a goal"
            row.destination = .tab(.goals)
        }
        return row
    }
}

// MARK: - Header

private struct TodayHeader: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.dynamicTypeSize) private var typeSize
    var monthly: MonthlySpendResult
    var schedule: PaySchedule?
    @State private var showBreakdown = false

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .lastTextBaseline))
        layout {
            Button { showBreakdown = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Text("Safe to spend")
                        Image(systemName: "info.circle").imageScale(.small)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.inkSecondary)
                    MoneyText(monthly.left, size: 38)
                        .foregroundStyle(monthly.left < 0 ? Color.negative : .ink)
                }
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Shows how Safe to Spend is calculated")
            Spacer(minLength: 8)
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                // Both lines are about payday, like the amount. The budget month is on Budget.
                Text("until \(monthly.safeUntilDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
                Text(sync.isSyncing ? "Refreshing…" : monthly.pace())
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.inkSecondary)
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .animation(Motion.gentle, value: monthly.left)
        .sheet(isPresented: $showBreakdown) {
            SafeToSpendBreakdownView(monthly: monthly, schedule: schedule)
        }
    }
}

/// Says why Safe to Spend didn't move when a card was paid. Stays a few days, or until it's closed.
private struct CardPaidNote: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.cardPaidSeen) private var seen = ""
    var payment: CardPayment

    /// The payment's own ID changes when it goes from pending to posted.
    private var key: String { "\(payment.card.id)|\(payment.amount)|\(payment.date.formatted(.iso8601.year().month()))" }

    var body: some View {
        if seen != key {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Card paid, \(payment.amount.currencyWhole)").font(.subheadline.weight(.semibold))
                    Text("That money was already set aside, so Safe to Spend didn't change.").font(.footnote).foregroundStyle(.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button("Close", systemImage: "xmark") {
                    withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { seen = key }
                }
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.inkSecondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .padding(.trailing, -12)
                .padding(.vertical, -4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.surface, in: .rect(cornerRadius: 12))
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .transition(.opacity)
        }
    }
}

// MARK: - Needs a decision

/// One quiet line for everything waiting on you. Tapping it opens the details.
private struct AttentionBar: View {
    @Environment(SyncService.self) private var sync
    @Query private var connections: [PlaidItem]
    var today: TodayData
    var shortfall: Double
    @State private var isOpen = false
    @AppStorage(SettingsKeys.alertsSeen) private var seen = ""

    private var alerts: [Insight] {
        let seen = seen.split(separator: ",").map(String.init)
        return today.insights.filter { !seen.contains($0.id) }
    }

    private var syncProblem: String? {
        if let error = sync.lastError { return error }
        let failing = connections.filter { !$0.lastError.isEmpty }
        guard let first = failing.first else { return nil }
        return "\(first.institutionName): \(first.lastError)" + (failing.count > 1 ? " (+\(failing.count - 1) more)" : "")
    }

    private var headlines: [String] {
        var result: [String] = []
        if syncProblem != nil { result.append("Your bank needs a look") }
        result += alerts.map(\.title)
        if today.needsPaycheck { result.append("Show Budgy your paycheck") }
        if shortfall > 0 { result.append("This month is \(shortfall.currencyWhole) over your income") }
        if let transfer = today.savingsTransfer { result.append("Move \(transfer.amount.currencyWhole) to savings") }
        result += today.extraPay.map { "\($0.extra.currencyWhole) of extra pay to place" }
        if !today.goalsToFund.isEmpty {
            result.append("Fund \(today.goalsToFund.count == 1 ? "your goal" : "\(today.goalsToFund.count) goals")")
        }
        if today.found > 0 { result.append("\(today.found) \(today.found == 1 ? "bill" : "bills") found for you") }
        if today.isSample { result.append("You're looking at sample data") }
        return result
    }

    var body: some View {
        let headlines = self.headlines
        Group {
            if !headlines.isEmpty {
                Button { isOpen = true } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Color.streamBills).frame(width: 7, height: 7)
                        Text("Needs your attention").font(.subheadline.weight(.semibold)).lineLimit(typeSizeLines)
                        Spacer(minLength: 4)
                        Text("\(headlines.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.inkSecondary).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.inkTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 40)
                    .background(Color.surface, in: .rect(cornerRadius: 12))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                // What it's about, for anyone who can't glance inside.
                .accessibilityHint(headlines.joined(separator: ". "))
                .padding(.horizontal, 20)
                .padding(.top, 4)
            }
        }
        .onChange(of: headlines.isEmpty) { _, isEmpty in if isEmpty { isOpen = false } }
        .sheet(isPresented: $isOpen) {
            AttentionSheet(today: today, shortfall: shortfall, syncProblem: syncProblem, alerts: alerts) { alert in
                withAnimation(Motion.standard) { seen += seen.isEmpty ? alert.id : ",\(alert.id)" }
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private var typeSizeLines: Int { typeSize.isAccessibilitySize ? 3 : 2 }
}

private struct AttentionSheet: View {
    @Environment(\.dismiss) private var dismiss
    var today: TodayData
    var shortfall: Double
    var syncProblem: String?
    var alerts: [Insight]
    var dismissAlert: (Insight) -> Void

    private var engine: FinanceEngine { today.engine }
    private var found: Int { today.found }

    /// Splits it into spending past budgets, which Budget shows too, and the plan itself not fitting.
    static func why(_ plan: StreamPlan) -> String {
        let past = min(plan.pastBudgets, plan.overBy), planned = plan.overBy - past
        let fix = "Lower a group's budget or a goal until it fits."
        if past < 1 { return "Bills, group budgets and saving add up to more than you earn in a month. \(fix)" }
        if planned < 1 { return "All of it is spending past your groups' budgets. The plan itself fits what you earn." }
        return "\(past.currencyWhole) is spending past your groups' budgets. The other \(planned.currencyWhole) is the plan itself: bills, budgets and saving add up to more than you earn. \(fix)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let syncProblem { SyncProblemCard(message: syncProblem) }
                    ForEach(alerts) { alert in AlertCard(alert: alert) { dismissAlert(alert) } }
                    if today.needsPaycheck {
                        NavigationLink { PaycheckPicker() } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Which deposit is your paycheck?").font(.headline)
                                    Text("Pick it once and Budgy spots the rest, whatever the amount.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .card()
                        }
                        .buttonStyle(.pressable)
                    }
                    if shortfall > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("This month is \(shortfall.currencyWhole) over your income").font(.headline)
                            Text(Self.why(today.plan))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .card()
                    }
                    if let transfer = today.savingsTransfer, let schedule = engine.schedule {
                        SavingsTransferReminderCard(schedule: schedule, paycheck: transfer.paycheck, amount: transfer.amount)
                    }
                    ForEach(today.extraPay, id: \.transaction.id) { item in
                        ExtraPayCard(paycheck: item.transaction, extra: item.extra, goals: engine.goals.filter { !$0.isArchived && !$0.isComplete })
                    }
                    if !today.goalsToFund.isEmpty {
                        FundGoalsCard(goals: today.goalsToFund, periodStart: engine.currentPeriod.start)
                    }
                    if found > 0 {
                        NavigationLink { FoundView() } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(found) \(found == 1 ? "bill" : "bills") found for you").font(.headline)
                                    Text("Check that Budgy got \(found == 1 ? "it" : "them") right.").font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .card()
                        }
                        .buttonStyle(.pressable)
                    }
                    if today.isSample { SampleDataBanner() }
                }
                .padding()
            }
            .budgyCanvas()
            .navigationTitle("Needs your attention")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A charge or paycheck that may be wrong: see it, or say it's fine.
private struct AlertCard: View {
    var alert: Insight
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(alert.title).font(.headline)
            Text(alert.detail).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 24) {
                NavigationLink(alert.action) {
                    switch alert.target {
                    case .transaction(let transaction): TransactionEditor(transaction: transaction)
                    case .charges(let name): TransactionsPage(search: name)
                    }
                }
                Button("It's fine", action: dismiss).foregroundStyle(.inkSecondary)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.accentInk)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

// MARK: - Under the list

/// How to add to the open stream, and what to do when it's empty.
private struct ListFooter: View {
    var streams: TodayStreams
    /// The walkthrough is asking for a bill: offer the common ones, and nothing that leaves the page.
    var isInTour: Bool
    var addBill: (String) -> Void

    var body: some View {
        switch streams.selection {
        case .bills:
            if streams.plan.bills.isEmpty || isInTour {
                VStack(alignment: .leading, spacing: 12) {
                    if !isInTour {
                        Text("Add the bills you pay each month and Budgy sets the money aside before you can spend it.")
                            .font(.subheadline)
                            .foregroundStyle(.inkSecondary)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(["Rent", "Phone", "Electric", "Internet", "Insurance"], id: \.self) { name in
                                Button(name) { addBill(name) }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                .padding(.bottom, 4)
            }
            HStack {
                AddRowButton("Add a bill") { addBill("") }
                Spacer()
                if !isInTour {
                    NavigationLink("Manage all") { BillsPage() }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        case .spending:
            if streams.plan.spending.isEmpty { ListNote("Purchases land here as your bank sends them.") }
        case .saving:
            if streams.plan.saving.isEmpty { ListNote("Add a goal and part of each paycheck pours into it.") }
        case .unplanned:
            ListNote("\(streams.plan.unplanned.currencyWhole) of this month's income has no job yet. Give it to a goal, or raise a group's budget.")
        case nil:
            EmptyView()
        }
    }
}
