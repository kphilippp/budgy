import SwiftUI
import SwiftData

extension Transaction {
    var isLinkedToPlaid: Bool { !plaidTransactionID.isEmpty }
}

/// One purchase: the amount pours into its group. Adds a new one when `transaction` is nil.
struct TransactionEditor: View {
    /// Nil adds a new one.
    let transaction: Transaction?
    var body: some View { PurchasePage(transaction: transaction) }
}

/// Apart from `TransactionEditor` so navigation can rebuild that freely. See `FoundView`.
private struct PurchasePage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]

    let transaction: Transaction?

    @State private var name: String
    @State private var amountText: String
    @State private var date: Date
    @State private var kind: TransactionKind
    @State private var categoryID: UUID?
    @State private var accountID: UUID?
    @State private var notes: String
    @State private var rememberCategory = false
    @State private var confirmDelete = false
    @FocusState private var focus: Field?

    private enum Field { case amount, name, notes }

    init(transaction: Transaction?) {
        self.transaction = transaction
        name = transaction?.displayName ?? ""
        amountText = transaction.map { String(format: "%.2f", abs($0.amount)) } ?? ""
        date = transaction?.date ?? .now
        kind = transaction?.kind ?? .expense
        categoryID = transaction?.category?.id
        accountID = transaction?.account?.id
        notes = transaction?.notes ?? ""
    }

    private var amount: Double? { Double(amountText.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")) }
    private var isNew: Bool { transaction == nil }
    private var hasGroup: Bool { kind == .expense || kind == .refund }
    private var group: Category? { categories.first { $0.id == categoryID } }

    var body: some View {
        if isNew { NavigationStack { page } } else { page }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 0) {
                headline
                if hasGroup {
                    StreamField(height: PurchaseStreams.height, scene: streams.scene) { id in
                        if let lane = streams.groups.first(where: { $0.id.uuidString == id }) { categoryID = lane.id }
                    }
                    .sensoryFeedback(.selection, trigger: categoryID)
                    everyGroup
                }
                details
            }
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .budgyCanvas()
        .navigationTitle(isNew ? "New purchase" : kind == .expense ? "Purchase" : kind.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark") { save() }.disabled(name.isEmpty || amount == nil)
            }
        }
        .onAppear { if isNew, amountText.isEmpty { focus = .amount } }
        .confirmationDialog("Delete this purchase?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        }
    }

    private var headline: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("$").scaledFont(size: 24, weight: .bold).foregroundStyle(.inkSecondary)
                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .scaledFont(size: 44, weight: .bold)
                    .monospacedDigit()
                    .fixedSize()
                    .focused($focus, equals: .amount)
                    .accessibilityLabel("Amount")
            }
            .contentShape(.rect)
            .onTapGesture { focus = .amount }
            if !isNew {
                Text("\(name), \(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))")
                    .font(.subheadline).foregroundStyle(.inkSecondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    private var streams: PurchaseStreams {
        let uses = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.transactions?.count ?? 0) })
        return PurchaseStreams(groups: PurchaseStreams.choose(from: categories, uses: uses, including: group), selection: categoryID)
    }

    private var everyGroup: some View {
        Menu {
            Picker("Group", selection: $categoryID) {
                Text("Not sorted yet").tag(UUID?.none)
                ForEach(categories) { Text($0.name).tag(Optional($0.id)) }
            }
        } label: {
            Text("Tap a group, or \(Text("see all \(categories.count)").fontWeight(.bold).foregroundStyle(.ink))")
                .font(.subheadline).foregroundStyle(.inkSecondary)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            ControlRow(title: "Name") {
                TextField("Where was it?", text: $name).multilineTextAlignment(.trailing).focused($focus, equals: .name).submitLabel(.done)
            }
            ControlRow(title: "Account") {
                Picker("Account", selection: $accountID) {
                    Text("None").tag(UUID?.none)
                    ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden().fixedSize().tint(.inkSecondary).padding(.trailing, -12)
            }
            ControlRow(title: "Date") { DatePicker("Date", selection: $date, displayedComponents: .date).labelsHidden() }
            ControlRow(title: "Type") {
                Picker("Type", selection: $kind) { ForEach(TransactionKind.allCases) { Text($0.displayName).tag($0) } }
                    .labelsHidden().tint(.inkSecondary).padding(.trailing, -12)
            }
            if !isNew, kind == .expense, !name.isEmpty {
                ControlRow(title: group.map { "Always use \($0.name)" } ?? "Always leave it unsorted", note: "For every \(name) purchase") {
                    Toggle("Always sort \(name) this way", isOn: $rememberCategory).labelsHidden().tint(.streamSpending)
                }
            }
            if kind == .expense || kind == .transfer {
                ControlRow(title: "Don't count this", note: "Leaves it out of your budget") {
                    Toggle("Don't count this", isOn: Binding(get: { kind == .transfer }, set: { isOut in
                        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { kind = isOut ? .transfer : .expense }
                    }))
                    .labelsHidden().tint(.streamSpending)
                }
            }
            TextField("Add a note", text: $notes, axis: .vertical)
                .font(.subheadline.weight(.semibold))
                .focused($focus, equals: .notes)
                .padding(.vertical, 14)
            Divider().overlay(Color.hairline)
            if let transaction, !transaction.isLinkedToPlaid {
                Button("Delete", role: .destructive) { confirmDelete = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.negative)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, hasGroup ? 4 : 16)
    }

    private func delete() {
        guard let transaction else { return }
        context.delete(transaction)
        try? context.save()
        SyncService.performHousekeeping(context: context)
        dismiss()
    }

    private func save() {
        guard let amount else { return }
        // Store using Plaid's sign convention: money in is negative.
        let signed = (kind == .income || kind == .refund) ? -abs(amount) : abs(amount)
        let target: Transaction
        if let transaction {
            target = transaction
            if transaction.merchant.isEmpty { transaction.name = name } else { transaction.merchant = name }
        } else {
            target = Transaction(name: name, merchant: name, amount: signed, date: date, kind: kind)
            context.insert(target)
        }
        target.amount = signed
        target.date = date
        target.kind = kind
        target.notes = notes
        target.category = hasGroup ? group : nil
        target.account = accounts.first { $0.id == accountID }
        target.needsCategoryReview = false

        if rememberCategory {
            let key = name.merchantKey
            let existing = (try? context.fetch(FetchDescriptor<MerchantRule>(predicate: #Predicate { $0.merchantKey == key }))) ?? []
            existing.forEach(context.delete)
            context.insert(MerchantRule(merchantKey: key, categoryID: categoryID, kind: kind))
            // Apply the rule to past transactions from the same merchant too.
            let all = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
            for other in all where other.displayName.merchantKey == key && other.kind == .expense {
                other.category = target.category
            }
        }

        try? context.save()
        SyncService.performHousekeeping(context: context)
        dismiss()
    }
}

/// One purchase pouring into one of a few groups.
struct PurchaseStreams {
    static let height = 208.0
    var groups: [Category]
    var selection: UUID?

    /// The four groups used most, always including the one it's in, always in the same order.
    static func choose(from groups: [Category], uses: [UUID: Int], including wanted: Category?) -> [Category] {
        var chosen = Array(groups.filter(\.systemRole.isEmpty).sorted { (uses[$0.id] ?? 0, $1.sortOrder) > (uses[$1.id] ?? 0, $0.sortOrder) }.prefix(4))
        if let wanted, !chosen.contains(where: { $0.id == wanted.id }) {
            if chosen.count == 4 { chosen.removeLast() }
            chosen.append(wanted)
        }
        return chosen.sorted { $0.sortOrder < $1.sortOrder }
    }

    func scene(width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48, barWidth = min(200, width), barX = (fullWidth - barWidth) / 2
        let lanes = StreamMath.proportional(groups.map { _ in 1 }, start: 24, width: width, gap: 8)
        let aim = groups.firstIndex { $0.id == selection }
        var ribbons = zip(groups, lanes).map { group, lane in
            let isAimed = group.id == selection, color = Color.stream(named: group.colorName)
            return Ribbon(
                id: group.id.uuidString, x0: lane.start, w0: lane.width, y0: 150, x1: lane.start, w1: lane.width, y1: 154, tail: 52,
                color: isAimed ? color : color.opacity(0.3), title: group.name, labelY: 182, flows: false, isPale: !isAimed,
                accessibilityLabel: group.name, isSelected: isAimed, fitsTitle: true
            )
        }
        if let aim {
            ribbons.append(Ribbon(id: "purchase", x0: barX, w0: barWidth, y0: 14, x1: lanes[aim].start, w1: lanes[aim].width, y1: 151, color: .stream(named: groups[aim].colorName)))
        }
        return StreamScene(source: StreamSource(x: barX, width: barWidth, y: 0, height: 14), ribbons: ribbons, height: Self.height)
    }
}
