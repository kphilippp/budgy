import SwiftUI
import SwiftData
import AuthenticationServices

/// First-run setup: welcome → Sign in with Apple → bank → which deposit is pay → how much → how a month works → what you keep →
/// saving first → what Safe to Spend is → how cards fit with it → their two dates → reminders → your first Safe to Spend. Skip opens the app from any step. One set of streams runs underneath and changes shape with every answer.
/// Debug builds add a Testing menu in the top-right corner.
struct OnboardingView: View {
    var body: some View {
        EngineReader { engine in
            SetupFlow(data: SetupData(engine: engine))
        }
        .background { BudgyBackground() }
    }
}

/// What setup knows so far, worked out once per change, so a drag never waits on math.
private struct SetupData {
    var schedule: PaySchedule?
    /// Deposits that could be pay, likeliest first.
    var sources: [PaySource]
    /// How the deposits Budgy takes for pay start, if there are any.
    var detectedRule: String?
    /// The usual check from what the bank has shown, or 0 if it hasn't shown any.
    var detectedPay: Double
    /// The latest payday the bank has shown.
    var detectedPayday: Date?
    var basePaycheck: Double
    var income: Double
    var bills: Double
    /// Held back for bills Budgy found that nobody has confirmed yet.
    var found: Double
    var accounts: Int
    var purchases: Int
    var safe: SafeToSpendResult
    var safeToSpend: Double { safe.amount }
    var safeUntil: Date { safe.untilDate }
    var cash: Double
    /// Set aside for cards.
    var owed: Double
    /// The fullest first.
    var cards: [CardPlan]

    init(engine: FinanceEngine) {
        schedule = engine.schedule
        sources = Array(engine.paySources.prefix(4))
        detectedRule = engine.paychecks.first.map { PaycheckRule.start(of: $0) }
        detectedPay = engine.detectedPaycheck ?? 0
        detectedPayday = engine.paychecks.first?.date
        basePaycheck = engine.basePaycheck
        income = engine.monthlyIncome
        bills = engine.streamPlan().billsTotal
        accounts = engine.includedAccounts.count
        purchases = engine.includedTransactions.count { $0.kind == .expense }
        safe = engine.safeToSpend()
        found = safe.foundReserve
        cash = safe.cash
        owed = safe.cardOwed
        cards = engine.cardPlans
    }
}

private struct SetupFlow: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(Tour.self) private var tour
    @Environment(\.modelContext) private var context
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Query private var items: [PlaidItem]
    @AppStorage(SettingsKeys.faceIDEnabled) private var faceID = false
    @AppStorage(SettingsKeys.notificationsEnabled) private var notifications = false

    enum Step: String, CaseIterable {
        case welcome, account, bank, source, pay, month, keep, first, safe, card, dates, reminders, done
        var number: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }

    var data: SetupData

    @State private var step = Step.welcome
    /// Steps already passed, for Back. Some are skipped when they'd have nothing to ask.
    @State private var history: [Step] = []
    @State private var isForward = true

    @State private var connecting: Connection?
    @State private var bankError: String?

    /// Answers, once given. Until then each step shows what Budgy already knows.
    @State private var pickedRule: String?
    @State private var pay: Double?
    @State private var frequency: Frequency?
    @State private var payday: Date?
    @State private var keepRate: Double?
    @State private var drag: Drag?
    @State private var isTypingPay = false
    @State private var typedPay: Double?
    /// The card whose limit is being typed.
    @State private var limitCard: Account?
    @State private var typedLimit: Double?
    @State private var hasChosenKeep = false

    @State private var shownAmount = 0.0

    private enum Connection { case bank, demo }

    private struct Drag {
        var start: Double
        /// Where the finger has it now, before rounding, so the stream never moves in jumps.
        var value: Double
    }

    /// At the largest text sizes the page scrolls, so steppers take over from dragging.
    private var usesSteppers: Bool { typeSize.isAccessibilitySize || verticalSize == .compact }

    var body: some View {
        VStack(spacing: 0) {
            header
            StreamStage(step: step, isForward: isForward, landsOpening: step == .welcome, scene: scene, onDrag: onDrag, grip: grip) {
                words
            } controls: {
                VStack(spacing: 2) { controls }
            }
        }
        .alert("Your usual paycheck", isPresented: $isTypingPay) {
            TextField("Amount after taxes", value: $typedPay, format: .number)
                .keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Set") { if let typedPay, typedPay > 0 { pay = typedPay } }
        }
        .alert(limitCard.map { "\($0.name) limit" } ?? "", isPresented: Binding(get: { limitCard != nil }, set: { if !$0 { limitCard = nil } }), presenting: limitCard) { card in
            TextField("Credit limit", value: $typedLimit, format: .number).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Set") { if let typedLimit, typedLimit > 0 { card.creditLimit = typedLimit; try? context.save() } }
        }
        #if DEBUG
        // `-BudgyOnboardingStep keep` (any step name) opens that step, for design review.
        .onAppear {
            if let name = UserDefaults.standard.string(forKey: "BudgyOnboardingStep"), let start = Step(rawValue: name), start != .welcome { step = start; history = [.welcome] }
        }
        #endif
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            Button("Back", systemImage: "chevron.left") {
                if let previous = history.popLast() { show(previous, isForward: false) }
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .opacity(history.isEmpty ? 0 : 1)
            .disabled(history.isEmpty)
            Capsule()
                .fill(Color.hairline)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(Color.streamSpending).frame(width: proxy.size.width * Double(step.number) / Double(Step.done.number))
                    }
                }
                .opacity(step == .welcome ? 0 : 1)
                .accessibilityElement()
                .accessibilityLabel("Step \(step.number) of \(Step.done.number)")
                .accessibilityHidden(step == .welcome)
            trailing
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    /// Skip, once there's an account to skip into. The last step's own button already opens the app.
    @ViewBuilder private var trailing: some View {
        switch step {
        case .welcome, .account:
            #if DEBUG
            TestingMenu(isWorking: connecting == .demo, skip: { finish() }) { Task { await useLocalDemo() } }
            #else
            Color.clear.frame(width: 44, height: 44)
            #endif
        case .done: Color.clear.frame(width: 44, height: 44)
        default:
            Button("Skip", action: skip)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.inkSecondary)
                .frame(minWidth: 52, minHeight: 44)
                .contentShape(.rect)
                .disabled(connecting != nil)
                .accessibilityHint("Opens Budgy now. You can set the rest up later in Settings.")
        }
    }

    // MARK: Words

    @ViewBuilder private var words: some View {
        switch step {
        case .welcome:
            StageTitle("Every paycheck goes somewhere.", detail: "See where, and what's left for you.")
                .padding(.top, 44)
        case .account:
            VStack(alignment: .leading, spacing: 18) {
                StageTitle("Keep your budget safe", detail: "New to Budgy or coming back, it's the same button.")
                promise("Backed up", "Switch phones or delete the app and nothing's lost.")
                promise("Your bank login stays with your bank", "Banks connect through Plaid. Budgy never sees your password.")
                promise("Private", "No ads, no tracking, and your data is never sold. Apple can hide your email too.")
            }
        case .bank:
            VStack(alignment: .leading, spacing: 10) {
                StageTitle("Let your money flow in", detail: "Connect checking, savings, and cards. Your password stays with your bank.")
                if let bankError {
                    Label(bankError, systemImage: "exclamationmark.circle.fill").font(.subheadline).foregroundStyle(.negative)
                }
            }
        case .source:
            VStack(alignment: .leading, spacing: 10) {
                StageTitle("Which one is your paycheck?", detail: "Budgy goes by the name, so short weeks and overtime still count.")
                PaySourceList(sources: data.sources, selection: pickedRule ?? data.detectedRule) { source in
                    withAnimation(Motion.quick) { pickedRule = source.rule }
                }
            }
        case .pay: payWords
        case .month:
            VStack(alignment: .leading, spacing: 14) {
                StageTitle("How it works")
                promise("Your pay adds up", "\(checks == 1 ? "One paycheck" : "\(checks.formatted(.number)) paychecks") of \(data.basePaycheck.currencyWhole) \(checks == 1 ? "makes" : "make") a \(data.income.currencyWhole) month.")
                promise("Bills come out", data.bills >= 0.5 ? "Budgy sees \(data.bills.currencyWhole) of them so far. Add any it missed on Today." : "Rent, phone, insurance. Add yours on Today, and that money is held back.")
                promise("You pick what to keep", "Next, we'll choose how much you want to save.")
            }
        case .keep: keepWords
        case .first: firstWords
        case .safe:
            VStack(alignment: .leading, spacing: 14) {
                StageTitle("Your one number: Safe to Spend", detail: "It's the big number on Today: what you can spend before your next payday.")
                promise("What's taken out first", "Bills due before payday, what you owe on cards, your savings, and a cushion.")
                promise("It goes payday to payday", data.schedule == nil ? "When a paycheck lands, it starts fresh." : "Your next payday is \(day(data.safeUntil)). When that paycheck lands, it starts fresh.")
                promise("The \(cushion) cushion", "Money Budgy leaves in checking, so a surprise doesn't overdraw you. It's yours, just not counted. Change it in Settings.")
            }
        case .card: cardWords
        case .dates: datesWords
        case .reminders:
            VStack(alignment: .leading, spacing: 14) {
                StageTitle("Two last things", detail: "Change either one later in Settings.")
                VStack(spacing: 0) {
                    Toggle("Remind me about bills and payday", isOn: $notifications)
                        .padding(.vertical, 10)
                        .onChange(of: notifications) { _, on in
                            Task {
                                if on { notifications = await NotificationService.shared.requestAuthorization() }
                                SyncService.performHousekeeping(context: context)
                            }
                        }
                    Divider().overlay(Color.hairline)
                    Toggle("Lock Budgy with Face ID", isOn: $faceID)
                        .padding(.vertical, 10)
                }
                .font(.callout.weight(.semibold))
            }
        case .done: doneWords
        }
    }

    private func promise(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout.weight(.bold))
            Text(detail).font(.subheadline).foregroundStyle(.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var payWords: some View {
        VStack(alignment: .leading, spacing: 10) {
            StageTitle("What lands on each payday?",
                       detail: data.detectedPay > 0 ? "This is your usual check. Change it if that looks off." : "Your usual paycheck after taxes, without overtime.")
            Button { typedPay = payAmount > 0 ? payAmount : nil; isTypingPay = true } label: {
                MoneyText(payAmount > 0 ? payAmount : SetupStreams.pay(at: payPosition), size: 60)
                    .foregroundStyle(payAmount > 0 ? Color.ink : .inkTertiary)
                    // Rolling digits can't keep up with a finger.
                    .transaction { if drag != nil { $0.animation = nil } }
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(payAmount > 0 ? "Paycheck, \(payAmount.currencyWhole)" : "Paycheck, not set")
            .accessibilityHint("Type an exact amount")
            .accessibilityAdjustableAction { nudgePay(by: $0 == .increment ? 0.02 : -0.02) }
            if usesSteppers {
                Stepper("Paycheck") { nudgePay(by: 0.02) } onDecrement: { nudgePay(by: -0.02) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { frequencyMenu; paydayPicker }
                VStack(alignment: .leading, spacing: 10) { frequencyMenu; paydayPicker }
            }
        }
    }

    private var frequencyMenu: some View {
        Menu {
            Picker("How often", selection: Binding(get: { payFrequency }, set: { frequency = $0 })) {
                ForEach([Frequency.weekly, .biweekly, .semimonthly, .monthly]) { Text($0.displayName).tag($0) }
            }
        } label: {
            MenuPill(payFrequency.displayName)
        }
        .fixedSize()
        .accessibilityLabel("How often you're paid, \(payFrequency.displayName)")
    }

    /// Only asked when the bank hasn't already shown which days you're paid.
    @ViewBuilder private var paydayPicker: some View {
        if data.detectedPay == 0 {
            HStack(spacing: 4) {
                Text("Last paid").font(.subheadline).foregroundStyle(.inkSecondary).fixedSize()
                DatePicker("Last payday", selection: Binding(get: { payday ?? data.schedule?.anchorPayDate ?? .now }, set: { payday = $0 }), in: ...Date.now, displayedComponents: .date)
                    .labelsHidden()
            }
        }
    }

    private var keepWords: some View {
        VStack(alignment: .leading, spacing: 10) {
            StageTitle("How much do you want to keep?", detail: usesSteppers ? "" : "Drag left to keep more, right to spend more.")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MoneyText(split.kept, size: 52).transaction { if drag != nil { $0.animation = nil } }
                Text("a month").font(.callout.weight(.semibold)).foregroundStyle(.inkSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Keep each month")
            .accessibilityValue("\(split.kept.currencyWhole), \(rateText)")
            .accessibilityAdjustableAction { nudgeKeep(by: $0 == .increment ? 0.01 : -0.01) }
            Text("\(rateText) of your pay. Leaves about \((split.left / 30).currencyWhole) a day to spend.")
                .font(.callout)
                .foregroundStyle(.inkSecondary)
                .monospacedDigit()
            if usesSteppers {
                Stepper("Keep") { nudgeKeep(by: 0.01) } onDecrement: { nudgeKeep(by: -0.01) }
            }
        }
    }

    private var firstWords: some View {
        let amount = data.basePaycheck * split.limited(split.rate)
        return VStack(alignment: .leading, spacing: 14) {
            StageTitle("Saving happens first")
            if amount >= 1 {
                promise("Each payday, move \(amount.currencyWhole)", "Budgy reminds you as soon as your paycheck lands.")
                promise("You move it, at your bank", "Budgy only does the math. It never moves your money.")
                promise("Then spend without guilt", "Your savings are already set aside, so what's left is yours to use.")
            } else {
                promise("Nothing to move yet", "You chose to keep $0. Raise it whenever you're ready, in Settings under Help.")
                promise("How it will work", "Each payday Budgy tells you how much to move to savings, before you spend. You move it at your bank.")
            }
        }
    }

    /// Paydays set how long Safe to Spend lasts. A card's due date never does: its money is held back from the day of the purchase.
    private var cardWords: some View {
        let dated = data.cards.filter { $0.due != nil }.min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        return VStack(alignment: .leading, spacing: 14) {
            StageTitle("How your credit card fits in")
            promise("It counts the day you buy", "Spend $60 on your card and Safe to Spend drops $60 that day. Budgy holds that $60 for the card bill.")
            promise("Only payday resets it", "Safe to Spend runs until your next payday\(data.schedule == nil ? "" : ", \(day(data.safeUntil))"). Your card's due date doesn't change it.")
            if let card = dated, let due = card.due, data.schedule != nil {
                promise("Due before or after payday, it's covered", "\(card.card.name) is due \(day(due)). That money is already held back, so paying it won't lower your number again.")
            } else {
                promise("Due before or after payday, it's covered", "The money is already held back, so paying the card won't lower your number again.")
            }
        }
    }

    private var cushion: String { (data.schedule?.checkingBuffer ?? 500).currencyWhole }

    private func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }

    private var datesWords: some View {
        VStack(alignment: .leading, spacing: 14) {
            StageTitle("Two dates help your credit", detail: "Both are on your card's statement.")
            promise("The day it closes", "What you owe that day is usually what credit bureaus see. Stay under 30% of your limit.")
            promise("The day it's due", "Pay by then and there's no interest and no late mark.")
            ForEach(data.cards.prefix(3)) { plan in
                VStack(alignment: .leading, spacing: 6) {
                    if data.cards.count > 1 { Text(plan.card.name).font(.subheadline.weight(.bold)).lineLimit(1) }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { cardMenus(plan.card) }
                        VStack(alignment: .leading, spacing: 8) { cardMenus(plan.card) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func cardMenus(_ card: Account) -> some View {
        dayMenu("Closes", day: Binding(get: { card.statementClosingDay }, set: { card.statementClosingDay = $0; try? context.save() }), card: card)
        dayMenu("Due", day: Binding(get: { card.paymentDueDay }, set: { card.paymentDueDay = $0; try? context.save() }), card: card)
        if card.creditLimit <= 0 {
            Button { typedLimit = nil; limitCard = card } label: { MenuPill("Limit") }.accessibilityLabel("Set the limit on \(card.name)")
        }
    }

    private func dayMenu(_ title: String, day: Binding<Int>, card: Account) -> some View {
        Menu {
            Picker(title, selection: day) {
                Text("I'm not sure").tag(0)
                ForEach(1...31, id: \.self) { Text("The \($0.ordinal)").tag($0) }
            }
        } label: {
            MenuPill(day.wrappedValue == 0 ? "\(title) on…" : "\(title) the \(day.wrappedValue.ordinal)")
        }
        .fixedSize()
        .accessibilityLabel("\(card.name) \(title.lowercased()) \(day.wrappedValue == 0 ? "day, not set" : "on the \(day.wrappedValue.ordinal)")")
    }

    private var rateText: String { split.limited(split.rate).formatted(.percent.precision(.fractionLength(0))) }

    @ViewBuilder private var doneWords: some View {
        let name = accounts.currentUser?.firstName
        VStack(alignment: .leading, spacing: 10) {
            if data.accounts > 0 {
                let title = data.safeToSpend < 0 ? "you're short" : "you can spend"
                StageTitle(name.map { "\($0), \(title)" } ?? title.prefix(1).uppercased() + title.dropFirst())
                MoneyText(shownAmount, size: 64).foregroundStyle(shownAmount < 0 ? Color.negative : .ink)
                Text(data.safeToSpend < 0
                     ? "until payday, \(data.safeUntil.formatted(.dateTime.month(.wide).day())). More is spoken for than you have in checking."
                     : "until payday, \(data.safeUntil.formatted(.dateTime.month(.wide).day())). Here's how your checking splits up.")
                    .font(.callout)
                    .foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = SafeToSpendResult.foundNote(data.found)
                    ?? (data.bills < 0.5 ? "Add rent and your other bills on Today, so that money is held back too." : nil) {
                    Text(note)
                        .font(.callout.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                StageTitle(name.map { "You're all set, \($0)" } ?? "You're all set", detail: "Connect a bank from Accounts whenever you're ready, and Budgy will show what's safe to spend.")
            }
        }
        // The number counting up is the payoff of setup.
        .onAppear {
            withAnimation(Motion.animation(Motion.gentle.delay(0.35), reduceMotion: reduceMotion)) { shownAmount = data.safeToSpend }
            if data.accounts > 0 { Haptics.success() }
        }
        .onChange(of: data.safeToSpend) { _, amount in withAnimation(Motion.gentle) { shownAmount = amount } }
    }

    // MARK: Buttons

    @ViewBuilder private var controls: some View {
        // Where the page scrolls, buttons sit below the streams instead of on them.
        let onStream = !usesSteppers
        switch step {
        case .welcome:
            Button("Get started") {
                // Already signed in (setup was interrupted): carry on from the bank.
                advance(to: accounts.isSignedIn ? .bank : .account)
            }
            .buttonStyle(StageButtonStyle(isOnStream: onStream))
        case .account:
            AppleSignInButton(isOnStream: onStream) { isNewUser in
                // Someone who has used Budgy before already set all this up.
                if isNewUser { advance(to: .bank) } else { finish() }
            }
        case .bank:
            if items.isEmpty {
                Button { Task { await connectBank() } } label: {
                    if connecting == .bank { ProgressView().tint(.canvas) } else { Text("Connect a bank") }
                }
                .buttonStyle(StageButtonStyle())
                .disabled(connecting != nil)
                HStack(spacing: 0) {
                    Button(connecting == .demo ? "Loading…" : "Try sample data") { Task { await connectDemo() } }
                    Button("Not now") { advance(to: .pay) }
                }
                .buttonStyle(StageLinkStyle())
                .disabled(connecting != nil)
            } else {
                Button("Continue") { advance(to: data.sources.isEmpty ? .pay : .source) }
                    .buttonStyle(StageButtonStyle(isOnStream: onStream))
                Button(connecting == .bank ? "Connecting…" : "Connect another") { Task { await connectBank() } }
                    .buttonStyle(StageLinkStyle(isOnStream: onStream))
                    .disabled(connecting != nil)
            }
        case .source:
            Button("Continue") {
                if let source = data.sources.first(where: { $0.rule == pickedRule ?? data.detectedRule }) {
                    SyncService.usePaycheck(source, context: context)
                    pay = nil
                    frequency = nil
                }
                advance(to: .pay)
            }
            .buttonStyle(StageButtonStyle(isOnStream: onStream))
            .disabled((pickedRule ?? data.detectedRule) == nil)
            Button("None of these") { advance(to: .pay) }
                .buttonStyle(StageLinkStyle(isOnStream: onStream))
        case .pay:
            Button(payAmount > 0 ? "Continue" : "Not now") {
                savePay()
                // With no paycheck there's nothing to split yet.
                advance(to: payAmount > 0 ? .month : .safe)
            }
            .buttonStyle(StageButtonStyle(isOnStream: onStream))
        case .month:
            Button("Continue") { advance(to: .keep) }.buttonStyle(StageButtonStyle())
        case .keep:
            Button("Continue") {
                data.schedule?.savingsRate = split.limited(split.rate)
                hasChosenKeep = true
                try? context.save()
                advance(to: .first)
            }
            .buttonStyle(StageButtonStyle())
        case .first:
            Button("Continue") { advance(to: .safe) }.buttonStyle(StageButtonStyle())
        case .safe:
            Button("Continue") { advance(to: cardStep) }.buttonStyle(StageButtonStyle())
        case .card:
            Button("Continue") { advance(to: .dates) }.buttonStyle(StageButtonStyle())
        case .dates:
            Button("Continue") { advance(to: .reminders) }.buttonStyle(StageButtonStyle())
        case .reminders:
            Button("Continue") { advance(to: .done) }.buttonStyle(StageButtonStyle())
        case .done:
            Button("Show me my month") { finish(showsTour: true) }.buttonStyle(StageButtonStyle())
        }
    }

    // MARK: Streams

    private func scene(_ space: StageSpace) -> StreamScene {
        switch step {
        case .welcome: SetupStreams.welcome(space)
        case .account: SetupStreams.account(space)
        case .bank: SetupStreams.banks(items.map { .init(id: $0.itemID, name: $0.institutionName) }, found: found, space)
        case .source: SetupStreams.source(data.sources.first { $0.rule == pickedRule ?? data.detectedRule }, space)
        case .pay:
            SetupStreams.pay(position: drag?.value ?? payPosition, monthly: payAmount * Double(checks), checks: checks,
                             isSet: payAmount > 0, isHeld: drag != nil, space)
        case .month: SetupStreams.month(split, space)
        case .keep: SetupStreams.split(split, isHeld: drag != nil, space)
        case .first: SetupStreams.split(paydaySplit, title: "Each payday", space)
        case .safe: SetupStreams.safe(nil, space)
        case .card: SetupStreams.card(cash: data.cash, owed: data.owed, space)
        case .dates: SetupStreams.credit(data.cards, space)
        case .reminders: SetupStreams.split(split, space)
        // The same money as the number above it, not the month's plan.
        case .done: data.accounts > 0 ? SetupStreams.safe(data.safe, space) : SetupStreams.split(split, space)
        }
    }

    private func grip(_ space: StageSpace) -> CGPoint? { step == .keep && split.hasIncome ? SetupStreams.edge(split, space) : nil }

    private var found: String {
        guard !items.isEmpty else { return "" }
        guard data.accounts > 0 else { return "Getting your accounts…" }
        let accounts = "\(data.accounts) \(data.accounts == 1 ? "account" : "accounts")"
        return data.purchases > 0 ? "\(accounts), \(data.purchases) \(data.purchases == 1 ? "purchase" : "purchases")" : accounts
    }

    private var onDrag: ((Double?, StageSpace) -> Void)? {
        switch step {
        case .pay:
            { distance, space in
                if let distance {
                    let start = drag?.start ?? payPosition
                    drag = Drag(start: start, value: min(max(start + distance / (space.inner * 1.6), 0), 1))
                } else if let held = drag {
                    pay = SetupStreams.pay(at: held.value)
                    drag = nil
                }
            }
        case .keep where split.hasIncome:
            { distance, space in
                if let distance {
                    let start = drag?.start ?? split.limited(split.rate)
                    // The edge stays exactly under the finger.
                    drag = Drag(start: start, value: split.limited(start - distance / space.inner))
                } else if let held = drag {
                    keepRate = split.limited((held.value * 100).rounded() / 100)
                    drag = nil
                }
            }
        default: nil
        }
    }

    // MARK: Answers

    private var payAmount: Double {
        if step == .pay, let drag { return SetupStreams.pay(at: drag.value) }
        return pay ?? data.basePaycheck
    }
    private var payPosition: Double { SetupStreams.position(ofPay: (pay ?? data.basePaycheck) > 0 ? pay ?? data.basePaycheck : 2_000) }
    private var payFrequency: Frequency { frequency ?? data.schedule?.frequency ?? .biweekly }
    private var checks: Int { FinanceEngine.paychecksPerMonth(payFrequency) }

    private var split: SetupStreams.Split {
        SetupStreams.Split(income: data.income, bills: data.bills, rate: (step == .keep ? drag?.value : nil) ?? keepRate ?? data.schedule?.savingsRate ?? 0)
    }

    /// The same split, for one paycheck.
    private var paydaySplit: SetupStreams.Split {
        SetupStreams.Split(income: data.basePaycheck, bills: data.bills / Double(max(checks, 1)), rate: split.limited(split.rate))
    }

    /// Cards are only explained to someone who has one connected.
    private var cardStep: Step { data.cards.isEmpty ? .reminders : .card }

    private func nudgePay(by amount: Double) {
        withAnimation(Motion.quick) { pay = SetupStreams.pay(at: payPosition + amount) }
    }

    private func nudgeKeep(by amount: Double) {
        withAnimation(Motion.quick) { keepRate = split.limited(((split.limited(split.rate) + amount) * 100).rounded() / 100) }
    }

    /// Leaves no schedule behind when the question is skipped, so Budgy can still work it out from the bank.
    private func savePay() {
        guard payAmount > 0 else { return }
        let schedule = data.schedule ?? {
            let new = PaySchedule(employerName: "Paycheck", frequency: payFrequency, anchorPayDate: .now, estimatedAmount: 0)
            context.insert(new)
            return new
        }()
        if let pay {
            if data.detectedPay > 0 {
                // Only overrule the bank when the answer really is different.
                schedule.baseAmountOverride = abs(pay - data.detectedPay) < 1 ? 0 : pay
            } else {
                schedule.estimatedAmount = pay
            }
        }
        schedule.frequency = payFrequency
        // The bank knows which day it was. It beats a date typed in before connecting.
        if let day = data.detectedPayday ?? payday { schedule.anchorPayDate = day }
        try? context.save()
    }

    // MARK: Moving on

    private func advance(to next: Step) {
        // Signing in can't be undone with Back.
        history = step == .account ? [.welcome] : history + [step]
        show(next, isForward: true)
    }

    private func show(_ next: Step, isForward: Bool) {
        // Set the direction first so the new words come from the right side.
        self.isForward = isForward
        drag = nil
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { step = next }
    }

    /// Opens the app with Budgy's best guesses. Nothing is set aside for savings until it's asked for.
    private func skip() {
        if pay != nil { savePay() }
        if !hasChosenKeep {
            UserDefaults.standard.set(true, forKey: SettingsKeys.skippedSavings)
            data.schedule?.savingsRate = 0
        }
        finish()
    }

    private func finish(showsTour: Bool = false) {
        SampleData.ensureDefaultCategories(context: context)
        SyncService.performHousekeeping(context: context)
        SyncService.pinMonthStart(engine: .fetch(from: context), context: context)
        // Before the app appears, so a new paycheck waits for the walkthrough.
        if showsTour { tour.start(hasCard: !data.cards.isEmpty) }
        withAnimation(Motion.gentle) { accounts.completeOnboarding() }
    }

    private func connectBank() async {
        connecting = .bank
        bankError = nil
        defer { connecting = nil }
        do {
            let connected = try await sync.connectBank(investments: false, context: context) { url in
                _ = try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "budgy")
            }
            if connected == nil { bankError = "No bank was connected. Try again, or skip for now." }
        } catch {
            bankError = error.localizedDescription
        }
    }

    private func connectDemo() async {
        connecting = .demo
        await sync.connectDemoBank(context: context)
        connecting = nil
    }

    #if DEBUG
    /// A local profile with the Demo Bank, for design review. Never talks to the server.
    private func useLocalDemo() async {
        accounts.useLocalDemoProfile()
        await connectDemo()
        finish()
    }
    #endif
}

/// A small menu that reads as part of the sentence around it.
private struct MenuPill: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 6) {
            Text(text).multilineTextAlignment(.leading)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(.inkSecondary)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(minHeight: 36)
        .background(Color.surface, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.hairline) }
        .contentShape(.rect(cornerRadius: 18))
    }
}

// MARK: - Testing shortcut (Debug builds only)

#if DEBUG
private struct TestingMenu: View {
    var isWorking: Bool
    var skip: () -> Void
    var useDemo: () -> Void

    var body: some View {
        Menu("Testing", systemImage: "hammer.fill") {
            Button("Use Local Demo Profile", systemImage: "testtube.2", action: useDemo)
            Button("Skip Onboarding", systemImage: "forward.end", action: skip)
        }
        .labelStyle(.iconOnly)
        .font(.subheadline)
        .foregroundStyle(.inkTertiary)
        .frame(width: 44, height: 44)
        .disabled(isWorking)
        .accessibilityHint("Skip setup, or use a local demo profile with the Demo Bank")
    }
}
#endif
