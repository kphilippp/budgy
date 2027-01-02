import Foundation

/// How Budgy recognizes a paycheck: by how the deposit's name starts, never by its amount, so a short
/// week or overtime still counts. Interest, refunds, and $1 test deposits don't.
enum PaycheckRule {
    /// Nothing under this is taken for a usual paycheck.
    static let smallest = 50.0
    private static let payWords = ["payroll", "direct dep", "dir dep", "salary", "wages"]
    private static let notPay = ["interest", "dividend", "tax ref", "refund", "cashback", "cash back"]

    /// Lowercased, letters only: "ACME CORP 8837 PAYROLL" becomes "acme corp payroll", the same on every payday.
    static func words(_ text: String) -> String {
        let kept = text.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) || $0 == " " }
        return String(String.UnicodeScalarView(kept)).split(separator: " ").joined(separator: " ")
    }

    /// The start of a deposit's name. Five words are enough to tell "Zelle payment from Ana" from anyone else's.
    static func start(of transaction: Transaction) -> String {
        words(transaction.displayName).split(separator: " ").prefix(5).joined(separator: " ")
    }

    static func matches(name: String, merchant: String, rule: String) -> Bool {
        let rule = words(rule)
        return !rule.isEmpty && (words(name).hasPrefix(rule) || words(merchant).hasPrefix(rule))
    }

    static func looksLikePay(_ transaction: Transaction) -> Bool {
        let text = "\(transaction.name) \(transaction.merchant)".lowercased()
        return transaction.plaidCategory.contains("WAGES") || payWords.contains(where: text.contains)
    }

    static func isSomethingElse(_ transaction: Transaction) -> Bool {
        let text = "\(transaction.name) \(transaction.merchant)".lowercased()
        return ["INTEREST", "DIVIDEND", "TAX_REFUND"].contains(where: transaction.plaidCategory.contains) || notPay.contains(where: text.contains)
    }

    /// The middle of the last six, leaning low: one short check or one big week doesn't move it.
    static func usual(_ newestFirst: [Transaction]) -> Double? {
        let recent = newestFirst.prefix(6).map { -$0.amount }.sorted()
        return recent.isEmpty ? nil : recent[(recent.count - 1) / 2]
    }

    /// Drops test deposits an employer sends before the first real check.
    static func withoutTests(_ newestFirst: [Transaction]) -> [Transaction] {
        guard let most = newestFirst.map({ -$0.amount }).max() else { return [] }
        return newestFirst.filter { -$0.amount >= most * 0.05 }
    }
}

/// Deposits that share a name: one employer, one person, one savings account's interest.
struct PaySource: Identifiable {
    var rule: String
    var name: String
    /// Newest first.
    var deposits: [Transaction]
    var usual: Double
    var frequency: Frequency?
    var isLikely: Bool

    var id: String { rule }
    var last: Date { deposits.first?.date ?? .distantPast }

    init?(rule: String, deposits: [Transaction]) {
        let deposits = PaycheckRule.withoutTests(deposits.sorted { $0.date > $1.date })
        guard !rule.isEmpty, let first = deposits.first, let usual = PaycheckRule.usual(deposits), usual >= PaycheckRule.smallest else { return nil }
        self.rule = rule
        self.deposits = deposits
        self.usual = usual
        name = first.displayName
        frequency = Self.rhythm(deposits)
        isLikely = !deposits.contains { PaycheckRule.isSomethingElse($0) }
            && (deposits.contains { PaycheckRule.looksLikePay($0) } || (first.kind == .income && frequency != nil))
    }

    private static func rhythm(_ newestFirst: [Transaction]) -> Frequency? {
        let gaps = zip(newestFirst, newestFirst.dropFirst()).map { $0.date.timeIntervalSince($1.date) / 86_400 }.sorted()
        guard !gaps.isEmpty else { return nil }
        let typical = gaps[gaps.count / 2]
        let closest = [Frequency.weekly, .biweekly, .semimonthly, .monthly].min { abs($0.approximateDays - typical) < abs($1.approximateDays - typical) }
        return closest.flatMap { abs($0.approximateDays - typical) <= 3 ? $0 : nil }
    }
}

/// Sorting deposits by name takes a pass over everything, so an engine only does it once.
/// Kept by rule, so editing the rule never shows the old answer.
final class PaycheckCache {
    var paychecks: [String: [Transaction]] = [:]
    var sources: [PaySource]?
}

extension FinanceEngine {
    /// Every kind of deposit you get, the ones that look like pay first.
    var paySources: [PaySource] {
        if let sources = paycheckCache.sources { return sources }
        let cutoff = calendar.date(byAdding: .day, value: -400, to: now) ?? now
        let deposits = includedTransactions.filter {
            $0.amount < 0 && $0.date >= cutoff && $0.kind != .creditCardPayment && $0.account?.kind != .creditCard
        }
        let sources = Dictionary(grouping: deposits, by: { PaycheckRule.start(of: $0) })
            .compactMap { PaySource(rule: $0.key, deposits: $0.value) }
            .sorted { a, b in
                if a.isLikely != b.isLikely { return a.isLikely }
                return a.usual * Double(a.deposits.count) > b.usual * Double(b.deposits.count)
            }
        paycheckCache.sources = sources
        return sources
    }

    /// Your paychecks, newest first: the ones that start the way you picked, or Budgy's best guess until you have.
    var paychecks: [Transaction] {
        let rule = PaycheckRule.words(schedule?.matchText ?? "")
        if let known = paycheckCache.paychecks[rule] { return known }
        let matching = rule.isEmpty ? [] : PaycheckRule.withoutTests(
            includedTransactions
                .filter { $0.kind == .income && PaycheckRule.matches(name: $0.name, merchant: $0.merchant, rule: rule) }
                .sorted { $0.date > $1.date }
        )
        let isReal = (PaycheckRule.usual(matching) ?? 0) >= PaycheckRule.smallest
        let result = isReal ? matching : paySources.first(where: \.isLikely)?.deposits ?? []
        paycheckCache.paychecks[rule] = result
        return result
    }

    /// Your usual check from what the bank has shown, or nil if it hasn't shown any.
    var detectedPaycheck: Double? { PaycheckRule.usual(paychecks) }

    /// The amount to plan on. Bigger checks are extra pay; a smaller one is just a short week.
    var basePaycheck: Double {
        if let schedule, schedule.baseAmountOverride > 0 { return schedule.baseAmountOverride }
        let provided = schedule?.estimatedAmount ?? 0
        return detectedPaycheck ?? (provided >= PaycheckRule.smallest ? provided : 0)
    }

    /// There's money coming in, but nothing says which of it is pay.
    var needsPaycheckChoice: Bool { basePaycheck <= 0 && !paySources.isEmpty }
}
