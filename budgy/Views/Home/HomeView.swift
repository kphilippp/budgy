import SwiftUI
import SwiftData

/// Today: what you can spend, where this month's money is going, and anything that needs a decision.
struct HomeView: View {
    @Environment(\.modelContext) private var context
    @State private var showAddTransaction = false
    @State private var paydayPaycheck: Transaction?

    var body: some View {
        NavigationStack {
            EngineReader { engine in
                TodayPage(today: TodayData(engine: engine))
                    .onChange(of: engine.savingsTransferDue?.paycheck.id, initial: true) { _, paycheckID in
                        #if DEBUG
                        // `-BudgyNoPayday YES` keeps the payday flow closed for screenshots and design review.
                        if UserDefaults.standard.bool(forKey: "BudgyNoPayday") { return }
                        #endif
                        guard let paycheckID,
                              paydayPaycheck == nil,
                              let paycheck = engine.paychecks.first(where: { $0.id == paycheckID }) else { return }
                        paydayPaycheck = paycheck
                    }
                    .fullScreenCover(item: $paydayPaycheck) { paycheck in
                        if let schedule = engine.schedule {
                            let safe = engine.safeToSpend()
                            PaydayFlowView(
                                schedule: schedule,
                                paycheck: paycheck,
                                savingsAmount: engine.basePaycheck * schedule.savingsRate,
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
    var step: MoneyStep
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

    init(engine: FinanceEngine) {
        self.engine = engine
        monthly = engine.monthlySpend()
        plan = engine.streamPlan()
        let rothLimit = UserDefaults.standard.object(forKey: "rothAnnualLimit") as? Double ?? 7_500
        step = engine.nextMoneyStep(rothLimit: rothLimit)
        recent = Array(engine.includedTransactions.sorted { $0.date > $1.date }.prefix(5))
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
    }
}

private struct TodayPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(SyncService.self) private var sync
    @AppStorage("streamColumns") private var columns = false

    var today: TodayData
    private var engine: FinanceEngine { today.engine }

    @State private var selection: TodayStreams.Branch = .spending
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

        Group {
            if typeSize.isAccessibilitySize || verticalSize == .compact {
                // Not enough room to pin anything: the whole page scrolls.
                ScrollView {
                    VStack(spacing: 0) {
                        top(streams)
                        listHeader(streams)
                        list(streams)
                        FactStrip(today: today)
                    }
                }
                .refreshable { await sync.sync(context: context) }
            } else {
                VStack(spacing: 0) {
                    top(streams)
                    listHeader(streams)
                    ScrollView { list(streams) }
                        .refreshable { await sync.sync(context: context) }
                        .mask {
                            VStack(spacing: 0) {
                                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                            }
                        }
                    FactStrip(today: today)
                }
            }
        }
        .sheet(item: $newBill) { RecurringEditor(item: nil, defaultKind: .bill, suggestedName: $0.name) }
        .sheet(isPresented: $showNewGroup) { CategoryEditor(category: nil) }
    }

    private func top(_ streams: TodayStreams) -> some View {
        VStack(spacing: 0) {
            TodayHeader(monthly: today.monthly, plan: streams.plan, schedule: engine.schedule)
            AttentionBar(today: today, shortfall: streams.shortfall)
            StreamField(height: streams.height, scene: streams.scene, onTap: { tap($0, streams: streams) })
                .padding(.top, 10)
                .sensoryFeedback(.selection, trigger: selection)
        }
        // Only the list gives up room on a short screen.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tap(_ id: Ribbon.ID, streams: TodayStreams) {
        if let branch = TodayStreams.Branch(rawValue: id) {
            guard branch != selection else { return }
            page = 0
            withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { selection = branch }
        } else if id.hasSuffix("/\(TodayStreams.moreID)") {
            page += 1
        }
    }

    // MARK: List

    private func listHeader(_ streams: TodayStreams) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(streams.listTitle).font(.headline.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(streams.listDetail)
                .font(.subheadline)
                .foregroundStyle(.inkSecondary)
                .monospacedDigit()
            if rows(streams).count > 2, !typeSize.isAccessibilitySize {
                ColumnsButton(columns: $columns)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 40)
    }

    private func list(_ streams: TodayStreams) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                StreamList(rows: rows(streams), columns: columns)
                ListFooter(streams: streams, addBill: { newBill = NewBill(name: $0) }, addGroup: { showNewGroup = true })
            }
            .padding(.horizontal, 8)
            .id(streams.selection)
            .transition(.opacity)

            NextMoneyStepCard(step: today.step)
            RecentTransactionsCard(transactions: today.recent)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 32)
    }

    private func rows(_ streams: TodayStreams) -> [StreamRow] {
        switch streams.selection {
        case .bills: billsByDue(streams.plan.bills).map(billRow)
        case .spending: streams.plan.spending.map(spendingRow)
        case .saving: streams.plan.saving.map(savingRow)
        case .unplanned: []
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
            return StreamRow(id: stream.id, name: stream.name, detail: "Not in a group yet", value: stream.actual, fraction: 1, color: color, destination: .tab(.sort))
        }
        let hasBudget = stream.planned > 0
        return StreamRow(
            id: stream.id, name: stream.name,
            detail: !hasBudget ? "No budget" : stream.isOver ? "\((-stream.left).currencyWhole) over" : "\(stream.left.currencyWhole) left",
            value: stream.actual,
            fraction: hasBudget ? stream.actual / stream.planned : 0, color: color,
            isOver: hasBudget && stream.isOver, destination: .group(category)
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
    var plan: StreamPlan
    var schedule: PaySchedule?
    @State private var showBreakdown = false

    private var day: Int { min(Int((plan.pace * Double(plan.period.dayCount)).rounded()), plan.period.dayCount) }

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
                Text(sync.isSyncing ? "Refreshing…" : "Day \(day) of \(plan.period.dayCount)")
                Text(monthly.left < 0 ? "until \(monthly.safeUntilDate.formatted(.dateTime.month(.abbreviated).day()))" : "\(monthly.perDay.currencyWhole) a day")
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

// MARK: - Needs a decision

/// One quiet line for everything waiting on you. Tapping it opens the details.
private struct AttentionBar: View {
    @Environment(SyncService.self) private var sync
    @Query private var connections: [PlaidItem]
    var today: TodayData
    var shortfall: Double
    @State private var isOpen = false

    private var syncProblem: String? {
        if let error = sync.lastError { return error }
        let failing = connections.filter { !$0.lastError.isEmpty }
        guard let first = failing.first else { return nil }
        return "\(first.institutionName): \(first.lastError)" + (failing.count > 1 ? " (+\(failing.count - 1) more)" : "")
    }

    private var headlines: [String] {
        var result: [String] = []
        if syncProblem != nil { result.append("Your bank needs a look") }
        if shortfall > 0 { result.append("Your plan is \(shortfall.currencyWhole) over income") }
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
            if let first = headlines.first {
                Button { isOpen = true } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Color.streamBills).frame(width: 7, height: 7)
                        Text(first).font(.subheadline.weight(.semibold)).lineLimit(typeSizeLines)
                        Spacer(minLength: 4)
                        if headlines.count > 1 {
                            Text("\(headlines.count - 1) more").font(.subheadline).foregroundStyle(.inkSecondary)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.inkTertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(Color.surface, in: .rect(cornerRadius: 12))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .padding(.horizontal, 20)
                .padding(.top, 4)
            }
        }
        .onChange(of: headlines.isEmpty) { _, isEmpty in if isEmpty { isOpen = false } }
        .sheet(isPresented: $isOpen) {
            AttentionSheet(today: today, shortfall: shortfall, syncProblem: syncProblem)
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private var typeSizeLines: Int { typeSize.isAccessibilitySize ? 3 : 1 }
}

private struct AttentionSheet: View {
    @Environment(\.dismiss) private var dismiss
    var today: TodayData
    var shortfall: Double
    var syncProblem: String?

    private var engine: FinanceEngine { today.engine }
    private var found: Int { today.found }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let syncProblem { SyncProblemCard(message: syncProblem) }
                    if shortfall > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your plan is \(shortfall.currencyWhole) more than you earn").font(.headline)
                            Text("Bills, group budgets, and saving add up to more than a month's income. Lower a group's budget or a goal until the streams fit the bar.")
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
                        NavigationLink { SubscriptionsView(embedded: true) } label: {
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
            .navigationTitle("Needs a look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Under the list

/// How to add to the open stream, and what to do when it's empty.
private struct ListFooter: View {
    var streams: TodayStreams
    var addBill: (String) -> Void
    var addGroup: () -> Void

    var body: some View {
        switch streams.selection {
        case .bills:
            if streams.plan.bills.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Add the bills you pay each month and Budgy sets the money aside before you can spend it.")
                        .font(.subheadline)
                        .foregroundStyle(.inkSecondary)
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
                addButton("Add a bill") { addBill("") }
                Spacer()
                NavigationLink("Manage all") { SubscriptionsView(embedded: true) }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
        case .spending:
            if streams.plan.spending.isEmpty { note("Purchases land here as your bank sends them.") }
            addButton("Add a group", action: addGroup)
        case .saving:
            if streams.plan.saving.isEmpty { note("Add a goal and part of each paycheck pours into it.") }
        case .unplanned:
            note("\(streams.plan.unplanned.currencyWhole) of this month's income has no job yet. Give it to a goal, or raise a group's budget.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.inkSecondary).padding(.vertical, 6)
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "plus").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
    }
}

/// Three facts that stay put at the bottom of the page.
private struct FactStrip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var today: TodayData

    private struct Fact { var title: String; var value: String; var detail: String }

    private var facts: [Fact] {
        [
            today.nextBill.map { Fact(title: $0.name, value: $0.amount.currencyWhole, detail: "due \($0.date.relativeDayText)") }
                ?? Fact(title: "Next bill", value: "None due", detail: "this month"),
            today.engine.schedule == nil
                ? Fact(title: "Payday", value: "Not set", detail: "add it in Settings")
                : Fact(title: "Payday", value: today.basePaycheck.currencyWhole, detail: today.engine.nextPayday.relativeDayText),
            Fact(title: "In checking", value: today.cash.currencyWhole, detail: today.owed > 0.5 ? "\(today.owed.currencyWhole) on cards" : "cards paid off")
        ]
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ForEach(facts, id: \.title) { fact in
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.title).font(.footnote).foregroundStyle(.inkSecondary)
                    Text(fact.value).font(.callout.weight(.bold)).monospacedDigit().minimumScaleFactor(0.75)
                    Text(fact.detail).font(.footnote).foregroundStyle(.inkSecondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
        .overlay(alignment: .top) { Divider().overlay(Color.hairline).padding(.horizontal, 24) }
    }
}
