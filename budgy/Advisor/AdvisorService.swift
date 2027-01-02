import Foundation
import Observation

/// One question and what came back.
struct Exchange: Identifiable {
    let id = UUID()
    var question: String
    var headline = ""
    var text = ""
    var topic: AdvisorTopic?
    var plan: PaycheckPlan?
    /// Set when Budgy couldn't tell what was asked, so it offers what it can answer.
    var isUnclear = false
    var isThinking = true
}

/// Runs the conversation: work out what's being asked, then answer from your own numbers.
@Observable
final class AdvisorService {
    private(set) var exchanges: [Exchange] = []
    private(set) var finance: FinanceContext?
    var isResponding: Bool { exchanges.last?.isThinking ?? false }

    func prepare(with finance: FinanceContext) { self.finance = finance }

    func send(_ text: String) async {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !isResponding, let finance else { return }
        exchanges.append(Exchange(question: words))
        var question = MoneyQuestion(words, groups: finance.groups.map(\.name))
        if question == nil { question = await QuestionReader.read(words) }
        guard let last = exchanges.indices.last else { return }
        if let question {
            let answer = MoneyAnswer(to: question, finance)
            exchanges[last].headline = answer.headline
            exchanges[last].text = answer.text
            exchanges[last].topic = answer.topic
            exchanges[last].plan = answer.plan
        } else {
            exchanges[last].headline = "I'm not sure what you're asking."
            exchanges[last].text = "I can help with what's safe to spend, where your money went, bills, subscriptions, goals, and cards. Try one of these."
            exchanges[last].isUnclear = true
        }
        exchanges[last].isThinking = false
    }
}
