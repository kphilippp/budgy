import SwiftUI
import SwiftData
import AuthenticationServices

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    AccountSection()
                    Section {
                        NavigationLink { SavingsEducationScreen() } label: {
                            Label("How Budgy Helps You Save", systemImage: "chart.pie.fill")
                        }
                        NavigationLink { PayScheduleSettings() } label: {
                            Label("Paycheck", systemImage: "dollarsign.circle.fill")
                        }
                        NavigationLink { BankConnectionsView() } label: {
                            Label("Bank Connections", systemImage: "link.circle.fill")
                        }
                    }
                    PreferencesSection()
                    DataSection()
                    #if DEBUG
                    DeveloperSection()
                    #endif
                    Section {
                        LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    } footer: {
                        Text("Your budget is saved to your Budgy account, so it's safe if you lose your iPhone. Banks connect through Plaid, and the Advisor runs on Apple's on-device model. No ads, no tracking, and your data is never sold.")
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
        }
    }
}

// MARK: - Paycheck

private struct PayScheduleSettings: View {
    @Environment(\.modelContext) private var context
    @Query private var schedules: [PaySchedule]

    var body: some View {
        EngineReader { engine in
            Form {
                Group {
                    if let schedule = schedules.first {
                        PayScheduleForm(schedule: schedule, engine: engine)
                    } else {
                        Section {
                            Button("Set Up My Paycheck") {
                                let schedule = PaySchedule(employerName: "Paycheck", frequency: .biweekly, anchorPayDate: .now, estimatedAmount: 2_000)
                                context.insert(schedule)
                                try? context.save()
                            }
                        } footer: {
                            Text("Once your bank is connected, Budgy detects your paychecks automatically.")
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
        }
        .navigationTitle("Paycheck")
    }
}

private struct PayScheduleForm: View {
    @Environment(\.modelContext) private var context
    @Bindable var schedule: PaySchedule
    var engine: FinanceEngine
    @State private var useOverride = false
    @State private var useIncomeOverride = false

    private func ordinal(_ day: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: day)) ?? "\(day)"
    }

    var body: some View {
        Section {
            TextField("Employer", text: $schedule.employerName)
            Picker("Paid", selection: Binding(get: { schedule.frequency }, set: { schedule.frequency = $0 })) {
                ForEach([Frequency.weekly, .biweekly, .semimonthly, .monthly]) { Text($0.displayName).tag($0) }
            }
            DatePicker("A recent payday", selection: $schedule.anchorPayDate, displayedComponents: .date)
            LabeledContent("Next payday", value: engine.nextPayday.formatted(.dateTime.weekday(.wide).month().day()))
        }
        .onAppear { useOverride = schedule.baseAmountOverride > 0 }
        .onChange(of: useOverride) { _, on in if !on { schedule.baseAmountOverride = 0 } }
        .onDisappear {
            try? context.save()
            SyncService.performHousekeeping(context: context)
        }

        Section {
            LabeledContent("Typical check") {
                CurrencyField("Amount", value: $schedule.estimatedAmount)
            }
            Toggle("Set base amount manually", isOn: $useOverride.animation())
            if useOverride {
                LabeledContent("Base paycheck") {
                    CurrencyField("Amount", value: $schedule.baseAmountOverride)
                }
            }
            LabeledContent("Budgy budgets on", value: engine.basePaycheck.currency)
        } header: {
            Text("Base Paycheck")
        } footer: {
            Text("Budgy starts with the amount you provide. If a lower paycheck arrives, that becomes your new base; anything above the base is extra pay you can send to a goal.")
        }

        Section {
            Picker("Starts on", selection: $schedule.budgetCycleDay) {
                Text(engine.detectedBudgetCycleDay.map { "Auto (the \(ordinal($0)))" } ?? "Auto").tag(0)
                ForEach(1...31, id: \.self) { Text("The \(ordinal($0))").tag($0) }
            }
            LabeledContent("This budget month") {
                let month = engine.budgetMonth()
                let end = Calendar.current.date(byAdding: .day, value: -1, to: month.end) ?? month.end
                Text("\(month.start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))")
            }
        } header: {
            Text("Budget Month")
        } footer: {
            Text("Your budget month starts the day you pay your credit card off to $0. Auto uses the day your card payments usually go out.")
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
            Text("Monthly Income")
        } footer: {
            Text("Estimated as \(engine.paychecksPerMonth) × your base paycheck (\(engine.basePaycheck.currency)) from deposits to your checking account. Months with an extra paycheck count it as bonus money.")
        }
        .onAppear { useIncomeOverride = schedule.monthlyIncomeOverride > 0 }
        .onChange(of: useIncomeOverride) { _, on in if !on { schedule.monthlyIncomeOverride = 0 } }

        Section {
            LabeledContent("Protected checking buffer") {
                CurrencyField("Buffer", value: $schedule.checkingBuffer)
            }
        } header: {
            Text("Safe to Spend")
        } footer: {
            Text("Budgy leaves this amount untouched in checking before showing money as safe to spend.")
        }

        Section {
            TextField("e.g. acme payroll", text: $schedule.matchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Paycheck deposits contain")
        }

        if !engine.paychecks.isEmpty {
            Section("Recent Paychecks") {
                ForEach(engine.paychecks.prefix(6)) { paycheck in
                    HStack {
                        Text(paycheck.date.formatted(.dateTime.month(.abbreviated).day()))
                        Spacer()
                        Text((-paycheck.amount).currency).monospacedDigit()
                        let extra = -paycheck.amount - engine.basePaycheck
                        if extra > 25 {
                            Text("+\(extra.currencyWhole)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.moss)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Bank connections

struct BankConnectionsView: View {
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
                        Label("Connect a Bank or Card", systemImage: "building.columns")
                    }
                    Button {
                        Task { await connect(investments: true) }
                    } label: {
                        Label("Connect Investments", systemImage: "chart.line.uptrend.xyaxis")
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
                                Label("Refresh Now", systemImage: "arrow.clockwise")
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
                        Button("Remove Demo Data", systemImage: "xmark.circle", role: .destructive) {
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
                                status = sync.lastError ?? "Added demo checking, savings, card, and retirement accounts. Review recurring charges in Budget → Bills & Subscriptions, and sort the rest in the Sort tab."
                            }
                        } label: {
                            Label("Try with Demo Data", systemImage: "testtube.2")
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
        .navigationTitle("Bank Connections")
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
            if !item.lastError.isEmpty {
                Button("Reconnect") {
                    Task { await connect(investments: item.isInvestments, reconnecting: item.itemID) }
                }
                .buttonStyle(.glass)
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

// MARK: - Preferences

private struct PreferencesSection: View {
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKeys.faceIDEnabled) private var faceID = false
    @AppStorage(SettingsKeys.notificationsEnabled) private var notifications = false
    @AppStorage(SettingsKeys.usePrivateCloudCompute) private var usePCC = false
    @AppStorage("rothAnnualLimit") private var rothLimit: Double = 7_500
    @AppStorage(SettingsKeys.appearance) private var appearance: AppAppearance = .dark
    @AppStorage(SettingsKeys.themeColor) private var theme: AppTheme = .blue

    var body: some View {
        Section {
            Picker(selection: $appearance) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("Appearance", systemImage: "circle.lefthalf.filled")
            }
            // Menu pickers cache their tint; rebuild when the theme changes.
            .id(theme)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Theme Color", systemImage: "paintpalette.fill")
                    Spacer()
                    Text(theme.title).foregroundStyle(.secondary)
                }
                ThemeSwatches(selection: $theme)
            }
            .padding(.vertical, 4)
            NavigationLink {
                AppIconPicker()
            } label: {
                Label("App Icon", systemImage: "app.badge.fill")
            }
        } header: {
            Text("Display")
        }

        Section {
            Toggle(isOn: $faceID) { Label("Require Face ID", systemImage: "faceid") }
            Toggle(isOn: $notifications) { Label("Bill & Payday Reminders", systemImage: "bell.badge.fill") }
                .onChange(of: notifications) { _, on in
                    Task {
                        if on { notifications = await NotificationService.shared.requestAuthorization() }
                        SyncService.performHousekeeping(context: context)
                    }
                }
            LabeledContent {
                TextField("Limit", value: $rothLimit, format: .currency(code: "USD").precision(.fractionLength(0)))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            } label: {
                Label("Roth IRA yearly limit", systemImage: "leaf.fill")
            }
        } header: {
            Text("Preferences")
        } footer: {
            Text("The 2026 IRS limit is $7,500 ($8,600 if you're 50 or older).")
        }

        Section {
            Toggle(isOn: $usePCC) { Label("Use Private Cloud Compute", systemImage: "cloud.fill") }
        } header: {
            Text("Advisor")
        } footer: {
            Text("Apple's larger server model with the same privacy guarantees. Requires the Private Cloud Compute entitlement from Apple; Budgy falls back to the on-device model if it's unavailable.")
        }
    }
}

// MARK: - Data

private struct DataSection: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Account> { $0.isSample }) private var sampleAccounts: [Account]
    @State private var confirmErase = false

    var body: some View {
        Section("Data") {
            if !sampleAccounts.isEmpty {
                Button("Remove Sample Data") {
                    SampleData.removeSampleData(context: context)
                    SyncService.performHousekeeping(context: context)
                }
            }
            Button("Erase All Data", role: .destructive) { confirmErase = true }
                .confirmationDialog("Erase everything in Budgy?", isPresented: $confirmErase, titleVisibility: .visible) {
                    Button("Erase All Data", role: .destructive) { eraseAll() }
                } message: {
                    Text("This deletes Budgy's data on this iPhone. Your account and bank connections stay as they are.")
                }
        }
    }

    private func eraseAll() {
        for model in BudgySchema.models {
            try? context.delete(model: model)
        }
        try? context.save()
        SampleData.ensureDefaultCategories(context: context)
        SyncService.performHousekeeping(context: context)
    }
}

// MARK: - Account

private struct AccountSection: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(SyncService.self) private var sync
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var deleteError: String?

    var body: some View {
        Section {
            if let user = accounts.currentUser {
                HStack(spacing: 14) {
                    // The initial on a pebble of the user's own: same shape every time for the same person.
                    Text(String((user.firstName ?? "B").prefix(1)).uppercased())
                        .font(.display(.title2))
                        .foregroundStyle(.tint)
                        .frame(width: 52, height: 52)
                        .background(Pebble(seed: user.appleUserID.stableHash).fill(.tint.opacity(0.16)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(user.displayName).font(.headline)
                        Text(user.email.isEmpty ? "Signed in with Apple" : user.email)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if user.isLocalDemo {
                            Tag("Local demo", color: .caution)
                        }
                    }
                }
                .padding(.vertical, 4)
                Button("Sign Out") {
                    dismiss()
                    Task { await accounts.signOut() }
                }
                .disabled(isDeleting)
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    if isDeleting {
                        HStack(spacing: 10) { ProgressView(); Text("Deleting your account…") }
                    } else {
                        Text("Delete Account")
                    }
                }
                .disabled(isDeleting)
                .confirmationDialog("Delete your Budgy account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete Account", role: .destructive) {
                        Task { await deleteAccount() }
                    }
                } message: {
                    Text("This disconnects your banks, deletes everything Budgy has saved for you on its server and on this iPhone, and stops using your Apple ID with Budgy. It can't be undone.")
                }
            }
        } header: {
            Text("Account")
        } footer: {
            if let deleteError {
                Text(deleteError).foregroundStyle(.negative)
            }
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
        Section {
            LabeledContent("Server", value: ServerConfig.baseURL.host() ?? "")
            Button(usesDev ? "Switch to Production Server" : "Switch to Dev Server") { confirmSwitch = true }
                .confirmationDialog(usesDev ? "Switch to the production server?" : "Switch to the dev server?", isPresented: $confirmSwitch, titleVisibility: .visible) {
                    Button(usesDev ? "Use Production" : "Use Dev") {
                        dismiss()
                        Task { await accounts.switchServer(toDev: !usesDev) }
                    }
                } message: {
                    Text("Switching servers signs you out. Budgy's data on this iPhone stays, and none of it is saved to the dev server.")
                }
        } header: {
            Text("Developer")
        } footer: {
            Text("Debug builds only. The dev server uses Plaid's sandbox: connect any bank with user_good and pass_good.")
        }
    }
}
#endif
