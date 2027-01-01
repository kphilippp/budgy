import SwiftUI
import SwiftData
import Charts

/// Accounts: everything you have, what's owed, and what's left as yours.
struct AccountsView: View {
    @State private var showAddAccount = false

    var body: some View {
        NavigationStack {
            EngineReader { engine in
                AccountsPage(data: AccountsData(engine: engine), addAccount: { showAddAccount = true })
            }
            .budgyCanvas()
            .navigationTitle("Accounts")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Account", systemImage: "plus") { showAddAccount = true }
                }
            }
            .budgyToolbar()
            .sheet(isPresented: $showAddAccount) { AccountEditor(account: nil) }
        }
    }
}

/// Everything Accounts shows, worked out once when the data changes.
private struct AccountsData {
    struct Point: Identifiable {
        var id: Date { date }
        var date: Date
        var value: Double
    }

    var accounts: [Account]
    var leftOut: [Account]
    var goals: [Goal]
    var netWorth: Double
    var credit: CreditSnapshot
    var cardPlans: [CardPlan]
    var cardsOwed: Double
    var nextDue: Date?
    var history: [Point]
    var hasRoth: Bool
    var rothContributed: Double
    var rothProjected: Double
    var updated: Date?

    init(engine: FinanceEngine) {
        accounts = engine.includedAccounts.sorted { $0.signedBalance > $1.signedBalance }
        leftOut = engine.accounts.filter(\.isHidden).sorted { $0.sortOrder < $1.sortOrder }
        goals = engine.goals.filter { !$0.isArchived }
        netWorth = engine.netWorth
        credit = engine.credit
        cardPlans = engine.cardPlans
        cardsOwed = engine.creditCardOwed
        nextDue = accounts.filter { $0.kind == .creditCard && $0.balance > 0.5 }.compactMap { $0.nextPaymentDueDate() }.min()
        history = Self.history(of: accounts)
        hasRoth = accounts.contains { $0.kind == .rothIRA }
        rothContributed = engine.rothContributionsThisYear
        rothProjected = engine.rothProjectedThisYear
        updated = accounts.filter(\.isLinked).map(\.lastUpdated).max()
    }

    /// Each day's net worth: every account's most recent balance up to that day.
    private static func history(of accounts: [Account]) -> [Point] {
        let calendar = Calendar.current
        var changes: [Date: [(account: Int, balance: Double)]] = [:]
        for (index, account) in accounts.enumerated() {
            for snapshot in (account.snapshots ?? []).sorted(by: { $0.date < $1.date }) {
                changes[calendar.startOfDay(for: snapshot.date), default: []].append((index, snapshot.balance))
            }
        }
        var balances = Array(repeating: 0.0, count: accounts.count)
        return changes.keys.sorted().map { date in
            for change in changes[date] ?? [] { balances[change.account] = change.balance }
            return Point(date: date, value: balances.reduce(0, +))
        }
    }

    var change: Double { (history.last?.value ?? 0) - (history.first?.value ?? 0) }
}

private struct AccountsPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SyncService.self) private var sync
    @AppStorage("streamColumns") private var columns = false
    @AppStorage(SettingsKeys.rothLimit) private var rothLimit: Double = 7_500
    var data: AccountsData
    var addAccount: () -> Void

    @State private var page = 0
    @State private var opened: Account?

    var body: some View {
        let streams = AccountStreams(accounts: data.accounts, page: page)
        let hasMoney = streams.have > 0 || streams.owed > 0

        StreamPage(facts: facts) {
            StreamHeader(title: "Net worth", amount: data.netWorth) {
                if data.history.count > 1, let first = data.history.first {
                    Text("\(data.change < 0 ? "−" : "+")\(abs(data.change).currencyWhole)")
                        .foregroundStyle(data.change < 0 ? Color.negative : .positive)
                    Text("since \(first.date.formatted(.dateTime.month(.abbreviated).day()))")
                }
            }
        } stage: {
            let hasHistory = data.history.count > 1
            ZStack(alignment: .top) {
                if hasHistory { NetWorthRise(points: data.history) }
                if hasMoney {
                    StreamField(height: AccountStreams.height, scene: streams.scene) { tap($0) }
                        .padding(.top, hasHistory ? NetWorthRise.visible : 0)
                }
            }
        } listHeader: {
            StreamListHeader(
                title: data.accounts.isEmpty ? "No accounts yet" : "\(data.accounts.count) \(data.accounts.count == 1 ? "account" : "accounts")",
                detail: sync.isSyncing ? "Refreshing…" : data.updated.map { $0.timeIntervalSinceNow > -90 ? "updated just now" : "updated \($0.formatted(.relative(presentation: .named)))" } ?? "",
                showsColumns: data.accounts.count > 2
            )
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                if data.accounts.isEmpty { ListNote("Connect a bank in Settings, or add an account by hand.") }
                StreamList(rows: data.accounts.map { row($0, have: streams.have) }, columns: columns) { id in
                    if let account = data.accounts.first(where: { $0.id.uuidString == id }) {
                        Button("Leave out of Budgy", systemImage: "eye.slash") { include(account, false) }
                    }
                }
                AddRowButton("Add an account by hand", action: addAccount)
            }
            .padding(.horizontal, 8)

            if !data.leftOut.isEmpty { leftOut }
            if !data.cardPlans.isEmpty { creditSection.tourSpot(.links) }
            if data.hasRoth { rothSection }
        }
        .navigationDestination(item: $opened) { AccountDetailView(account: $0) }
    }

    private func tap(_ id: Ribbon.ID) {
        if id == AccountStreams.moreID { page += 1 }
        else if let account = data.accounts.first(where: { $0.id.uuidString == id }) { opened = account }
    }

    private func include(_ account: Account, _ isIncluded: Bool) {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { account.isHidden = !isIncluded }
        try? context.save()
        SyncService.performHousekeeping(context: context)
    }

    // MARK: Rows

    private func row(_ account: Account, have: Double) -> StreamRow {
        var row = StreamRow(
            id: account.id.uuidString, name: account.name, detail: place(account), value: account.signedBalance,
            valueText: account.signedBalance < 0 ? "−\(abs(account.signedBalance).currencyWhole)" : account.signedBalance.currencyWhole,
            fraction: have > 0 ? account.signedBalance / have : 0, color: AccountStreams.color(account.kind), destination: .account(account)
        )
        if account.kind == .creditCard {
            row.fraction = account.utilization
            if account.creditLimit > 0 {
                row.detail = "\(account.utilization.formatted(.percent.precision(.fractionLength(0)))) of limit"
                let plan = data.cardPlans.first { $0.id == account.id }
                if let plan, plan.needsPayment {
                    row.note = "\(plan.headline) to help your credit score."
                } else if let plan, plan.dueAmount >= 1, let due = plan.due {
                    row.note = "Pay \(plan.dueAmount.currencyWhole) by \(due.formatted(.dateTime.month(.abbreviated).day())) so there's no interest."
                }
            } else {
                row.note = "Add this card's limit to see how much of it you use."
            }
        } else if account.kind == .savings, isOnlySavings {
            let set = data.goals.reduce(0) { $0 + $1.savedAmount }
            if set > 0.5 {
                let free = account.balance - set
                row.note = free >= 0 ? "\(set.currencyWhole) set aside for goals, \(free.currencyWhole) free." : "Goals add up to \((-free).currencyWhole) more than is here."
            }
        } else if !account.isLinked {
            row.note = "Updated by hand \(account.lastUpdated.formatted(.relative(presentation: .named)))."
        }
        return row
    }

    /// Goals aren't tied to one account, so only say what's set aside when there's one place it can be.
    private var isOnlySavings: Bool { data.accounts.count { $0.kind == .savings } == 1 }

    private func place(_ account: Account) -> String {
        // The digits tell two accounts apart; the bank's name doesn't always fit.
        account.mask.isEmpty ? (account.institution.isEmpty ? account.kind.displayName : account.institution) : "\(account.kind.displayName) ••\(account.mask)"
    }

    private var leftOut: some View {
        PageSection(title: "Left out", trailing: "not counted anywhere") {
            ForEach(data.leftOut) { account in
                HStack {
                    NavigationLink { AccountDetailView(account: account) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.name).font(.subheadline.weight(.semibold))
                            Text("\(place(account)) · \(account.balance.currencyWhole)").font(.footnote).foregroundStyle(.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    Button("Include") { include(account, true) }
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Include \(account.name)")
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: Credit and retirement

    private var creditSection: some View {
        let next = data.cardPlans.first(where: \.needsPayment)
        return LinkRow(title: "Credit", detail: next.map { "\($0.card.name): \($0.headline.lowercasedFirst)" } ?? "What to pay on each card, and when") { CreditView() }
    }

    private var rothSection: some View {
        PageSection(title: "Roth IRA this year", trailing: "\(data.rothContributed.currencyWhole) of \(rothLimit.currencyWhole)") {
            ProgressBar(value: rothLimit > 0 ? data.rothContributed / rothLimit : 0, color: AccountStreams.color(.rothIRA))
                .padding(.top, 6)
            ListNote(data.rothProjected >= rothLimit
                     ? "On pace to max out by Dec 31."
                     : "On pace for \(data.rothProjected.currencyWhole). \(max(rothLimit - data.rothProjected, 0).currencyWhole) of room left this year.")
        }
    }

    private var facts: [Fact] {
        let savings = data.accounts.filter { $0.kind == .savings }.reduce(0) { $0 + $1.balance }
        return [
            data.credit.overallUtilization.map {
                Fact(title: "Credit used", value: $0.formatted(.percent.precision(.fractionLength(0))), detail: data.credit.overallBand?.title.lowercased() ?? "")
            } ?? Fact(title: "Credit used", value: "—", detail: "no limits set"),
            Fact(title: "On cards", value: data.cardsOwed.currencyWhole, detail: data.cardsOwed <= 0.5 ? "paid off" : data.nextDue.map { "due \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "to pay"),
            data.hasRoth
                ? Fact(title: "Roth room", value: max(rothLimit - data.rothContributed, 0).currencyWhole, detail: "left this year")
                : Fact(title: "In savings", value: savings.currencyWhole, detail: "kept apart")
        ]
    }
}

/// Net worth over time, rising from behind the streams: its shading carries on down the back of them.
private struct NetWorthRise: View {
    @Environment(\.colorScheme) private var colorScheme
    /// How much shows above the streams, and how far the shading runs on behind them.
    static let visible = 112.0
    private static let behind = 110.0
    /// Kept clear under the line for the dates, and above it for the line's own width.
    private static let dates = 30.0, headroom = 6.0

    var points: [AccountsData.Point]

    var body: some View {
        let scale = scale
        Chart(points) { point in
            AreaMark(x: .value("Date", point.date), yStart: .value("Base", scale.lowerBound), yEnd: .value("Net worth", point.value))
                .foregroundStyle(LinearGradient(colors: [.control.opacity(colorScheme == .dark ? 0.45 : 0.3), .control.opacity(0)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Date", point.date), y: .value("Net worth", point.value))
                .foregroundStyle(Color.control)
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .chartXScale(domain: (points.first?.date ?? .now)...(points.last?.date ?? .now), range: .plotDimension(padding: 0))
        .chartYScale(domain: scale, range: .plotDimension(padding: 0))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: Self.visible + Self.behind)
        .overlay(alignment: .top) {
            HStack {
                Text((points.first?.date ?? .now).formatted(.dateTime.month(.abbreviated).day()))
                Spacer()
                Text("Today")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.inkSecondary)
            .padding(.horizontal, 24)
            .frame(height: Self.dates)
            .padding(.top, Self.visible - Self.dates)
        }
        // The space for the dates is fixed, and the list below says everything at any size.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement()
        .accessibilityLabel("Net worth over time")
        .accessibilityValue("From \((points.first?.value ?? 0).currencyWhole) to \((points.last?.value ?? 0).currencyWhole)")
    }

    /// The line stays between the headroom and the dates; what's below that is shading.
    private var scale: ClosedRange<Double> {
        let values = points.map(\.value)
        var low = values.min() ?? 0, high = values.max() ?? 0
        // A balance that never moved runs through the middle.
        if high - low < 1 { (low, high) = (low - 1, high + 1) }
        let perPoint = (high - low) / (Self.visible - Self.dates - Self.headroom)
        return (low - perPoint * (Self.dates + Self.behind))...(high + perPoint * Self.headroom)
    }
}

// MARK: - Detail

struct AccountDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var account: Account
    @State private var showEdit = false

    private var recent: [Transaction] {
        (account.transactions ?? []).sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            Group {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(account.kind == .creditCard ? "Balance owed" : "Balance")
                            .font(.subheadline).foregroundStyle(.secondary)
                        MoneyText(account.balance, size: 44, showsCents: true)
                        let snapshots = (account.snapshots ?? []).sorted { $0.date < $1.date }
                        if snapshots.count > 1 {
                            Chart(snapshots) { snapshot in
                                LineMark(x: .value("Date", snapshot.date), y: .value("Balance", abs(snapshot.balance)))
                                    .foregroundStyle(BudgyColor.forAccount(account.kind))
                                    .interpolationMethod(.catmullRom)
                                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 140)
                        }
                        if account.kind == .creditCard && account.creditLimit > 0 {
                            BudgetBar(spent: account.balance, budget: account.creditLimit, color: .lake)
                            Text("\(Int(account.balance / account.creditLimit * 100))% of \(account.creditLimit.currencyWhole) limit used")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if account.kind == .creditCard { CardPlanRows(account: account) }

                if !recent.isEmpty {
                    Section("Transactions") {
                        ForEach(recent.prefix(50)) { transaction in
                            TransactionLink(transaction: transaction)
                        }
                    }
                }
            }
            .budgyRows()
        }
        .budgyList()
        .navigationTitle(account.name)
        .toolbar {
            Button("Edit") { showEdit = true }
        }
        .sheet(isPresented: $showEdit) {
            AccountEditor(account: account)
        }
    }
}

/// What to pay on this card, from the same plan the Credit page shows.
private struct CardPlanRows: View {
    var account: Account

    var body: some View {
        EngineReader { engine in
            if let plan = engine.cardPlans.first(where: { $0.id == account.id }) {
                Section("What to pay") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(plan.headline).font(.headline)
                        Text(plan.detail).font(.subheadline).foregroundStyle(.inkSecondary)
                    }
                    if let stretch = plan.stretchText { Text(stretch).font(.subheadline).foregroundStyle(.inkSecondary) }
                    LabeledContent(plan.due.map { "Due \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "Due", value: plan.dueAmount.currency)
                    NavigationLink("All your credit") { CreditView() }
                }
            }
        }
    }
}

struct AccountEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var accounts: [Account]

    let account: Account?

    @State private var name: String
    @State private var institution: String
    @State private var kind: AccountKind
    @State private var balance: Double
    @State private var dueDay: Int
    @State private var statementDay: Int
    @State private var creditLimit: Double
    @State private var isHidden: Bool

    init(account: Account?) {
        self.account = account
        self.name = account?.name ?? ""
        self.institution = account?.institution ?? ""
        self.kind = account?.kind ?? .checking
        self.balance = account?.balance ?? 0
        self.dueDay = account?.paymentDueDay ?? 0
        self.statementDay = account?.statementClosingDay ?? 0
        self.creditLimit = account?.creditLimit ?? 0
        self.isHidden = account?.isHidden ?? false
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Account name", text: $name)
                        TextField("Institution (e.g. Charles Schwab)", text: $institution)
                        Picker("Type", selection: $kind) {
                            ForEach(AccountKind.allCases) { Label($0.displayName, systemImage: $0.systemImage).tag($0) }
                        }
                    }
                    Section {
                        LabeledContent(kind == .creditCard ? "Amount owed" : "Balance") {
                            TextField("Balance", value: $balance, format: .currency(code: "USD"))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                    } footer: {
                        if account?.isLinked == true {
                            Text("This balance updates automatically from your bank.")
                        } else if kind.isInvestment {
                            Text("Update this every few weeks. Budgy keeps the history for your net worth chart.")
                        }
                    }
                    if kind == .creditCard {
                        Section {
                            Picker("Statement closing day", selection: $statementDay) {
                                Text("Not set").tag(0)
                                ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
                            }
                            Picker("Payment due day", selection: $dueDay) {
                                Text("Not set").tag(0)
                                ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
                            }
                            LabeledContent("Credit limit") {
                                TextField("Limit", value: $creditLimit, format: .currency(code: "USD"))
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                            }
                        } header: {
                            Text("Card details")
                        } footer: {
                            Text("Both days are on your statement. The balance is usually reported to credit bureaus the day it closes. Pay by the due day so there's no interest.")
                        }
                    }
                    if let account {
                        Section {
                            Toggle("Include in Budgy", isOn: Binding(
                                get: { !isHidden },
                                set: { isHidden = !$0 }
                            ))
                            if !account.isLinked {
                                Button("Delete Account", role: .destructive) {
                                    context.delete(account)
                                    try? context.save()
                                    dismiss()
                                }
                            }
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle(account == nil ? "New Account" : "Edit Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save).disabled(name.isEmpty)
                }
            }
        }
    }

    private func save() {
        let target = account ?? {
            let new = Account(name: name, institution: institution, kind: kind, balance: balance)
            new.sortOrder = accounts.count
            context.insert(new)
            return new
        }()
        target.name = name
        target.institution = institution
        target.kind = kind
        if target.balance != balance || account == nil {
            target.balance = balance
            target.lastUpdated = .now
        }
        target.paymentDueDay = dueDay
        target.statementClosingDay = statementDay
        target.creditLimit = creditLimit
        target.isHidden = isHidden
        target.recordSnapshot(in: context)
        try? context.save()
        SyncService.performHousekeeping(context: context)
        dismiss()
    }
}
