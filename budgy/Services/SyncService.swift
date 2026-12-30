import Foundation
import SwiftData
import Observation
import OSLog

private let syncLog = Logger(subsystem: "com.kevinphilip.budgy", category: "Sync")

/// Keeps bank data current. Real banks sync through Budgy's server (which talks to Plaid); the
/// Demo Bank runs on this iPhone. Either way, new transactions are categorized, matched to
/// recurring charges, and checked for new subscriptions here.
@Observable
final class SyncService {
    var isSyncing = false
    var lastError: String?
    var lastSynced: Date? = UserDefaults.standard.object(forKey: SettingsKeys.lastSync) as? Date
    /// Budgy's server; set by the app at launch.
    @ObservationIgnored var api: APIClient?
    /// The signed-in account's ID (nil when signed out or using the local demo profile).
    @ObservationIgnored var currentUserID: (() -> String?)?
    @ObservationIgnored private var engine: SyncEngine?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var pushAfterSync = false
    @ObservationIgnored private var saveObserver: NSObjectProtocol?

    // MARK: Sending edits promptly

    /// Sends edits a couple of seconds after they're saved, so an edit reaches the account even if
    /// the app is deleted or the phone is lost right after.
    func watchForEdits(in context: ModelContext) {
        guard saveObserver == nil else { return }
        saveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                // Saves that came from the server are already there.
                guard (note.object as? ModelContext)?.author != SyncEngine.author else { return }
                self?.schedulePush(context: context)
            }
        }
    }

    private func schedulePush(context: ModelContext) {
        if isSyncing {
            pushAfterSync = true
            return
        }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.pushNow(context: context)
        }
    }

    /// Sends this iPhone's edits now, without pulling.
    func pushNow(context: ModelContext) async {
        guard !isSyncing, let api, api.isSignedIn, let userID = currentUserID?(), !AccountSetup.isUploadPending else { return }
        let engine = engine ?? SyncEngine(api: api)
        self.engine = engine
        do {
            try await engine.pushOnly(context: context, userID: userID)
        } catch {
            // Offline or similar: the edit stays in history and goes with the next sync.
            syncLog.info("Push deferred: \(String(describing: error), privacy: .public)")
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter
    }()

    // MARK: Linking

    /// Records a newly linked bank login, then syncs it.
    func registerLinkedItems(_ items: [BankFeed.LinkedItem], context: ModelContext) async {
        let existing = (try? context.fetch(FetchDescriptor<PlaidItem>())) ?? []
        for item in items where !existing.contains(where: { $0.itemID == item.item_id }) {
            context.insert(PlaidItem(itemID: item.item_id, institutionName: item.institution_name, isInvestments: item.is_investments))
        }
        try? context.save()
        await sync(context: context)
    }

    /// Records banks the server says are now connected to this account.
    func registerServerItems(_ items: [APIClient.LinkedItem], context: ModelContext) async {
        await registerLinkedItems(
            items.map { BankFeed.LinkedItem(item_id: $0.id, institution_name: $0.institutionName, is_investments: $0.isInvestments) },
            context: context
        )
    }

    /// Connects a bank with Plaid Hosted Link. `authenticate` shows Plaid's page in a secure browser
    /// sheet and returns when Plaid sends the user back to budgy:// (or the sheet is closed).
    /// Returns the names of the banks connected, or nil if nothing was connected.
    func connectBank(
        investments: Bool,
        reconnecting itemID: String? = nil,
        cardDetails: Bool = false,
        context: ModelContext,
        authenticate: (URL) async throws -> Void
    ) async throws -> [String]? {
        guard let api else { throw APIError.signedOut }
        let session = try await api.createLink(investments: investments, itemID: itemID, cardDetails: cardDetails)
        guard let url = URL(string: session.hostedLinkUrl) else { throw APIError.unexpectedResponse }
        // Closing the sheet early doesn't mean nothing happened, so ask the server either way.
        try? await authenticate(url)
        let result = try await api.completeLink(session.linkToken)
        if result.reconnected {
            items(context).first { $0.itemID == itemID }?.lastError = ""
            try? context.save()
            await sync(context: context)
            return items(context).filter { $0.itemID == itemID }.map(\.institutionName)
        }
        guard !result.items.isEmpty else { return nil }
        await registerServerItems(result.items, context: context)
        return result.items.map(\.institutionName)
    }

    private func items(_ context: ModelContext) -> [PlaidItem] {
        (try? context.fetch(FetchDescriptor<PlaidItem>())) ?? []
    }

    /// The bank feed that runs on this iPhone: only the Demo Bank. Real banks sync on the server.
    static var dataSource: BankDataSource? {
        DemoBankService.isEnabled ? DemoBankService() : nil
    }

    // MARK: Demo Bank

    /// Connects the fake Demo Bank so the full sync pipeline can be tested without Plaid.
    /// Sample data is removed first so balances aren't counted twice.
    func connectDemoBank(context: ModelContext) async {
        SampleData.removeSampleData(context: context)
        UserDefaults.standard.set(true, forKey: SettingsKeys.demoBankEnabled)
        await registerLinkedItems(DemoBankService.linkedItems, context: context)
    }

    /// Removes everything the Demo Bank created.
    func disconnectDemoBank(context: ModelContext) {
        UserDefaults.standard.set(false, forKey: SettingsKeys.demoBankEnabled)
        let demoItemIDs = Set(DemoBankService.linkedItems.map(\.item_id))
        demoItemIDs.forEach { DemoBankService.setCursor("", for: $0) }

        let transactions = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        let demoTransactions = transactions.filter { $0.plaidTransactionID.hasPrefix("demo-") }
        // Recurring items found from demo history go too.
        let recurringIDs = Set(demoTransactions.compactMap { $0.recurringItem?.id })
        let recurring = (try? context.fetch(FetchDescriptor<RecurringItem>())) ?? []
        recurring.filter { recurringIDs.contains($0.id) }.forEach(context.delete)
        demoTransactions.forEach(context.delete)

        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        accounts.filter { demoItemIDs.contains($0.plaidItemID) }.forEach(context.delete)
        let items = (try? context.fetch(FetchDescriptor<PlaidItem>())) ?? []
        items.filter { demoItemIDs.contains($0.itemID) }.forEach(context.delete)

        // Drop a pay schedule that was inferred from demo paychecks.
        let schedules = (try? context.fetch(FetchDescriptor<PaySchedule>())) ?? []
        schedules.filter { $0.matchText.contains("acme") && !$0.isSample }.forEach(context.delete)

        try? context.save()
        Self.performHousekeeping(context: context)
    }

    func disconnect(_ item: PlaidItem, context: ModelContext) async {
        if item.itemID.hasPrefix("demo-") {
            disconnectDemoBank(context: context)
            return
        }
        guard let api else { return }
        do {
            try await api.removeItem(item.itemID)
            // Keep history but detach the accounts so they become manual.
            let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
            for account in accounts where account.plaidItemID == item.itemID {
                account.plaidItemID = ""
                account.plaidAccountID = ""
            }
            context.delete(item)
            try? context.save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Sync

    /// Brings everything up to date: the Demo Bank (if connected) on this iPhone, then the account
    /// with Budgy's server. Runs on launch, when Budgy comes back, and on pull-to-refresh.
    func sync(context: ModelContext) async {
        guard !isSyncing else { return }
        isSyncing = true
        lastError = nil
        defer {
            isSyncing = false
            Self.performHousekeeping(context: context)
            if pushAfterSync {
                pushAfterSync = false
                schedulePush(context: context)
            }
        }
        if let demo = Self.dataSource {
            do {
                try await syncDemoBank(demo, context: context)
            } catch {
                syncLog.error("Demo Bank sync failed: \(String(describing: error), privacy: .public)")
                lastError = error.localizedDescription
            }
        }
        await syncWithServer(context: context)
    }

    private func syncWithServer(context: ModelContext) async {
        guard let api, api.isSignedIn, let userID = currentUserID?(), !AccountSetup.isUploadPending else { return }
        let engine = engine ?? SyncEngine(api: api)
        self.engine = engine
        do {
            // Ask the server to fetch from the banks, then bring the account onto this iPhone. A
            // first import arrives in parts, so keep going while the server says more is coming.
            var more = try await refreshBanks(api)
            try await engine.sync(context: context, userID: userID)
            var rounds = 0
            while more && rounds < 5 {
                rounds += 1
                more = try await refreshBanks(api)
                try await engine.sync(context: context, userID: userID)
            }
            // Once, on iPhones that ran Budgy before its App Group: bring back the earlier setup.
            if OldStoreRecovery.isNeeded(liveStore: context.container.configurations.first?.url) {
                OldStoreRecovery.run(into: context)
                try await engine.sync(context: context, userID: userID)
            }
            lastSynced = .now
            UserDefaults.standard.set(Date.now, forKey: SettingsKeys.lastSync)
        } catch APIError.offline {
            // Nothing's lost; the next sync picks up from here.
        } catch APIError.signedOut {
            // The sign-in screen takes over.
        } catch {
            syncLog.error("Sync failed: \(String(describing: error), privacy: .public)")
            lastError = error.localizedDescription
        }
    }

    /// Asks the server to fetch from the banks; true while a first import has more to come. A bank
    /// problem never stops the rest of the account from syncing; only being offline or signed out does.
    private func refreshBanks(_ api: APIClient) async throws -> Bool {
        do {
            return try await api.refreshBanks()
        } catch APIError.offline {
            throw APIError.offline
        } catch APIError.signedOut {
            throw APIError.signedOut
        } catch {
            syncLog.error("Bank refresh failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    private func syncDemoBank(_ service: BankDataSource, context: ModelContext) async throws {
        try await syncAccounts(service: service, context: context)
        try await syncTransactions(service: service, context: context)
        Self.detectRecurring(context: context)
        Self.inferPaySchedule(context: context)
        try? context.save()
        lastSynced = .now
        UserDefaults.standard.set(Date.now, forKey: SettingsKeys.lastSync)
    }

    private func syncAccounts(service: BankDataSource, context: ModelContext) async throws {
        let (remote, errors) = try await service.accounts()
        var accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []

        for remoteAccount in remote {
            let account: Account
            if let match = accounts.first(where: { $0.plaidAccountID == remoteAccount.account_id }) {
                account = match
            } else {
                account = Account(name: remoteAccount.name, institution: remoteAccount.institution_name, kind: Self.kind(for: remoteAccount), balance: 0, mask: remoteAccount.mask ?? "")
                account.plaidAccountID = remoteAccount.account_id
                account.plaidItemID = remoteAccount.item_id
                account.sortOrder = accounts.count
                context.insert(account)
                accounts.append(account)
            }
            account.balance = remoteAccount.current ?? remoteAccount.available ?? account.balance
            if let limit = remoteAccount.limit { account.creditLimit = limit }
            account.lastUpdated = .now
            account.recordSnapshot(in: context)
        }

        let items = (try? context.fetch(FetchDescriptor<PlaidItem>())) ?? []
        for item in items {
            item.lastError = errors.first { $0.item_id == item.itemID }?.error ?? ""
        }
    }

    private func syncTransactions(service: BankDataSource, context: ModelContext) async throws {
        let items = ((try? context.fetch(FetchDescriptor<PlaidItem>())) ?? []).filter { !$0.isInvestments }
        guard !items.isEmpty else { return }
        let cursors = Dictionary(uniqueKeysWithValues: items.map { ($0.itemID, DemoBankService.cursor(for: $0.itemID)) })
        let results = try await service.syncTransactions(cursors: cursors)

        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let rules = (try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []
        let schedule = (try? context.fetch(FetchDescriptor<PaySchedule>()))?.first
        let recurring = (try? context.fetch(FetchDescriptor<RecurringItem>())) ?? []
        let existing = ((try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.plaidTransactionID != "" }))) ?? [])
        var byPlaidID = Dictionary(existing.map { ($0.plaidTransactionID, $0) }, uniquingKeysWith: { first, _ in first })

        let categorizer = Categorizer(categories: categories, rules: rules, schedule: schedule)
        let detector = RecurringDetector()

        for result in results {
            if let error = result.error {
                items.first { $0.itemID == result.item_id }?.lastError = error
                continue
            }
            for remote in result.added + result.modified {
                let account = accounts.first { $0.plaidAccountID == remote.account_id }
                let date = Self.dateFormatter.date(from: remote.date) ?? .now
                if let transaction = byPlaidID[remote.transaction_id] {
                    transaction.amount = remote.amount
                    transaction.date = date
                    transaction.isPending = remote.pending
                    continue
                }
                let categorized = categorizer.categorize(
                    name: remote.name, merchant: remote.merchant_name ?? "", amount: remote.amount,
                    plaidPrimary: remote.category_primary, plaidDetailed: remote.category_detailed,
                    accountKind: account?.kind ?? .checking
                )
                let transaction = Transaction(name: remote.name, merchant: remote.merchant_name ?? "", amount: remote.amount, date: date, kind: categorized.kind)
                transaction.plaidTransactionID = remote.transaction_id
                transaction.plaidCategory = remote.category_detailed
                transaction.isPending = remote.pending
                context.insert(transaction)
                transaction.account = account
                transaction.category = categorized.category
                transaction.needsCategoryReview = transaction.kind == .expense && !categorized.isConfident
                if !remote.pending, transaction.kind == .expense || transaction.kind == .contribution || transaction.kind == .transfer,
                   let item = detector.item(for: transaction, in: recurring) {
                    detector.apply(transaction, to: item, categories: categories)
                }
                byPlaidID[remote.transaction_id] = transaction
            }
            for removedID in result.removed {
                if let transaction = byPlaidID.removeValue(forKey: removedID) {
                    context.delete(transaction)
                }
            }
            if let item = items.first(where: { $0.itemID == result.item_id }) {
                DemoBankService.setCursor(result.next_cursor, for: item.itemID)
                item.lastSynced = .now
                item.lastError = ""
            }
        }
    }

    /// Categorizes bank transactions the server sent (new ones arrive uncategorized), and matches
    /// them to bills and subscriptions, just like the Demo Bank pipeline does for its own.
    static func categorize(_ transactions: [(Transaction, String)], context: ModelContext) {
        guard !transactions.isEmpty else { return }
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let rules = (try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []
        let schedule = (try? context.fetch(FetchDescriptor<PaySchedule>()))?.first
        let recurring = (try? context.fetch(FetchDescriptor<RecurringItem>())) ?? []
        let categorizer = Categorizer(categories: categories, rules: rules, schedule: schedule)
        let detector = RecurringDetector()
        for (transaction, plaidPrimary) in transactions {
            let result = categorizer.categorize(
                name: transaction.name, merchant: transaction.merchant, amount: transaction.amount,
                plaidPrimary: plaidPrimary, plaidDetailed: transaction.plaidCategory,
                accountKind: transaction.account?.kind ?? .checking
            )
            transaction.kind = result.kind
            transaction.category = result.category
            transaction.needsCategoryReview = transaction.kind == .expense && !result.isConfident
            if !transaction.isPending, transaction.kind == .expense || transaction.kind == .contribution || transaction.kind == .transfer,
               let item = detector.item(for: transaction, in: recurring) {
                detector.apply(transaction, to: item, categories: categories)
            }
        }
    }

    /// Adds newly found subscriptions and bills for you to review.
    static func detectRecurring(context: ModelContext) {
        let transactions = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        let recurring = (try? context.fetch(FetchDescriptor<RecurringItem>())) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let detector = RecurringDetector()
        for candidate in detector.detect(in: transactions, existing: recurring) {
            let item = RecurringItem(
                name: candidate.name, amount: candidate.amount, frequency: candidate.frequency, kind: candidate.kind,
                nextDueDate: candidate.frequency.advance(candidate.lastDate), matchText: candidate.merchantKey
            )
            item.needsReview = true
            item.lastChargedDate = candidate.lastDate
            item.previousAmount = candidate.previousAmount ?? 0
            if candidate.kind == .payYourselfFirst {
                // Point retirement transfers at your Roth IRA if you have one.
                let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
                item.destinationAccountID = accounts.first { $0.kind == .rothIRA }?.id
                item.systemImage = "leaf.fill"
            }
            context.insert(item)
            // Link the history so price-change tracking and budgets work right away.
            candidate.charges.forEach { $0.recurringItem = item }
            CategoryRole.applyGroup(for: item, categories: categories)
        }
    }

    /// Sets up your paycheck from what the bank shows, or fixes a setup that took interest or a test
    /// deposit for pay. Never changes one that works, or an amount you typed.
    @discardableResult
    static func inferPaySchedule(context: ModelContext, engine: FinanceEngine? = nil) -> Bool {
        let engine = engine ?? FinanceEngine.fetch(from: context)
        guard let source = engine.paySources.first(where: \.isLikely) else { return false }
        if let schedule = engine.schedule {
            let works = engine.paySources.contains { source in
                source.deposits.contains { PaycheckRule.matches(name: $0.name, merchant: $0.merchant, rule: schedule.matchText) }
            }
            guard !works, schedule.baseAmountOverride <= 0 else { return false }
        } else if source.deposits.count < 2 {
            return false
        }
        usePaycheck(source, context: context)
        return true
    }

    /// Makes these deposits your paychecks: past ones, and any that start the same way from now on.
    static func usePaycheck(_ source: PaySource, context: ModelContext) {
        let schedule = (try? context.fetch(FetchDescriptor<PaySchedule>()))?.first ?? {
            let new = PaySchedule(employerName: source.name, frequency: .biweekly, anchorPayDate: source.last, estimatedAmount: source.usual)
            if UserDefaults.standard.bool(forKey: SettingsKeys.skippedSavings) { new.savingsRate = 0 }
            context.insert(new)
            return new
        }()
        schedule.employerName = source.name
        schedule.matchText = source.rule
        schedule.estimatedAmount = source.usual
        schedule.baseAmountOverride = 0
        schedule.anchorPayDate = source.last
        if let frequency = source.frequency { schedule.frequency = frequency }
        markPaychecks(rule: source.rule, context: context)
        try? context.save()
    }

    /// Banks sometimes file pay as a transfer or a refund. Anything matching your rule is income.
    static func markPaychecks(rule: String, context: ModelContext) {
        let transactions = (try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.amount < 0 }))) ?? []
        for transaction in transactions where transaction.kind != .income && transaction.account?.kind != .creditCard
            && PaycheckRule.matches(name: transaction.name, merchant: transaction.merchant, rule: rule) {
            transaction.kind = .income
            transaction.category = nil
            transaction.needsCategoryReview = false
        }
    }

    private static func kind(for account: BankFeed.RemoteAccount) -> AccountKind {
        let subtype = (account.subtype ?? "").lowercased()
        switch account.type {
        case "depository":
            return subtype == "savings" || subtype == "money market" || subtype == "cd" ? .savings : .checking
        case "credit":
            return .creditCard
        case "investment":
            if subtype.contains("401") || subtype.contains("403") { return .retirement401k }
            if subtype.contains("roth") { return .rothIRA }
            return .brokerage
        default:
            return .other
        }
    }

    // MARK: Housekeeping

    /// Matches recent charges to bills, including ones first seen while pending, and once ever puts old refunds right.
    private static func settleBankCharges(context: ModelContext, recurring: [RecurringItem]) {
        let since = Calendar.current.date(byAdding: .day, value: -35, to: .now) ?? .now
        let recent = (try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.date >= since && $0.plaidTransactionID != "" }))) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        if !recurring.isEmpty { RecurringDetector().link(recent, to: recurring, categories: categories) }

        let key = "hasFixedRefunds"
        guard !recent.isEmpty, !UserDefaults.standard.bool(forKey: key) else { return }
        let moneyIn = (try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.amount < 0 && $0.plaidTransactionID != "" }))) ?? []
        let rules = (try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []
        Categorizer(categories: categories, rules: rules, schedule: nil).fixRefunds(in: moneyIn)
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Keeps the day the budget month starts where it is. Guessing again after every card payment would
    /// move the month whenever you pay on a different day.
    static func pinMonthStart(engine: FinanceEngine, context: ModelContext) {
        guard let schedule = engine.schedule, schedule.budgetCycleDay == 0 else { return }
        schedule.budgetCycleDay = engine.budgetCycleDay
        try? context.save()
    }

    /// Work that runs after every launch and sync, with or without Plaid:
    /// rolls past-due recurring items forward, refreshes reminders, and updates the widget.
    static func performHousekeeping(context: ModelContext) {
        let startOfToday = Calendar.current.startOfDay(for: .now)
        let recurring = (try? context.fetch(FetchDescriptor<RecurringItem>())) ?? []
        settleBankCharges(context: context, recurring: recurring)
        for item in recurring where item.nextDueDate < startOfToday {
            item.rollForward(past: startOfToday.addingTimeInterval(-1))
        }
        try? context.save()

        var engine = FinanceEngine.fetch(from: context)
        if inferPaySchedule(context: context, engine: engine) { engine = FinanceEngine.fetch(from: context) }
        // During setup the day is still being asked.
        if UserDefaults.standard.bool(forKey: SettingsKeys.onboarded) { pinMonthStart(engine: engine, context: context) }
        SnapshotStore.write(engine: engine)
        Task { await NotificationService.shared.reschedule(recurring: recurring, engine: engine) }
    }
}

extension FinanceEngine {
    /// Builds an engine straight from the store (for services, intents, and the advisor).
    static func fetch(from context: ModelContext) -> FinanceEngine {
        FinanceEngine(
            accounts: (try? context.fetch(FetchDescriptor<Account>())) ?? [],
            transactions: (try? context.fetch(FetchDescriptor<Transaction>())) ?? [],
            categories: (try? context.fetch(FetchDescriptor<Category>())) ?? [],
            recurring: (try? context.fetch(FetchDescriptor<RecurringItem>())) ?? [],
            goals: (try? context.fetch(FetchDescriptor<Goal>())) ?? [],
            schedule: (try? context.fetch(FetchDescriptor<PaySchedule>()))?.first
        )
    }
}
