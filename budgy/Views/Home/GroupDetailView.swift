import SwiftUI
import SwiftData

extension Category {
    /// Deletes the group and sends its transactions to the Sort tab.
    func deleteGroup(context: ModelContext) {
        for transaction in transactions ?? [] where transaction.kind == .expense {
            transaction.category = nil
            transaction.needsCategoryReview = true
        }
        let id = self.id
        let rules = (try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []
        rules.filter { $0.categoryID == id }.forEach(context.delete)
        context.delete(self)
        try? context.save()
    }
}

/// One group: what it has cost month by month, then every purchase in it.
struct GroupDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var category: Category
    @State private var isEditing = false

    var body: some View {
        EngineReader { engine in
            // Deleting it from the editor leaves nothing to show.
            if category.modelContext != nil, !category.isDeleted {
                GroupContent(category: category, months: engine.monthlySpending(in: category), isBills: !category.systemRole.isEmpty)
            }
        }
        .budgyCanvas()
        .navigationTitle(category.isDeleted ? "" : category.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { isEditing = true }.fontWeight(.semibold) }
        .sheet(isPresented: $isEditing, onDismiss: {
            if category.modelContext == nil || category.isDeleted { dismiss() }
        }) {
            CategoryEditor(category: category)
        }
    }
}

private struct GroupContent: View {
    var category: Category
    var months: [(period: PayPeriod, amount: Double)]
    var isBills: Bool
    @State private var month: String?

    var body: some View {
        let spent = months.last?.amount ?? 0, budget = category.monthlyBudget
        let purchases = (category.transactions ?? []).sorted { $0.date > $1.date }
        let bars = months.map { month in
            let middle = month.period.start.addingTimeInterval(month.period.end.timeIntervalSince(month.period.start) / 2)
            return HistoryStreams.Bar(id: "\(month.period.start.timeIntervalSince1970)", amount: month.amount, caption: middle.formatted(.dateTime.month(.abbreviated)),
                                      label: "\(middle.formatted(.dateTime.month(.wide))), \(month.amount.currencyWhole)")
        }
        let whole = months.dropLast().map(\.amount)
        let color = Color.stream(named: category.colorName)

        StreamPage(facts: [
            Fact(title: "Budget", value: budget > 0 ? budget.currencyWhole : "None", detail: "a month"),
            Fact(title: "Usual", value: whole.isEmpty ? "Not yet" : (whole.reduce(0, +) / Double(whole.count)).currencyWhole, detail: whole.isEmpty ? "after a month" : "a month"),
            Fact(title: "Purchases", value: "\(purchases.count)", detail: "in all")
        ]) {
            DetailHeader(title: "\(spent.currencyWhole) this month",
                         detail: budget <= 0 ? "No budget" : spent > budget + 0.5 ? "\((spent - budget).currencyWhole) over" : "\((budget - spent).currencyWhole) left",
                         color: budget > 0 && spent > budget + 0.5 ? .negative : .ink)
        } stage: {
            if months.contains(where: { $0.amount > 0 }) {
                StreamField(height: HistoryStreams.height, scene: HistoryStreams(title: "Last \(months.count) \(months.count == 1 ? "month" : "months")", value: months.reduce(0) { $0 + $1.amount }.currencyWhole, bars: bars, selection: month ?? bars.last?.id, color: color).scene) { month = $0 }
                    .sensoryFeedback(.selection, trigger: month)
            }
        } listHeader: {
            StreamListHeader(title: "Purchases", showsColumns: false)
        } content: {
            LazyVStack(alignment: .leading, spacing: 0) {
                if purchases.isEmpty { ListNote("Nothing here yet.") }
                ForEach(purchases.prefix(200)) { transaction in
                    NavigationLink { TransactionEditor(transaction: transaction) } label: { TransactionRow(transaction: transaction, showsDivider: true) }
                        .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 8)
            if isBills { LinkRow(title: "Bills and subscriptions", detail: "What repeats, and what's due") { BillsPage() } }
        }
    }
}
