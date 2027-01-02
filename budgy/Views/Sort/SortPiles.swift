import Foundation
import SwiftData

/// The purchases waiting in one group, for you to look over and approve.
struct SortPile: Identifiable {
    static let unplacedID = "unplaced"

    /// Nil for the ones Budgy couldn't place at all.
    var group: Category?
    /// The same place stays together, newest first.
    var purchases: [Transaction]
    var total: Double
    /// Each place once.
    var places: [String]

    var id: String { group?.id.uuidString ?? Self.unplacedID }

    private init(group: Category?, waiting: [Transaction]) {
        self.group = group
        let newest = Dictionary(waiting.map { ($0.displayName, $0.date) }, uniquingKeysWith: max)
        places = newest.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        let order = Dictionary(uniqueKeysWithValues: places.enumerated().map { ($1, $0) })
        purchases = waiting.sorted { a, b in
            let first = order[a.displayName] ?? 0, second = order[b.displayName] ?? 0
            return first == second ? a.date > b.date : first < second
        }
        total = waiting.reduce(0) { $0 + $1.amount }
    }

    /// Groups in their usual order, then whatever still needs one.
    static func all(from waiting: [Transaction]) -> [SortPile] {
        Dictionary(grouping: waiting) { $0.category?.id }.values
            .map { SortPile(group: $0.first?.category, waiting: $0) }
            .sorted { a, b in
                guard let first = a.group, let second = b.group else { return a.group != nil }
                return (first.sortOrder, first.name) < (second.sortOrder, second.name)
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
    static func notSpending(_ purchase: Transaction, context: ModelContext) -> SortStep {
        var step = SortStep()
        step.note(purchase)
        purchase.kind = .transfer
        purchase.category = nil
        purchase.needsCategoryReview = false
        try? context.save()
        return step
    }

    /// Files the purchases in the groups they're in. `waiting` is everything on the page, to tell which places always go the same way.
    static func approve(_ purchases: [Transaction], waiting: [Transaction], context: ModelContext) -> SortStep {
        var step = SortStep()
        let learned = places(toLearnFrom: purchases, waiting: waiting)
        for purchase in purchases where purchase.modelContext != nil && purchase.category != nil {
            step.note(purchase)
            purchase.needsCategoryReview = false
        }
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
