import SwiftUI
import SwiftData
import AuthenticationServices

/// First-run setup: welcome → Sign in with Apple → connect bank → budget month → saving plan →
/// preferences → done. Debug builds add a Testing menu in the bottom-right corner.
struct OnboardingView: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.themeColor) private var themeColor

    enum Step: Int, CaseIterable {
        case welcome, account, bank, budget, savings, preferences, done
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var step: Step = .welcome
    /// Next slides content left, Back slides it right, so the motion matches the button.
    @State private var isMovingForward = true
    /// The welcome entrance plays once; returning with Back shows it at rest.
    @State private var welcomeHasPlayed = false
    @State private var isWorking = false

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let lead: Edge = isMovingForward ? .trailing : .leading
        let trail: Edge = isMovingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: lead).combined(with: .opacity),
            removal: .move(edge: trail).combined(with: .opacity)
        )
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                if step != .welcome {
                    header
                }
                Group {
                    switch step {
                    case .welcome:
                        WelcomeStep(playsEntrance: !welcomeHasPlayed) {
                            // Already signed in (setup was interrupted): carry on from the bank step.
                            advance(to: accounts.isSignedIn ? .bank : .account)
                        }
                        .onAppear { welcomeHasPlayed = true }
                    case .account:
                        AccountStep { isNewUser in
                            // Someone who has used Budgy before already set all this up.
                            if isNewUser { advance(to: .bank) } else { finish() }
                        }
                    case .bank:
                        BankStep { advance(to: .budget) }
                    case .budget:
                        BudgetMonthStep { advance(to: .savings) }
                    case .savings:
                        SavingsPlanStep { advance(to: .preferences) }
                    case .preferences:
                        PreferencesStep { advance(to: .done) }
                    case .done:
                        DoneStep { finish() }
                    }
                }
                .transition(stepTransition)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            #if DEBUG
            TestingMenu(isWorking: isWorking) {
                finish()
            } useDemo: {
                Task { await useLocalDemo() }
            }
            .padding(.trailing, 20)
            .padding(.bottom, 12)
            #endif
        }
        .budgyCanvas()
        #if DEBUG
        // `-BudgyOnboardingStep account` (any step name) opens that step, for design review.
        .onAppear {
            if let name = UserDefaults.standard.string(forKey: "BudgyOnboardingStep"),
               let start = Step.allCases.first(where: { "\($0)" == name }) {
                step = start
            }
        }
        #endif
    }

    private var header: some View {
        HStack {
            Button("Back", systemImage: "chevron.left") {
                if let previous = Step(rawValue: step.rawValue - 1) { advance(to: previous) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .opacity(step == .done ? 0 : 1)
            Spacer()
            HStack(spacing: 6) {
                ForEach(Step.allCases.dropFirst(), id: \.self) { item in
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? AnyShapeStyle(themeColor) : AnyShapeStyle(.quaternary))
                        .frame(width: item == step ? 22 : 8, height: 8)
                }
            }
            .animation(Motion.standard, value: step)
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue) of \(Step.allCases.count - 1)")
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func advance(to next: Step) {
        // Set the direction first so the leaving step exits the right way.
        isMovingForward = next.rawValue > step.rawValue
        withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) { step = next }
    }

    private func finish() {
        SampleData.ensureDefaultCategories(context: context)
        SyncService.performHousekeeping(context: context)
        withAnimation(Motion.gentle) { accounts.completeOnboarding() }
    }

    #if DEBUG
    /// A local profile with the Demo Bank, for design review. Never talks to the server.
    private func useLocalDemo() async {
        isWorking = true
        accounts.useLocalDemoProfile()
        await sync.connectDemoBank(context: context)
        isWorking = false
        finish()
    }
    #endif
}

// MARK: - Testing shortcut (Debug builds only)

#if DEBUG
private struct TestingMenu: View {
    var isWorking: Bool
    var skip: () -> Void
    var useDemo: () -> Void

    var body: some View {
        Menu {
            Button("Use Local Demo Profile", systemImage: "testtube.2", action: useDemo)
            Button("Skip Onboarding", systemImage: "forward.end", action: skip)
        } label: {
            if isWorking {
                ProgressView().frame(width: 20, height: 20)
            } else {
                Label("Testing", systemImage: "hammer.fill")
                    .font(.caption.weight(.semibold))
            }
        }
        .buttonStyle(.glass)
        .disabled(isWorking)
        .accessibilityHint("Skip setup, or use a local demo profile with the Demo Bank")
    }
}
#endif

// MARK: - Steps

private struct StepLayout<Content: View, Footer: View>: View {
    var systemImage: String
    var title: String
    var subtitle: String
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.themeColor) private var themeColor

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    IconBadge(systemImage: systemImage, color: themeColor, size: 64)
                        .padding(.top, 24)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.display(.largeTitle))
                        Text(subtitle).font(.body).foregroundStyle(.secondary)
                    }
                    content
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 64) // room for the Testing button
        }
    }
}

private struct PrimaryButton: View {
    var title: String
    var isEnabled = true
    var isWorking = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isWorking { ProgressView() } else { Text(title).font(.headline) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .foregroundStyle(.white)
        .controlSize(.large)
        .disabled(!isEnabled || isWorking)
    }
}

/// Fades and lifts an element into place as part of a first-run entrance.
private struct Reveal: ViewModifier {
    var isShown: Bool
    var delay: Double
    var rise: CGFloat
    var scale: CGFloat = 1
    var reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : rise)
            .scaleEffect(isShown || reduceMotion ? 1 : scale)
            // Under Reduce Motion the group appears together with a short fade.
            .animation(reduceMotion ? Motion.reducedFade : Motion.gentle.delay(delay), value: isShown)
    }
}

private struct WelcomeStep: View {
    @Environment(\.themeColor) private var themeColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False when coming back with Back: the screen is already familiar, so it shows at rest.
    var playsEntrance: Bool
    var onContinue: () -> Void

    @State private var isShown = false

    // First-run timeline (seen once, so it may take a little longer than product UI):
    // icon leads with the most travel → title + tagline as one beat → feature rows ripple with
    // shrinking gaps → actions arrive last. Everything is tappable as soon as it's visible.
    private static let featureDelays = [0.24, 0.31, 0.37, 0.42]

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image("IconPreview-Teal")
                .resizable()
                .frame(width: 112, height: 112)
                .clipShape(.rect(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                .accessibilityHidden(true)
                .modifier(Reveal(isShown: isShown, delay: 0, rise: 28, scale: 0.9, reduceMotion: reduceMotion))
            VStack(spacing: 10) {
                Text("Budgy").scaledFont(size: 52, weight: .semibold, design: .serif)
                Text("Know exactly what you can spend,\nevery day of the month.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .modifier(Reveal(isShown: isShown, delay: 0.12, rise: 16, reduceMotion: reduceMotion))
            VStack(alignment: .leading, spacing: 14) {
                feature("calendar", "A monthly budget that starts when your card is paid off", index: 0)
                feature("chart.pie.fill", "Spending groups, sorted automatically", index: 1)
                feature("repeat.circle.fill", "Every subscription and bill in one place", index: 2)
                feature("lock.fill", "Private: no ads, no tracking, never sold", index: 3)
            }
            .padding(.horizontal, 8)
            Spacer()
            VStack(spacing: 12) {
                PrimaryButton(title: "Get Started", action: onContinue)
                Button("I already have an account", action: onContinue)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.bottom, 64)
            .modifier(Reveal(isShown: isShown, delay: 0.48, rise: 8, reduceMotion: reduceMotion))
        }
        .padding(.horizontal, 24)
        .onAppear {
            if playsEntrance {
                isShown = true
            } else {
                var instant = SwiftUI.Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { isShown = true }
            }
        }
    }

    private func feature(_ systemImage: String, _ text: String, index: Int) -> some View {
        HStack(spacing: 14) {
            IconBadge(systemImage: systemImage, color: themeColor, size: 34)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(Reveal(isShown: isShown, delay: Self.featureDelays[index], rise: 10, reduceMotion: reduceMotion))
    }

    private func feature(_ systemImage: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            IconBadge(systemImage: systemImage, color: themeColor, size: 34)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Sign in with Apple, framed around what an account does for the person.
private struct AccountStep: View {
    @Environment(\.themeColor) private var themeColor
    var onSignedIn: (_ isNewUser: Bool) -> Void

    var body: some View {
        StepLayout(
            systemImage: "person.crop.circle.fill",
            title: "Keep your budget safe",
            subtitle: "Sign in with Apple so your budget is backed up and follows you to a new iPhone."
        ) {
            VStack(alignment: .leading, spacing: 18) {
                promise("arrow.clockwise.icloud.fill", "Backed up", "Delete the app or switch phones and nothing's lost.")
                promise("lock.fill", "Private", "No ads and no tracking. Your data is never sold.")
                promise("building.columns.fill", "Your bank login stays with your bank", "Banks connect through Plaid. Budgy never sees your bank password.")
                promise("eye.slash.fill", "Your email, your call", "Apple can hide your real email address from Budgy.")
            }
            .card()
        } footer: {
            AppleSignInButton(onSignedIn: onSignedIn)
        }
    }

    private func promise(_ systemImage: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconBadge(systemImage: systemImage, color: themeColor, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BankStep: View {
    @Environment(\.themeColor) private var themeColor
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Query private var items: [PlaidItem]
    @State private var working: Option?
    @State private var errorMessage: String?
    var onContinue: () -> Void

    private enum Option { case bank, demo }

    var body: some View {
        StepLayout(
            systemImage: "building.columns.fill",
            title: "Connect your bank",
            subtitle: "Link your checking, savings, and credit cards so Budgy can track spending for you."
        ) {
            VStack(spacing: 12) {
                option("Connect a bank", detail: "Securely through Plaid. Your login goes to your bank, not Budgy.", systemImage: "building.columns", isWorking: working == .bank) {
                    Task { await connectBank() }
                }
                option("Try with demo data", detail: "Sample accounts to explore Budgy first", systemImage: "testtube.2", isWorking: working == .demo) {
                    Task {
                        working = .demo
                        await sync.connectDemoBank(context: context)
                        working = nil
                    }
                }
            }
            .disabled(working != nil)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.negative)
            }

            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connected").font(.subheadline.weight(.semibold))
                    ForEach(items) { item in
                        Label(item.institutionName, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.moss)
                    }
                }
                .card(padding: 14)
            }
        } footer: {
            VStack(spacing: 10) {
                PrimaryButton(title: items.isEmpty ? "Skip for Now" : "Continue", action: onContinue)
            }
        }
    }

    private func connectBank() async {
        working = .bank
        errorMessage = nil
        defer { working = nil }
        do {
            let connected = try await sync.connectBank(investments: false, context: context) { url in
                _ = try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "budgy")
            }
            if connected == nil { errorMessage = "No bank was connected. You can try again or skip for now." }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func option(_ title: String, detail: String, systemImage: String, isWorking: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconBadge(systemImage: systemImage, color: themeColor, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if isWorking { ProgressView() } else { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
            .card(padding: 16)
        }
        .buttonStyle(.pressable)
        .disabled(isWorking)
    }
}

private struct BudgetMonthStep: View {
    @Environment(\.modelContext) private var context
    @Query private var schedules: [PaySchedule]
    var onContinue: () -> Void

    var body: some View {
        EngineReader { engine in
            StepLayout(
                systemImage: "calendar",
                title: "Your budget month",
                subtitle: "Budgy budgets month to month, starting the day you pay your credit card off to $0."
            ) {
                if let schedule = schedules.first {
                    BudgetMonthFields(schedule: schedule, engine: engine)
                } else {
                    ProgressView()
                }
            } footer: {
                PrimaryButton(title: "Continue") {
                    try? context.save()
                    onContinue()
                }
            }
        }
        // Only this step has text fields. (A tap gesture over the whole flow would swallow taps on
        // UIKit controls such as the Sign in with Apple button.)
        .dismissesKeyboardOnTap()
        .onAppear(perform: ensureSchedule)
    }

    /// Bank sync usually creates the pay schedule; make one if it didn't.
    private func ensureSchedule() {
        guard schedules.isEmpty else { return }
        context.insert(PaySchedule(employerName: "Paycheck", frequency: .biweekly, anchorPayDate: .now, estimatedAmount: 0))
        try? context.save()
    }
}

private struct BudgetMonthFields: View {
    @Bindable var schedule: PaySchedule
    var engine: FinanceEngine

    private func ordinal(_ day: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: day)) ?? "\(day)"
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Starts on").font(.subheadline.weight(.semibold))
                Picker("Starts on", selection: $schedule.budgetCycleDay) {
                    Text(engine.detectedBudgetCycleDay.map { "Auto (the \(ordinal($0)))" } ?? "Auto").tag(0)
                    ForEach(1...31, id: \.self) { Text("The \(ordinal($0))").tag($0) }
                }
                .pickerStyle(.menu)
                Text(engine.detectedBudgetCycleDay != nil
                     ? "Detected from your credit card payments."
                     : "Pick the day you usually pay your card off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()

            VStack(alignment: .leading, spacing: 12) {
                Text("Paychecks").font(.subheadline.weight(.semibold))
                Picker("Paid", selection: Binding(get: { schedule.frequency }, set: { schedule.frequency = $0 })) {
                    ForEach([Frequency.weekly, .biweekly, .semimonthly, .monthly]) { Text($0.displayName).tag($0) }
                }
                if engine.paychecks.count < 2 {
                    LabeledContent("Typical paycheck") {
                        CurrencyField("Amount", value: $schedule.estimatedAmount)
                    }
                    DatePicker("A recent payday", selection: $schedule.anchorPayDate, displayedComponents: .date)
                }
                Divider().overlay(Color.hairline)
                LabeledContent("Monthly income", value: engine.monthlyIncome.currency)
                    .font(.headline)
                Text("\(engine.paychecksPerMonth) × \(engine.basePaycheck.currency) base paycheck. You can change this anytime in Settings → Paycheck.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .card()
        }
    }
}

private struct SavingsPlanStep: View {
    @Query private var schedules: [PaySchedule]
    var onContinue: () -> Void

    var body: some View {
        StepLayout(
            systemImage: "arrow.down.heart.fill",
            title: "Save before you spend",
            subtitle: "Budgy gives every base paycheck a job, protects the money you want to keep, and makes the remainder easy to understand."
        ) {
            if let schedule = schedules.first {
                @Bindable var schedule = schedule
                SavingsEducationDemo(savingsRate: $schedule.savingsRate, compact: true)
            } else {
                SavingsEducationDemo(compact: true)
            }
        } footer: {
            PrimaryButton(title: "Use This Approach", action: onContinue)
        }
    }
}

private struct PreferencesStep: View {
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKeys.faceIDEnabled) private var faceID = false
    @AppStorage(SettingsKeys.notificationsEnabled) private var notifications = false
    var onContinue: () -> Void

    var body: some View {
        StepLayout(
            systemImage: "slider.horizontal.3",
            title: "A few preferences",
            subtitle: "You can change these anytime in Settings."
        ) {
            VStack(spacing: 0) {
                Toggle(isOn: $faceID) {
                    Label("Require Face ID", systemImage: "faceid")
                }
                .padding(.vertical, 10)
                Divider().overlay(Color.hairline)
                Toggle(isOn: $notifications) {
                    Label("Bill & Payday Reminders", systemImage: "bell.badge.fill")
                }
                .padding(.vertical, 10)
                .onChange(of: notifications) { _, on in
                    Task {
                        if on { notifications = await NotificationService.shared.requestAuthorization() }
                        SyncService.performHousekeeping(context: context)
                    }
                }
            }
            .card(padding: 14)
        } footer: {
            PrimaryButton(title: "Continue", action: onContinue)
        }
    }
}

/// The value moment: the first time the user sees their own Safe to Spend.
/// The seal settles (cause), then the number counts up from $0 (effect), then the button is there.
private struct DoneStep: View {
    @Environment(\.themeColor) private var themeColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AccountStore.self) private var accounts
    var onFinish: () -> Void

    @State private var sealShown = false
    @State private var shownAmount: Double = 0
    @State private var amountShown = false

    var body: some View {
        EngineReader { engine in
            let monthly = engine.monthlySpend()
            let hasMoney = !engine.includedAccounts.isEmpty
            VStack(spacing: 24) {
                Spacer()
                IconBadge(systemImage: "checkmark.seal.fill", color: themeColor, size: 96)
                    .scaleEffect(sealShown || reduceMotion ? 1 : 0.85)
                    .opacity(sealShown ? 1 : 0)
                VStack(spacing: 8) {
                    Text(accounts.currentUser?.firstName.map { "You're all set, \($0)!" } ?? "You're all set!")
                        .font(.display(.largeTitle))
                        .multilineTextAlignment(.center)
                    if !hasMoney {
                        Text("Budgy will keep your Safe to Spend up to date as you spend.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .opacity(sealShown ? 1 : 0)

                if hasMoney {
                    VStack(spacing: 6) {
                        Text("Safe to Spend").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        MoneyText(shownAmount, size: 56)
                            .foregroundStyle(shownAmount < 0 ? AnyShapeStyle(.negative) : AnyShapeStyle(.ink))
                        Text("until \(monthly.safeUntilDate.formatted(.dateTime.month(.wide).day())), after bills, savings, and your card")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .opacity(amountShown ? 1 : 0)
                    .offset(y: amountShown || reduceMotion ? 0 : 10)
                }
                Spacer()
                PrimaryButton(title: "Start Budgeting", action: onFinish)
                    .padding(.bottom, 64)
                    .opacity(sealShown ? 1 : 0)
            }
            .padding(.horizontal, 24)
            .onAppear { play(target: monthly.left, hasMoney: hasMoney) }
        }
    }

    private func play(target: Double, hasMoney: Bool) {
        guard !sealShown else { return }
        if reduceMotion {
            withAnimation(Motion.reducedFade) {
                sealShown = true
                amountShown = true
                shownAmount = target
            }
            return
        }
        withAnimation(Motion.gentle, completionCriteria: .logicallyComplete) {
            sealShown = true
        } completion: {
            guard hasMoney else { return }
            // The digits roll from $0 to the real figure: the number is the payoff of setup.
            withAnimation(Motion.gentle) {
                amountShown = true
                shownAmount = target
            }
            Haptics.success()
        }
    }
}
