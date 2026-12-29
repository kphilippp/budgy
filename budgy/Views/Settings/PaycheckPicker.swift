import SwiftUI
import SwiftData

/// Deposits from the bank, one line for each place they come from. Tap the one that's your pay.
struct PaySourceList: View {
    var sources: [PaySource]
    var selection: String?
    var pick: (PaySource) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(sources) { source in
                let isOn = source.rule == selection
                Button { pick(source) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(isOn ? Color.streamSpending : .inkTertiary)
                            .contentTransition(.symbolEffect(.replace))
                        LedgerRow(name: source.name, note: note(source), value: source.usual.currencyWhole, valueNote: source.deposits.count > 1 ? "usually" : "once",
                                  showsDivider: source.id != sources.last?.id)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func note(_ source: PaySource) -> String {
        let last = "last \(source.last.formatted(.dateTime.month(.abbreviated).day()))"
        return source.frequency.map { "\($0.plain.capitalizedFirst), \(last)" } ?? last.capitalizedFirst
    }
}

/// Which deposit is your paycheck. Budgy remembers how its name starts and counts every one that matches.
struct PaycheckPicker: View {
    @Environment(\.modelContext) private var context
    @State private var showsAll = false

    var body: some View {
        EngineReader { engine in
            let sources = engine.paySources, likely = sources.filter(\.isLikely)
            let shown = showsAll || likely.isEmpty ? sources : likely
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    StageTitle("Which one is your paycheck?", detail: "Budgy remembers the name, not the amount. Short weeks and overtime still count.")
                        .padding(.bottom, 12)
                    if sources.isEmpty {
                        ListNote("No deposits yet. They show up here once your bank sends them.")
                    } else {
                        PaySourceList(sources: shown, selection: selection(engine)) { source in
                            withAnimation(Motion.quick) { SyncService.usePaycheck(source, context: context) }
                            SyncService.performHousekeeping(context: context)
                        }
                        if shown.count < sources.count {
                            Button("Show every deposit") { withAnimation(Motion.standard) { showsAll = true } }
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }
                    }
                }
                .padding(24)
            }
        }
        .budgyCanvas()
        .navigationTitle("Your paycheck")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func selection(_ engine: FinanceEngine) -> String? {
        guard let paycheck = engine.paychecks.first else { return nil }
        return PaycheckRule.start(of: paycheck)
    }
}
