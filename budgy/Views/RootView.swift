import Combine
import SwiftUI
import SwiftData

/// Light/dark preference. New installs follow the system.
enum AppAppearance: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "System"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}

enum AppTab: String, Hashable {
    case home, budget, sort, goals, accounts
}

/// Lets any screen switch tabs (e.g. Home's "to sort" badge opens the Sort tab).
@Observable
final class AppNavigation {
    var selectedTab: AppTab = .home
    /// Goes up each time a tab should start over from its first screen.
    private(set) var restarts: [AppTab: Int] = [:]

    func restart(_ tab: AppTab) { restarts[tab, default: 0] += 1 }
}

struct RootView: View {
    @Environment(BiometricLock.self) private var lock
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKeys.appearance) private var appearance: AppAppearance = .system
    @Query(filter: #Predicate<Transaction> { $0.needsCategoryReview }) private var unsorted: [Transaction]
    @State private var navigation = AppNavigation()
    @State private var opening = Opening()
    @State private var tour = Tour()
    @State private var flow = BudgetFlow()
    @State private var isKeyboardUp = false
    #if DEBUG
    @State private var screen: ReviewScreen?
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var tabBar: some View {
        StreamTabBar(selection: tab, unsortedCount: unsorted.count) { navigation.restart($0) }
    }

    var body: some View {
        ZStack {
            if !accounts.hasCompletedOnboarding {
                OnboardingView()
                    .transition(.opacity)
            } else if !accounts.isSignedIn || accounts.isFinishingSetup {
                SignInView()
                    .transition(.opacity)
            } else {
            VStack(spacing: 0) {
                TabView(selection: $navigation.selectedTab) {
                    ForEach(AppTab.allCases, id: \.self) { tab in
                        Tab(value: tab) {
                            page(for: tab)
                                .id(navigation.restarts[tab, default: 0])
                                .environment(\.tourTab, tab)
                                .toolbarVisibility(.hidden, for: .tabBar)
                                .environment(\.tabBarRoom, Color.isGlass && !isKeyboardUp ? StreamTabBar.floatingHeight : 0)
                        }
                    }
                }
                .overlay { if flow.isRunning { BudgetFlowView(flow: flow).ignoresSafeArea(edges: .top).transition(.identity) } }
                // The keyboard needs the room more than the tabs do.
                if !isKeyboardUp, !Color.isGlass { tabBar }
            }
            .overlay(alignment: .bottom) { if !isKeyboardUp, Color.isGlass { tabBar } }
            .background { BudgyBackground() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isKeyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isKeyboardUp = false }
            .environment(navigation)
            .overlay { if tour.isActive, opening.isDone { TourOverlay(tour: tour, navigation: navigation).transition(.opacity) } }
            // Finishing onboarding: the app settles in underneath as the flow fades away.
            .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
            }

            if !opening.isDone {
                OpeningView(canStart: !lock.isEnabled || lock.isUnlocked)
            }

            if lock.isEnabled && !lock.isUnlocked {
                LockScreen()
                    .transition(.opacity)
            }
        }
        // Out here so the last one is still felt as the walkthrough closes.
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.8), trigger: tour.clicks)
        // The water reaching Budget.
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.9), trigger: flow.arrivals)
        .environment(opening)
        .environment(tour)
        .environment(flow)
        .movesTransactions()
        .onChange(of: scenePhase) { _, phase in if phase == .background { flow.cancel(); flow.reset() } }
        .animation(Motion.gentle, value: lock.isUnlocked)
        .animation(Motion.gentle, value: accounts.hasCompletedOnboarding)
        .animation(Motion.gentle, value: accounts.isSignedIn && !accounts.isFinishingSetup)
        // Signing in (a fresh install, or after signing out) brings the account onto this iPhone
        // right away, instead of at the next launch.
        .onChange(of: accounts.isSignedIn && !accounts.isFinishingSetup) { _, isReady in
            if isReady { Task { await sync.sync(context: context) } }
        }
        .font(.body)
        // Green ink instead of pure black/white; `.secondary` and `.tertiary` derive from it.
        .foregroundStyle(.ink)
        .tint(.control)
        .preferredColorScheme(appearance.colorScheme)
        #if DEBUG
        // `-BudgyTab budget` (any AppTab) opens that tab, for screenshots and design review.
        .onAppear {
            if let raw = UserDefaults.standard.string(forKey: "BudgyTab"), let tab = AppTab(rawValue: raw) {
                navigation.selectedTab = tab
            }
            // `-BudgyOpen bills` (any ReviewScreen) opens a screen that's normally a few taps in.
            // `-BudgyGoals YES` adds two goals to an account that has none.
            if UserDefaults.standard.bool(forKey: "BudgyGoals"), (try? context.fetchCount(FetchDescriptor<Goal>())) == 0 {
                context.insert(Goal(name: "Italy in May", systemImage: "airplane", colorName: "blue", targetAmount: 2_400, contributionPerPaycheck: 200))
                context.insert(Goal(name: "New laptop", systemImage: "laptopcomputer", colorName: "orange", targetAmount: 1_500, contributionPerPaycheck: 100))
            }
            // `-BudgyManyGoals YES` adds seven more, one of them finished and one paused.
            if UserDefaults.standard.bool(forKey: "BudgyManyGoals"), ((try? context.fetchCount(FetchDescriptor<Goal>())) ?? 0) < 5 {
                let more: [(String, String, String, Double, Double, Double)] = [
                    ("House", "house.fill", "green", 32_000, 18_400, 275), ("Car", "car.fill", "teal", 6_000, 2_600, 100), ("Certificate", "graduationcap.fill", "purple", 1_200, 240, 40),
                    ("Holiday gifts", "gift.fill", "red", 600, 0, 30), ("Mom's 60th", "sparkles", "pink", 200, 50, 25), ("Camera", "camera.fill", "indigo", 900, 900, 50), ("Moving", "star.fill", "gray", 1_600, 400, 0)
                ]
                for (index, goal) in more.enumerated() {
                    let new = Goal(name: goal.0, systemImage: goal.1, colorName: goal.2, targetAmount: goal.3, savedAmount: goal.4, contributionPerPaycheck: goal.5)
                    new.sortOrder = index + 2
                    if index == 1 { new.deadline = Calendar.current.date(byAdding: .month, value: 9, to: .now) }
                    context.insert(new)
                }
            }
            // `-BudgyCard YES` makes the demo card 41% full, with dates and a payment made yesterday.
            if UserDefaults.standard.bool(forKey: "BudgyCard"), let all = try? context.fetch(FetchDescriptor<Account>()),
               let card = all.first(where: { $0.kind == .creditCard }), let checking = all.first(where: { $0.kind == .checking }), card.statementClosingDay == 0 {
                func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now }
                card.statementClosingDay = Calendar.current.component(.day, from: day(8))
                card.paymentDueDay = Calendar.current.component(.day, from: day(3))
                for (account, amount) in [(checking, 120.0), (card, -120.0)] {
                    let payment = Transaction(name: "CAPITAL ONE MOBILE PMT", merchant: "Capital One", amount: amount, date: day(-1), kind: .creditCardPayment)
                    context.insert(payment)
                    payment.account = account
                }
            }
            // `-BudgySort YES` adds purchases Budgy has a guess for, to sort.
            if UserDefaults.standard.bool(forKey: "BudgySort"), unsorted.count < 20, let groups = try? context.fetch(FetchDescriptor<Category>()) {
                let guesses: [(String, String, [Double])] = [
                    ("Groceries", "H Mart", [55.1, 23.9]), ("Groceries", "Corner Grocery", [18.75, 9.4, 12]), ("Dining Out", "Blue Bottle Coffee", [7.25, 6.5, 13.08, 7.25]),
                    ("Dining Out", "Shake Shack", [18.9, 22.35]), ("Gas & Transportation", "City Parking", [4.85, 12, 6]), ("Shopping", "Amazon", [24.99, 12.49, 61.3, 8.99, 34.5, 17.25]),
                    ("Shopping", "Uniqlo", [39.9]), ("Health", "Walgreens", [14.3, 12.16]), ("", "VENMO *J SMITH", [18.51, 40, 12, 25]), ("", "IKEA", [88.5, 24])
                ]
                for (group, place, amounts) in guesses {
                    for (index, amount) in amounts.enumerated() {
                        let charge = Transaction(name: place, merchant: place, amount: amount, date: Calendar.current.date(byAdding: .day, value: -index * 2 - 1, to: .now) ?? .now, kind: .expense)
                        context.insert(charge)
                        charge.category = groups.first { $0.name == group }
                        charge.needsCategoryReview = true
                    }
                }
            }
            // `-BudgyPile YES` leaves 87 purchases to sort, all in Other.
            if UserDefaults.standard.bool(forKey: "BudgyPile"), unsorted.count < 20, let groups = try? context.fetch(FetchDescriptor<Category>()) {
                unsorted.forEach { $0.needsCategoryReview = false }
                let other = groups.first { $0.name == "Other" } ?? groups.last
                let places = [("Amazon", 14), ("Target", 9), ("Venmo", 8), ("Starbucks", 7), ("Uber", 7), ("Shell", 6), ("CVS Pharmacy", 6), ("Costco", 5), ("Chipotle", 5),
                              ("Apple", 5), ("Walgreens", 4), ("The Home Depot", 3), ("Blue Bottle Coffee", 3), ("Spotify", 3), ("AMC Theatres", 2)]
                for (place, count) in places {
                    for index in 0..<count {
                        let charge = Transaction(name: place, merchant: place, amount: 6.25 + Double((index * 37 + count * 11) % 60),
                                                 date: Calendar.current.date(byAdding: .day, value: -index * 2 - 1, to: .now) ?? .now, kind: .expense)
                        context.insert(charge)
                        charge.category = other
                        charge.needsCategoryReview = true
                    }
                }
            }
            // `-BudgyTwice YES` charges the demo account twice for the same thing.
            if UserDefaults.standard.bool(forKey: "BudgyTwice"), let checking = try? context.fetch(FetchDescriptor<Account>()).first(where: { $0.kind == .checking }) {
                for _ in 0..<2 {
                    let charge = Transaction(name: "BLUE HARBOR GRILL", merchant: "Blue Harbor Grill", amount: 48.6, date: .now, kind: .expense)
                    context.insert(charge)
                    charge.account = checking
                }
            }
            // `-BudgyScore YES` types in five months of credit scores, and adds two cards with a history.
            if UserDefaults.standard.bool(forKey: "BudgyScore") {
                for (back, score) in [(4, 688), (3, 695), (2, 691), (1, 704), (0, 712)] {
                    if let date = Calendar.current.date(byAdding: .month, value: -back, to: .now) { CreditScore.record(score, on: date, in: context) }
                }
                if let all = try? context.fetch(FetchDescriptor<Account>()), !all.contains(where: { $0.name == "Blue Cash Everyday Card" }) {
                    for (name, limit, balances) in [("Blue Cash Everyday Card", 7_000.0, [900.0, 2_400, 3_100, 1_500, 1_200]), ("Citi Double Cash Card", 1_500, [200, 700, 640, 500, 580])] {
                        let card = Account(name: name, institution: "Demo", kind: .creditCard, balance: balances.last ?? 0)
                        card.creditLimit = limit
                        card.sortOrder = all.count
                        context.insert(card)
                        for (index, balance) in balances.dropLast().enumerated() {
                            guard let date = Calendar.current.date(byAdding: .month, value: index - 4, to: .now) else { continue }
                            let snapshot = BalanceSnapshot(date: date, balance: -balance)
                            context.insert(snapshot)
                            snapshot.account = card
                        }
                    }
                }
            }
            // `-BudgyTour 0` starts the walkthrough at that stop.
            if UserDefaults.standard.object(forKey: "BudgyTour") != nil { tour.start(hasCard: true, at: UserDefaults.standard.integer(forKey: "BudgyTour")) }
            if let raw = UserDefaults.standard.string(forKey: "BudgyOpen") { screen = ReviewScreen(rawValue: raw) }
        }
        .fullScreenCover(item: $screen) { $0.page.movesTransactions().environment(navigation).environment(opening).environment(tour).font(.body).foregroundStyle(.ink).tint(.control).preferredColorScheme(appearance.colorScheme) }
        #endif
    }

    /// The tab bar's choice. Between Today and Budget, the streams run from one page to the other.
    private var tab: Binding<AppTab> {
        Binding { navigation.selectedTab } set: { tab in
            let plays = !reduceMotion && !tour.isActive && opening.isDone
            if !plays || !flow.change(from: navigation.selectedTab, to: tab) { flow.cancel() }
            navigation.selectedTab = tab
        }
    }

    @ViewBuilder private func page(for tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView()
        case .budget: BudgetView()
        case .sort: SortView()
        case .goals: GoalsView()
        case .accounts: AccountsView()
        }
    }
}

#if DEBUG
private enum ReviewScreen: String, Identifiable {
    case bills, bill, found, transactions, purchase, group, months, days, debt, settings, ask, paycheck, themes, icons, costs, credit
    var id: String { rawValue }

    @ViewBuilder var page: some View {
        switch self {
        case .settings: SettingsView()
        case .ask: AdvisorView()
        default: NavigationStack { EngineReader { engine in inner(engine) } }
        }
    }

    @ViewBuilder private func inner(_ engine: FinanceEngine) -> some View {
        switch self {
        case .bill: if let item = engine.recurring.filter(\.isActive).max(by: { ($0.transactions?.count ?? 0, $0.name) < ($1.transactions?.count ?? 0, $1.name) }) { BillDetailView(item: item) }
        case .found: FoundView()
        case .transactions: TransactionsPage()
        case .purchase: if let purchase = engine.transactions.filter({ $0.category?.systemRole == "" }).max(by: { $0.date < $1.date }) { TransactionEditor(transaction: purchase) }
        case .group: if let group = engine.categories.filter({ $0.systemRole.isEmpty }).max(by: { ($0.transactions?.count ?? 0) < ($1.transactions?.count ?? 0) }) { GroupDetailView(category: group) }
        case .months: SpendingByMonthView()
        case .days: NextDaysView()
        case .paycheck: PaycheckPicker()
        case .themes: ThemePicker()
        case .icons: IconPicker()
        case .costs: RunningCostsView()
        case .credit: CreditView()
        case .debt: DebtPayoffView(cards: engine.includedAccounts.filter { $0.kind == .creditCard })
        default: BillsPage()
        }
    }
}
#endif

/// Covers the app until Face ID succeeds.
private struct LockScreen: View {
    @Environment(BiometricLock.self) private var lock

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Text("Locked to keep your money private.")
                .font(.subheadline)
                .foregroundStyle(.inkSecondary)
            Button {
                Task { await lock.unlock() }
            } label: {
                Label("Unlock with Face ID", systemImage: "faceid")
            }
            .buttonStyle(StageButtonStyle())
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // In the same place the opening draws it, so unlocking carries straight on.
        .background { ZStack { Color.canvas; BudgyMark() }.ignoresSafeArea() }
    }
}

/// Ask Budgy, Settings, and what the page can add, at the top of every page.
struct BudgyToolbar: ViewModifier {
    var addTitle: String
    var add: (() -> Void)?
    @State private var showAdvisor = false
    @State private var showSettings = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 0) {
                        BarButton("Ask Budgy", .ask) { showAdvisor = true }
                        BarButton("Settings", .settings) { showSettings = true }
                        if let add { BarButton(addTitle, .add, action: add) }
                    }
                }
                .sharedBackgroundVisibility(Color.isGlass ? .automatic : .hidden)
            }
            .sheet(isPresented: $showAdvisor) {
                AdvisorView().environment(\.tabBarRoom, 0)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView().environment(\.tabBarRoom, 0)
            }
    }
}

extension View {
    func budgyToolbar(_ addTitle: String = "", add: (() -> Void)? = nil) -> some View { modifier(BudgyToolbar(addTitle: addTitle, add: add)) }
}

/// Builds a `FinanceEngine` from live queries so screens update automatically.
struct EngineReader<Content: View>: View {
    @Query private var accounts: [Account]
    @Query private var transactions: [Transaction]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var recurring: [RecurringItem]
    @Query(sort: \Goal.sortOrder) private var goals: [Goal]
    @Query private var schedules: [PaySchedule]

    private let content: (FinanceEngine) -> Content

    init(@ViewBuilder content: @escaping (FinanceEngine) -> Content) {
        self.content = content
    }

    var body: some View {
        content(FinanceEngine(
            accounts: accounts, transactions: transactions, categories: categories,
            recurring: recurring, goals: goals, schedule: schedules.first
        ))
    }
}
