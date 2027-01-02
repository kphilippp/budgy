import Foundation

// Rows as Budgy's server stores them (Server/src/data/tables.ts). Property names are camelCase
// here and snake_case on the wire (the API client's encoder converts them). Times are Unix
// milliseconds; transaction and snapshot dates are calendar days ("2026-11-14").

enum SyncRow {
    struct Category: Codable {
        var id: String
        var updatedAt: Int64
        var name: String
        var systemImage: String
        var colorName: String
        var monthlyBudget: Double
        var sortOrder: Int
        var systemRole: String
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct Account: Codable {
        var id: String
        var updatedAt: Int64
        var name: String
        var institution: String
        var kindRaw: String
        var balance: Double
        var mask: String
        var lastUpdated: Int64?
        var sortOrder: Int
        var isHidden: Bool
        var creditLimit: Double
        var paymentDueDay: Int
        var statementClosingDay: Int
        var statementBalance: Double
        /// Nil from a server, or a row, that has never been told.
        var shortName: String?
        var cardKey: String?
        var plaidAccountId: String?
        var plaidItemId: String?
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct RecurringItem: Codable {
        var id: String
        var updatedAt: Int64
        var name: String
        var amount: Double
        var previousAmount: Double
        var frequencyRaw: String
        var kindRaw: String
        var nextDueDate: Int64
        var isActive: Bool
        var needsReview: Bool
        var systemImage: String
        var matchText: String
        var remindDaysBefore: Int
        var lastChargedDate: Int64?
        var cancelledAt: Int64?
        var destinationAccountId: String?
        var categoryId: String?
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct Goal: Codable {
        var id: String
        var updatedAt: Int64
        var name: String
        var systemImage: String
        var colorName: String
        var targetAmount: Double
        var savedAmount: Double
        var deadline: Int64?
        var contributionPerPaycheck: Double
        var lastFundedPeriodStart: Int64?
        var createdAt: Int64
        var isArchived: Bool
        var sortOrder: Int
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct PaySchedule: Codable {
        var id: String
        var updatedAt: Int64
        var employerName: String
        var frequencyRaw: String
        var anchorPayDate: Int64
        var estimatedAmount: Double
        var baseAmountOverride: Double
        var matchText: String
        var budgetCycleDay: Int
        var monthlyIncomeOverride: Double
        var checkingBuffer: Double
        var savingsRate: Double
        var lastSavingsTransferPaycheckId: String?
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct MerchantRule: Codable {
        /// The merchant key itself, so every device names the same rule the same way.
        var id: String
        var updatedAt: Int64
        var merchantKey: String
        var categoryId: String?
        var kindRaw: String
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct BalanceSnapshot: Codable {
        /// "<account id>:<day>"
        var id: String
        var updatedAt: Int64
        var accountId: String
        var date: String
        var balance: Double
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    struct Transaction: Codable {
        var id: String
        var updatedAt: Int64
        var accountId: String?
        var name: String
        var merchant: String
        var amount: Double
        var date: String
        var isPending: Bool
        var plaidTransactionId: String?
        var plaidCategory: String
        var plaidCategoryPrimary: String
        var kindRaw: String?
        var notes: String
        var extraPayHandled: Bool
        var needsCategoryReview: Bool
        var categoryId: String?
        var recurringItemId: String?
        var deletedAt: Int64? = nil
        var version: Int64? = nil
    }

    /// Bank connection status (read-only for the app).
    struct PlaidItem: Decodable {
        var id: String
        var institutionName: String
        var isInvestments: Bool
        var status: String
        var lastError: String
        var lastSyncedAt: Int64?
        var consentExpiresAt: Int64?
        /// Missing from servers that don't know about card dates.
        var cardDetails: String?
        var deletedAt: Int64?
        var version: Int64?
    }

    /// A deletion the app pushes.
    struct Tombstone: Encodable {
        var id: String
        var updatedAt: Int64
        var deleted = true
    }

    /// Everything that changed on the server, by table.
    struct Changes: Decodable {
        var categories: [Category] = []
        var accounts: [Account] = []
        var recurringItems: [RecurringItem] = []
        var goals: [Goal] = []
        var paySchedules: [PaySchedule] = []
        var merchantRules: [MerchantRule] = []
        var balanceSnapshots: [BalanceSnapshot] = []
        var transactions: [Transaction] = []
        var plaidItems: [PlaidItem] = []

        var count: Int {
            categories.count + accounts.count + recurringItems.count + goals.count + paySchedules.count
                + merchantRules.count + balanceSnapshots.count + transactions.count + plaidItems.count
        }

        mutating func append(_ page: Changes) {
            categories += page.categories
            accounts += page.accounts
            recurringItems += page.recurringItems
            goals += page.goals
            paySchedules += page.paySchedules
            merchantRules += page.merchantRules
            balanceSnapshots += page.balanceSnapshots
            transactions += page.transactions
            plaidItems += page.plaidItems
        }
    }

    struct PullResponse: Decodable {
        let changes: Changes
        let next: Int64
        let hasMore: Bool
    }

    struct PushResponse: Decodable {
        struct Remap: Decodable {
            let table: String
            let from: String
            let to: String
        }
        let applied: Int
        let skipped: Int
        let remapped: [Remap]
    }
}

// MARK: - IDs

extension UUID {
    /// How Budgy's server writes this ID (lowercase); compare sync IDs in this form.
    var syncID: String { uuidString.lowercased() }
}

// MARK: - Dates

extension Date {
    var epochMilliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }

    init(epochMilliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(epochMilliseconds) / 1000)
    }
}

enum SyncDay {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter
    }()

    /// The calendar day a date falls on here, e.g. "2026-11-14".
    static func string(from date: Date) -> String { formatter.string(from: date) }
    static func date(from day: String) -> Date? { formatter.date(from: day) }
}

// MARK: - Models → rows

extension Category {
    func syncRow(updatedAt: Int64) -> SyncRow.Category {
        .init(id: id.uuidString, updatedAt: updatedAt, name: name, systemImage: systemImage, colorName: colorName,
              monthlyBudget: monthlyBudget, sortOrder: sortOrder, systemRole: systemRole)
    }
}

extension Account {
    func syncRow(updatedAt: Int64) -> SyncRow.Account {
        .init(id: id.uuidString, updatedAt: updatedAt, name: name, institution: institution, kindRaw: kindRaw, balance: balance,
              mask: mask, lastUpdated: lastUpdated.epochMilliseconds, sortOrder: sortOrder, isHidden: isHidden,
              creditLimit: creditLimit, paymentDueDay: paymentDueDay, statementClosingDay: statementClosingDay,
              statementBalance: statementBalance, shortName: shortName, cardKey: cardKey, plaidAccountId: plaidAccountID.isEmpty ? nil : plaidAccountID,
              plaidItemId: plaidItemID.isEmpty ? nil : plaidItemID)
    }
}

extension RecurringItem {
    func syncRow(updatedAt: Int64) -> SyncRow.RecurringItem {
        .init(id: id.uuidString, updatedAt: updatedAt, name: name, amount: amount, previousAmount: previousAmount,
              frequencyRaw: frequencyRaw, kindRaw: kindRaw, nextDueDate: nextDueDate.epochMilliseconds, isActive: isActive,
              needsReview: needsReview, systemImage: systemImage, matchText: matchText, remindDaysBefore: remindDaysBefore,
              lastChargedDate: lastChargedDate?.epochMilliseconds, cancelledAt: cancelledAt?.epochMilliseconds,
              destinationAccountId: destinationAccountID?.uuidString, categoryId: category?.id.uuidString)
    }
}

extension Goal {
    func syncRow(updatedAt: Int64) -> SyncRow.Goal {
        .init(id: id.uuidString, updatedAt: updatedAt, name: name, systemImage: systemImage, colorName: colorName,
              targetAmount: targetAmount, savedAmount: savedAmount, deadline: deadline?.epochMilliseconds,
              contributionPerPaycheck: contributionPerPaycheck, lastFundedPeriodStart: lastFundedPeriodStart?.epochMilliseconds,
              createdAt: createdAt.epochMilliseconds, isArchived: isArchived, sortOrder: sortOrder)
    }
}

extension PaySchedule {
    func syncRow(updatedAt: Int64) -> SyncRow.PaySchedule {
        .init(id: id.uuidString, updatedAt: updatedAt, employerName: employerName, frequencyRaw: frequencyRaw,
              anchorPayDate: anchorPayDate.epochMilliseconds, estimatedAmount: estimatedAmount, baseAmountOverride: baseAmountOverride,
              matchText: matchText, budgetCycleDay: budgetCycleDay, monthlyIncomeOverride: monthlyIncomeOverride,
              checkingBuffer: checkingBuffer, savingsRate: savingsRate,
              lastSavingsTransferPaycheckId: lastSavingsTransferPaycheckID?.uuidString)
    }
}

extension MerchantRule {
    func syncRow(updatedAt: Int64) -> SyncRow.MerchantRule {
        .init(id: merchantKey, updatedAt: updatedAt, merchantKey: merchantKey, categoryId: categoryID?.uuidString, kindRaw: kindRaw)
    }
}

extension BalanceSnapshot {
    func syncRow(accountID: UUID, updatedAt: Int64) -> SyncRow.BalanceSnapshot {
        let day = SyncDay.string(from: date)
        return .init(id: "\(accountID.uuidString):\(day)", updatedAt: updatedAt, accountId: accountID.uuidString, date: day, balance: balance)
    }
}

extension Transaction {
    func syncRow(updatedAt: Int64) -> SyncRow.Transaction {
        .init(id: id.uuidString, updatedAt: updatedAt, accountId: account?.id.uuidString, name: name, merchant: merchant, amount: amount,
              date: SyncDay.string(from: date), isPending: isPending, plaidTransactionId: plaidTransactionID.isEmpty ? nil : plaidTransactionID,
              plaidCategory: plaidCategory, plaidCategoryPrimary: "", kindRaw: kindRaw, notes: notes, extraPayHandled: extraPayHandled,
              needsCategoryReview: needsCategoryReview, categoryId: category?.id.uuidString, recurringItemId: recurringItem?.id.uuidString)
    }
}

// MARK: - What syncs

// Sample data and the Demo Bank only ever live on this iPhone; everything else belongs to the account.

extension Category { var isSynced: Bool { !isSample } }
extension Goal { var isSynced: Bool { !isSample } }
extension PaySchedule { var isSynced: Bool { !isSample } }
extension MerchantRule { var isSynced: Bool { !merchantKey.isEmpty } }

extension Account {
    var isSynced: Bool { !isSample && !plaidItemID.hasPrefix("demo-") }
}

extension Transaction {
    var isSynced: Bool { !isSample && !plaidTransactionID.hasPrefix("demo-") && (account?.isSynced ?? true) }
}

extension RecurringItem {
    /// Not sample data, and not found only in Demo Bank history.
    var isSynced: Bool {
        guard !isSample else { return false }
        let linked = transactions ?? []
        return linked.isEmpty || linked.contains { !$0.plaidTransactionID.hasPrefix("demo-") }
    }
}

extension BalanceSnapshot {
    /// Snapshots of bank-linked accounts come from the server; the app sends only manual accounts'.
    var isSynced: Bool { account.map { $0.isSynced && $0.plaidAccountID.isEmpty } ?? false }
}
