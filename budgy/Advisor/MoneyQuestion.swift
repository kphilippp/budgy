import Foundation
import FoundationModels

/// What someone wants to know, however they put it.
enum MoneyQuestion: Equatable {
    case afford(Double)
    case spending(group: String?, period: String?)
    case subscriptions, bills, goals, plan, credit, retirement, overview
    case payoff(added: Double)

    /// Reads the common ways of asking. Instant, and it works without Apple Intelligence.
    init?(_ text: String, groups: [String]) {
        let text = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = Set(text.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init))
        func says(_ phrases: String...) -> Bool { phrases.contains(where: text.contains) }
        func has(_ options: String...) -> Bool { options.contains(where: words.contains) }
        let amount = Self.amount(in: text)

        if says("plan my", "split my") && says("paycheck", "check", "pay") { self = .plan }
        else if amount != nil, says("pay off", "payoff", "extra") || has("debt") { self = .payoff(added: amount ?? 100) }
        else if let amount, says("afford", "can i", "could i", "should i", "what if", "enough", "ok to", "okay to") || has("buy", "spend", "cost", "costs") { self = .afford(amount) }
        else if says("subscription", "streaming") { self = .subscriptions }
        else if says("credit score", "utilization", "my credit") { self = .credit }
        else if has("roth", "ira", "401k", "401", "retire", "retirement") { self = .retirement }
        else if says("pay off", "payoff", "my cards", "credit card") || has("debt", "interest") { self = .payoff(added: 100) }
        else if says("safe to spend", "how am i", "can i spend", "how much can i", "have left", "is left", "next payday", "am i ok", "get paid", "make it to", "make it until") { self = .overview }
        else if let group = Self.group(in: text, words: words, groups: groups) { self = .spending(group: group, period: Self.period(in: text)) }
        else if says("money go", "money went", "my cash", "all my money", "spending", "did i spend", "have i spent", "i spend") || has("broke") { self = .spending(group: nil, period: Self.period(in: text)) }
        else if has("bill", "bills", "rent", "due") { self = .bills }
        else if says("saving", "emergency") || has("goal", "goals", "save", "saved") { self = .goals }
        else if let amount { self = .afford(amount) }
        else { return nil }
    }

    /// The price in a question: one written with a dollar sign, or else the biggest number that could be one.
    static func amount(in text: String) -> Double? {
        let found = text.matches(of: /(\$\s*)?(\d[\d,]*(?:\.\d+)?)\s*(k\b)?/).compactMap { match -> (isPrice: Bool, value: Double)? in
            guard let number = Double(match.2.replacingOccurrences(of: ",", with: "")), number > 0 else { return nil }
            let value = match.3 == nil ? number : number * 1_000
            if match.1 != nil { return (true, value) }
            // "ps5", "401(k)" and "90 days" aren't prices.
            let isInWord = match.range.lowerBound > text.startIndex && text[text.index(before: match.range.lowerBound)].isLetter
            let next = text[match.range.upperBound...].drop { $0 == " " }
            let isTime = ["day", "week", "month", "year", "paycheck"].contains(where: next.hasPrefix)
            return isInWord || number == 401 || isTime ? nil : (false, value)
        }
        return found.first(where: \.isPrice)?.value ?? found.map(\.value).max()
    }

    static func period(in text: String) -> String? {
        if text.contains("last month") { return "lastMonth" }
        if text.contains("this month") { return "thisMonth" }
        if text.contains("last paycheck") { return "lastPaycheck" }
        if text.contains("payday") || text.contains("this paycheck") { return "thisPaycheck" }
        return nil
    }

    private static let meanings: [(group: String, words: [String])] = [
        ("dining", ["eating out", "restaurant", "takeout", "take out", "coffee", "doordash", "dining", "lunch", "dinner"]),
        ("grocer", ["groceries", "grocery", "food"]), ("gas", ["gas", "uber", "lyft", "driving", "transport"]),
        ("shopping", ["shopping", "clothes", "amazon"]), ("entertainment", ["fun", "movies", "games", "going out"]), ("health", ["pharmacy", "doctor", "medicine"])
    ]

    /// Your own group names come first, then everyday words for them.
    private static func group(in text: String, words: Set<String>, groups: [String]) -> String? {
        if let named = groups.first(where: { text.contains($0.lowercased()) }) { return named }
        for meaning in meanings where meaning.words.contains(where: { $0.contains(" ") ? text.contains($0) : words.contains($0) }) {
            if let group = groups.first(where: { $0.lowercased().contains(meaning.group) }) { return group }
        }
        return nil
    }
}

/// Apple's on-device model, used only to work out what an unusual question is about. It never sees a
/// balance and never writes an answer: in testing it refused ordinary money questions and made up amounts.
enum QuestionReader {
    @Generable
    enum Subject: String {
        case affordAPurchase, whereMoneyWent, subscriptions, bills, savingsGoals, payOffCards, creditScore, retirement, whatIsLeftToSpend, somethingElse
    }

    static func read(_ text: String) async -> MoneyQuestion? {
        guard SystemLanguageModel.default.isAvailable else { return nil }
        let subject = await withTaskGroup(of: Subject?.self) { group in
            group.addTask {
                let session = LanguageModelSession(instructions: "Sort questions typed into a budgeting app by subject.")
                return try? await session.respond(to: "Question: \(text)", generating: Subject.self).content
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(6))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        let amount = MoneyQuestion.amount(in: text.lowercased())
        return switch subject {
        case .affordAPurchase: amount.map { .afford($0) } ?? .overview
        case .whereMoneyWent: .spending(group: nil, period: MoneyQuestion.period(in: text.lowercased()))
        case .subscriptions: .subscriptions
        case .bills: .bills
        case .savingsGoals: .goals
        case .payOffCards: .payoff(added: amount ?? 100)
        case .creditScore: .credit
        case .retirement: .retirement
        case .whatIsLeftToSpend: .overview
        case .somethingElse, nil: nil
        }
    }
}
