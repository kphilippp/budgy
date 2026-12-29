import Foundation

/// Finds charges that repeat on a schedule (subscriptions and bills) and matches
/// new transactions to the recurring items you already have.
struct RecurringDetector {
    struct Candidate {
        var name: String
        var merchantKey: String
        var amount: Double
        var frequency: Frequency
        var lastDate: Date
        var kind: RecurringKind
        /// The amount charged before the most recent change, if the price moved.
        var previousAmount: Double?
        /// The charges that make up this series, to link once it's added.
        var charges: [Transaction]
    }

    private static let knownSubscriptions = [
        "netflix", "spotify", "hulu", "disney", "max", "hbo", "apple", "icloud", "youtube", "amazon prime",
        "prime video", "peacock", "paramount", "audible", "adobe", "microsoft", "google", "chatgpt", "openai",
        "anthropic", "claude", "dropbox", "playstation", "xbox", "nintendo", "crunchyroll", "duolingo", "gym",
        "planet fitness", "peloton", "patreon", "siriusxm"
    ]

    private static let knownBills = [
        "rent", "apartment", "electric", "energy", "pge", "edison", "utilit", "water", "gas co", "internet", "comcast", "xfinity", "spectrum", "at&t",
        "verizon", "t-mobile", "insurance", "geico", "progressive", "state farm", "loan", "mortgage"
    ]

    /// Regular visits that aren't bills, however steady: the same coffee every week.
    private static let habits = ["FOOD_AND_DRINK", "TRANSPORTATION_GAS", "TRANSPORTATION_PARKING", "TRANSPORTATION_TAXIS", "TRANSPORTATION_PUBLIC"]
    private static let billCategories = ["RENT_AND_UTILITIES", "LOAN_PAYMENTS", "GENERAL_SERVICES_INSURANCE"]

    /// Looks at the last ~13 months of spending for merchants charged at a steady interval.
    func detect(in transactions: [Transaction], existing: [RecurringItem], now: Date = .now) -> [Candidate] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -400, to: now) ?? now
        let outflows = transactions.filter { $0.date >= cutoff && $0.amount > 0 && $0.recurringItem == nil && Self.couldRecur($0) }
        let groups = Dictionary(grouping: outflows) { $0.displayName.merchantKey }

        var candidates: [Candidate] = []
        for (key, group) in groups where !key.isEmpty {
            let known = existing.filter { matches(key: key, item: $0) }
            for series in Self.series(in: group.sorted { $0.date < $1.date }, key: key) {
                guard let last = series.charges.last,
                      // Skip things that seem to have stopped.
                      now.timeIntervalSince(last.date) / 86_400 <= series.frequency.approximateDays * 1.6,
                      // Already added, or already dismissed. The same company can still have another bill at another price.
                      !known.contains(where: { $0.kind == .payYourselfFirst || Self.isClose(last.amount, to: $0.amount) })
                else { continue }

                let median = Self.median(series.charges.map(\.amount))
                let kind: RecurringKind = if last.kind == .contribution {
                    .payYourselfFirst
                } else if last.kind == .transfer || Self.isBill(key: key, category: last.plaidCategory, typicalAmount: median) {
                    .bill
                } else {
                    // Something you could cancel, so it shows up for review.
                    .subscription
                }
                // Rent sent to a person repeats monthly; anything more often is just sending money.
                if last.kind == .transfer && (series.frequency != .monthly || median < 100) { continue }

                let previous = Self.priceStep(in: series.charges) ?? series.charges.dropLast().last { abs($0.amount - last.amount) > 0.009 }?.amount
                candidates.append(Candidate(name: last.displayName, merchantKey: key, amount: last.amount, frequency: series.frequency,
                                            lastDate: last.date, kind: kind, previousAmount: previous.flatMap { $0 < last.amount ? $0 : nil },
                                            charges: series.charges))
            }
        }
        return candidates
    }

    // MARK: Finding a series

    private struct Series {
        var charges: [Transaction]
        var frequency: Frequency
    }

    private static func couldRecur(_ transaction: Transaction) -> Bool {
        switch transaction.kind {
        case .expense: !habits.contains { transaction.plaidCategory.hasPrefix($0) }
        // Contributions (e.g. Roth IRA transfers) can become Pay Yourself First items.
        case .contribution: true
        // Rent and shared bills often go through Zelle or Venmo, which banks call transfers.
        case .transfer: transaction.plaidCategory.contains("FROM_APPS")
        default: false
        }
    }

    /// One company can charge for several things: Apple bills each app separately. Try the company as a
    /// whole first, then split its charges by price.
    private static func series(in charges: [Transaction], key: String) -> [Series] {
        guard charges.count >= 2 else { return [] }
        let median = median(charges.map(\.amount))
        // Amounts should be steady (within 20% of the median), or show one step up:
        // a price increase is something to flag, not a reason to miss the subscription.
        let isSteady = charges.allSatisfy { abs($0.amount - median) <= median * 0.2 } || priceStep(in: charges) != nil
        // Power, water, and card-style loan bills are never the same twice; a regular rhythm is enough.
        let mayVary = charges.last.map { isBill(key: key, category: $0.plaidCategory, typicalAmount: 0) } ?? false
        if isSteady || mayVary, let frequency = rhythm(of: charges) {
            return [Series(charges: charges, frequency: frequency)]
        }

        var byPrice: [[Transaction]] = []
        for charge in charges.sorted(by: { $0.amount < $1.amount }) {
            if let price = byPrice.last?.first?.amount, charge.amount - price <= price * 0.03 {
                byPrice[byPrice.count - 1].append(charge)
            } else {
                byPrice.append([charge])
            }
        }
        return byPrice.filter { $0.count >= 3 }.compactMap { group in
            let sorted = group.sorted { $0.date < $1.date }
            return rhythm(of: sorted).map { Series(charges: sorted, frequency: $0) }
        }
    }

    /// How often these charges repeat, if they really do keep to a schedule.
    private static func rhythm(of charges: [Transaction]) -> Frequency? {
        let gaps = zip(charges.dropFirst(), charges).map { $0.date.timeIntervalSince($1.date) / 86_400 }
        guard !gaps.isEmpty else { return nil }
        let typical = gaps.sorted()[gaps.count / 2]
        func fits(_ gap: Double, _ frequency: Frequency) -> Bool {
            let days = frequency.approximateDays
            return abs(gap - days) <= max(min(3, days * 0.2), days * 0.12)
        }
        guard let frequency = Frequency.allCases.min(by: { abs($0.approximateDays - typical) < abs($1.approximateDays - typical) }),
              fits(typical, frequency) else { return nil }
        // Require 3+ charges for anything shorter than yearly, to avoid coincidences.
        guard frequency == .yearly || charges.count >= 3 else { return nil }
        // Allow the odd late or skipped charge, not a pattern that's only right on average.
        guard Double(gaps.count { fits($0, frequency) }) >= Double(gaps.count) * 0.75 else { return nil }
        return frequency
    }

    private static func isBill(key: String, category: String, typicalAmount: Double) -> Bool {
        if knownSubscriptions.contains(where: key.contains) { return false }
        return knownBills.contains(where: key.contains) || billCategories.contains(where: category.hasPrefix) || typicalAmount > 250
    }

    private static func isClose(_ amount: Double, to expected: Double) -> Bool {
        abs(amount - expected) <= max(expected * 0.3, 2)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// If the charges are steady, then jump once to a new steady higher price (up to double),
    /// returns the old price. Needs at least two charges at the old price.
    private static func priceStep(in sorted: [Transaction]) -> Double? {
        guard let latest = sorted.last?.amount, latest > 0 else { return nil }
        let atNewPrice = sorted.reversed().prefix { abs($0.amount - latest) <= latest * 0.05 }.count
        let before = sorted.dropLast(atNewPrice).map(\.amount)
        guard before.count >= 2 else { return nil }
        let oldPrice = median(before)
        guard before.allSatisfy({ abs($0 - oldPrice) <= oldPrice * 0.05 }),
              latest > oldPrice * 1.05, latest <= oldPrice * 2 else { return nil }
        return oldPrice
    }

    func matches(key: String, item: RecurringItem) -> Bool {
        let match = item.matchText.merchantKey
        guard !match.isEmpty, !key.isEmpty else { return false }
        return key.hasPrefix(match) || match.hasPrefix(key)
    }

    /// Finds the recurring item a new transaction belongs to, if any.
    func item(for transaction: Transaction, in items: [RecurringItem]) -> RecurringItem? {
        let key = transaction.displayName.merchantKey
        let matching = items.filter { $0.isActive && matches(key: key, item: $0) }
        let charged = abs(transaction.amount)
        // With several bills from one company, the closest price is the right one.
        let priced = matching.filter { $0.kind != .payYourselfFirst && Self.isClose(charged, to: $0.amount) }
        if let closest = priced.min(by: { abs($0.amount - charged) < abs($1.amount - charged) }) { return closest }
        // Pay Yourself First amounts can vary.
        if let transfer = matching.first(where: { $0.kind == .payYourselfFirst }) { return transfer }
        // So can a company's only bill: winter power costs more than spring.
        if matching.count == 1, let bill = matching.first, bill.kind == .bill,
           Self.billCategories.contains(where: transaction.plaidCategory.hasPrefix), charged <= bill.amount * 3 { return bill }
        return nil
    }

    /// Matches recent bank charges to their bills. A charge often shows up as pending first: it's linked then, so it isn't
    /// also counted as other spending, and moves the bill's due date and price only once it's final.
    func link(_ transactions: [Transaction], to items: [RecurringItem], categories: [Category]) {
        for transaction in transactions.sorted(by: { $0.date < $1.date }) where !transaction.plaidTransactionID.isEmpty && transaction.amount > 0 {
            // A transfer the bank didn't call one is a purchase someone chose not to count.
            guard transaction.kind == .expense || transaction.kind == .contribution
                    || transaction.kind == .transfer && transaction.plaidCategory.hasPrefix("TRANSFER") else { continue }
            let known = transaction.recurringItem
            guard let item = known ?? item(for: transaction, in: items) else { continue }
            let isLatest = item.lastChargedDate.map { $0 < transaction.date } ?? true
            if isLatest, !transaction.isPending {
                apply(transaction, to: item, categories: categories)
            } else if known == nil {
                file(transaction, under: item, categories: categories)
            }
        }
    }

    private func file(_ transaction: Transaction, under item: RecurringItem, categories: [Category]) {
        transaction.recurringItem = item
        // Recurring charges go straight into the Subscriptions or Bills group.
        if transaction.kind == .expense, let role = CategoryRole.role(for: item.kind),
           let group = categories.first(where: { $0.systemRole == role }) {
            transaction.category = group
            transaction.needsCategoryReview = false
        }
        if item.kind == .payYourselfFirst { transaction.kind = .contribution }
    }

    /// Links a transaction to its recurring item, tracks price changes, and advances the due date.
    func apply(_ transaction: Transaction, to item: RecurringItem, categories: [Category] = []) {
        file(transaction, under: item, categories: categories)
        let charged = abs(transaction.amount)
        if item.kind != .payYourselfFirst && abs(charged - item.amount) > 0.009 {
            item.previousAmount = item.amount
            item.amount = charged
        }
        if item.lastChargedDate.map({ transaction.date > $0 }) ?? true {
            item.lastChargedDate = transaction.date
        }
        // A charge a few days early still pays the one that was coming.
        let early = Calendar.current.date(byAdding: .day, value: item.frequency.daysEarly, to: transaction.date) ?? transaction.date
        item.rollForward(past: early)
        if item.category == nil { item.category = transaction.category }
    }
}

private extension Frequency {
    /// How far ahead of its due date a charge can land.
    var daysEarly: Int {
        switch self {
        case .weekly: 1
        case .biweekly: 2
        case .semimonthly: 3
        case .monthly, .quarterly, .yearly: 5
        }
    }
}
