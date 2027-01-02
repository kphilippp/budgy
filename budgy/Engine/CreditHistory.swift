import Foundation

/// Your score beside how much of your limits you were using, month by month.
struct CreditHistory: Equatable {
    struct Month: Identifiable, Equatable {
        /// The first of the month.
        var id: Date
        /// The last score typed in that month.
        var score: Int?
        /// Of all limits together at the end of the month, 0 to 1. Nil when no balance was saved by then.
        var used: Double?
    }

    static let count = 6
    var months: [Month]
    /// Every score, oldest first.
    var scores: [CreditScore]

    init(scores: [CreditScore], cards: [Account], now: Date = .now, calendar: Calendar = .current) {
        let ordered = scores.sorted { $0.date < $1.date }
        self.scores = ordered
        let current = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let limited = cards.filter { $0.creditLimit > 0 }
        months = (0..<Self.count).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .month, value: -back, to: current), let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
            var owed = 0.0, limits = 0.0
            for card in limited {
                // Past limits aren't saved, so today's stand in for them.
                let saved = (card.snapshots ?? []).filter { $0.date < end }.max { $0.date < $1.date }
                guard let balance = back == 0 ? card.balance : saved.map({ -$0.balance }) else { continue }
                owed += max(balance, 0)
                limits += card.creditLimit
            }
            return Month(id: start, score: ordered.last { $0.date >= start && $0.date < end }?.score, used: limits > 0 ? owed / limits : nil)
        }
    }

    var latest: CreditScore? { scores.last }

    /// Since the score before the latest one.
    var change: (points: Int, since: Date)? {
        guard scores.count > 1, let latest else { return nil }
        let earlier = scores[scores.count - 2]
        return (latest.score - earlier.score, earlier.date)
    }

    /// The range FICO puts a score in.
    static func band(_ score: Int) -> String {
        switch score {
        case 800...: "Exceptional"
        case 740...: "Very good"
        case 670...: "Good"
        case 580...: "Fair"
        default: "Poor"
        }
    }
}
