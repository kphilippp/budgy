import SwiftUI
import SwiftData

extension Transaction {
    /// The stream this belongs to.
    var streamColor: Color {
        switch kind {
        case .income, .refund: .streamFree
        case .contribution: .streamSaving
        case .transfer, .creditCardPayment: .streamMore
        case .expense: recurringItem.map { $0.kind == .bill ? .streamBills : .streamSaving } ?? category.map { .stream(named: $0.colorName) } ?? .streamMore
        }
    }

    /// What it counts as, in a word or two.
    var groupName: String {
        guard kind == .expense else { return kind.displayName }
        return recurringItem.map { $0.kind.plain.capitalizedFirst } ?? category?.name ?? "To sort"
    }

    var signedText: String { amount < 0 ? "+\(abs(amount).currency)" : amount.currency }
}

/// One transaction in a list.
struct TransactionRow: View {
    var transaction: Transaction
    /// Lists already split into days say the account instead of the date.
    var showsDate = true
    var showsDivider = false

    var body: some View {
        LedgerRow(
            name: transaction.displayName, note: transaction.groupName + (transaction.isPending ? ", pending" : ""), dot: transaction.streamColor,
            value: transaction.signedText, valueColor: transaction.amount < 0 ? .positive : .ink,
            valueNote: showsDate ? transaction.date.formatted(.dateTime.month(.abbreviated).day()) : transaction.account?.name ?? "",
            showsDivider: showsDivider
        )
    }
}

/// Transactions: this month's spending as streams you can tap to filter, then every purchase by day.
struct TransactionsPage: View {
    /// Opens already looking for this place.
    var search = ""
    @State private var isAdding = false

    var body: some View {
        EngineReader { engine in TransactionsContent(data: TransactionsData(engine: engine), search: search) }
            .budgyCanvas()
            .navigationTitle("Transactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Add") { isAdding = true }.fontWeight(.semibold) }
            .sheet(isPresented: $isAdding) { TransactionEditor(transaction: nil) }
    }
}

/// Worked out once when the data changes, so typing a search never waits on it.
private struct TransactionsData {
    var all: [Transaction]
    var streams: [TransactionStreams.Part]
    var period: PayPeriod

    init(engine: FinanceEngine) {
        all = engine.includedTransactions.sorted { $0.date > $1.date }
        let plan = engine.streamPlan()
        period = plan.period
        streams = TransactionStreams.parts(of: plan)
    }

    func matches(_ transaction: Transaction, _ part: TransactionStreams.Part?) -> Bool {
        guard let part else { return true }
        guard transaction.spendingAmount != 0 || transaction.recurringItem != nil else { return false }
        let isBill = transaction.recurringItem.map { $0.kind != .payYourselfFirst } ?? (transaction.category?.systemRole.isEmpty == false)
        if part.isBills { return isBill }
        if isBill || transaction.recurringItem != nil { return false }
        let named = Set(streams.flatMap(\.groups))
        return part.isRest ? transaction.category.map { !named.contains($0.id) } ?? true : transaction.category.map { part.groups.contains($0.id) } ?? false
    }
}

private struct TransactionsContent: View {
    var data: TransactionsData
    @State private var selection: String?
    @State private var search: String
    @FocusState private var isSearching: Bool

    init(data: TransactionsData, search: String) {
        self.data = data
        _search = State(initialValue: search)
    }

    var body: some View {
        let part = data.streams.first { $0.id == selection }
        let words = search.trimmingCharacters(in: .whitespaces)
        let shown = data.all.filter { data.matches($0, part) && (words.isEmpty || found($0, words)) }
        let counted = words.isEmpty ? shown.filter { data.period.contains($0.date) } : shown
        let out = counted.filter { $0.spendingAmount > 0 }

        StreamPage {
            DetailHeader(title: "\(out.reduce(0) { $0 + $1.spendingAmount }.currencyWhole) out", detail: words.isEmpty ? "\(out.count) this month" : "\(shown.count) found")
            searchField
        } stage: {
            if !data.streams.isEmpty, !isSearching, words.isEmpty {
                StreamField(height: TransactionStreams.height, scene: TransactionStreams(parts: data.streams, selection: part?.id).scene) { id in
                    selection = id == selection ? nil : id
                }
                .sensoryFeedback(.selection, trigger: selection)
                .transition(.opacity)
            }
        } listHeader: {
            if let part {
                StreamListHeader(title: part.name, showsColumns: false) {
                    Button("Show all") { selection = nil }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
        } content: {
            LazyVStack(alignment: .leading, spacing: 0) {
                if shown.isEmpty { ListNote(data.all.isEmpty ? "Purchases show up here as your bank sends them." : "Nothing matches.") }
                ForEach(days(shown), id: \.day) { day in
                    LedgerHeading(title: title(day.day), trailing: day.out > 0 ? day.out.currencyWhole : "", size: .subheadline)
                    ForEach(day.items) { transaction in
                        NavigationLink { TransactionEditor(transaction: transaction) } label: {
                            TransactionRow(transaction: transaction, showsDate: false, showsDivider: transaction.id != day.items.last?.id)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .animation(Motion.standard, value: isSearching)
        .scrollDismissesKeyboard(.immediately)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.inkSecondary)
            TextField("Search a place or amount", text: $search)
                .focused($isSearching)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !search.isEmpty || isSearching {
                Button(search.isEmpty ? "Cancel" : "Clear") { if search.isEmpty { isSearching = false } else { search = "" } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color.surface, in: .rect(cornerRadius: 14))
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private func found(_ transaction: Transaction, _ words: String) -> Bool {
        let digits = words.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        return transaction.displayName.localizedCaseInsensitiveContains(words) || transaction.groupName.localizedCaseInsensitiveContains(words)
            || transaction.notes.localizedCaseInsensitiveContains(words)
            || (Double(digits) != nil && String(format: "%.2f", abs(transaction.amount)).hasPrefix(digits))
    }

    private func days(_ transactions: [Transaction]) -> [(day: Date, items: [Transaction], out: Double)] {
        let groups = Dictionary(grouping: transactions) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in
            let items = groups[day] ?? []
            return (day, items, items.reduce(0) { $0 + max($1.spendingAmount, 0) })
        }
    }

    private func title(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        let isThisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        return day.formatted(isThisYear ? .dateTime.weekday(.wide).month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
}

/// This month's money out: bills, the biggest groups, and the rest. The open one gets the room.
struct TransactionStreams {
    struct Part: Identifiable, Equatable {
        var id: String
        var name: String
        var amount: Double
        var color: Color
        var groups: [UUID] = []
        var isBills = false
        var isRest = false
    }

    static let height = 102.0
    var parts: [Part]
    var selection: String?

    static func parts(of plan: StreamPlan) -> [Part] {
        var parts: [Part] = []
        let bills = plan.bills.reduce(0) { $0 + max($1.actual, 0) }
        if bills > 0 { parts.append(.init(id: "bills", name: "Bills", amount: bills, color: .streamBills, isBills: true)) }
        let groups = plan.spending.filter { $0.actual > 0 }.sorted { $0.actual > $1.actual }
        // The ones waiting to be sorted belong with the rest, whatever they add up to.
        let named = groups.filter { $0.sourceID != nil }.prefix(3)
        parts += named.map { .init(id: $0.id, name: $0.name, amount: $0.actual, color: .stream(named: $0.colorName), groups: [$0.sourceID].compactMap(\.self)) }
        let rest = groups.reduce(0) { $0 + $1.actual } - named.reduce(0) { $0 + $1.actual }
        if rest > 0.5 { parts.append(.init(id: "rest", name: "Other", amount: rest, color: .streamMore, isRest: true)) }
        return parts
    }

    func scene(width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48, total = parts.reduce(0) { $0 + $1.amount }
        let tops = StreamMath.proportional(parts.map(\.amount), start: 24, width: width)
        let landings = StreamMath.roomy(parts.map { $0.id == selection ? total * 0.6 : $0.amount }, start: 24, width: width, gap: 5, minimum: min(54, width / Double(max(parts.count, 1)) - 5))
        let ribbons = parts.enumerated().map { index, part in
            let isOn = selection == nil || part.id == selection
            return Ribbon(
                id: part.id, x0: tops[index].start, w0: tops[index].width, y0: 28, x1: landings[index].start, w1: landings[index].width, y1: 72, tail: 30,
                color: isOn ? part.color : part.color.opacity(0.3), title: part.name, labelY: 88, flows: isOn, isPale: !isOn,
                accessibilityLabel: "\(part.name), \(part.amount.currencyWhole)", isSelected: part.id == selection, fitsTitle: true
            )
        }
        return StreamScene(source: StreamSource(x: 24, width: width, y: 0, title: "Out this month", value: total.currencyWhole), ribbons: ribbons, height: Self.height)
    }
}
