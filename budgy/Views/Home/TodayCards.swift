import SwiftUI
import SwiftData

/// How Safe to Spend is built, plus the protected buffer that feeds it.
struct SafeToSpendBreakdownView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var monthly: MonthlySpendResult
    var schedule: PaySchedule?

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Safe to spend")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            MoneyText(monthly.left, size: 40, showsCents: true)
                            Text("\(monthly.perDay.currency) a day for \(monthly.daysRemaining) \(monthly.daysRemaining == 1 ? "day" : "days")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }

                    Section {
                        SavingsCalculationTable(
                            formula: SavingsFormula(
                                checkingCash: monthly.cash,
                                creditCards: monthly.cardOwed,
                                upcomingBills: monthly.billReserve,
                                plannedSavings: monthly.plannedSavings,
                                checkingBuffer: monthly.checkingBuffer,
                                expectedBasePay: monthly.expectedIncome
                            )
                        )
                        .padding(.vertical, 4)
                    } header: {
                        Text(periodTitle)
                    } footer: {
                        Text([SafeToSpendResult.foundNote(monthly.foundReserve), "Safe to Spend starts with included checking cash, protects savings, pays off included credit cards, reserves commitments, goals, and your checking buffer, then adds only base pay expected before this budget month ends."].compactMap(\.self).joined(separator: "\n\n"))
                    }

                    if let schedule {
                        BufferSection(schedule: schedule)
                    }

                    if !monthly.scheduled.isEmpty {
                        Section("Scheduled this month") {
                            ForEach(monthly.scheduled) { charge in
                                HStack(spacing: 12) {
                                    IconBadge(systemImage: charge.systemImage, color: color(for: charge.source), size: 30)
                                    VStack(alignment: .leading) {
                                        Text(charge.name)
                                        Text(charge.date.formatted(.dateTime.weekday(.wide).month().day()))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(charge.amount.currency).monospacedDigit()
                                }
                            }
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle("Breakdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear {
            try? context.save()
            SyncService.performHousekeeping(context: context)
        }
    }

    private var periodTitle: String {
        "Through payday on \(monthly.safeUntilDate.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private func color(for source: UpcomingCharge.Source) -> Color {
        switch source {
        case .bill: .ochre
        case .subscription: .heather
        case .payYourselfFirst: .moss
        case .creditCard: .lake
        case .goal: .rosehip
        }
    }
}

/// Cash kept in checking that Safe to Spend never counts. Lives next to the math it changes.
private struct BufferSection: View {
    @Bindable var schedule: PaySchedule

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Protected buffer", systemImage: "shield.lefthalf.filled")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(schedule.checkingBuffer.currencyWhole)
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText(value: schedule.checkingBuffer))
                }
                Slider(value: $schedule.checkingBuffer, in: 0...2_000, step: 50)
                    .accessibilityLabel("Protected checking buffer")
                    .accessibilityValue(schedule.checkingBuffer.currencyWhole)
            }
            .padding(.vertical, 4)
        } footer: {
            Text("Kept in checking and never included in Safe to Spend.")
        }
    }
}

// MARK: - Needs a decision

struct SavingsTransferReminderCard: View {
    @Environment(\.modelContext) private var context
    @Bindable var schedule: PaySchedule
    var paycheck: Transaction
    var amount: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(systemImage: "arrow.down.heart.fill", color: .positive, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pay yourself first")
                        .font(.headline)
                    Text("Move \(amount.currency) to savings or investments before spending this paycheck.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Tag("\(schedule.savingsRate.formatted(.percent.precision(.fractionLength(0)))) of base pay", systemImage: "chart.pie.fill", color: .positive)
                Spacer()
                Text("Paid \(paycheck.date.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                // This card disappears in the same update, so the haptic is fired directly.
                Haptics.success()
                withAnimation(Motion.standard) {
                    schedule.lastSavingsTransferPaycheckID = paycheck.id
                }
                try? context.save()
                SyncService.performHousekeeping(context: context)
            } label: {
                Text("I moved the money")
                    .frame(maxWidth: .infinity)
            }
            // Prominent buttons always use the accent: it's tuned so white labels stay legible.
            .buttonStyle(.glassProminent)
            .foregroundStyle(.white)
        }
        .card()
        .accessibilityElement(children: .contain)
    }
}

/// The one thing to do with spare money right now, from the save → debt → invest ladder.
struct NextMoneyStepCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.themeColor) private var themeColor
    var step: MoneyStep

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(systemImage: step.systemImage, color: themeColor, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next money step · \(step.number) of \(MoneyStep.stepCount)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(step.title)
                        .font(.headline)
                }
            }
            Text(step.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let progress = step.progress {
                ProgressBar(value: progress, color: themeColor)
                    .accessibilityLabel("Progress")
            }
            StepDots(current: step.number, total: MoneyStep.stepCount, color: themeColor)
        }
        .card()
        .accessibilityElement(children: .combine)
        .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: step.id)
    }
}

/// Where you are on the money ladder: done steps filled, the current one longer.
private struct StepDots: View {
    var current: Int
    var total: Int
    var color: Color

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...total, id: \.self) { index in
                Capsule()
                    .fill(index <= current ? color : Color.ink.opacity(0.1))
                    .frame(width: index == current ? 18 : 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

struct ExtraPayCard: View {
    @Environment(\.modelContext) private var context
    var paycheck: Transaction
    var extra: Double
    var goals: [Goal]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(systemImage: "dollarsign.arrow.circlepath", color: .positive, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("+\(extra.currency) extra this paycheck")
                        .font(.headline)
                    Text("Overtime or bonus on \(paycheck.date.formatted(.dateTime.month().day())). Where should it go?")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(goals) { goal in
                        Button {
                            assign(to: goal)
                        } label: {
                            Label(goal.name, systemImage: goal.systemImage)
                        }
                        .buttonStyle(.glass)
                        .tint(BudgyColor.named(goal.colorName))
                    }
                    Button("Keep for spending", systemImage: "cart") {
                        withAnimation(Motion.standard) { paycheck.extraPayHandled = true }
                    }
                    .buttonStyle(.glass)
                }
                .font(.subheadline.weight(.medium))
            }
            .scrollClipDisabled()
        }
        .card()
    }

    private func assign(to goal: Goal) {
        Haptics.success()
        withAnimation(Motion.standard) {
            goal.savedAmount += extra
            paycheck.extraPayHandled = true
        }
        try? context.save()
        SyncService.performHousekeeping(context: context)
    }
}

struct FundGoalsCard: View {
    @Environment(\.modelContext) private var context
    var goals: [Goal]
    var periodStart: Date

    private var total: Double { goals.reduce(0) { $0 + $1.contributionPerPaycheck } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(systemImage: "mountain.2.fill", color: .rosehip, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fund your goals").font(.headline)
                    Text("Move \(total.currency) to savings this paycheck")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 8) {
                ForEach(goals) { goal in
                    HStack(spacing: 10) {
                        IconBadge(systemImage: goal.systemImage, color: BudgyColor.named(goal.colorName), size: 26)
                        Text(goal.name)
                        Spacer()
                        Text(goal.contributionPerPaycheck.currency).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            Button {
                Haptics.success()
                withAnimation(Motion.standard) {
                    for goal in goals {
                        goal.savedAmount += goal.contributionPerPaycheck
                        goal.lastFundedPeriodStart = periodStart
                    }
                }
                try? context.save()
                SyncService.performHousekeeping(context: context)
            } label: {
                Text("I moved it").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(.white)
        }
        .card()
    }
}

/// Shows why a refresh failed instead of failing silently.
struct SyncProblemCard: View {
    var message: String

    var body: some View {
        NavigationLink {
            BankConnectionsView()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(systemImage: "exclamationmark.triangle.fill", color: .caution, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't refresh").font(.headline)
                    Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.pressable)
    }
}

struct SampleDataBanner: View {
    @Environment(\.modelContext) private var context
    @Environment(\.themeColor) private var themeColor

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemImage: "sparkles", color: themeColor, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("You're looking at sample data").font(.subheadline.weight(.semibold))
                Text("Connect your bank in Settings, or remove it when you're ready.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Remove") {
                withAnimation(Motion.standard) { SampleData.removeSampleData(context: context) }
                SyncService.performHousekeeping(context: context)
            }
            .buttonStyle(.glass)
            .font(.caption.weight(.semibold))
        }
        .card(padding: 14)
    }
}

// MARK: - Recent

struct RecentTransactionsCard: View {
    var transactions: [Transaction]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: "Recent")
                NavigationLink("See all") { TransactionListView() }
                    .font(.subheadline.weight(.medium))
            }
            VStack(spacing: 0) {
                if transactions.isEmpty {
                    Text("Transactions appear here as your bank sends them.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                }
                ForEach(transactions) { transaction in
                    NavigationLink {
                        TransactionEditor(transaction: transaction)
                    } label: {
                        TransactionRow(transaction: transaction)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 8)
                    if transaction.id != transactions.last?.id {
                        Divider().overlay(Color.hairline).padding(.leading, 48)
                    }
                }
            }
            .card(padding: 14)
        }
    }
}
