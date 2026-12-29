import SwiftUI
import SwiftData

/// Adds a bill, subscription, or savings transfer, or edits one.
struct RecurringEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.sortOrder) private var accounts: [Account]

    let item: RecurringItem?

    @State private var name: String
    @State private var amount: Double
    @State private var frequency: Frequency
    @State private var kind: RecurringKind
    @State private var nextDueDate: Date
    @State private var matchText: String
    @State private var remindDaysBefore: Int
    @State private var destinationID: UUID?
    @State private var isActive: Bool
    @State private var loggedContribution = false

    init(item: RecurringItem?, defaultKind: RecurringKind, suggestedName: String = "") {
        self.item = item
        self.name = item?.name ?? (defaultKind == .payYourselfFirst ? "Roth IRA deposit" : suggestedName)
        self.amount = item?.amount ?? 0
        self.frequency = item?.frequency ?? (defaultKind == .payYourselfFirst ? .biweekly : .monthly)
        self.kind = item?.kind ?? defaultKind
        self.nextDueDate = item?.nextDueDate ?? .now
        self.matchText = item?.matchText ?? (defaultKind == .payYourselfFirst ? "schwab" : "")
        self.remindDaysBefore = item?.remindDaysBefore ?? 2
        self.destinationID = item?.destinationAccountID
        self.isActive = item?.isActive ?? true
    }

    private var investmentAccounts: [Account] { accounts.filter { $0.kind.isInvestment || $0.kind == .savings } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Name", text: $name).font(.title3)
                        LabeledContent("Amount") {
                            TextField("Amount", value: $amount, format: .currency(code: "USD"))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        Picker("Type", selection: $kind) {
                            ForEach(RecurringKind.allCases) { Label($0.displayName, systemImage: $0.systemImage).tag($0) }
                        }
                    }

                    Section {
                        Picker("Repeats", selection: $frequency) {
                            ForEach(Frequency.allCases) { Text($0.displayName).tag($0) }
                        }
                        DatePicker(kind == .payYourselfFirst ? "Next transfer" : "Next charge", selection: $nextDueDate, displayedComponents: .date)
                        if kind != .payYourselfFirst {
                            Stepper("Remind me \(remindDaysBefore) day\(remindDaysBefore == 1 ? "" : "s") before", value: $remindDaysBefore, in: 0...14)
                        }
                    } footer: {
                        if kind == .payYourselfFirst {
                            Text("Tip: match this to your payday so it's set aside the moment you're paid.")
                        }
                    }

                    if kind == .payYourselfFirst {
                        Section {
                            Picker("Goes to", selection: $destinationID) {
                                Text("Choose account").tag(UUID?.none)
                                ForEach(investmentAccounts) { account in
                                    Text("\(account.name) (\(account.institution))").tag(Optional(account.id))
                                }
                            }
                            if let item {
                                Button(loggedContribution ? "Logged ✓" : "Log a contribution now") {
                                    logContribution(for: item)
                                }
                                .disabled(loggedContribution)
                            }
                        } header: {
                            Text("Destination")
                        } footer: {
                            Text("Pay Yourself First money leaves checking but isn't counted as spending. Contributions to a Roth IRA count toward your yearly limit on the Accounts tab.")
                        }
                    }

                    Section {
                        TextField("e.g. netflix", text: $matchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("Match bank transactions containing")
                    } footer: {
                        Text("Budgy links charges with this text to this item, tracks price changes, and moves the due date forward when it's paid.")
                    }

                    if let item {
                        Section {
                            Toggle("Active", isOn: $isActive)
                            Button("Delete", role: .destructive) {
                                context.delete(item)
                                try? context.save()
                                SyncService.performHousekeeping(context: context)
                                dismiss()
                            }
                        } footer: {
                            if let last = item.lastChargedDate {
                                Text("Last charged \(last.formatted(date: .abbreviated, time: .omitted)).")
                            }
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle(item == nil ? "New \(kind.displayName)" : name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save).disabled(name.isEmpty || amount <= 0)
                }
            }
        }
    }

    private func save() {
        let target = item ?? {
            let new = RecurringItem(name: name, amount: amount, frequency: frequency, kind: kind, nextDueDate: nextDueDate, matchText: matchText)
            context.insert(new)
            return new
        }()
        if target.amount != amount && target.kind != .payYourselfFirst { target.previousAmount = 0 }
        target.name = name
        target.amount = amount
        target.frequency = frequency
        if target.kind != kind && target.systemImage == target.kind.systemImage { target.systemImage = kind.systemImage }
        target.kind = kind
        target.nextDueDate = Calendar.current.startOfDay(for: nextDueDate)
        target.matchText = matchText.isEmpty ? name.lowercased() : matchText.lowercased()
        target.remindDaysBefore = remindDaysBefore
        target.destinationAccountID = kind == .payYourselfFirst ? destinationID : nil
        if target.isActive && !isActive { target.cancelledAt = .now }
        if isActive { target.cancelledAt = nil }
        target.isActive = isActive
        target.needsReview = false
        try? context.save()
        SyncService.performHousekeeping(context: context)
        dismiss()
    }

    /// For manual tracking: records a transfer and advances the schedule.
    private func logContribution(for item: RecurringItem) {
        let transaction = Transaction(name: item.name, amount: item.amount, date: .now, kind: .contribution)
        context.insert(transaction)
        transaction.recurringItem = item
        transaction.account = accounts.first { $0.kind == .checking }
        item.lastChargedDate = .now
        item.rollForward(past: .now)
        nextDueDate = item.nextDueDate
        loggedContribution = true
        try? context.save()
    }
}
