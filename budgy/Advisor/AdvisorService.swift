import Foundation
import FoundationModels
import Observation

/// One question and what came back.
struct Exchange: Identifiable {
    let id = UUID()
    var question: String
    var headline = ""
    var text = ""
    var problem: String?
    var topic: AdvisorTopic?
    var plan: PaycheckPlan?
    var isThinking = true
}

/// Runs the conversation with Apple's foundation model, giving it tools over your data.
@Observable
final class AdvisorService {
    private(set) var exchanges: [Exchange] = []
    var isResponding: Bool { exchanges.last?.isThinking ?? false }

    private var session: LanguageModelSession?
    private(set) var finance: FinanceContext?
    private let trace = ToolTrace()

    static var prefersPrivateCloudCompute: Bool { UserDefaults.standard.bool(forKey: SettingsKeys.usePrivateCloudCompute) }

    enum Availability: Equatable {
        case available(usingPCC: Bool)
        case unavailable(String)
    }

    var availability: Availability {
        if Self.prefersPrivateCloudCompute, PrivateCloudComputeLanguageModel().isAvailable {
            return .available(usingPCC: true)
        }
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available(usingPCC: false)
        case .unavailable(.deviceNotEligible):
            return .unavailable("This iPhone doesn't support Apple Intelligence, which Ask Budgy needs.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Turn on Apple Intelligence in Settings to ask Budgy questions.")
        case .unavailable(.modelNotReady):
            return .unavailable("Apple Intelligence is still downloading. Try again in a little while.")
        case .unavailable:
            return .unavailable("Ask Budgy isn't available right now.")
        }
    }

    func prepare(with finance: FinanceContext) {
        self.finance = finance
        session = makeSession(finance)
    }

    private func makeSession(_ finance: FinanceContext) -> LanguageModelSession {
        let tools: [any Tool] = [
            OverviewTool(finance: finance, trace: trace), SpendingTool(finance: finance, trace: trace), GoalsTool(finance: finance, trace: trace),
            RecurringTool(finance: finance, trace: trace), AffordabilityTool(finance: finance, trace: trace), RetirementTool(finance: finance, trace: trace),
            CreditTool(finance: finance, trace: trace), SavingsPlanTool(finance: finance, trace: trace), PayoffTool(finance: finance, trace: trace)
        ]
        let instructions = """
        You are Budgy, a friendly, encouraging personal finance advisor inside the user's budgeting app. \
        Use the tools to look up real numbers before answering; never invent figures. \
        Keep answers short, specific, plain, and in dollars. \
        Budgy budgets on a conservative base paycheck; overtime is extra. Safe to Spend already sets aside bills, \
        subscriptions, Roth IRA deposits, credit card balances, and goal contributions. \
        Money moves are suggestions only; the app never moves money. You are not a licensed financial advisor, \
        so for taxes or investments suggest checking with a professional when it matters. \
        Credit: utilization is reported when the statement closes, not on the due date; each card counts on its own and overall. \
        Never promise a specific score change, never suggest closing old cards or opening new credit to build credit mix. \
        For "where should my money go", follow getSavingsPlan's order. Suggest low-cost index funds as a category, never specific stocks or funds.
        \(finance.briefing)
        """
        if Self.prefersPrivateCloudCompute, PrivateCloudComputeLanguageModel().isAvailable {
            return LanguageModelSession(model: PrivateCloudComputeLanguageModel(), tools: tools, instructions: instructions)
        }
        return LanguageModelSession(model: SystemLanguageModel.default, tools: tools, instructions: instructions)
    }

    func send(_ text: String) async {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isResponding, let session else { return }
        exchanges.append(Exchange(question: question))
        _ = trace.take()
        do {
            answer(try await session.respond(to: question, generating: AdvisorAnswer.self).content)
        } catch LanguageModelError.contextSizeExceeded {
            // The on-device model has a small context window; start fresh and retry once.
            if let finance { self.session = makeSession(finance) }
            if let fresh = self.session, let retry = try? await fresh.respond(to: question, generating: AdvisorAnswer.self) {
                answer(retry.content)
            } else {
                fail("That conversation got too long, so I started a new one. Ask again.")
            }
        } catch {
            fail(Self.explain(error))
        }
    }

    private func answer(_ answer: AdvisorAnswer) {
        finish {
            $0.headline = answer.headline
            $0.text = answer.explanation
            $0.topic = trace.take()
        }
    }

    /// Apple's own error text is written for developers, so it never reaches the screen.
    private static func explain(_ error: any Error) -> String {
        print("Ask Budgy failed: \(error)")
        return switch error {
        case LanguageModelError.guardrailViolation: "I can't help with that one. Try asking it another way."
        case LanguageModelError.rateLimited: "Apple Intelligence needs a short break. Try again in a minute."
        default: "Apple Intelligence couldn't answer just now. Try again in a minute."
        }
    }

    #if DEBUG
    /// Stand-in answers, to check the layout where there's no Apple Intelligence.
    func showSamples() {
        func sample(_ question: String, _ headline: String, _ text: String, _ topic: AdvisorTopic?, _ plan: PaycheckPlan? = nil) -> Exchange {
            Exchange(question: question, headline: headline, text: text, topic: topic, plan: plan, isThinking: false)
        }
        let plan = PaycheckPlan(summary: "Italy has a date, so it goes first.", allocations: [
            GoalAllocation(goalName: "Italy in May", amountPerPaycheck: 250, reason: "Due May 1"), GoalAllocation(goalName: "Emergency fund", amountPerPaycheck: 150, reason: "Two months covered so far")
        ])
        exchanges = [
            sample("Where did most of my money go?", "Groceries took the most, $402.", "Shopping came next. Together they're most of what you spent.", .spending("last90Days")),
            sample("Plan my next paycheck", "Here's where I'd send it.", plan.summary, nil, plan),
            sample("Can I spend $400 on a trip this month?", "Not yet. You'd be short.", "Your bills and card come first this month. After payday on January 8 there's more room.", .afford(amount: 400, day: 3))
        ]
    }
    #endif

    private func fail(_ problem: String) { finish { $0.problem = problem } }

    private func finish(_ change: (inout Exchange) -> Void) {
        guard let last = exchanges.indices.last else { return }
        change(&exchanges[last])
        exchanges[last].isThinking = false
    }

    /// Asks the model for a structured per-paycheck plan across your goals.
    func planPaycheck() async {
        guard let finance, !isResponding else { return }
        exchanges.append(Exchange(question: "Plan my next paycheck"))
        guard !finance.goals.isEmpty else {
            fail("Add a goal first, then I can plan your paycheck around it.")
            return
        }
        let goalList = finance.goals.map { goal in
            "\(goal.name): \(finance.money(goal.target - goal.saved)) remaining, currently \(finance.money(goal.perPaycheck)) per paycheck" +
                (goal.neededPerPaycheck.map { ", needs \(finance.money($0)) per paycheck for its deadline" } ?? "")
        }.joined(separator: "\n")
        let prompt = """
        Create a per-paycheck savings plan for these goals:
        \(goalList)
        Base paycheck: \(finance.money(finance.basePaycheck)). Current Safe to Spend (after existing goal contributions): \(finance.money(finance.safeToSpendUntilPayday)).
        Prioritize goals with deadlines, keep an emergency fund growing, and keep total goal contributions realistic so Safe to Spend stays positive.
        """
        do {
            let planner = LanguageModelSession(model: SystemLanguageModel.default, instructions: "You are a careful budgeting assistant. Only use the goal names given.")
            var plan = try await planner.respond(to: prompt, generating: PaycheckPlan.self).content
            // The model sometimes names a goal that isn't there. Only real ones can be used.
            plan.allocations.removeAll { allocation in !finance.goals.contains { $0.name.localizedCaseInsensitiveCompare(allocation.goalName) == .orderedSame } }
            guard !plan.allocations.isEmpty else { fail("I couldn't fit a plan to your goals. Try again."); return }
            finish {
                $0.headline = "Here's where I'd send it."
                $0.text = plan.summary
                $0.plan = plan
            }
        } catch {
            fail(Self.explain(error))
        }
    }
}
