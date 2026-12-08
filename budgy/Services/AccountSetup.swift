import Foundation
import SwiftData
import OSLog

private let setupLog = Logger(subsystem: "com.kevinphilip.budgy", category: "AccountSetup")

/// One-time work after signing in, retried on later launches until it's done:
/// 1. If this iPhone's data belongs to a different Apple ID, erase it first.
/// 2. For a brand-new account, save the data Budgy kept on this iPhone to the account.
@MainActor
enum AccountSetup {
    private enum Keys {
        static let dataOwner = "localDataOwnerAppleID"
        static let pendingUploadPrefix = "pendingInitialUpload."
        static var pendingUpload: String { pendingUploadPrefix + ServerConfig.storageKey }
        /// Left by the old relay-claim step (since removed); forgetDevice still clears them.
        static let retiredPrefixes = ["legacyClaimDone.", "legacyClaimFirstTried."]
    }

    enum Step {
        case savingData
    }

    /// Called right after a successful sign-in.
    static func prepare(for user: UserProfile, isNewUser: Bool, context: ModelContext, sync: SyncService) {
        let defaults = UserDefaults.standard
        if let owner = defaults.string(forKey: Keys.dataOwner), owner != user.appleUserID {
            // Someone else's data is on this iPhone. It must never reach this account.
            setupLog.info("Erasing another person's data before setting up this account")
            eraseLocalData(context: context, sync: sync)
        }
        defaults.set(user.appleUserID, forKey: Keys.dataOwner)
        // Real data is only ever saved to the production server, never to the dev one.
        if isNewUser && ServerConfig.isProduction {
            defaults.set(true, forKey: Keys.pendingUpload)
        }
        SyncEngine.startFresh(userID: user.id, context: context)
    }

    /// True until this iPhone's earlier data has been saved to a new account. Syncing waits for
    /// it, because the first sync makes this iPhone match the account.
    static var isUploadPending: Bool {
        UserDefaults.standard.bool(forKey: Keys.pendingUpload)
    }

    /// Finishes any setup still pending. Safe to call on every launch. Returns a message to show
    /// if something failed; being offline isn't a failure (it just tries again later).
    private static var isRunning = false

    @discardableResult
    static func resume(api: APIClient, context: ModelContext, sync: SyncService, onStep: ((Step) -> Void)? = nil) async -> String? {
        guard api.isSignedIn, !isRunning else { return nil }
        isRunning = true
        defer { isRunning = false }
        let defaults = UserDefaults.standard
        do {
            if defaults.bool(forKey: Keys.pendingUpload) {
                onStep?(.savingData)
                try await LocalDataUpload.run(api: api, context: context)
                defaults.set(false, forKey: Keys.pendingUpload)
            }
        } catch APIError.offline {
            return nil
        } catch {
            setupLog.error("Setup step failed: \(String(describing: error), privacy: .public)")
            return error.localizedDescription
        }
        return nil
    }

    /// Erases Budgy's data on this iPhone (the account and server copy are untouched).
    static func eraseLocalData(context: ModelContext, sync: SyncService) {
        sync.disconnectDemoBank(context: context)
        try? context.save()
        // Written as the sync author, so the erase is never pushed as deletions.
        context.author = SyncEngine.author
        for model in BudgySchema.models {
            try? context.delete(model: model)
        }
        try? context.save()
        context.author = nil
        SampleData.ensureDefaultCategories(context: context)
        SyncService.performHousekeeping(context: context)
    }

    /// Forgets this iPhone's setup state (after deleting the account).
    static func forgetDevice() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.dataOwner)
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(Keys.pendingUploadPrefix) || Keys.retiredPrefixes.contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
        SyncEngine.forgetAll()
    }
}

/// The body of POST /sync/push: rows by table name.
struct PushBody<Row: Encodable>: Encodable {
    let changes: [String: [Row]]
}

/// Saves everything Budgy kept on this iPhone (before accounts existed) to the signed-in account.
/// Sample data and the Demo Bank stay on the phone.
@MainActor
enum LocalDataUpload {
    static func run(api: APIClient, context: ModelContext) async throws {
        let now = Date.now.epochMilliseconds
        func all<Model: PersistentModel>(_ type: Model.Type) -> [Model] { (try? context.fetch(FetchDescriptor<Model>())) ?? [] }

        let accounts = all(Account.self).filter(\.isSynced)
        let transactions = all(Transaction.self).filter(\.isSynced)
        let recurring = all(RecurringItem.self).filter(\.isSynced)

        try await push(api, "categories", all(Category.self).filter(\.isSynced).map { $0.syncRow(updatedAt: now) })

        // If the server already knows one of these accounts (by its Plaid ID), adopt the server's ID
        // before anything else refers to it.
        let remaps = try await push(api, "accounts", accounts.map { $0.syncRow(updatedAt: now) })
        for remap in remaps where remap.table == "accounts" {
            if let account = accounts.first(where: { $0.id.syncID == remap.from.lowercased() }), let id = UUID(uuidString: remap.to) {
                account.id = id
            }
        }
        try? context.save()

        try await push(api, "recurring_items", recurring.map { $0.syncRow(updatedAt: now) })
        try await push(api, "goals", all(Goal.self).filter(\.isSynced).map { $0.syncRow(updatedAt: now) })
        try await push(api, "pay_schedules", all(PaySchedule.self).filter(\.isSynced).map { $0.syncRow(updatedAt: now) })
        try await push(api, "merchant_rules", all(MerchantRule.self).filter(\.isSynced).map { $0.syncRow(updatedAt: now) })
        try await push(api, "balance_snapshots", accounts.flatMap { account in
            (account.snapshots ?? []).map { $0.syncRow(accountID: account.id, updatedAt: now) }
        })
        try await push(api, "transactions", transactions.map { $0.syncRow(updatedAt: now) })
        setupLog.info("Saved \(accounts.count, privacy: .public) accounts and \(transactions.count, privacy: .public) transactions to the account")
    }

    @discardableResult
    private static func push<Row: Encodable>(_ api: APIClient, _ table: String, _ rows: [Row]) async throws -> [SyncRow.PushResponse.Remap] {
        try await SyncEngine.send(api, table, rows)
    }
}
