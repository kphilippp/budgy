import SwiftUI
import SwiftData
import AuthenticationServices

/// Settings: where each month's pay goes, then everything you can change.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EngineReader { engine in SettingsContent(engine: engine, plan: engine.streamPlan()) }
                .budgyCanvas()
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
    }
}

private struct SettingsContent: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    var engine: FinanceEngine
    var plan: StreamPlan
    @State private var isTestBuild = false

    var body: some View {
        StreamPage {
            if let user = accounts.currentUser {
                DetailHeader(title: user.displayName, note: user.isLocalDemo ? "Local demo" : user.email.isEmpty ? "Signed in with Apple" : user.email)
            }
        } stage: {
            if engine.basePaycheck > 0, plan.committed > 0 {
                StreamField(height: 112) { scene(width: $0) } onTap: { _ in }
            }
        } listHeader: {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                MoneySettings(engine: engine)
                PhoneSettings()
                HelpLinks { dismiss() }
                AccountSettings()
                DataSection()
                if isTestBuild { TestingSection() }
                #if DEBUG
                DeveloperSection()
                #endif
                Text("Budgy \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                    .font(.footnote).foregroundStyle(.inkSecondary).frame(maxWidth: .infinity).padding(.top, 28)
                Text("Your budget is saved to your Budgy account, so it's safe if you lose your iPhone. No ads, no tracking, and your data is never sold.")
                    .font(.footnote).foregroundStyle(.inkSecondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 6)
            }
            .padding(.horizontal, 8)
        }
        .task { isTestBuild = await TestBuild.check() }
    }

    private func scene(width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48
        let parts = [("Bills", plan.billsTotal, Color.streamBills), ("Spending", plan.spendingTotal, .streamSpending), ("Saving", plan.savingTotal, .streamSaving), ("Still free", plan.unplanned, .streamFree)].filter { $0.1 >= 1 }
        let tops = StreamMath.proportional(parts.map(\.1), start: 24, width: width)
        let landings = StreamMath.roomy(parts.map(\.1), start: 24, width: width, gap: 8, minimum: 62)
        return StreamScene(
            source: StreamSource(x: 24, width: width, y: 0, height: 30, title: "Paycheck", value: "\(engine.basePaycheck.currencyWhole) \((engine.schedule?.frequency ?? .biweekly).plain)"),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: 30, x1: landings[index].start, w1: landings[index].width, y1: 72, tail: 40, color: part.2,
                       title: part.0, value: part.1.currencyWhole, labelY: 88, isPale: part.0 == "Still free", accessibilityLabel: "\(part.0), \(part.1.currencyWhole) a month", fitsTitle: true)
            }, height: 112
        )
    }
}

/// A row that opens another page of settings.
private struct SettingLink<Destination: View>: View {
    var name: String
    var value = ""
    var showsDivider = true
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) { LedgerRow(name: name, value: value, isQuiet: true, showsChevron: true, showsDivider: showsDivider) }.buttonStyle(.pressable)
    }
}

private struct MoneySettings: View {
    @Query private var connections: [PlaidItem]
    @AppStorage(SettingsKeys.rothLimit) private var rothLimit: Double = 7_500
    var engine: FinanceEngine

    var body: some View {
        let schedule = engine.schedule, banks = connections.count
        LedgerHeading(title: "Your money")
        SettingLink(name: "Paycheck", value: schedule.map { $0.frequency.plain.capitalizedFirst } ?? "Not set") { PayScheduleSettings(part: .paycheck) }
        if schedule != nil {
            SettingLink(name: "Month starts", value: "On the \(engine.budgetCycleDay.ordinal)") { PayScheduleSettings(part: .month) }
            SettingLink(name: "Cushion in checking", value: (schedule?.checkingBuffer ?? 0).currencyWhole) { PayScheduleSettings(part: .cushion) }
        }
        SettingLink(name: "Banks", value: banks == 0 ? "None yet" : "\(banks) connected") { BankConnectionsView() }
        ControlRow(title: "Roth IRA limit", note: "$7,500 for 2026, or $8,600 if you're 50 or older", showsDivider: false) {
            TextField("Limit", value: $rothLimit, format: .currency(code: "USD").precision(.fractionLength(0)))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).foregroundStyle(.inkSecondary).frame(minWidth: 80)
        }
    }
}

private struct PhoneSettings: View {
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKeys.faceIDEnabled) private var faceID = false
    @AppStorage(SettingsKeys.notificationsEnabled) private var notifications = false
    @AppStorage(SettingsKeys.appearance) private var appearance: AppAppearance = .system

    var body: some View {
        LedgerHeading(title: "This phone")
        ControlRow(title: "Lock with Face ID") { Toggle("Lock with Face ID", isOn: $faceID).labelsHidden().tint(.control) }
        ControlRow(title: "Bill and payday reminders") {
            Toggle("Bill and payday reminders", isOn: $notifications).labelsHidden().tint(.control)
                .onChange(of: notifications) { _, isOn in
                    Task {
                        if isOn { notifications = await NotificationService.shared.requestAuthorization() }
                        SyncService.performHousekeeping(context: context)
                    }
                }
        }
        ControlRow(title: "Appearance") {
            Picker("Appearance", selection: $appearance) { ForEach(AppAppearance.allCases) { Text($0 == .system ? "Same as phone" : $0.title).tag($0) } }
                .labelsHidden().fixedSize().tint(.inkSecondary).padding(.trailing, -12)
        }
        SettingLink(name: "Theme", value: StyleStore.shared.theme.title) { ThemePicker() }
        ControlRow(title: "Liquid Glass", note: "Glass panels, buttons and bars over a soft wash of your theme") {
            Toggle("Liquid Glass", isOn: Bindable(StyleStore.shared).isGlass).labelsHidden().tint(.control)
        }
        SettingLink(name: "App icon", showsDivider: false) { IconPicker() }
    }
}

private struct HelpLinks: View {
    @Environment(Tour.self) private var tour
    @Query(filter: #Predicate<Account> { $0.kindRaw == "creditCard" }) private var cards: [Account]
    var dismiss: () -> Void

    var body: some View {
        LedgerHeading(title: "Help")
        ActionRow(title: "Show me around") {
            // Settings has to be out of the way first.
            let hasCard = cards.contains { !$0.isHidden }
            dismiss()
            Task {
                try? await Task.sleep(for: .seconds(0.45))
                tour.start(hasCard: hasCard)
            }
        }
        SettingLink(name: "How Budgy helps you save") { SavingsEducationScreen() }
        Link(destination: ServerConfig.baseURL.appending(path: "support")) { LedgerRow(name: "Help and support", showsChevron: true) }.buttonStyle(.pressable)
        Link(destination: ServerConfig.baseURL.appending(path: "privacy")) { LedgerRow(name: "Privacy policy", showsChevron: true, showsDivider: false) }.buttonStyle(.pressable)
    }
}

/// A plain line that does something when tapped.
private struct ActionRow: View {
    var title: String
    var color: Color = .ink
    var showsDivider = true
    var action: () -> Void

    var body: some View {
        Button(action: action) { LedgerRow(name: title, showsDivider: showsDivider).foregroundStyle(color) }.buttonStyle(.pressable)
    }
}

extension Int {
    /// 1st, 2nd, 22nd.
    var ordinal: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: self)) ?? "\(self)"
    }
}

// MARK: - Paycheck

enum PaySettingsPart {
    case paycheck, month, cushion
    var title: String {
        switch self {
        case .paycheck: "Paycheck"
        case .month: "Month starts"
        case .cushion: "Cushion in checking"
        }
    }
}

private struct PayScheduleSettings: View {
    var part: PaySettingsPart
    var body: some View { PaySchedulePage(part: part) }
}

/// Apart from `PayScheduleSettings` so navigation can rebuild that freely. See `FoundView`.
private struct PaySchedulePage: View {
    var part: PaySettingsPart
    @Environment(\.modelContext) private var context
    @Query private var schedules: [PaySchedule]

    var body: some View {
        EngineReader { engine in
            Form {
                Group {
                    if let schedule = schedules.first {
                        PayScheduleForm(part: part, schedule: schedule, engine: engine)
                    } else {
                        Section {
                            if !engine.paySources.isEmpty { NavigationLink("Choose it from my deposits") { PaycheckPicker() } }
                            Button("Type it in") {
                                let schedule = PaySchedule(employerName: "Paycheck", frequency: .biweekly, anchorPayDate: .now, estimatedAmount: 2_000)
                                context.insert(schedule)
                                try? context.save()
                            }
                        } footer: {
                            Text("Once your bank is connected, you can pick your paycheck from your deposits.")
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
        }
        .navigationTitle(part.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PayScheduleForm: View {
    @Environment(\.modelContext) private var context
    var part: PaySettingsPart
    @Bindable var schedule: PaySchedule
    var engine: FinanceEngine
    @State private var useOverride = false
    @State private var useIncomeOverride = false

    var body: some View {
        Group {
            switch part {
            case .paycheck: paycheck
            case .month: month
            case .cushion: cushion
            }
        }
        .onDisappear {
            if part == .paycheck { SyncService.markPaychecks(rule: schedule.matchText, context: context) }
            try? context.save()
            SyncService.performHousekeeping(context: context)
        }
    }

    @ViewBuilder private var paycheck: some View {
        Section {
            if engine.paySources.isEmpty {
                TextField("Employer", text: $schedule.employerName)
            } else {
                NavigationLink { PaycheckPicker() } label: {
                    LabeledContent("Comes from", value: engine.paychecks.first?.displayName ?? "Choose a deposit")
                }
            }
            Picker("Paid", selection: Binding(get: { schedule.frequency }, set: { schedule.frequency = $0 })) {
                ForEach([Frequency.weekly, .biweekly, .semimonthly, .monthly]) { Text($0.displayName).tag($0) }
            }
            DatePicker("A recent payday", selection: $schedule.anchorPayDate, displayedComponents: .date)
            LabeledContent("Next payday", value: engine.nextPayday.formatted(.dateTime.weekday(.wide).month().day()))
        }
        .onAppear { useOverride = schedule.baseAmountOverride > 0 }
        .onChange(of: useOverride) { _, on in if !on { schedule.baseAmountOverride = 0 } }

        Section {
            if engine.detectedPaycheck == nil {
                LabeledContent("Usual check") {
                    CurrencyField("Amount", value: $schedule.estimatedAmount)
                }
            }
            Toggle("Set the amount myself", isOn: $useOverride.animation())
            if useOverride {
                LabeledContent("Base paycheck") {
                    CurrencyField("Amount", value: $schedule.baseAmountOverride)
                }
            }
            LabeledContent("Budgy budgets on", value: engine.basePaycheck.currency)
        } header: {
            Text("Base paycheck")
        } footer: {
            Text("Budgy plans on your usual check, the middle of your last six. A short week doesn't lower it, and anything above it is extra pay you can send to a goal.")
        }

        Section {
            Toggle("Set monthly income manually", isOn: $useIncomeOverride.animation())
            if useIncomeOverride {
                LabeledContent("Monthly income") {
                    CurrencyField("Amount", value: $schedule.monthlyIncomeOverride)
                }
            }
            LabeledContent("Budgy budgets on", value: engine.monthlyIncome.currency)
        } header: {
            Text("Monthly income")
        } footer: {
            Text("Estimated as \(engine.paychecksPerMonth) × your base paycheck (\(engine.basePaycheck.currency)) from deposits to your checking account. Months with an extra paycheck count it as bonus money.")
        }
        .onAppear { useIncomeOverride = schedule.monthlyIncomeOverride > 0 }
        .onChange(of: useIncomeOverride) { _, on in if !on { schedule.monthlyIncomeOverride = 0 } }

        Section {
            TextField("e.g. acme payroll", text: $schedule.matchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { SyncService.markPaychecks(rule: schedule.matchText, context: context) }
        } header: {
            Text("Paychecks start with")
        } footer: {
            Text("Any deposit whose name starts this way counts as a paycheck, whatever the amount.")
        }

        if !engine.paychecks.isEmpty {
            Section("Recent paychecks") {
                ForEach(engine.paychecks.prefix(6)) { paycheck in
                    HStack {
                        Text(paycheck.date.formatted(.dateTime.month(.abbreviated).day()))
                        Spacer()
                        Text((-paycheck.amount).currency).monospacedDigit()
                        let extra = -paycheck.amount - engine.basePaycheck
                        if abs(extra) > 25 {
                            Text("\(abs(extra).currencyWhole) \(extra > 0 ? "over" : "under")")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(extra > 0 ? Color.positive : .caution)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var month: some View {
        Section {
            Picker("Starts on", selection: Binding(get: { engine.budgetCycleDay }, set: { schedule.budgetCycleDay = $0 })) {
                ForEach(1...31, id: \.self) { Text("The \($0.ordinal)").tag($0) }
            }
            LabeledContent("This budget month") {
                let month = engine.budgetMonth()
                let end = Calendar.current.date(byAdding: .day, value: -1, to: month.end) ?? month.end
                Text("\(month.start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))")
            }
        } header: {
            Text("Budget month")
        } footer: {
            Text("Your month starts on this day until you change it, whatever day you pay your card. Many people pick the day they usually pay it off.")
        }
    }

    @ViewBuilder private var cushion: some View {
        Section {
            LabeledContent("Leave alone") {
                CurrencyField("Buffer", value: $schedule.checkingBuffer)
            }
        } header: {
            Text("Cushion")
        } footer: {
            Text("Budgy leaves this amount untouched in checking before showing money as safe to spend.")
        }
    }
}

// MARK: - Bank connections

struct BankConnectionsView: View {
    var body: some View { BanksPage() }
}

/// Apart from `BankConnectionsView` so navigation can rebuild that freely. See `FoundView`.
private struct BanksPage: View {
    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync
    @Environment(AccountStore.self) private var accounts
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Query(sort: \PlaidItem.institutionName) private var items: [PlaidItem]
    @AppStorage(SettingsKeys.demoBankEnabled) private var demoBankEnabled = false
    @State private var status: String?
    @State private var isWorking = false

    private var banks: [PlaidItem] { items.filter { !$0.itemID.hasPrefix("demo-") } }
    private var canConnect: Bool { accounts.currentUser.map { !$0.isLocalDemo } ?? false }

    var body: some View {
        Form {
            Group {
                Section {
                    Button {
                        Task { await connect(investments: false) }
                    } label: {
                        Label("Connect a bank or card", systemImage: "building.columns")
                    }
                    Button {
                        Task { await connect(investments: true) }
                    } label: {
                        Label("Connect investments", systemImage: "chart.line.uptrend.xyaxis")
                    }
                } footer: {
                    Text("Budgy connects through Plaid. Your bank login goes to your bank, never to Budgy.")
                }
                .disabled(!canConnect || isWorking || demoBankEnabled)

                if let status {
                    Section { Text(status).font(.subheadline) }
                }

                if !banks.isEmpty {
                    Section {
                        ForEach(banks) { item in
                            bankRow(item)
                                .swipeActions {
                                    Button("Disconnect", role: .destructive) {
                                        Task { await sync.disconnect(item, context: context) }
                                    }
                                }
                        }
                        Button {
                            Task { await sync.sync(context: context) }
                        } label: {
                            if sync.isSyncing {
                                HStack { ProgressView(); Text("Refreshing…") }
                            } else {
                                Label("Refresh now", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(sync.isSyncing)
                    } header: {
                        Text("Connected")
                    } footer: {
                        if let error = sync.lastError {
                            Text(error).foregroundStyle(.negative)
                        } else {
                            Text("Swipe left on a bank to disconnect it. Its accounts and history stay in Budgy.")
                        }
                    }
                }

                Section {
                    if demoBankEnabled {
                        Button("Remove demo data", systemImage: "xmark.circle", role: .destructive) {
                            sync.disconnectDemoBank(context: context)
                            status = "Demo data removed."
                        }
                    } else {
                        Button {
                            Task {
                                isWorking = true
                                status = "Adding demo data…"
                                await sync.connectDemoBank(context: context)
                                isWorking = false
                                status = sync.lastError ?? "Added demo checking, savings, card, and retirement accounts. Check the bills Budgy found on Today, and sort the rest on Sort."
                            }
                        } label: {
                            Label("Try with demo data", systemImage: "testtube.2")
                        }
                        .disabled(isWorking)
                    }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Sample checking, savings, credit card, and retirement accounts with four months of paychecks, bills, and subscriptions, so you can explore Budgy before connecting a bank. They stay on this iPhone.")
                }
            }
            .budgyRows()
        }
        .budgyList()
        .navigationTitle("Banks")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bankRow(_ item: PlaidItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.institutionName).font(.headline)
                if !item.lastError.isEmpty {
                    Text(item.lastError).font(.caption).foregroundStyle(.negative)
                } else if let synced = item.lastSynced {
                    Text("Updated \(synced.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(item.isInvestments ? "Investments" : "Connected").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if item.needsReconnect {
                Button("Reconnect") {
                    Task { await connect(investments: item.isInvestments, reconnecting: item.itemID) }
                }
                .buttonStyle(.action)
                .disabled(isWorking)
            }
        }
    }

    private func connect(investments: Bool, reconnecting itemID: String? = nil) async {
        isWorking = true
        status = nil
        defer { isWorking = false }
        do {
            let connected = try await sync.connectBank(investments: investments, reconnecting: itemID, context: context) { url in
                _ = try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "budgy")
            }
            if let connected {
                status = itemID == nil ? "Connected \(ListFormatter.localizedString(byJoining: connected))." : "Reconnected \(ListFormatter.localizedString(byJoining: connected))."
            } else {
                status = itemID == nil ? "No bank was connected." : "The bank wasn't reconnected. Try again when you're ready."
            }
        } catch {
            status = error.localizedDescription
        }
    }
}

// MARK: - Data

private struct DataSection: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Account> { $0.isSample }) private var sampleAccounts: [Account]

    var body: some View {
        if !sampleAccounts.isEmpty {
            LedgerHeading(title: "Sample data")
            ActionRow(title: "Remove sample data", showsDivider: false) {
                SampleData.removeSampleData(context: context)
                SyncService.performHousekeeping(context: context)
            }
        }
    }
}

// MARK: - Testing

/// Only in TestFlight and Xcode builds.
private struct TestingSection: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @State private var confirmStartOver = false

    var body: some View {
        LedgerHeading(title: "Testing")
        SettingLink(name: "Costs and pricing", value: "\(RunningCosts.apple.currency) a month") { RunningCostsView() }
        ActionRow(title: sync.isSyncing ? "Start over (updating first…)" : "Start over", color: .negative, showsDivider: false) { confirmStartOver = true }
            .disabled(sync.isSyncing)
            .confirmationDialog("Erase your budget and start over?", isPresented: $confirmStartOver, titleVisibility: .visible) {
                Button("Erase and start over", role: .destructive, action: startOver)
            } message: {
                Text("This erases your groups, budgets, bills, goals, paycheck, how you sorted purchases, and anything you added by hand. Your banks stay connected, so setup won't use up a Plaid connection. It can't be undone.")
            }
    }

    private func startOver() {
        let context = context
        // Setup covers the app first, so no open page is left showing something that's gone.
        withAnimation(Motion.gentle, completionCriteria: .removed) { accounts.restartOnboarding() } completion: { StartOver.run(context: context) }
    }
}

// MARK: - Account

private struct AccountSettings: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var deleteError: String?

    var body: some View {
        if accounts.currentUser != nil {
            LedgerHeading(title: "Account")
            ActionRow(title: "Sign out") {
                dismiss()
                Task { await accounts.signOut() }
            }
            .disabled(isDeleting)
            ActionRow(title: isDeleting ? "Deleting your account…" : "Delete account", color: .negative, showsDivider: false) { confirmDelete = true }
                .disabled(isDeleting)
                .confirmationDialog("Delete your Budgy account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete account", role: .destructive) { Task { await deleteAccount() } }
                } message: {
                    Text("This disconnects your banks, deletes everything Budgy has saved for you on its server and on this iPhone, and stops using your Apple ID with Budgy. It can't be undone.")
                }
            if let deleteError { Text(deleteError).font(.footnote).foregroundStyle(.negative) }
        }
    }

    private func deleteAccount() async {
        isDeleting = true
        deleteError = nil
        defer { isDeleting = false }
        do {
            try await accounts.deleteAccount(context: context, sync: sync)
            dismiss()
        } catch {
            deleteError = error.localizedDescription
        }
    }
}

#if DEBUG
// MARK: - Developer (Debug builds only)

private struct DeveloperSection: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSwitch = false

    var body: some View {
        let usesDev = ServerConfig.usesDevServer
        LedgerHeading(title: "Developer")
        LedgerRow(name: "Server", value: ServerConfig.baseURL.host() ?? "", isQuiet: true)
        ActionRow(title: usesDev ? "Switch to production server" : "Switch to dev server", showsDivider: false) { confirmSwitch = true }
            .confirmationDialog(usesDev ? "Switch to the production server?" : "Switch to the dev server?", isPresented: $confirmSwitch, titleVisibility: .visible) {
                Button(usesDev ? "Use production" : "Use dev") {
                    dismiss()
                    Task { await accounts.switchServer(toDev: !usesDev) }
                }
            } message: {
                Text("Switching servers signs you out. Budgy's data on this iPhone stays, and none of it is saved to the dev server.")
            }
        Text("Debug builds only. The dev server uses Plaid's sandbox: connect any bank with user_good and pass_good.").font(.footnote).foregroundStyle(.inkSecondary)
    }
}
#endif
