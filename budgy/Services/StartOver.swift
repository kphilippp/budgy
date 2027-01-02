import Foundation
import StoreKit
import SwiftData

/// Puts a budget back to how it was right after connecting a bank, so setup can be run again.
/// Banks stay connected, and what they sent is kept and sorted afresh. Everything else goes, on
/// this iPhone and (with the next push) on the account.
enum StartOver {
    static func run(context: ModelContext) {
        func all<Model: PersistentModel>(_ type: Model.Type) -> [Model] { (try? context.fetch(FetchDescriptor<Model>())) ?? [] }
        // One at a time: only deletions that name their row reach the server.
        all(RecurringItem.self).forEach(context.delete)
        all(Goal.self).forEach(context.delete)
        all(PaySchedule.self).forEach(context.delete)
        all(MerchantRule.self).forEach(context.delete)
        all(Category.self).forEach(context.delete)
        all(CreditScore.self).forEach(context.delete)
        all(Transaction.self).filter { $0.plaidTransactionID.isEmpty }.forEach(context.delete)
        // An account with bank history stays, even if its bank was disconnected since.
        all(Account.self).filter { !$0.isLinked && ($0.transactions ?? []).allSatisfy(\.plaidTransactionID.isEmpty) }.forEach(context.delete)
        try? context.save()

        for account in all(Account.self) {
            account.isHidden = false
            account.paymentDueDay = 0
            account.statementClosingDay = 0
            account.statementBalance = 0
            account.shortName = ""
            account.cardKey = ""
        }
        SampleData.ensureDefaultCategories(context: context)
        let transactions = all(Transaction.self)
        for transaction in transactions {
            transaction.notes = ""
            transaction.extraPayHandled = false
        }
        SyncService.categorize(transactions.map { ($0, Categorizer.primary(of: $0.plaidCategory)) }, context: context)
        SyncService.detectRecurring(context: context)

        let defaults = UserDefaults.standard
        for key in [SettingsKeys.faceIDEnabled, SettingsKeys.notificationsEnabled, SettingsKeys.rothLimit, SettingsKeys.cardPaidSeen, SettingsKeys.alertsSeen] + DebtTerms.keys {
            defaults.removeObject(forKey: key)
        }
        // Also works out the paycheck again, as it does for someone new.
        SyncService.performHousekeeping(context: context)
    }
}

/// Whether this copy is for testing: run from Xcode, or installed from TestFlight. Never the App Store.
enum TestBuild {
    static func check() async -> Bool {
        #if DEBUG
        true
        #else
        (try? await AppTransaction.shared)?.unsafePayloadValue.environment == .sandbox
        #endif
    }
}
