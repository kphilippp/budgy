import SwiftUI
import SwiftData

/// Payday: a new paycheck pours in and gets its jobs, one at a time.
struct PaydayFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable var schedule: PaySchedule
    var paycheck: Transaction
    var savingsAmount: Double
    var reservedCharges: [UpcomingCharge]
    /// Bills Budgy found that aren't held back until you confirm them.
    var unconfirmedCharges: [UpcomingCharge]
    var safeToSpend: Double
    var nextPayday: Date

    @State private var step = PaydayStreams.Step.arrived
    @State private var hasMoved = false
    @State private var isFinished = false

    private var streams: PaydayStreams {
        PaydayStreams(paycheck: -paycheck.amount, savings: savingsAmount, bills: reservedCharges.reduce(0) { $0 + $1.amount }, step: step, hasMoved: hasMoved)
    }

    var body: some View {
        let streams = streams
        StreamStage(step: step, scene: streams.scene) {
            words(streams)
        } controls: {
            VStack(spacing: 2) { controls }
        }
        .padding(.top, 20)
        .background { BudgyBackground() }
        .foregroundStyle(.ink)
        .interactiveDismissDisabled()
        // Money moved and the plan is set: the two moments in this flow worth feeling.
        .sensoryFeedback(.success, trigger: hasMoved) { _, moved in moved }
        .sensoryFeedback(.success, trigger: isFinished) { _, finished in finished }
    }

    // MARK: Words

    @ViewBuilder private func words(_ streams: PaydayStreams) -> some View {
        let day = nextPayday.formatted(.dateTime.month().day())
        VStack(alignment: .leading, spacing: 10) {
            switch step {
            case .arrived:
                StageTitle("Ayy, you just got paid!")
                MoneyText(-paycheck.amount, size: 60)
                line("\(paycheck.displayName), \(paycheck.date.formatted(.dateTime.weekday(.wide).month().day()))")
            case .saving:
                StageTitle("Move your savings first")
                MoneyText(savingsAmount, size: 60)
                line("\(schedule.savingsRate.formatted(.percent.precision(.fractionLength(0)))) of your base paycheck. Move it in your bank's app, then tell Budgy it's done.")
            case .bills:
                StageTitle(!reservedCharges.isEmpty ? "Hold this back for bills" : unconfirmedCharges.isEmpty ? "No bills before \(day)" : "Are these your bills?")
                if reservedCharges.isEmpty, !unconfirmedCharges.isEmpty {
                    rows(unconfirmedCharges)
                    line("Budgy found these but isn't holding money back for them yet. Confirm them on Today.")
                } else if reservedCharges.isEmpty {
                    line("Nothing Budgy knows about is due before your next paycheck. Bills you add on Today show up here.")
                } else {
                    MoneyText(streams.bills, size: 48)
                    rows(reservedCharges)
                    if streams.uncovered >= 1 {
                        line("This check covers \(streams.covered.currencyWhole) of that. The other \(streams.uncovered.currencyWhole) comes from money you already have.")
                    }
                }
            case .room:
                StageTitle(safeToSpend < 0 ? "You're short until \(day)" : "Safe to spend until \(day)")
                MoneyText(safeToSpend, size: 60).foregroundStyle(safeToSpend < 0 ? Color.negative : .ink)
                line("This counts all your checking, minus savings, bills, what you owe on cards, and your \(schedule.checkingBuffer.currencyWhole) buffer.")
                if !unconfirmedCharges.isEmpty {
                    Text("Not counted yet: \(unconfirmedCharges.reduce(0) { $0 + $1.amount }.currencyWhole) of bills Budgy found. Confirm them on Today.")
                        .font(.callout.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func rows(_ charges: [UpcomingCharge]) -> some View {
        VStack(spacing: 0) {
            let shown = charges.count > 4 ? Array(charges.prefix(3)) : charges
            ForEach(shown) { charge in
                FigureRow(name: charge.name, detail: charge.date.formatted(.dateTime.month().day()), value: charge.amount.currencyWhole)
            }
            if shown.count < charges.count {
                let rest = charges.dropFirst(shown.count)
                FigureRow(name: "\(rest.count) more", value: rest.reduce(0) { $0 + $1.amount }.currencyWhole)
            }
        }
    }

    // MARK: Buttons

    @ViewBuilder private var controls: some View {
        switch step {
        case .arrived:
            Button("Give it a job") { go(to: .saving) }.buttonStyle(StageButtonStyle())
        case .saving:
            // The stream fills first; the same button then moves on.
            Button(hasMoved ? "Next, your bills" : "I moved it") {
                if hasMoved { go(to: .bills) } else { hasMoved = true }
            }
            .buttonStyle(StageButtonStyle())
            Button("I'll do it later") { dismiss() }
                .buttonStyle(StageLinkStyle())
                .accessibilityHint("Closes this. Budgy asks again next time you open it.")
                .opacity(hasMoved ? 0 : 1)
                .disabled(hasMoved)
        case .bills:
            Button("See what's left") { go(to: .room) }.buttonStyle(StageButtonStyle())
        case .room:
            Button("Done", action: finish).buttonStyle(StageButtonStyle())
        }
    }

    private func go(to next: PaydayStreams.Step) {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { step = next }
    }

    private func finish() {
        isFinished = true
        schedule.lastSavingsTransferPaycheckID = paycheck.id
        try? context.save()
        SyncService.performHousekeeping(context: context)
        dismiss()
    }
}
