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

/// Every transaction in one group, newest first.
struct GroupDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var category: Category
    @State private var showEdit = false

    private var transactions: [Transaction] {
        (category.transactions ?? []).sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            Group {
                Section {
                    HStack(spacing: 14) {
                        IconBadge(systemImage: category.systemImage, color: BudgyColor.named(category.colorName), size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.monthlyBudget > 0 ? "\(category.monthlyBudget.currencyWhole) per month" : "No budget")
                                .font(.headline)
                            Text("\(transactions.count) transaction\(transactions.count == 1 ? "" : "s")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if category.systemRole == CategoryRole.subscriptions || category.systemRole == CategoryRole.bills {
                        NavigationLink("Manage Bills & Subscriptions") { SubscriptionsView(embedded: true) }
                    }
                }
                Section("Transactions") {
                    if transactions.isEmpty {
                        Text("Nothing here yet.").foregroundStyle(.secondary)
                    }
                    ForEach(transactions.prefix(100)) { transaction in
                        NavigationLink {
                            TransactionEditor(transaction: transaction)
                        } label: {
                            TransactionRow(transaction: transaction)
                        }
                    }
                }
            }
            .budgyRows()
        }
        .budgyList()
        .navigationTitle(category.name)
        .toolbar { Button("Edit") { showEdit = true } }
        .sheet(isPresented: $showEdit, onDismiss: {
            // The group may have been deleted from the editor.
            if category.modelContext == nil { dismiss() }
        }) {
            CategoryEditor(category: category)
        }
    }
}
