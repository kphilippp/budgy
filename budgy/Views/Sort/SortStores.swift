import Foundation
import SwiftData

/// The purchases waiting from one store that are in the same group. A store split over two groups is two of these.
struct SortStore: Identifiable {
    var id: String
    /// The same for both parts of a split store.
    var key: String
    var name: String
    /// Nil when Budgy couldn't place it at all.
    var group: Category?
    /// Newest first.
    var purchases: [Transaction]
    var total: Double

    /// The ones that need a group first, then the stores with the most purchases.
    static func all(from waiting: [Transaction]) -> [SortStore] {
        let stores = Dictionary(grouping: waiting) { $0.displayName.merchantKey.isEmpty ? $0.displayName : $0.displayName.merchantKey }
        return stores.flatMap { key, purchases in
            let parts = Dictionary(grouping: purchases) { $0.category?.id }
            return parts.map { groupID, part in
                let newest = part.sorted { $0.date > $1.date }
                // A whole store keeps its id as it moves between groups, so its row stays the same row.
                return SortStore(id: parts.count == 1 ? key : "\(key)|\(groupID?.uuidString ?? "")", key: key, name: newest[0].displayName, group: newest[0].category,
                                 purchases: newest, total: part.reduce(0) { $0 + $1.amount })
            }
        }
        .sorted { a, b in
            if (a.group == nil) != (b.group == nil) { return a.group == nil }
            if a.purchases.count != b.purchases.count { return a.purchases.count > b.purchases.count }
            return (b.purchases[0].date, a.id) < (a.purchases[0].date, b.id)
        }
    }
}

/// One change made on Sort, and how to take it back.
struct SortStep {
    private var before: [(transaction: Transaction, group: Category?, kind: TransactionKind, needsReview: Bool)] = []
    private var rules: [RuleChange] = []

    private mutating func note(_ transaction: Transaction) {
        before.append((transaction, transaction.category, transaction.kind, transaction.needsCategoryReview))
    }

    /// Changes the group, and leaves the purchases waiting to be approved.
    static func move(_ purchases: [Transaction], to group: Category?, context: ModelContext) -> SortStep {
        var step = SortStep()
        for purchase in purchases where purchase.modelContext != nil {
            step.note(purchase)
            purchase.category = group
        }
        try? context.save()
        return step
    }

    /// Transfers and anything else that isn't a purchase.
    static func notSpending(_ purchases: [Transaction], context: ModelContext) -> SortStep {
        var step = SortStep()
        for purchase in purchases where purchase.modelContext != nil {
            step.note(purchase)
            purchase.kind = .transfer
            purchase.category = nil
            purchase.needsCategoryReview = false
        }
        try? context.save()
        return step
    }

    /// Files the purchases in the groups they're in, or all of them in `group`. `waiting` is everything on the page, to tell which places always go the same way.
    static func approve(_ purchases: [Transaction], in group: Category? = nil, waiting: [Transaction], context: ModelContext) -> SortStep {
        var step = SortStep()
        for purchase in purchases where purchase.modelContext != nil && (group ?? purchase.category) != nil {
            step.note(purchase)
            if let group { purchase.category = group }
            purchase.needsCategoryReview = false
        }
        let learned = places(toLearnFrom: purchases, waiting: waiting)
        for (key, group) in learned { step.rules.append(RuleChange(key: key, group: group, context: context)) }
        try? context.save()
        return step
    }

    /// Places where everything waiting went to one group. One with purchases in two groups, or still waiting on another, is asked about next time.
    static func places(toLearnFrom approved: [Transaction], waiting: [Transaction]) -> [String: Category] {
        let places = Dictionary(grouping: waiting) { $0.displayName.merchantKey }
        var learned: [String: Category] = [:]
        for purchase in approved {
            let key = purchase.displayName.merchantKey
            guard let group = purchase.category, learned[key] == nil, !key.trimmingCharacters(in: .whitespaces).isEmpty, !paysAnyone(key),
                  (places[key] ?? []).allSatisfy({ $0.category?.id == group.id }) else { continue }
            learned[key] = group
        }
        return learned
    }

    /// Money sent through these could be for anything, so each one is worth asking about.
    private static func paysAnyone(_ key: String) -> Bool {
        ["venmo", "zelle", "paypal", "cash app", "apple cash"].contains(where: key.contains)
    }

    func undo(context: ModelContext) {
        for (transaction, group, kind, needsReview) in before where transaction.modelContext != nil {
            // The group may have been deleted since.
            transaction.category = group?.modelContext == nil ? nil : group
            transaction.kind = kind
            transaction.needsCategoryReview = needsReview
        }
        for rule in rules.reversed() { rule.undo(context: context) }
        try? context.save()
    }
}
