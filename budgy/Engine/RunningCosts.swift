import Foundation

/// What Budgy costs to run, and what's left of a price after everyone's cut. Figures checked December 30, 2026.
struct RunningCosts {
    /// Apple's developer membership is $99 a year.
    static let apple = 99.0 / 12
    /// Plaid's pay-as-you-go price for one connected bank, a month. Free during the trial.
    static let plaidPerBank = 0.30
    /// Cloudflare's paid plan, once the free one is too small.
    static let cloudflarePaid = 5.0
    /// Apple's share under the Small Business Program, for up to $1 million a year.
    static let appleShare = 0.15

    static let prices = [1.99, 2.99, 3.99, 4.99, 5.99, 7.99, 9.99, 12.99, 14.99]

    var price: Double
    var banksPerPerson: Int
    var people: Int

    /// The same every month, however many people pay.
    static var fixed: Double { apple + cloudflarePaid }

    var toApple: Double { price * Self.appleShare }
    var toPlaid: Double { Double(banksPerPerson) * Self.plaidPerBank }
    /// Left from one person, before the fixed costs. Below zero when their banks cost more than they pay.
    var kept: Double { price - toApple - toPlaid }
    var profit: Double { kept * Double(people) - Self.fixed }
    /// How many paying people cover the fixed costs. Nil if no number would.
    var breakEven: Int? { kept > 0.005 ? Int((Self.fixed / kept).rounded(.up)) : nil }
}
