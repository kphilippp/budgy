import Foundation

/// A credit card payment. Checking and the card rarely post it on the same day, so for a few days
/// one side has it and the other doesn't.
struct CardPayment: Identifiable {
    enum State {
        /// Both sides show it.
        case settled
        /// It has left checking, and the card still shows the old balance.
        case leftChecking
        /// The card has it, and the money is still in checking.
        case reachedCard
    }

    var id: UUID
    var card: Account
    var amount: Double
    var date: Date
    var state: State
}

extension FinanceEngine {
    /// How long the two sides of a payment can take to catch up with each other.
    static let cardPaymentDays = 5

    /// The last few months of card payments, newest first. A payment that can't be tied to one of your
    /// cards is left out, so money for a card Budgy doesn't know about never lowers what another one owes.
    var cardPayments: [CardPayment] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -120, to: today),
              let recent = calendar.date(byAdding: .day, value: -Self.cardPaymentDays, to: today) else { return [] }
        let payments = includedTransactions.filter { $0.kind == .creditCardPayment && $0.date >= start }.sorted { $0.date < $1.date }
        guard !payments.isEmpty else { return [] }
        let leaving = payments.filter { $0.amount > 0 && $0.account?.kind.isSpendableCash == true }
        var arriving = payments.filter { $0.amount < 0 && $0.account?.kind == .creditCard }

        var result: [CardPayment] = []
        var unmatched: [Transaction] = []
        /// Which card a payment with this name went to before, and which account pays each card.
        var cardByName: [String: Account] = [:], payer: [UUID: Account] = [:]
        for payment in leaving {
            let match = arriving.firstIndex { abs($0.amount + payment.amount) < 0.01 && abs(days(from: payment.date, to: $0.date)) <= Self.cardPaymentDays }
            guard let match, let card = arriving[match].account else { unmatched.append(payment); continue }
            arriving.remove(at: match)
            cardByName[payment.displayName.merchantKey] = card
            payer[card.id] = payment.account
            result.append(CardPayment(id: payment.id, card: card, amount: payment.amount, date: payment.date, state: .settled))
        }
        for payment in unmatched where payment.date >= recent {
            guard let card = cardByName[payment.displayName.merchantKey] ?? cardNamed(in: payment), !hasDropped(card, by: payment.amount, since: payment.date) else { continue }
            result.append(CardPayment(id: payment.id, card: card, amount: payment.amount, date: payment.date, state: .leftChecking))
        }
        for payment in arriving where payment.date >= recent {
            // Only when this card is paid from an account Budgy can see, and that account still has the money.
            guard let card = payment.account, let from = payer[card.id], !hasDropped(from, by: -payment.amount, since: payment.date) else { continue }
            result.append(CardPayment(id: payment.id, card: card, amount: -payment.amount, date: payment.date, state: .reachedCard))
        }
        return result.sorted { $0.date > $1.date }
    }

    /// What a card still needs from your cash: its balance, corrected for payments only one side shows.
    func cardReserve(_ card: Account, payments: [CardPayment]) -> Double {
        let mine = payments.filter { $0.card.id == card.id }
        let left = mine.filter { $0.state == .leftChecking }.reduce(0) { $0 + $1.amount }
        let stillToLeave = mine.filter { $0.state == .reachedCard }.reduce(0) { $0 + $1.amount }
        return (card.balance > 0 ? max(card.balance - left, 0) : card.balance) + stillToLeave
    }

    private func days(from start: Date, to end: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 99
    }

    /// The one card whose bank is named in the payment, like "CAPITAL ONE MOBILE PMT".
    private func cardNamed(in payment: Transaction) -> Account? {
        func plain(_ text: String) -> String { text.lowercased().filter(\.isLetter) }
        let text = plain(payment.name + payment.merchant)
        let matches = includedAccounts.filter { card in
            let bank = plain(card.institution)
            return card.kind == .creditCard && bank.count >= 4 && text.contains(bank)
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// Whether an account's balance already reflects a payment its transactions don't show yet. With no
    /// earlier balance to compare with, assumes it does, which never makes Safe to Spend too high.
    private func hasDropped(_ account: Account, by amount: Double, since date: Date) -> Bool {
        let day = calendar.startOfDay(for: date)
        guard let before = (account.snapshots ?? []).filter({ $0.date < day }).max(by: { $0.date < $1.date }) else { return true }
        let isCard = account.kind == .creditCard
        let spent = (account.transactions ?? [])
            .filter { $0.date >= before.date && $0.amount > 0 && (isCard || $0.kind != .creditCardPayment) }
            .reduce(0) { $0 + $1.amount }
        let received = isCard ? 0 : (account.transactions ?? []).filter { $0.date > before.date && $0.amount < 0 }.reduce(0) { $0 - $1.amount }
        return isCard
            ? account.balance < abs(before.balance) + spent - amount / 2
            : account.balance < before.balance - spent + received - amount / 2
    }
}
