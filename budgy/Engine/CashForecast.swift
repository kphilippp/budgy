import Foundation

/// Checking over the next few months, one event at a time.
struct CashForecast {
    struct Event: Identifiable, Equatable {
        enum Kind { case pay, bill, card, saving, low }

        var id: Int
        var kind: Kind
        var name: String
        var date: Date
        /// Money in is positive, money out negative.
        var amount: Double
        /// What's in checking once it has happened.
        var balance: Double
        /// Of a paycheck, what goes straight to savings. `amount` is what stays.
        var saved = 0.0
        var isLowest = false
    }

    var start: Double
    /// Everyday spending assumed for each day.
    var daily: Double
    var events: [Event] = []
    var lowest: (date: Date, balance: Double)

    var paychecks: Int { events.count { $0.kind == .pay } }
    var billsTotal: Double { -events.filter { $0.kind == .bill || $0.kind == .card }.reduce(0) { $0 + $1.amount } }
    var saved: Double { events.reduce(0) { $0 + ($1.kind == .saving ? -$1.amount : $1.saved) } }
}

extension FinanceEngine {
    /// What each paycheck sends to savings: your savings rate, or your goals if they add up to more.
    var savingsPerPaycheck: Double {
        let toGoals = goals.filter { !$0.isArchived && !$0.isComplete }.reduce(0) { $0 + $1.contributionPerPaycheck }
        return max(toGoals, basePaycheck * min(max(schedule?.savingsRate ?? 0, 0), 1))
    }

    /// Everyday spending for one day: your group budgets, or what you've really been spending if there are none.
    var everydaySpendingPerDay: Double {
        let budgets = categories.filter(\.systemRole.isEmpty).reduce(0) { $0 + max($1.monthlyBudget, 0) }
        if budgets > 0 { return budgets / 30.44 }
        guard let start = calendar.date(byAdding: .day, value: -90, to: calendar.startOfDay(for: now)),
              let earliest = includedTransactions.map(\.date).min() else { return 0 }
        let days = calendar.dateComponents([.day], from: max(earliest, start), to: now).day ?? 0
        return max(discretionarySpent(since: start), 0) / Double(max(days, 14))
    }

    /// Counts the same money as Safe to Spend: base pay only, found bills included, savings taken out first.
    func cashForecast(days: Int = 90) -> CashForecast {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        let end = day(days + 1)

        var due: [Date: [(kind: CashForecast.Event.Kind, name: String, amount: Double)]] = [:]
        // Savings transfers aren't listed here: each paycheck's savings already covers them.
        for item in recurring where item.kind != .payYourselfFirst {
            for date in item.upcomingDueDates(through: end, includingUnreviewed: true, calendar: calendar) where date >= today {
                due[date, default: []].append((.bill, item.name, item.amount))
            }
        }
        let payments = cardPayments
        for card in includedAccounts where card.kind == .creditCard {
            let owed = cardReserve(card, payments: payments)
            guard owed > 0 else { continue }
            let date = calendar.startOfDay(for: card.nextPaymentDueDate(after: now, calendar: calendar) ?? nextPayday)
            due[min(max(date, today), day(days)), default: []].append((.card, "\(card.name) payment", owed))
        }
        let stillToSave = safeToSpend().goalReserve
        if stillToSave >= 1 { due[today, default: []].append((.saving, "To savings", stillToSave)) }

        let base = basePaycheck, savings = min(savingsPerPaycheck, base)
        let paydays = schedule == nil || base <= 0 ? [] : Set(payCycle.paydays(from: day(1), to: end))
        let daily = everydaySpendingPerDay

        var balance = spendableCash
        var forecast = CashForecast(start: balance, daily: daily, lowest: (today, balance))
        func add(_ kind: CashForecast.Event.Kind, _ name: String, _ date: Date, _ amount: Double, saved: Double = 0) {
            balance += amount
            forecast.events.append(.init(id: forecast.events.count, kind: kind, name: name, date: date, amount: amount, balance: balance, saved: saved))
        }
        func checkLowest(_ date: Date) {
            if balance < forecast.lowest.balance - 0.005 { forecast.lowest = (date, balance) }
        }
        for offset in 0...days {
            let date = day(offset)
            if offset > 0 { balance -= daily }
            // Pay lands before the day's spending, so a payday morning is never the low point.
            if !paydays.contains(date) { checkLowest(date) }
            if paydays.contains(date) { add(.pay, "Paycheck", date, base - savings, saved: savings) }
            for item in (due[date] ?? []).sorted(by: { ($0.amount, $1.name) > ($1.amount, $0.name) }) { add(item.kind, item.name, date, -item.amount) }
            checkLowest(date)
        }
        return forecast.markingLowest()
    }
}

private extension CashForecast {
    /// Points out the lowest day. It's often the day before a paycheck, when nothing else happens, so it may need its own line.
    func markingLowest() -> CashForecast {
        var result = self
        if let index = events.firstIndex(where: { $0.date == lowest.date && abs($0.balance - lowest.balance) < 0.01 }) {
            result.events[index].isLowest = true
        } else {
            let index = events.firstIndex { $0.date >= lowest.date } ?? events.count
            result.events.insert(Event(id: 0, kind: .low, name: "Lowest point", date: lowest.date, amount: 0, balance: lowest.balance, isLowest: true), at: index)
        }
        for index in result.events.indices { result.events[index].id = index }
        return result
    }
}
