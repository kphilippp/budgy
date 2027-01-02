import Foundation

/// Paying off cards: every minimum gets paid, and whatever is left goes to one card at a time.
/// When a card is done, its money moves on to the next one, so the monthly amount never drops.
nonisolated struct DebtPayoff: Sendable {
    struct Card: Identifiable, Equatable, Sendable {
        var id: UUID
        var name: String
        var balance: Double
        /// Yearly interest, as a percentage.
        var rate: Double
        var minimum: Double
        /// The person hasn't entered this card's rate or minimum, so typical figures stand in.
        var isEstimated = false
    }

    enum Order: String, Sendable {
        case highestRate, smallestBalance
    }

    /// Tenths of a month keep the picture smooth while someone drags.
    static let step = 0.1
    /// Past forty years, call it never.
    static let limit = 480.0

    var cards: [Card]
    var extra: Double
    var order: Order
    private(set) var months = 0.0
    private(set) var interest = 0.0
    /// When each card reaches zero, in months, in the order of `cards`.
    private(set) var ends: [Double]
    /// Each card's share of the monthly amount, step by step, in the order of `cards`.
    private(set) var shares: [[Double]] = []

    var monthly: Double { cards.reduce(0) { $0 + $1.minimum } + extra }
    var owed: Double { cards.reduce(0) { $0 + $1.balance } }
    var finishes: Bool { months < Self.limit }

    init(cards: [Card], extra: Double, order: Order) {
        let cards = cards.filter { $0.balance > 0.005 }
        self.cards = cards
        self.extra = max(extra, 0)
        self.order = order
        ends = cards.map { _ in Self.limit }

        var balances = cards.map(\.balance)
        let budget = (cards.reduce(0) { $0 + $1.minimum } + self.extra) * Self.step
        while balances.contains(where: { $0 > 0.005 }), months < Self.limit {
            var left = budget
            var paid = cards.map { _ in 0.0 }
            for index in cards.indices where balances[index] > 0.005 {
                let charge = balances[index] * cards[index].rate / 1_200 * Self.step
                balances[index] += charge
                interest += charge
                let payment = min(cards[index].minimum * Self.step, balances[index])
                balances[index] -= payment
                left -= payment
                paid[index] += payment
            }
            while left > 0.000_001, let target = Self.next(cards, balances, order) {
                let payment = min(left, balances[target])
                balances[target] -= payment
                left -= payment
                paid[target] += payment
            }
            months += Self.step
            for index in cards.indices where balances[index] <= 0.005 && ends[index] == Self.limit { ends[index] = months }
            shares.append(budget > 0 ? paid.map { $0 / budget } : paid)
        }
    }

    private static func next(_ cards: [Card], _ balances: [Double], _ order: Order) -> Int? {
        let open = cards.indices.filter { balances[$0] > 0.005 }
        return switch order {
        case .highestRate: open.max { (cards[$0].rate, -balances[$0]) < (cards[$1].rate, -balances[$1]) }
        case .smallestBalance: open.min { balances[$0] < balances[$1] }
        }
    }

    /// The month something happening after `months` falls in.
    static func date(after months: Double, from now: Date = .now) -> Date? {
        guard months < limit else { return nil }
        return Calendar.current.date(byAdding: .month, value: Int((months - 0.05).rounded(.up)), to: now)
    }
}

/// The rate and minimum someone typed in for a card. Banks don't share these, so they live on this iPhone.
nonisolated struct DebtTerms: Codable, Equatable {
    var annualRate = 0.0
    var minimumPayment = 0.0

    /// Stand-ins until the real figures are entered.
    static let typicalRate = 22.0
    static func typicalMinimum(balance: Double, rate: Double) -> Double {
        min(max(balance * 0.01 + balance * rate / 1_200, 35).rounded(.up), max(balance, 1))
    }

    private static let key = "debtPlanner.terms"
    static let extraKey = "debtPlanner.extraMonthly"
    /// Everything the debt planner remembers.
    static let keys = [key, extraKey, "debtPlanner.order"]

    static func saved() -> [String: DebtTerms] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: DebtTerms].self, from: data)) ?? [:]
    }

    static func save(_ terms: [String: DebtTerms]) {
        guard let data = try? JSONEncoder().encode(terms) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

extension DebtPayoff.Card {
    init(account: Account, terms: DebtTerms?) {
        let rate = terms?.annualRate ?? 0, minimum = terms?.minimumPayment ?? 0
        let usedRate = rate > 0 ? rate : DebtTerms.typicalRate
        self.init(
            id: account.id, name: account.name, balance: account.balance, rate: usedRate,
            minimum: minimum > 0 ? minimum : DebtTerms.typicalMinimum(balance: account.balance, rate: usedRate),
            isEstimated: rate <= 0 || minimum <= 0
        )
    }
}
