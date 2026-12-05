import Foundation
import SwiftData
import OSLog

private let recoveryLog = Logger(subsystem: "com.kevinphilip.budgy", category: "Recovery")

/// When Budgy gained an App Group (for widgets), SwiftData began keeping its database in the
/// group's folder and started there empty; the earlier database stayed, unused, in the app's own
/// folder. On iPhones that ran Budgy before that, this copies what the person had set up there
/// into the current data, once, after their account has synced: pay schedule, spending groups and
/// budgets, card settings, goals, merchant rules, and how they sorted transactions. It only fills
/// in; it never overwrites a choice made since.
@MainActor
enum OldStoreRecovery {
    private static let doneKey = "recoveredPreAppGroupStore"
    private static var oldStoreURL: URL { URL.applicationSupportDirectory.appending(path: "default.store") }

    /// True on an iPhone that still has the earlier database and hasn't recovered from it yet.
    static func isNeeded(liveStore: URL?) -> Bool {
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return false }
        // Never treat the live database as the old one.
        guard liveStore?.standardizedFileURL != oldStoreURL.standardizedFileURL else { return false }
        return FileManager.default.fileExists(atPath: oldStoreURL.path(percentEncoded: false))
    }

    /// Copies the earlier setup into `context`. Returns how many transactions got their sorting back.
    @discardableResult
    static func run(into context: ModelContext) -> Int {
        defer { UserDefaults.standard.set(true, forKey: doneKey) }
        let old: ModelContext
        do {
            let container = try ModelContainer(
                for: Schema(BudgySchema.models),
                configurations: ModelConfiguration("PreAppGroup", url: oldStoreURL)
            )
            old = ModelContext(container)
        } catch {
            recoveryLog.error("Couldn't open the earlier database: \(String(describing: error), privacy: .public)")
            return 0
        }
        func all<Model: PersistentModel>(_ context: ModelContext, _ type: Model.Type) -> [Model] {
            (try? context.fetch(FetchDescriptor<Model>())) ?? []
        }

        // Pay schedule: the earlier one holds the real settings (the current one came from onboarding).
        if let earlier = all(old, PaySchedule.self).first(where: { !$0.isSample }) {
            let schedule = all(context, PaySchedule.self).first { !$0.isSample } ?? {
                let new = PaySchedule(employerName: earlier.employerName, frequency: earlier.frequency, anchorPayDate: earlier.anchorPayDate, estimatedAmount: earlier.estimatedAmount)
                context.insert(new)
                return new
            }()
            schedule.employerName = earlier.employerName
            schedule.frequencyRaw = earlier.frequencyRaw
            schedule.anchorPayDate = earlier.anchorPayDate
            schedule.estimatedAmount = earlier.estimatedAmount
            schedule.baseAmountOverride = earlier.baseAmountOverride
            schedule.matchText = earlier.matchText
            schedule.budgetCycleDay = earlier.budgetCycleDay
            schedule.monthlyIncomeOverride = earlier.monthlyIncomeOverride
            schedule.checkingBuffer = earlier.checkingBuffer
            schedule.savingsRate = earlier.savingsRate
        }

        // Spending groups: match by role, then name; keep the earlier budget, icon, and color.
        let current = all(context, Category.self).filter { !$0.isSample }
        var categoryFor: [UUID: Category] = [:]
        for earlier in all(old, Category.self) where !earlier.isSample {
            let match = current.first { !earlier.systemRole.isEmpty && $0.systemRole == earlier.systemRole }
                ?? current.first { $0.name.caseInsensitiveCompare(earlier.name) == .orderedSame }
            let category = match ?? {
                let new = Category(name: earlier.name, systemImage: earlier.systemImage, colorName: earlier.colorName, monthlyBudget: earlier.monthlyBudget, sortOrder: earlier.sortOrder)
                new.systemRole = earlier.systemRole
                context.insert(new)
                return new
            }()
            category.name = earlier.name
            category.systemImage = earlier.systemImage
            category.colorName = earlier.colorName
            category.monthlyBudget = earlier.monthlyBudget
            categoryFor[earlier.id] = category
        }

        // Card settings, matched by bank and last four digits.
        let accounts = all(context, Account.self)
        for earlier in all(old, Account.self) where !earlier.isSample && !earlier.mask.isEmpty {
            guard let account = accounts.first(where: { $0.institution == earlier.institution && $0.mask == earlier.mask }) else { continue }
            if earlier.paymentDueDay > 0 && account.paymentDueDay == 0 { account.paymentDueDay = earlier.paymentDueDay }
            if earlier.statementClosingDay > 0 && account.statementClosingDay == 0 { account.statementClosingDay = earlier.statementClosingDay }
            if earlier.creditLimit > 0 && account.creditLimit == 0 { account.creditLimit = earlier.creditLimit }
            if earlier.isHidden { account.isHidden = true }
        }

        // Goals and merchant rules that aren't here yet.
        let goals = all(context, Goal.self)
        for earlier in all(old, Goal.self) where !earlier.isSample && !goals.contains(where: { $0.name == earlier.name }) {
            let goal = Goal(name: earlier.name, systemImage: earlier.systemImage, colorName: earlier.colorName, targetAmount: earlier.targetAmount,
                            savedAmount: earlier.savedAmount, deadline: earlier.deadline, contributionPerPaycheck: earlier.contributionPerPaycheck)
            goal.createdAt = earlier.createdAt
            goal.isArchived = earlier.isArchived
            context.insert(goal)
        }
        let rules = Set(all(context, MerchantRule.self).map(\.merchantKey))
        for earlier in all(old, MerchantRule.self) where !earlier.merchantKey.isEmpty && !rules.contains(earlier.merchantKey) {
            let categoryID = earlier.categoryID.flatMap { id in categoryFor[id]?.id }
            context.insert(MerchantRule(merchantKey: earlier.merchantKey, categoryID: categoryID, kind: TransactionKind(rawValue: earlier.kindRaw) ?? .expense))
        }

        // Sorting: give transactions still waiting in the Sort tab the group they were sorted into
        // before, matched by day, amount, and merchant.
        struct Match: Hashable {
            let day: String
            let cents: Int
            let merchant: String
        }
        func match(_ transaction: Transaction) -> Match {
            Match(day: SyncDay.string(from: transaction.date), cents: Int((transaction.amount * 100).rounded()), merchant: transaction.displayName.merchantKey)
        }
        var waiting = Dictionary(grouping: all(context, Transaction.self).filter { $0.needsCategoryReview && $0.isSynced }, by: match)
        var restored = 0
        for earlier in all(old, Transaction.self) where !earlier.needsCategoryReview && !earlier.isSample && !earlier.plaidTransactionID.hasPrefix("demo-") {
            let key = match(earlier)
            guard var candidates = waiting[key], !candidates.isEmpty else { continue }
            let target = earlier.category.flatMap { categoryFor[$0.id] }
            // An expense needs a group; other kinds (transfers, income) are sorted by kind alone.
            guard target != nil || earlier.kind != .expense else { continue }
            let transaction = candidates.removeFirst()
            waiting[key] = candidates
            transaction.kind = earlier.kind
            transaction.category = target
            transaction.needsCategoryReview = false
            if transaction.notes.isEmpty { transaction.notes = earlier.notes }
            restored += 1
        }

        try? context.save()
        recoveryLog.info("Recovered earlier setup; restored sorting for \(restored, privacy: .public) transactions")
        return restored
    }
}
