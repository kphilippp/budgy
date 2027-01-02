import Foundation
import SwiftData
import OSLog

private let engineLog = Logger(subsystem: "com.kevinphilip.budgy", category: "SyncEngine")

/// Two-way sync between this iPhone's SwiftData store (an offline cache) and the Budgy account.
///
/// - Push: edits are read from SwiftData's change history since the last push. Inserts and updates
///   become rows, stamped with when they happened; deletions become tombstones (SwiftData keeps the
///   deleted row's id). The server keeps the newest edit of each row.
/// - Pull: everything that changed on the server since the last version seen. Those writes carry
///   the `author` below, so they're never pushed back. Bank-reported fields always come from the
///   server; anything edited here since the last push is left alone until it's pushed.
/// - The first pull after signing in makes this iPhone match the account exactly.
@MainActor
final class SyncEngine {
    /// The SwiftData author for writes that came from the server.
    static let author = "budgy.sync"
    /// Rows per push request (the server allows 500).
    private static let pageSize = 500
    /// Rows per pull request: small enough to stay well inside the server's CPU budget.
    private static let pullPageSize = 200

    private let api: APIClient
    /// Set when applying a pull removed copies of the same row (from an earlier build's bug).
    private var removedDuplicates = false

    init(api: APIClient) {
        self.api = api
    }

    // MARK: State

    struct State: Codable {
        /// The newest server version this iPhone has.
        var version: Int64 = 0
        /// SwiftData history already pushed (or deliberately skipped).
        var historyToken: DefaultHistoryToken?
        var hasPulledEverything = false
    }

    private static let statePrefix = "syncState."
    private static func stateKey(_ userID: String) -> String { "\(statePrefix)\(ServerConfig.storageKey).\(userID)" }

    static func loadState(userID: String) -> State {
        guard let data = UserDefaults.standard.data(forKey: stateKey(userID)),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return State() }
        return state
    }

    private static func saveState(_ state: State, userID: String) {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: stateKey(userID))
        }
    }

    /// Called right after signing in. Edits made on this iPhone before now aren't pushed (a new
    /// account's earlier data is uploaded separately), and the first pull will make this iPhone
    /// match the account.
    static func startFresh(userID: String, context: ModelContext) {
        try? context.save()
        let history = (try? context.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>())) ?? []
        saveState(State(historyToken: history.map(\.token).max()), userID: userID)
    }

    /// Forgets every account's sync progress on this iPhone (after deleting the account).
    static func forgetAll() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(statePrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: Sync

    /// Pushes this iPhone's edits, pulls the server's changes, categorizes new bank transactions,
    /// and pushes that too. If it stops partway (offline, say), nothing is lost: the next sync
    /// continues from where this one got to.
    func sync(context: ModelContext, userID: String) async throws {
        var state = Self.loadState(userID: userID)
        try await push(context: context, state: &state, userID: userID)

        var replaceAll = !state.hasPulledEverything
        var pulled = try await pull(since: replaceAll ? 0 : state.version)
        var localEdits = editsSinceLastPush(context: context, after: state.historyToken)
        removedDuplicates = false
        var uncategorized = apply(pulled.changes, context: context, replaceAll: replaceAll, protecting: localEdits.ids)
        if removedDuplicates {
            // Links may have pointed at a removed copy; rebuild everything from the account once.
            engineLog.info("Removed duplicate rows; reloading everything from the account")
            replaceAll = true
            pulled = try await pull(since: 0)
            localEdits = editsSinceLastPush(context: context, after: state.historyToken)
            uncategorized = apply(pulled.changes, context: context, replaceAll: true, protecting: localEdits.ids)
        }
        state.version = pulled.next
        state.hasPulledEverything = true
        Self.saveState(state, userID: userID)
        if pulled.changes.count > 0 {
            engineLog.info("Pulled \(pulled.changes.count, privacy: .public) changes")
        }

        if !pulled.changes.transactions.isEmpty {
            // The categorizer needs spending groups to file things under.
            SampleData.ensureDefaultCategories(context: context)
            SyncService.categorize(uncategorized, context: context)
            SyncService.detectRecurring(context: context)
            SyncService.inferPaySchedule(context: context)
            try? context.save()
        }
        try await push(context: context, state: &state, userID: userID)
    }

    /// Sends this iPhone's edits without pulling (right after an edit, or when Budgy goes to the background).
    func pushOnly(context: ModelContext, userID: String) async throws {
        var state = Self.loadState(userID: userID)
        try await push(context: context, state: &state, userID: userID)
    }

    // MARK: Push

    private struct LocalEdits {
        var edited: [PersistentIdentifier: Date] = [:]
        var deleted: [String: [SyncRow.Tombstone]] = [:]
        var newestToken: DefaultHistoryToken?
        /// Sync IDs of rows edited here (filled in by `editsSinceLastPush`).
        var ids: Set<String> = []
    }

    /// Reads this iPhone's own changes from SwiftData's history.
    private func history(context: ModelContext, after token: DefaultHistoryToken?) -> LocalEdits {
        try? context.save()
        var descriptor = HistoryDescriptor<DefaultHistoryTransaction>()
        if let token {
            descriptor.predicate = #Predicate { $0.token > token }
        }
        var edits = LocalEdits()
        var transactions: [DefaultHistoryTransaction] = []
        do {
            transactions = try context.fetchHistory(descriptor)
        } catch {
            // The bookmark no longer matches any saved history. Everything still in history hasn't
            // been pushed (pushed history is pruned), so push all of it; newer edits still win.
            engineLog.error("Change history bookmark unusable (\(String(describing: error), privacy: .public)); reading all history")
            transactions = (try? context.fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>())) ?? []
        }
        edits.newestToken = transactions.map(\.token).max()
        for transaction in transactions {
            let isMine = transaction.author != Self.author
            for change in transaction.changes {
                switch change {
                case .insert(let insert):
                    if isMine { edits.edited[insert.changedPersistentIdentifier] = transaction.timestamp }
                case .update(let update):
                    if isMine { edits.edited[update.changedPersistentIdentifier] = transaction.timestamp }
                case .delete(let delete):
                    edits.edited[delete.changedPersistentIdentifier] = nil
                    if isMine, let (table, id) = Self.tombstone(delete) {
                        edits.deleted[table, default: []].append(.init(id: id, updatedAt: transaction.timestamp.epochMilliseconds))
                    }
                @unknown default:
                    break
                }
            }
        }
        return edits
    }

    private func editsSinceLastPush(context: ModelContext, after token: DefaultHistoryToken?) -> LocalEdits {
        var edits = history(context: context, after: token)
        let outgoing = Outgoing(edits.edited, context: context)
        edits.ids = outgoing.ids.union(edits.deleted.values.flatMap { $0.map(\.id) })
        return edits
    }

    private static func tombstone(_ delete: any HistoryDelete) -> (String, String)? {
        if let row = delete as? DefaultHistoryDelete<Category>, let id = row.tombstone[\.id] as? UUID { return ("categories", id.uuidString) }
        if let row = delete as? DefaultHistoryDelete<Account>, let id = row.tombstone[\.id] as? UUID { return ("accounts", id.uuidString) }
        if let row = delete as? DefaultHistoryDelete<RecurringItem>, let id = row.tombstone[\.id] as? UUID { return ("recurring_items", id.uuidString) }
        if let row = delete as? DefaultHistoryDelete<Goal>, let id = row.tombstone[\.id] as? UUID { return ("goals", id.uuidString) }
        if let row = delete as? DefaultHistoryDelete<PaySchedule>, let id = row.tombstone[\.id] as? UUID { return ("pay_schedules", id.uuidString) }
        if let row = delete as? DefaultHistoryDelete<MerchantRule>, let key = row.tombstone[\.merchantKey] as? String, !key.isEmpty { return ("merchant_rules", key) }
        if let row = delete as? DefaultHistoryDelete<Transaction>, let id = row.tombstone[\.id] as? UUID { return ("transactions", id.uuidString) }
        return nil
    }

    /// Rows for everything edited here that still exists and belongs in the account (not sample
    /// or Demo Bank data).
    private struct Outgoing {
        var categories: [SyncRow.Category] = []
        var accounts: [SyncRow.Account] = []
        var recurringItems: [SyncRow.RecurringItem] = []
        var goals: [SyncRow.Goal] = []
        var paySchedules: [SyncRow.PaySchedule] = []
        var merchantRules: [SyncRow.MerchantRule] = []
        var balanceSnapshots: [SyncRow.BalanceSnapshot] = []
        var transactions: [SyncRow.Transaction] = []

        var ids: Set<String> {
            Set((categories.map(\.id) + accounts.map(\.id) + recurringItems.map(\.id) + goals.map(\.id) + paySchedules.map(\.id)
                + merchantRules.map(\.id) + transactions.map(\.id)).map { $0.lowercased() })
        }

        @MainActor
        init(_ edited: [PersistentIdentifier: Date], context: ModelContext) {
            guard !edited.isEmpty else { return }
            func changed<Model: PersistentModel>(_ type: Model.Type) -> [(Model, Int64)] {
                let entity = String(describing: Model.self) // SwiftData names entities after their class
                guard edited.keys.contains(where: { $0.entityName == entity }) else { return [] }
                let models = (try? context.fetch(FetchDescriptor<Model>())) ?? []
                return models.compactMap { model in edited[model.persistentModelID].map { (model, $0.epochMilliseconds) } }
            }
            categories = changed(Category.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
            accounts = changed(Account.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
            recurringItems = changed(RecurringItem.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
            goals = changed(Goal.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
            paySchedules = changed(PaySchedule.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
            merchantRules = changed(MerchantRule.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
            balanceSnapshots = changed(BalanceSnapshot.self).compactMap { snapshot, time in
                guard snapshot.isSynced, let account = snapshot.account else { return nil }
                return snapshot.syncRow(accountID: account.id, updatedAt: time)
            }
            transactions = changed(Transaction.self).filter { $0.0.isSynced }.map { $0.0.syncRow(updatedAt: $0.1) }
        }
    }

    private func push(context: ModelContext, state: inout State, userID: String) async throws {
        let edits = history(context: context, after: state.historyToken)
        guard let newestToken = edits.newestToken else { return }
        let outgoing = Outgoing(edits.edited, context: context)

        try await Self.send(api, "categories", outgoing.categories)
        let remaps = try await Self.send(api, "accounts", outgoing.accounts)
        if !remaps.isEmpty { adoptServerIDs(remaps, context: context) }
        try await Self.send(api, "recurring_items", outgoing.recurringItems)
        try await Self.send(api, "goals", outgoing.goals)
        try await Self.send(api, "pay_schedules", outgoing.paySchedules)
        try await Self.send(api, "merchant_rules", outgoing.merchantRules)
        try await Self.send(api, "balance_snapshots", outgoing.balanceSnapshots)
        try await Self.send(api, "transactions", outgoing.transactions)
        for (table, tombstones) in edits.deleted {
            try await Self.send(api, table, tombstones)
        }

        let pushed = outgoing.ids.count + edits.deleted.values.reduce(0) { $0 + $1.count }
        if pushed > 0 { engineLog.info("Pushed \(pushed, privacy: .public) changes") }
        state.historyToken = newestToken
        Self.saveState(state, userID: userID)
        // History that's been pushed isn't needed anymore. Keep the newest entry: the saved bookmark
        // points at it, and SwiftData treats a bookmark to deleted history as expired.
        try? context.deleteHistory(HistoryDescriptor<DefaultHistoryTransaction>(predicate: #Predicate { $0.token < newestToken }))
    }

    /// If the server already had one of these accounts (matched by its Plaid ID), use the server's ID here too.
    private func adoptServerIDs(_ remaps: [SyncRow.PushResponse.Remap], context: ModelContext) {
        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        for remap in remaps where remap.table == "accounts" {
            if let account = accounts.first(where: { $0.id.syncID == remap.from.lowercased() }), let id = UUID(uuidString: remap.to) {
                account.id = id
            }
        }
        try? context.save()
    }

    /// Sends rows for one table in requests of up to 500.
    @discardableResult
    static func send<Row: Encodable>(_ api: APIClient, _ table: String, _ rows: [Row]) async throws -> [SyncRow.PushResponse.Remap] {
        var remaps: [SyncRow.PushResponse.Remap] = []
        var start = 0
        while start < rows.count {
            let chunk = Array(rows[start..<min(start + pageSize, rows.count)])
            let response: SyncRow.PushResponse = try await api.post("/sync/push", body: PushBody(changes: [table: chunk]))
            remaps += response.remapped
            start += pageSize
        }
        return remaps
    }

    // MARK: Pull

    private func pull(since: Int64) async throws -> (changes: SyncRow.Changes, next: Int64) {
        var changes = SyncRow.Changes()
        var cursor = since
        while true {
            let page: SyncRow.PullResponse = try await api.get(
                "/sync/changes",
                query: [URLQueryItem(name: "since", value: String(cursor)), URLQueryItem(name: "limit", value: String(Self.pullPageSize))]
            )
            changes.append(page.changes)
            cursor = page.next
            if !page.hasMore { return (changes, cursor) }
        }
    }

    /// Writes pulled rows into SwiftData. Returns bank transactions that still need categorizing,
    /// with Plaid's primary category for the categorizer.
    private func apply(_ changes: SyncRow.Changes, context: ModelContext, replaceAll: Bool, protecting protected: Set<String>) -> [(Transaction, String)] {
        try? context.save() // anything edited here is saved under this iPhone's name first
        context.author = Self.author
        defer { context.author = nil }

        // Budgy's IDs are compared in lowercase (the server stores them that way). An earlier build
        // compared them case-sensitively and could insert the same row twice; keep one of each.
        func index<Model: PersistentModel>(_ type: Model.Type, by key: (Model) -> String) -> [String: Model] {
            var byID: [String: Model] = [:]
            for model in (try? context.fetch(FetchDescriptor<Model>())) ?? [] {
                let id = key(model)
                if byID[id] == nil {
                    byID[id] = model
                } else {
                    context.delete(model)
                    removedDuplicates = true
                }
            }
            return byID
        }
        var categories = index(Category.self) { $0.id.syncID }
        var accounts = index(Account.self) { $0.id.syncID }
        var recurring = index(RecurringItem.self) { $0.id.syncID }
        var goals = index(Goal.self) { $0.id.syncID }
        var schedules = index(PaySchedule.self) { $0.id.syncID }
        var rules = index(MerchantRule.self) { $0.merchantKey }
        var transactions = index(Transaction.self) { $0.id.syncID }
        var items = index(PlaidItem.self) { $0.itemID }
        let protected = Set(protected.map { $0.lowercased() })
        let ms = { (value: Int64?) in value.map(Date.init(epochMilliseconds:)) }
        func remove(_ model: (any PersistentModel)?) { if let model { context.delete(model) } }

        for row in changes.categories {
            if row.deletedAt != nil { remove(categories.removeValue(forKey: row.id.lowercased())); continue }
            guard let uuid = UUID(uuidString: row.id) else { continue }
            if categories[row.id.lowercased()] != nil && protected.contains(row.id.lowercased()) { continue }
            let category = categories[row.id.lowercased()] ?? {
                let new = Category(name: row.name, systemImage: row.systemImage, colorName: row.colorName, monthlyBudget: row.monthlyBudget)
                new.id = uuid
                context.insert(new)
                return new
            }()
            category.name = row.name
            category.systemImage = row.systemImage
            category.colorName = row.colorName
            category.monthlyBudget = row.monthlyBudget
            category.sortOrder = row.sortOrder
            category.systemRole = row.systemRole
            categories[row.id.lowercased()] = category
        }

        for row in changes.accounts {
            if row.deletedAt != nil { remove(accounts.removeValue(forKey: row.id.lowercased())); continue }
            guard let uuid = UUID(uuidString: row.id) else { continue }
            let existing = accounts[row.id.lowercased()]
            let account = existing ?? {
                let new = Account(name: row.name, institution: row.institution, kind: AccountKind(rawValue: row.kindRaw) ?? .other, balance: row.balance, mask: row.mask)
                new.id = uuid
                context.insert(new)
                return new
            }()
            // What the bank reports.
            account.institution = row.institution
            account.mask = row.mask
            account.plaidAccountID = row.plaidAccountId ?? ""
            account.plaidItemID = row.plaidItemId ?? ""
            if row.plaidAccountId != nil {
                account.balance = row.balance
                account.lastUpdated = ms(row.lastUpdated) ?? account.lastUpdated
            }
            // What the person set.
            if existing == nil || !protected.contains(row.id.lowercased()) {
                account.name = row.name
                account.kindRaw = row.kindRaw
                account.sortOrder = row.sortOrder
                account.isHidden = row.isHidden
                account.creditLimit = row.creditLimit
                account.paymentDueDay = row.paymentDueDay
                account.statementClosingDay = row.statementClosingDay
                account.statementBalance = row.statementBalance
                if let shortName = row.shortName { account.shortName = shortName }
                if let cardKey = row.cardKey { account.cardKey = cardKey }
                if row.plaidAccountId == nil {
                    account.balance = row.balance
                    account.lastUpdated = ms(row.lastUpdated) ?? account.lastUpdated
                }
            }
            accounts[row.id.lowercased()] = account
        }

        for row in changes.recurringItems {
            if row.deletedAt != nil { remove(recurring.removeValue(forKey: row.id.lowercased())); continue }
            guard let uuid = UUID(uuidString: row.id) else { continue }
            if recurring[row.id.lowercased()] != nil && protected.contains(row.id.lowercased()) { continue }
            let item = recurring[row.id.lowercased()] ?? {
                let new = RecurringItem(name: row.name, amount: row.amount, frequency: Frequency(rawValue: row.frequencyRaw) ?? .monthly,
                                        kind: RecurringKind(rawValue: row.kindRaw) ?? .subscription, nextDueDate: Date(epochMilliseconds: row.nextDueDate))
                new.id = uuid
                context.insert(new)
                return new
            }()
            item.name = row.name
            item.amount = row.amount
            item.previousAmount = row.previousAmount
            item.frequencyRaw = row.frequencyRaw
            item.kindRaw = row.kindRaw
            item.nextDueDate = Date(epochMilliseconds: row.nextDueDate)
            item.isActive = row.isActive
            item.needsReview = row.needsReview
            item.systemImage = row.systemImage
            item.matchText = row.matchText
            item.remindDaysBefore = row.remindDaysBefore
            item.lastChargedDate = ms(row.lastChargedDate)
            item.cancelledAt = ms(row.cancelledAt)
            item.destinationAccountID = row.destinationAccountId.flatMap(UUID.init(uuidString:))
            item.category = row.categoryId.flatMap { categories[$0.lowercased()] }
            recurring[row.id.lowercased()] = item
        }

        for row in changes.goals {
            if row.deletedAt != nil { remove(goals.removeValue(forKey: row.id.lowercased())); continue }
            guard let uuid = UUID(uuidString: row.id) else { continue }
            if goals[row.id.lowercased()] != nil && protected.contains(row.id.lowercased()) { continue }
            let goal = goals[row.id.lowercased()] ?? {
                let new = Goal(name: row.name, systemImage: row.systemImage, colorName: row.colorName, targetAmount: row.targetAmount)
                new.id = uuid
                context.insert(new)
                return new
            }()
            goal.name = row.name
            goal.systemImage = row.systemImage
            goal.colorName = row.colorName
            goal.targetAmount = row.targetAmount
            goal.savedAmount = row.savedAmount
            goal.deadline = ms(row.deadline)
            goal.contributionPerPaycheck = row.contributionPerPaycheck
            goal.lastFundedPeriodStart = ms(row.lastFundedPeriodStart)
            goal.createdAt = Date(epochMilliseconds: row.createdAt)
            goal.isArchived = row.isArchived
            goal.sortOrder = row.sortOrder
            goals[row.id.lowercased()] = goal
        }

        for row in changes.paySchedules {
            if row.deletedAt != nil { remove(schedules.removeValue(forKey: row.id.lowercased())); continue }
            guard let uuid = UUID(uuidString: row.id) else { continue }
            if schedules[row.id.lowercased()] != nil && protected.contains(row.id.lowercased()) { continue }
            let schedule = schedules[row.id.lowercased()] ?? {
                let new = PaySchedule(employerName: row.employerName, frequency: Frequency(rawValue: row.frequencyRaw) ?? .biweekly,
                                      anchorPayDate: Date(epochMilliseconds: row.anchorPayDate), estimatedAmount: row.estimatedAmount)
                new.id = uuid
                context.insert(new)
                return new
            }()
            schedule.employerName = row.employerName
            schedule.frequencyRaw = row.frequencyRaw
            schedule.anchorPayDate = Date(epochMilliseconds: row.anchorPayDate)
            schedule.estimatedAmount = row.estimatedAmount
            schedule.baseAmountOverride = row.baseAmountOverride
            schedule.matchText = row.matchText
            schedule.budgetCycleDay = row.budgetCycleDay
            schedule.monthlyIncomeOverride = row.monthlyIncomeOverride
            schedule.checkingBuffer = row.checkingBuffer
            schedule.savingsRate = row.savingsRate
            schedule.lastSavingsTransferPaycheckID = row.lastSavingsTransferPaycheckId.flatMap(UUID.init(uuidString:))
            schedules[row.id.lowercased()] = schedule
        }

        for row in changes.merchantRules {
            if row.deletedAt != nil { remove(rules.removeValue(forKey: row.id)); continue }
            if rules[row.id] != nil && protected.contains(row.id.lowercased()) { continue }
            let kind = TransactionKind(rawValue: row.kindRaw) ?? .expense
            let rule = rules[row.id] ?? {
                let new = MerchantRule(merchantKey: row.id, categoryID: nil, kind: kind)
                context.insert(new)
                return new
            }()
            rule.categoryID = row.categoryId.flatMap(UUID.init(uuidString:))
            rule.kindRaw = row.kindRaw
            rules[row.id] = rule
        }

        for row in changes.balanceSnapshots {
            guard let account = accounts[row.accountId.lowercased()], let day = SyncDay.date(from: row.date) else { continue }
            let existing = account.snapshots?.first { Calendar.current.isDate($0.date, inSameDayAs: day) }
            if row.deletedAt != nil { remove(existing); continue }
            if let existing {
                existing.balance = row.balance
            } else {
                let snapshot = BalanceSnapshot(date: day, balance: row.balance)
                context.insert(snapshot)
                snapshot.account = account
            }
        }

        var uncategorized: [(Transaction, String)] = []
        for row in changes.transactions {
            if row.deletedAt != nil { remove(transactions.removeValue(forKey: row.id.lowercased())); continue }
            guard let uuid = UUID(uuidString: row.id) else { continue }
            let date = SyncDay.date(from: row.date) ?? .now
            let existing = transactions[row.id.lowercased()]
            let transaction = existing ?? {
                let new = Transaction(name: row.name, merchant: row.merchant, amount: row.amount, date: date,
                                      kind: row.kindRaw.flatMap(TransactionKind.init(rawValue:)) ?? .expense)
                new.id = uuid
                context.insert(new)
                return new
            }()
            // What the bank reports.
            transaction.name = row.name
            transaction.merchant = row.merchant
            transaction.amount = row.amount
            transaction.date = date
            transaction.isPending = row.isPending
            transaction.plaidTransactionID = row.plaidTransactionId ?? ""
            transaction.plaidCategory = row.plaidCategory
            transaction.account = row.accountId.flatMap { accounts[$0.lowercased()] }
            // What the person (or Budgy's categorizer on their iPhone) decided.
            if existing == nil || !protected.contains(row.id.lowercased()) {
                transaction.notes = row.notes
                transaction.extraPayHandled = row.extraPayHandled
                transaction.needsCategoryReview = row.needsCategoryReview
                transaction.category = row.categoryId.flatMap { categories[$0.lowercased()] }
                transaction.recurringItem = row.recurringItemId.flatMap { recurring[$0.lowercased()] }
                if let kind = row.kindRaw {
                    transaction.kindRaw = kind
                } else {
                    uncategorized.append((transaction, row.plaidCategoryPrimary))
                }
            }
            transactions[row.id.lowercased()] = transaction
        }

        for row in changes.plaidItems {
            if row.deletedAt != nil { remove(items.removeValue(forKey: row.id)); continue }
            let item = items[row.id] ?? {
                let new = PlaidItem(itemID: row.id, institutionName: row.institutionName, isInvestments: row.isInvestments)
                context.insert(new)
                return new
            }()
            item.institutionName = row.institutionName
            item.isInvestments = row.isInvestments
            item.status = row.status
            item.lastError = row.lastError
            item.lastSynced = ms(row.lastSyncedAt)
            item.consentExpiresAt = ms(row.consentExpiresAt)
            item.cardDetails = row.cardDetails ?? ""
            items[row.id] = item
        }

        if replaceAll {
            // This iPhone now matches the account: remove anything the account doesn't have
            // (except sample data and the Demo Bank, which only ever live here).
            func live(_ rows: [some SyncRowIdentifiable]) -> Set<String> { Set(rows.filter { $0.deletedAt == nil }.map { $0.id.lowercased() }) }
            let keep = (categories: live(changes.categories), accounts: live(changes.accounts), recurring: live(changes.recurringItems),
                        goals: live(changes.goals), schedules: live(changes.paySchedules), rules: live(changes.merchantRules),
                        transactions: live(changes.transactions), items: Set(changes.plaidItems.filter { $0.deletedAt == nil }.map(\.id)))
            transactions.filter { !keep.transactions.contains($0.key) && $0.value.isSynced }.forEach { context.delete($0.value) }
            recurring.filter { !keep.recurring.contains($0.key) && $0.value.isSynced }.forEach { context.delete($0.value) }
            accounts.filter { !keep.accounts.contains($0.key) && $0.value.isSynced }.forEach { context.delete($0.value) }
            categories.filter { !keep.categories.contains($0.key) && $0.value.isSynced }.forEach { context.delete($0.value) }
            goals.filter { !keep.goals.contains($0.key) && $0.value.isSynced }.forEach { context.delete($0.value) }
            schedules.filter { !keep.schedules.contains($0.key) && $0.value.isSynced }.forEach { context.delete($0.value) }
            rules.filter { !keep.rules.contains($0.key) }.forEach { context.delete($0.value) }
            items.filter { !keep.items.contains($0.key) && !$0.key.hasPrefix("demo-") }.forEach { context.delete($0.value) }
        }

        try? context.save()
        return uncategorized
    }
}

/// Rows that have a sync ID and a tombstone time.
protocol SyncRowIdentifiable {
    var id: String { get }
    var deletedAt: Int64? { get }
}

extension SyncRow.Category: SyncRowIdentifiable {}
extension SyncRow.Account: SyncRowIdentifiable {}
extension SyncRow.RecurringItem: SyncRowIdentifiable {}
extension SyncRow.Goal: SyncRowIdentifiable {}
extension SyncRow.PaySchedule: SyncRowIdentifiable {}
extension SyncRow.MerchantRule: SyncRowIdentifiable {}
extension SyncRow.Transaction: SyncRowIdentifiable {}
