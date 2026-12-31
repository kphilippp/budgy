import SwiftUI
import SwiftData

extension Transaction {
    /// Its group's color, bright enough for a small icon.
    var markColor: Color {
        switch kind {
        case .income: .positive
        case .contribution: BudgyColor.named("green")
        case .transfer, .creditCardPayment: .inkSecondary
        case .expense, .refund:
            recurringItem.map { BudgyColor.named($0.kind == .bill ? "orange" : "green") } ?? category.map { BudgyColor.named($0.colorName) } ?? .inkSecondary
        }
    }

    var mark: String {
        switch kind {
        case .income: "arrow.down.left"
        case .contribution: "leaf.fill"
        case .transfer: "arrow.left.arrow.right"
        case .creditCardPayment: "creditcard.fill"
        case .expense, .refund: recurringItem?.systemImage ?? category?.systemImage ?? "questionmark"
        }
    }

    /// What it counts as, in a word or two.
    var groupName: String {
        switch kind {
        case .expense: recurringItem.map { $0.kind.plain.capitalizedFirst } ?? category?.name ?? "To sort"
        case .refund: ["Refund", category?.name].compactMap(\.self).joined(separator: ", ")
        default: kind.displayName
        }
    }

    var signedText: String { amount < 0 ? "+\(abs(amount).currency)" : amount.currency }
}

/// One transaction on a single line: its group's icon, the place, and the amount, gray while it's pending.
struct TransactionRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var transaction: Transaction
    /// Lists already split into days leave the date out.
    var showsDate = true
    var showsDivider = false

    static let height = 40.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: transaction.mark)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(transaction.markColor)
                    .frame(width: typeSize.isAccessibilitySize ? 44 : 24)
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) { name; date; amount }.padding(.vertical, 8)
                    Spacer(minLength: 0)
                } else {
                    name.lineLimit(1)
                    Spacer(minLength: 0)
                    date
                    amount.lineLimit(1).fixedSize()
                }
            }
            .frame(minHeight: Self.height)
            if showsDivider { Divider().overlay(Color.hairline).padding(.leading, 36) }
        }
        .monospacedDigit()
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([transaction.displayName, transaction.signedText, transaction.groupName, transaction.isPending ? "pending" : "", day].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var day: String { showsDate ? transaction.date.formatted(.dateTime.month(.abbreviated).day()) : "" }
    private var name: some View { Text(transaction.displayName).font(.callout.weight(.medium)) }
    @ViewBuilder private var date: some View {
        if showsDate { Text(day).font(.footnote).foregroundStyle(.inkSecondary).fixedSize() }
    }
    private var amount: some View {
        Text(transaction.signedText)
            .font(.callout.weight(.semibold))
            .foregroundStyle(transaction.isPending ? Color.inkSecondary : transaction.amount < 0 ? .positive : .ink)
    }
}

/// Transactions under a heading for each day, with what the day came to. The same everywhere they're listed.
struct TransactionDays: View {
    var transactions: [Transaction]

    var body: some View {
        ForEach(days(transactions), id: \.day) { day in
            LedgerHeading(title: title(day.day), trailing: abs(day.spent) < 0.5 ? "" : day.spent < 0 ? "+\((-day.spent).currencyWhole)" : day.spent.currencyWhole, size: .subheadline)
            ForEach(day.items) { transaction in
                TransactionLink(transaction: transaction, showsDate: false, showsDivider: transaction.id != day.items.last?.id)
            }
        }
    }

    /// The latest few, newest first, always finishing the last day so its total matches what's listed.
    static func latest(_ count: Int, of transactions: [Transaction], calendar: Calendar = .current) -> [Transaction] {
        let sorted = transactions.sorted { $0.date > $1.date }
        guard sorted.count > count, count > 0 else { return sorted }
        let last = sorted[count - 1].date
        return sorted.prefix(count) + sorted.dropFirst(count).prefix { calendar.isDate($0.date, inSameDayAs: last) }
    }

    private func days(_ transactions: [Transaction]) -> [(day: Date, items: [Transaction], spent: Double)] {
        let groups = Dictionary(grouping: transactions) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in
            let items = groups[day] ?? []
            return (day, items, items.reduce(0) { $0 + $1.countedAmount })
        }
    }

    private func title(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        let isThisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        return day.formatted(isThisYear ? .dateTime.weekday(.wide).month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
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
    var parts: [TransactionStreams.Part]
    var period: PayPeriod

    init(engine: FinanceEngine) {
        all = engine.includedTransactions.sorted { $0.date > $1.date }
        let month = engine.budgetMonth()
        period = month
        parts = TransactionStreams.parts(of: all.filter { month.contains($0.date) })
    }
}

private struct TransactionsContent: View {
    var data: TransactionsData
    @State private var selection: String?
    @State private var page = 0
    @State private var pull = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var search: String
    @FocusState private var isSearching: Bool

    init(data: TransactionsData, search: String) {
        self.data = data
        _search = State(initialValue: search)
    }

    var body: some View {
        let part = data.parts.first { $0.id == selection }
        let words = search.trimmingCharacters(in: .whitespaces)
        let shown = data.all.filter { (part == nil || TransactionStreams.id(for: $0) == part?.id) && (words.isEmpty || found($0, words)) }
        let counted = words.isEmpty ? shown.filter { data.period.contains($0.date) } : shown
        let out = counted.reduce(0) { $0 + max($1.countedAmount, 0) }, back = counted.reduce(0) { $0 - min($1.countedAmount, 0) }
        let count = words.isEmpty ? counted.count { $0.countedAmount != 0 } : shown.count
        let streams = TransactionStreams(parts: data.parts, selection: part?.id, page: page)

        StreamPage {
            DetailHeader(title: "\((out - back).currencyWhole) spent", detail: words.isEmpty ? "\(count) this month" : "\(count) found",
                         note: back > 0.5 ? "\(out.currencyWhole) out, \(back.currencyWhole) back" : "")
            searchField
        } stage: {
            if !data.parts.isEmpty, !isSearching, words.isEmpty {
                VStack(spacing: 0) {
                    StreamField(height: TransactionStreams.height, scene: streams.scene) { tap($0, streams: streams) }
                        .offset(x: pull)
                        .gesture(swipe(streams))
                    if streams.pages.count > 1 {
                        PageDots(count: streams.pages.count, current: streams.current) { turn(to: $0, of: streams) }
                    }
                }
                .sensoryFeedback(.selection, trigger: selection)
                .sensoryFeedback(.selection, trigger: page)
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
                TransactionDays(transactions: shown)
            }
            .padding(.horizontal, 8)
        }
        .animation(Motion.standard, value: isSearching)
        .scrollDismissesKeyboard(.immediately)
    }

    private func tap(_ id: Ribbon.ID, streams: TransactionStreams) {
        guard let id = streams.partID(of: id) else { return turn(to: streams.current + 1, of: streams) }
        selection = id == selection ? nil : id
    }

    /// Going past the last page comes back around to the biggest streams.
    private func turn(to next: Int, of streams: TransactionStreams) {
        page = (next + streams.pages.count) % streams.pages.count
    }

    private func swipe(_ streams: TransactionStreams) -> SidewaysPan {
        SidewaysPan(isEnabled: streams.pages.count > 1, allowsRight: streams.current > 0) { moved in
            pull = reduceMotion ? 0 : moved.width * 0.25
        } onEnd: { moved in
            if let moved, abs(moved.width) > 40, moved.width < 0 || streams.current > 0 { turn(to: streams.current + (moved.width < 0 ? 1 : -1), of: streams) }
            withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { pull = 0 }
        }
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
}

/// Which page of streams is showing. Tapping moves to the next.
private struct PageDots: View {
    var count: Int
    var current: Int
    var turn: (Int) -> Void

    var body: some View {
        Button { turn(current + 1) } label: {
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule().fill(index == current ? Color.ink : .inkTertiary).frame(width: index == current ? 16 : 6, height: 6)
                }
            }
            .frame(minWidth: 88, minHeight: 28)
            .contentShape(.rect.inset(by: -8))
        }
        .buttonStyle(.plain)
        .animation(Motion.quick, value: current)
        .accessibilityLabel("Groups, page \(current + 1) of \(count)")
        .accessibilityHint("Shows the next groups")
    }
}

/// This month's money out, biggest first, a page at a time. The open one gets the room.
struct TransactionStreams {
    struct Part: Identifiable, Equatable {
        var id: String
        var name: String
        var amount: Double
        var color: Color
    }

    static let height = 102.0
    private static let perPage = 4
    private static let moreID = "more", billsID = "bills", unsortedID = "unsorted"

    var parts: [Part]
    var selection: String?
    var page = 0

    /// The stream a transaction belongs to, if it's spending at all.
    static func id(for transaction: Transaction) -> String? {
        guard transaction.countedAmount != 0 else { return nil }
        return transaction.isBill ? billsID : transaction.category?.id.uuidString ?? unsortedID
    }

    /// What went out of each group. Refunds are left to the total above, so the streams always add up to the bar.
    static func parts(of transactions: [Transaction]) -> [Part] {
        var parts: [String: Part] = [:]
        for transaction in transactions where transaction.countedAmount > 0 {
            guard let id = id(for: transaction) else { continue }
            var part = parts[id] ?? empty(id, group: transaction.category)
            part.amount += transaction.countedAmount
            parts[id] = part
        }
        return parts.values.sorted { ($1.amount, $0.name) < ($0.amount, $1.name) }
    }

    private static func empty(_ id: String, group: Category?) -> Part {
        switch id {
        case billsID: Part(id: id, name: "Bills", amount: 0, color: .streamBills)
        case unsortedID: Part(id: id, name: "To sort", amount: 0, color: .streamMore)
        default: Part(id: id, name: group?.name ?? "", amount: 0, color: .stream(named: group?.colorName ?? ""))
        }
    }

    /// Every page but the last keeps a place for "more".
    var pages: [ArraySlice<Part>] {
        var pages: [ArraySlice<Part>] = [], rest = parts[...]
        while rest.count > Self.perPage {
            pages.append(rest.prefix(Self.perPage - 1))
            rest = rest.dropFirst(Self.perPage - 1)
        }
        return pages + [rest]
    }

    /// Kept in range when groups come and go.
    var current: Int { min(page, pages.count - 1) }

    /// The group behind a stream, or nil for "more".
    func partID(of ribbon: Ribbon.ID) -> String? {
        let id = String(ribbon.drop { $0 != "/" }.dropFirst())
        return id == Self.moreID ? nil : id
    }

    func scene(width fullWidth: Double) -> StreamScene {
        let pages = pages, current = current
        let left = pages[current...].joined(), rest = pages[(current + 1)...].joined()
        var shown = Array(pages[current])
        if !rest.isEmpty { shown.append(Part(id: Self.moreID, name: "\(rest.count) more", amount: rest.reduce(0) { $0 + $1.amount }, color: .streamMore)) }

        let width = fullWidth - 48, total = shown.reduce(0) { $0 + $1.amount }
        // A group chosen on another page doesn't dim this one.
        let selection = shown.contains { $0.id == selection } ? selection : nil
        let tops = StreamMath.proportional(shown.map(\.amount), start: 24, width: width)
        let landings = StreamMath.roomy(shown.map { $0.id == selection ? total * 0.6 : $0.amount }, start: 24, width: width, gap: 5, minimum: min(66, width / Double(max(shown.count, 1)) - 5))
        let ribbons = shown.enumerated().map { index, part in
            let isOn = selection == nil || part.id == selection
            return Ribbon(
                id: "\(current)/\(part.id)", x0: tops[index].start, w0: tops[index].width, y0: 28, x1: landings[index].start, w1: landings[index].width, y1: 72, tail: 30,
                color: isOn ? part.color : part.color.opacity(0.3), title: part.name, labelY: 88, flows: isOn, isPale: !isOn,
                accessibilityLabel: part.id == Self.moreID ? "\(part.name), show the next ones" : "\(part.name), \(part.amount.currencyWhole)", isSelected: part.id == selection, fitsTitle: true
            )
        }
        return StreamScene(source: StreamSource(x: 24, width: width, y: 0, title: current == 0 ? "Out this month" : "\(left.count) more", value: total.currencyWhole), ribbons: ribbons, height: Self.height)
    }
}
