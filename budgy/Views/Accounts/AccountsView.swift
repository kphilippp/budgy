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
    @AppStorage("rothAnnualLimit") private var rothLimit: Double = 7_500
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
            if hasMoney {
                StreamField(height: AccountStreams.height, scene: streams.scene) { tap($0) }
                    .padding(.top, 10)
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
            if !creditNotes.isEmpty { creditSection }
            if data.hasRoth { rothSection }
            if data.history.count > 1 { NetWorthSection(points: data.history) }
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
                if account.utilizationPaymentNeeded > 0 {
                    let statement = account.nextStatementClosingDate().map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "the statement closes"
                    row.note = "Pay \(account.utilizationPaymentNeeded.currencyWhole) before \(statement) to report under 30%."
                } else if account.balance > 0.5, let due = account.nextPaymentDueDate() {
                    row.note = "Pay \(account.balance.currency) in full by \(due.formatted(.dateTime.month(.abbreviated).day()))."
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

    private var creditNotes: [String] {
        var notes: [String] = []
        let credit = data.credit
        if credit.lateFees12Months > 0 {
            notes.append("\(credit.lateFees12Months.currency) in late fees this year. A payment 30 days late hurts your score more than anything else, so turn on autopay for at least the minimum.")
        }
        if credit.interestPaid90Days > 0.5 {
            notes.append("\(credit.interestPaid90Days.currency) in card interest over 90 days. Pay the full statement balance by the due date to stop it.")
        }
        switch credit.overallBand {
        case .excellent: notes.append("Under 10% overall is where the best scores are. Keep paying before statements close.")
        case .good: notes.append("Paying \(credit.paydownToTenPercent.currencyWhole) more before statements close would bring you under 10%, where the best scores are.")
        case .fair, .high, .veryHigh: notes.append("Start with the card at the highest percentage. Each card counts on its own as well as the total.")
        case nil: break
        }
        return notes
    }

    private var creditSection: some View {
        PageSection(title: "Credit", trailing: data.credit.overallUtilization.map { "\($0.formatted(.percent.precision(.fractionLength(0)))) of all limits" } ?? "") {
            ForEach(creditNotes, id: \.self) { ListNote($0) }
        }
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

/// Net worth over time, one line.
private struct NetWorthSection: View {
    var points: [AccountsData.Point]

    var body: some View {
        PageSection(title: "Net worth over time") {
            Chart(points) { point in
                LineMark(x: .value("Date", point.date), y: .value("Net worth", point.value))
                    .foregroundStyle(Color.streamSpending)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisValueLabel() } }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.hairline)
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(amount.currencyWhole) } }
                }
            }
            .frame(height: 130)
            .padding(.top, 8)
            .accessibilityElement()
            .accessibilityLabel("Net worth over time")
            .accessibilityValue("From \((points.first?.value ?? 0).currencyWhole) to \((points.last?.value ?? 0).currencyWhole)")
        }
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

                if account.kind == .creditCard {
                    Section {
                        if account.creditLimit <= 0 {
                            Label("Add the credit limit to calculate utilization.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.ochre)
                        } else {
                            LabeledContent("Current utilization") {
                                Text(account.utilization, format: .percent.precision(.fractionLength(1)))
                                    .foregroundStyle(account.utilization < 0.30 ? .moss : .ochre)
                            }
                            if account.utilizationPaymentNeeded > 0 {
                                LabeledContent("Pay before statement", value: account.utilizationPaymentNeeded.currency)
                                if let statementDate = account.nextStatementClosingDate() {
                                    LabeledContent("Statement closes") {
                                        Text(statementDate.formatted(date: .abbreviated, time: .omitted))
                                    }
                                }
                            } else {
                                Label("Already below 30% — no utilization payment needed.", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.moss)
                            }
                            LabeledContent("Pay in full", value: account.balance.currency)
                            if let dueDate = account.nextPaymentDueDate() {
                                LabeledContent("Payment due") {
                                    Text(dueDate.formatted(date: .abbreviated, time: .omitted))
                                }
                            }
                        }
                    } header: {
                        Text("Payment plan")
                    } footer: {
                        Text("Utilization is calculated separately for every card. Budgy targets 29% to leave a small margin below 30%.")
                    }
                }

                if !recent.isEmpty {
                    Section("Transactions") {
                        ForEach(recent.prefix(50)) { transaction in
                            NavigationLink {
                                TransactionEditor(transaction: transaction)
                            } label: {
                                TransactionRow(transaction: transaction)
                            }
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
                            Text("The statement closing date is when the balance is typically reported. The payment due date is when the statement balance must be paid to avoid interest.")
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
