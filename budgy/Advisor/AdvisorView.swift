import SwiftUI
import SwiftData

/// Ask Budgy: a question, a short answer, and a picture of the same numbers.
struct AdvisorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("rothAnnualLimit") private var rothLimit: Double = 7_500
    @State private var advisor = AdvisorService()
    @State private var draft = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        if advisor.exchanges.isEmpty { welcome }
                        ForEach(advisor.exchanges) { exchange in
                            ExchangeView(exchange: exchange, finance: advisor.finance, isLast: exchange.id == advisor.exchanges.last?.id) { ask($0) }
                                .id(exchange.id)
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: advisor.exchanges.last?.id) { _, id in
                    withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .safeAreaInset(edge: .bottom) { if canAsk { composer } }
            .budgyCanvas()
            .navigationTitle(advisor.exchanges.isEmpty ? "" : "Ask Budgy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.canvas, for: .navigationBar)
            .toolbarBackground(advisor.exchanges.isEmpty ? .hidden : .visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
        .task {
            guard advisor.finance == nil else { return }
            advisor.prepare(with: FinanceEngine.fetch(from: context).advisorContext(rothLimit: rothLimit))
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "BudgyAnswers") { advisor.showSamples() }
            #endif
        }
    }

    private var canAsk: Bool { if case .available = advisor.availability { true } else { false } }

    // MARK: Before the first question

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            StageTitle("What do you want to figure out?", detail: note).padding(.horizontal, 24)
            if let finance = advisor.finance {
                StreamField(height: 190) { AnswerPicture.opening(finance).scene(width: $0, y: 0, runsOff: true) } onTap: { _ in }
                    .padding(.top, 20)
                    .accessibilityHidden(true)
                if canAsk {
                    VStack(spacing: 0) {
                        ForEach(suggestions(finance), id: \.self) { question in
                            Button { ask(question) } label: { LedgerRow(name: question, showsChevron: true) }.buttonStyle(.pressable)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                }
            }
        }
    }

    private var note: String {
        switch advisor.availability {
        case .available(let isCloud): isCloud ? "Runs on Apple's private cloud. Apple can't see your numbers." : "Runs on your iPhone. Your numbers stay here."
        case .unavailable(let reason): reason
        }
    }

    private func suggestions(_ finance: FinanceContext) -> [String] {
        ["Can I spend $400 on a trip this month?", "Where did most of my money go?", AdvisorView.planQuestion,
         finance.debts.isEmpty ? "Which subscriptions cost me the most?" : "How do I pay off my cards faster?"]
    }

    static let planQuestion = "Plan my next paycheck"

    // MARK: Asking

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(advisor.exchanges.isEmpty ? "Ask about your money" : "Ask something else", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .font(.subheadline)
                .focused($isTyping)
                .padding(.leading, 18)
                .padding(.vertical, 14)
                .onSubmit { ask(draft) }
            Button { ask(draft) } label: {
                Image(systemName: "arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(.canvas)
                    .frame(width: 36, height: 36).background(Color.ink, in: .circle)
                    .frame(width: 48, height: 48).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Send")
            .disabled(isBlank || advisor.isResponding)
            .opacity(isBlank || advisor.isResponding ? 0.4 : 1)
        }
        .background(Color.surface, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.canvas)
    }

    private var isBlank: Bool { draft.trimmingCharacters(in: .whitespaces).isEmpty }

    private func ask(_ question: String) {
        guard !advisor.isResponding else { return }
        draft = ""
        isTyping = false
        Task { if question == Self.planQuestion { await advisor.planPaycheck() } else { await advisor.send(question) } }
    }
}

private struct ExchangeView: View {
    var exchange: Exchange
    var finance: FinanceContext?
    var isLast: Bool
    var ask: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(exchange.question)
                .font(.subheadline.weight(.semibold)).foregroundStyle(.canvas)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Color.ink, in: .rect(cornerRadius: 20))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
                .padding(.horizontal, 24)

            if exchange.isThinking {
                ThinkingBlocks().padding(.horizontal, 24)
            } else if let problem = exchange.problem {
                Text(problem).font(.subheadline.weight(.medium)).padding(.horizontal, 24)
            } else {
                answer.transition(.opacity)
            }
        }
        .animation(Motion.standard, value: exchange.isThinking)
    }

    @ViewBuilder private var answer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(exchange.headline).scaledFont(size: 23, weight: .bold, relativeTo: .title2).accessibilityAddTraits(.isHeader)
            Text(exchange.text).font(.subheadline).foregroundStyle(.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(.horizontal, 24)

        if let finance, let picture = AnswerPicture(exchange, finance) {
            StreamField(height: 160) { picture.scene(width: $0, y: 0) } onTap: { _ in }
        }
        if let plan = exchange.plan { PlanRows(plan: plan) }
        if isLast { VStack(spacing: 0) { followUps }.padding(.horizontal, 24) }
    }

    @ViewBuilder private var followUps: some View {
        switch exchange.topic {
        case .afford(let amount, _): question("What if it's \((amount * 2).currencyWhole)?")
        case .spending: link("See spending by month") { SpendingByMonthView() }
        case .bills: link("See all my bills") { BillsPage() }
        case .payoff, .credit: EngineReader { engine in link("Open my payoff plan") { DebtPayoffView(cards: engine.includedAccounts.filter { $0.kind == .creditCard }) } }
        case .goals, .retirement: question(AdvisorView.planQuestion)
        case .month: link("See the next 90 days") { NextDaysView() }
        case nil: EmptyView()
        }
    }

    private func question(_ text: String) -> some View {
        Button { ask(text) } label: { LedgerRow(name: text, showsChevron: true) }.buttonStyle(.pressable)
    }

    private func link(_ text: String, @ViewBuilder to destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) { LedgerRow(name: text, showsChevron: true) }.buttonStyle(.pressable)
    }
}

/// Three small streams bobbing while Budgy works it out.
private struct ThinkingBlocks: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(Array([Color.streamBills, .streamSpending, .streamSaving].enumerated()), id: \.offset) { index, color in
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
                        .offset(y: reduceMotion ? 0 : sin(time * 7 - Double(index)) * 3.5)
                }
            }
        }
        .frame(height: 24)
        .accessibilityElement()
        .accessibilityLabel("Working it out")
    }
}

/// A plan for the next paycheck, and one tap to use it.
private struct PlanRows: View {
    @Environment(\.modelContext) private var context
    @Query private var goals: [Goal]
    var plan: PaycheckPlan
    @State private var isUsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(plan.allocations.enumerated()), id: \.offset) { _, part in
                LedgerRow(name: part.goalName, note: part.reason, value: Double(part.amountPerPaycheck).currencyWhole)
            }
            Button(isUsed ? "Your goals are updated" : "Use this plan", action: use)
                .buttonStyle(StageButtonStyle(isQuiet: isUsed, height: 48))
                .disabled(isUsed)
                .padding(.top, 14)
            Text("Changes what each goal gets per paycheck. No money moves.").font(.footnote).foregroundStyle(.inkSecondary).padding(.top, 8)
        }
        .padding(.horizontal, 24)
        .sensoryFeedback(.success, trigger: isUsed)
    }

    private func use() {
        for part in plan.allocations {
            goals.first { $0.name.localizedCaseInsensitiveCompare(part.goalName) == .orderedSame }?.contributionPerPaycheck = Double(part.amountPerPaycheck)
        }
        try? context.save()
        SyncService.performHousekeeping(context: context)
        isUsed = true
    }
}

/// The numbers behind an answer as one bar splitting into parts. Drawn from what the tools looked up, never from the model's words.
struct AnswerPicture {
    struct Part: Equatable {
        var name: String
        var amount: Double
        var color: Color
    }

    var title: String
    var parts: [Part]
    var total: Double { parts.reduce(0) { $0 + $1.amount } }

    static func opening(_ finance: FinanceContext) -> AnswerPicture {
        let plan = finance.planTotals
        // Before anything is set up, three even streams still say what this is about.
        let isEmpty = plan.bills + plan.spending + plan.saving < 1
        return AnswerPicture(title: "Goes out each month", parts: [
            Part(name: "Bills", amount: isEmpty ? 1 : plan.bills, color: .streamBills), Part(name: "Spending", amount: isEmpty ? 1 : plan.spending, color: .streamSpending),
            Part(name: "Saving", amount: isEmpty ? 1 : plan.saving, color: .streamSaving)
        ].filter { $0.amount > 0 })
    }

    init(title: String, parts: [Part]) {
        self.title = title
        self.parts = parts
    }

    init?(_ exchange: Exchange, _ finance: FinanceContext) {
        let palette = ["blue", "orange", "pink", "teal", "purple", "green"]
        func numbered(_ items: [(String, Double)]) -> [Part] { items.enumerated().map { Part(name: $1.0, amount: $1.1, color: .stream(named: palette[$0 % palette.count])) } }

        if let plan = exchange.plan {
            title = "From each paycheck"
            parts = numbered(plan.allocations.map { ($0.goalName, Double($0.amountPerPaycheck)) })
        } else {
            switch exchange.topic {
            case nil: return nil
            case .month:
                self = .opening(finance)
            case .afford(let amount, let day):
                let days = finance.safeToSpendByDay
                guard amount > 0, !days.isEmpty else { return nil }
                let free = max(days[min(max(day, 1), days.count - 1)], 0)
                if free >= amount {
                    title = "Safe to spend"
                    parts = [Part(name: "This", amount: amount, color: .stream(named: "orange")), Part(name: "Still free", amount: free - amount, color: .streamFree)]
                } else {
                    title = "What it costs"
                    parts = [Part(name: "You have", amount: free, color: .streamSpending), Part(name: "Short", amount: amount - free, color: .streamBills)]
                }
            case .spending(let period):
                let names = ["thisPaycheck": "Since payday", "lastPaycheck": "Last paycheck", "thisMonth": "Spent this month", "lastMonth": "Spent last month", "last90Days": "Spent in 90 days"]
                title = names[period] ?? "Spent"
                parts = (finance.spendingByPeriod[period] ?? []).map { Part(name: $0.category, amount: $0.amount, color: .stream(named: finance.groupColors[$0.category] ?? "")) }
            case .goals:
                title = "To goals each paycheck"
                parts = numbered(finance.goals.map { ($0.name, $0.perPaycheck) })
            case .bills:
                title = "Bills this month"
                parts = finance.planBills.enumerated().map { Part(name: $1.name, amount: $1.amount, color: $0 % 2 == 0 ? .streamBills : .stream(named: "brown")) }
            case .retirement:
                title = "Roth IRA limit"
                parts = [Part(name: "Put in", amount: finance.rothYTD, color: .streamSaving), Part(name: "Room left", amount: max(finance.rothLimit - finance.rothYTD, 0), color: .streamFree)]
            case .credit:
                title = "Owed on cards"
                parts = numbered(finance.cards.map { ($0.name, $0.balance) })
            case .payoff(let added):
                guard !finance.debts.isEmpty else { return nil }
                title = "Each month to your cards"
                parts = [Part(name: "Minimums", amount: finance.debts.reduce(0) { $0 + $1.minimum }, color: .streamMore), Part(name: "Extra now", amount: finance.debtExtra, color: .streamSaving), Part(name: "Add", amount: added, color: .stream(named: "pink"))]
            }
        }
        // The biggest few get a stream. The rest share one.
        parts = parts.filter { $0.amount > 0.5 }.enumerated().sorted { title.hasPrefix("Each month") ? $0.offset < $1.offset : $0.element.amount > $1.element.amount }.map(\.element)
        if parts.count > 5 {
            let rest = parts[4...].reduce(0) { $0 + $1.amount }
            parts = Array(parts.prefix(4)) + [Part(name: "Other", amount: rest, color: .streamMore)]
        }
        if parts.isEmpty { return nil }
    }

    /// `runsOff` lets the streams spread past the edges of the screen, for the opening page.
    func scene(width fullWidth: Double, y: Double, runsOff: Bool = false) -> StreamScene {
        let width = fullWidth - 48
        let tops = StreamMath.proportional(parts.map(\.amount), start: 24, width: width)
        let landings = runsOff ? StreamMath.proportional(parts.map { _ in 1 }, start: -10, width: fullWidth + 20, gap: 10)
            : StreamMath.roomy(parts.map(\.amount), start: 24, width: width, gap: 8, minimum: min(60, width / Double(max(parts.count, 1)) - 8))
        let bar = runsOff ? 14.0 : 28.0
        let ribbons = parts.enumerated().map { index, part in
            Ribbon(
                id: "\(index)-\(part.name)", x0: tops[index].start, w0: tops[index].width, y0: y + bar, x1: landings[index].start, w1: landings[index].width, y1: y + (runsOff ? 126 : 104),
                tail: runsOff ? 64 : 54, color: part.color, title: part.name, value: runsOff ? nil : part.amount.currencyWhole, labelY: y + (runsOff ? 160 : 130),
                isPale: part.color == .streamFree, accessibilityLabel: "\(part.name), \(part.amount.currencyWhole)", fitsTitle: true
            )
        }
        return StreamScene(source: StreamSource(x: 24, width: width, y: y, height: bar, title: runsOff ? "" : title, value: runsOff ? "" : total.currencyWhole), ribbons: ribbons, height: y + (runsOff ? 190 : 160))
    }
}
