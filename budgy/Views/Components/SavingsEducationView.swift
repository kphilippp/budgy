import SwiftUI
import SwiftData

struct SavingsFormula {
    var checkingCash: Double
    var creditCards: Double
    var upcomingBills: Double
    var plannedSavings: Double
    var checkingBuffer: Double
    var expectedBasePay: Double = 0

    var safeToSpend: Double {
        checkingCash + expectedBasePay - creditCards - upcomingBills - plannedSavings - checkingBuffer
    }
}

struct SavingsCalculationTable: View {
    var formula: SavingsFormula
    var revealedRowCount: Int = .max

    private struct Row: Identifiable {
        var id: String
        var title: LocalizedStringResource
        var amount: Double
        var isSubtraction: Bool
    }

    private var rows: [Row] {
        var result = [
            Row(id: "cash", title: "Checking accounts", amount: formula.checkingCash, isSubtraction: false),
            Row(id: "cards", title: "Credit-card balances", amount: formula.creditCards, isSubtraction: true),
            Row(id: "bills", title: "Bills before the target date", amount: formula.upcomingBills, isSubtraction: true),
            Row(id: "savings", title: "Savings and investments", amount: formula.plannedSavings, isSubtraction: true),
            Row(id: "buffer", title: "Protected checking buffer", amount: formula.checkingBuffer, isSubtraction: true)
        ]
        if formula.expectedBasePay > 0 {
            result.append(Row(id: "income", title: "Expected base pay", amount: formula.expectedBasePay, isSubtraction: false))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(rows.prefix(revealedRowCount))) { row in
                HStack {
                    Text(row.title)
                    Spacer()
                    Text(row.amount, format: .currency(code: "USD").precision(.fractionLength(0)))
                        .monospacedDigit()
                        .foregroundStyle(row.isSubtraction ? .secondary : .primary)
                        .overlay(alignment: .leading) {
                            if row.isSubtraction {
                                Text("−")
                                    .offset(x: -10)
                            }
                        }
                }
                .font(.subheadline)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if revealedRowCount >= rows.count {
                Divider().overlay(Color.hairline)
                HStack {
                    Text("Safe to Spend")
                        .font(.headline)
                    Spacer()
                    Text(formula.safeToSpend, format: .currency(code: "USD").precision(.fractionLength(0)))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(formula.safeToSpend < 0 ? .clay : .moss)
                        .contentTransition(.numericText(value: formula.safeToSpend))
                }
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// How Budgy helps you save: slide the rate and watch a paycheck split before anything can be spent.
struct SavingsEducationScreen: View {
    var body: some View { SavingsEducationPage() }
}

/// Apart from `SavingsEducationScreen` so navigation can rebuild that freely. See `FoundView`.
private struct SavingsEducationPage: View {
    @Environment(\.modelContext) private var context
    @Query private var schedules: [PaySchedule]

    var body: some View {
        EngineReader { engine in
            if let schedule = schedules.first { SavingsRatePage(schedule: schedule, paycheck: engine.basePaycheck) }
            else { ScrollView { ListNote("Add your paycheck in Settings first, and this shows how it splits.").padding(24) } }
        }
        .budgyCanvas()
        .navigationTitle("How Budgy helps you save")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            try? context.save()
            SyncService.performHousekeeping(context: context)
        }
    }
}

private struct SavingsRatePage: View {
    @Bindable var schedule: PaySchedule
    var paycheck: Double

    var body: some View {
        let saved = paycheck * schedule.savingsRate
        StreamPage {
            DetailHeader(title: "\(saved.currencyWhole) saved first", detail: "each paycheck")
        } stage: {
            StreamField(height: 200) { width in
                let inner = width - 48, parts = [("Saved first", saved, Color.streamSaving), ("Bills and spending", max(paycheck - saved, 0), .streamSpending)].filter { $0.1 > 0 }
                let tops = StreamMath.proportional(parts.map(\.1), start: 24, width: inner)
                let landings = StreamMath.roomy(parts.map(\.1), start: 24, width: inner, gap: 8, minimum: 84)
                return StreamScene(
                    source: StreamSource(x: 24, width: inner, y: 0, title: "Paycheck", value: paycheck.currencyWhole),
                    ribbons: parts.enumerated().map { index, part in
                        Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: 28, x1: landings[index].start, w1: landings[index].width, y1: 136, tail: 64, color: part.2,
                               title: part.0, value: part.1.currencyWhole, labelY: 168, accessibilityLabel: "\(part.0), \(part.1.currencyWhole)", fitsTitle: true)
                    }, height: 200
                )
            } onTap: { _ in }
        } listHeader: {
            VStack(spacing: 4) {
                HStack {
                    Text("Save from every paycheck").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(schedule.savingsRate, format: .percent.precision(.fractionLength(0))).font(.headline.weight(.bold)).monospacedDigit()
                }
                Slider(value: $schedule.savingsRate, in: 0...0.6, step: 0.01).tint(.streamSaving).accessibilityLabel("Savings rate")
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                LedgerHeading(title: "What happens to each paycheck")
                LedgerRow(name: "1. Savings leave first", note: "Before you see a number to spend, so saving never depends on what's left over.")
                LedgerRow(name: "2. Bills are held back", note: "Everything due before the month ends, including bills Budgy found.")
                LedgerRow(name: "3. Cards count as spent", note: "What you owe comes out right away. Paying the card later changes nothing, so its due date doesn't have to match your payday.")
                LedgerRow(name: "4. The rest is Safe to Spend", note: "Overtime and bonuses aren't counted until they arrive. Budgy never moves money itself.", showsDivider: false)
            }
            .padding(.horizontal, 8)
        }
    }
}
