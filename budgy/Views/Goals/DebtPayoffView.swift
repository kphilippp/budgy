import SwiftUI

/// Debt payoff: a river as wide as what you pay each month and as long as it takes. Drag it wider and it gets shorter.
struct DebtPayoffView: View {
    var cards: [Account]
    @AppStorage(DebtTerms.extraKey) private var extra = 200.0
    @AppStorage("debtPlanner.order") private var order = DebtPayoff.Order.highestRate.rawValue
    @State private var terms = DebtTerms.saved()
    /// The extra amount while the grip is being dragged.
    @State private var dragged: Double?
    @State private var editing: Account?

    var body: some View {
        let owing = cards.filter { $0.balance > 0.005 }.sorted { $0.balance > $1.balance }
        let debts = owing.map { DebtPayoff.Card(account: $0, terms: terms[$0.id.uuidString]) }
        let chosen = DebtPayoff.Order(rawValue: order) ?? .highestRate
        let amount = dragged ?? extra
        let plan = DebtPayoff(cards: debts, extra: amount, order: chosen)
        let other = DebtPayoff(cards: debts, extra: amount, order: chosen == .highestRate ? .smallestBalance : .highestRate)

        StreamPage(facts: debts.isEmpty ? [] : facts(plan)) {
            DetailHeader(
                title: debts.isEmpty ? "No card debt" : "\(plan.owed.currencyWhole) owed",
                detail: debts.isEmpty ? "" : DebtPayoff.date(after: plan.months).map { "Debt-free \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? "Not paid off yet"
            )
        } stage: {
            if !debts.isEmpty {
                PayoffRiver(plan: plan, colors: colors(debts), extra: $extra, dragged: $dragged)
            }
        } listHeader: {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if debts.isEmpty {
                    ListNote("Cards with a balance show up here, with how long they'd take to pay off.")
                } else {
                    if !plan.finishes {
                        Text("This doesn't cover the interest. Pay more each month and an end date appears.")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.negative).padding(.vertical, 8)
                    }
                    extraRow(debts)
                    if debts.count > 1 {
                        LedgerHeading(title: "Which card gets the extra?")
                        let byRate = chosen == .highestRate ? plan : other, bySize = chosen == .highestRate ? other : plan
                        ChoiceRow(title: "Highest rate first", note: summary(byRate), isOn: chosen == .highestRate) { order = DebtPayoff.Order.highestRate.rawValue }
                        ChoiceRow(title: "Smallest card first", note: summary(bySize), isOn: chosen == .smallestBalance) { order = DebtPayoff.Order.smallestBalance.rawValue }
                    }
                    LedgerHeading(title: owing.count == 1 ? "Your card" : "Your cards", trailing: "tap to edit")
                    ForEach(Array(zip(owing, debts)), id: \.0.id) { account, debt in
                        Button { editing = account } label: {
                            LedgerRow(
                                name: debt.name, note: "\(debt.rate.formatted(.number.precision(.fractionLength(0...2))))% rate\(debt.isEstimated ? ", a typical card" : "")",
                                dot: colors(debts)[debt.id], value: debt.balance.currencyWhole, valueNote: "\(debt.minimum.currencyWhole) minimum"
                            )
                        }
                        .buttonStyle(.pressable)
                    }
                    if debts.contains(where: \.isEstimated) {
                        ListNote("Banks don't share your rate or minimum payment. Tap a card and copy them from its statement to make this exact.")
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .budgyCanvas()
        .navigationTitle("Debt payoff")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { account in
            CardTermsEditor(account: account, terms: terms[account.id.uuidString] ?? DebtTerms()) {
                terms[account.id.uuidString] = $0
                DebtTerms.save(terms)
            }
        }
        .sensoryFeedback(.selection, trigger: order)
    }

    private func extraRow(_ debts: [DebtPayoff.Card]) -> some View {
        ControlRow(title: "Extra each month", note: "On top of the minimums") {
            HStack(spacing: 4) {
                StepButton(systemImage: "minus", label: "Pay less") { extra = max(extra - 25, 0) }
                Text((dragged ?? extra).currencyWhole).font(.headline.weight(.bold)).monospacedDigit().contentTransition(.numericText()).frame(minWidth: 58)
                StepButton(systemImage: "plus", label: "Pay more") { extra = min(extra + 25, PayoffRiver.most(debts, extra: extra + 25)) }
            }
            .animation(Motion.quick, value: extra)
        }
    }

    private func colors(_ debts: [DebtPayoff.Card]) -> [UUID: Color] {
        let names = ["", "orange", "pink", "teal", "purple", "green", "brown"]
        return Dictionary(uniqueKeysWithValues: debts.enumerated().map { ($1.id, $0 % names.count == 0 ? .streamSaving : .stream(named: names[$0 % names.count])) })
    }

    private func summary(_ plan: DebtPayoff) -> String {
        guard let date = DebtPayoff.date(after: plan.months) else { return "Never at this pace" }
        return "\(date.formatted(.dateTime.month(.abbreviated).year())), \(plan.interest.currencyWhole) interest"
    }

    private func facts(_ plan: DebtPayoff) -> [Fact] {
        let months = Int(plan.months.rounded(.up))
        return [
            Fact(title: "Extra", value: plan.extra.currencyWhole, detail: "a month"),
            Fact(title: "Interest", value: plan.finishes ? plan.interest.currencyWhole : "Keeps growing", detail: plan.finishes ? "in total" : "at this pace"),
            Fact(title: "Months left", value: plan.finishes ? "\(months)" : "No end", detail: "at this pace")
        ]
    }
}

private struct StepButton: View {
    var systemImage: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.subheadline.weight(.bold))
                .frame(width: 34, height: 34).background(Color.surface, in: .circle)
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .buttonRepeatBehavior(.enabled)
    }
}

private struct ChoiceRow: View {
    var title: String
    var note: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ControlRow(title: title, note: note) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(isOn ? Color.ink : .inkTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .monospacedDigit()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The river itself, with the bar you drag and the date each card is done.
private struct PayoffRiver: View {
    var plan: DebtPayoff
    var colors: [UUID: Color]
    @Binding var extra: Double
    @Binding var dragged: Double?
    @State private var start: Double?

    private static let bar = 28.0, tallest = 304.0

    /// The most the grip reaches: enough to clear everything in a few months.
    static func most(_ cards: [DebtPayoff.Card], extra: Double) -> Double {
        max(600, (cards.reduce(0) { $0 + $1.balance } / 5 / 50).rounded(.up) * 50, extra)
    }

    /// A longer payoff is a longer river, with long ones eased so short ones stay readable.
    private var length: Double {
        plan.finishes ? min(max(Self.tallest * pow(plan.months / 60, 0.42), 96), Self.tallest) : Self.tallest
    }

    var body: some View {
        GeometryReader { proxy in
            let inner = proxy.size.width - 48, most = Self.most(plan.cards, extra: extra)
            let narrow = min(140, inner * 0.42), wide = inner * 0.66
            let width = narrow + (wide - narrow) * min(plan.extra / most, 1)
            let perPoint = most / (wide - narrow)

            ZStack(alignment: .topLeading) {
                RiverField(river: river(width: width), isHeld: dragged != nil)
                Rectangle().fill(Color.ink).frame(width: width, height: Self.bar)
                    .overlay {
                        HStack(spacing: 6) {
                            Text("Each month").fontWeight(.semibold)
                            Spacer(minLength: 0)
                            Text(plan.monthly.currencyWhole).fontWeight(.bold)
                        }
                        .font(.footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.canvas)
                        .padding(.leading, 12).padding(.trailing, 20)
                    }
                    .offset(x: 24)
                    .animation(dragged == nil ? Motion.gentle : nil, value: width)
                Text("Drag to pay more").font(.footnote.weight(.semibold)).foregroundStyle(.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: max(inner - width - 20, 0), height: Self.bar, alignment: .leading)
                    .offset(x: 24 + width + 20)
                    .opacity(inner - width > 96 ? 1 : 0)
                    .accessibilityHidden(true)
                ForEach(labels) { label in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(label.name) paid").font(.footnote.weight(.bold))
                        Text(label.date).font(.footnote).foregroundStyle(.inkSecondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: max(inner - width - 22, 0), alignment: .leading)
                    .background(alignment: .leading) {
                        Path { path in
                            path.move(to: CGPoint(x: -18, y: label.end - label.y + 8))
                            path.addLine(to: CGPoint(x: -5, y: 8))
                        }
                        .stroke(Color.inkTertiary, style: StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
                    }
                    .offset(x: 24 + width + 22, y: label.y - 8)
                    .animation(dragged == nil ? Motion.gentle : nil, value: label)
                }
                .accessibilityHidden(true)
                StreamGrip()
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
                    .gesture(SidewaysPan(anyDirection: true) { moved in
                        let from = start ?? extra
                        start = from
                        dragged = min(max(((from + moved.width * perPoint) / 5).rounded() * 5, 0), most)
                    } onEnd: { moved in
                        if moved != nil, let dragged { extra = dragged }
                        dragged = nil
                        start = nil
                    })
                    .offset(x: 24 + width - 24, y: Self.bar / 2 - 24)
                    .animation(dragged == nil ? Motion.gentle : nil, value: width)
                    .accessibilityElement()
                    .accessibilityLabel("Extra each month")
                    .accessibilityValue(plan.extra.currencyWhole)
                    .accessibilityAdjustableAction { extra = min(max(extra + ($0 == .increment ? 25 : -25), 0), most) }
            }
        }
        .frame(height: max(Self.bar + length, (labels.last?.y ?? 0) + 30) + 14)
        .animation(dragged == nil ? Motion.gentle : nil, value: length)
        .dynamicTypeSize(.large)
        .sensoryFeedback(.selection, trigger: start != nil) { _, isDown in isDown }
        .sensoryFeedback(.selection, trigger: Int((dragged ?? extra) / 50)) { _, _ in dragged != nil }
    }

    /// The card being paid first sits on the right, so its money can move over as it finishes.
    private var bands: [Int] {
        plan.cards.indices.sorted { a, b in
            let first = plan.cards[a], second = plan.cards[b]
            return switch plan.order {
            case .highestRate: (first.rate, -first.balance) < (second.rate, -second.balance)
            case .smallestBalance: first.balance > second.balance
            }
        }
    }

    private func river(width: Double) -> River {
        let steps = plan.shares.count, bands = self.bands, samples = 60, reach = 6
        let levels = (0...samples).map { index in
            // Widths ease between cards, so a finished card's money is seen moving to the next one.
            let middle = Int((Double(index) / Double(samples) * Double(max(steps - 1, 0))).rounded())
            var widths = bands.map { _ in 0.0 }
            for step in (middle - reach)...(middle + reach) where steps > 0 {
                let shares = plan.shares[min(max(step, 0), steps - 1)]
                for (slot, card) in bands.enumerated() { widths[slot] += shares[card] }
            }
            let total = max(widths.reduce(0, +), 0.000_1)
            return River.level(y: Self.bar + length * Double(index) / Double(samples), x: 24, widths: widths.map { $0 / total * width })
        }
        return River(
            id: "\(plan.order.rawValue)-\(bands.map { plan.cards[$0].id.uuidString }.joined())",
            colors: bands.map { colors[plan.cards[$0].id] ?? .streamSaving }, levels: levels, isCurved: false
        )
    }

    private struct Label: Identifiable, Equatable {
        var id: UUID
        var name: String
        var date: String
        /// Where the card really ends, and where there's room to say so.
        var end: Double
        var y: Double
    }

    private var labels: [Label] {
        let done = plan.cards.indices.filter { plan.ends[$0] < DebtPayoff.limit }.sorted { plan.ends[$0] < plan.ends[$1] }.suffix(7)
        var last = Self.bar + 2
        var result = done.map { index in
            let end = Self.bar + length * min(plan.ends[index] / max(plan.months, 0.1), 1)
            let y = max(end, last + 36)
            last = y
            let date = DebtPayoff.date(after: plan.ends[index])?.formatted(.dateTime.month(.abbreviated).year()) ?? ""
            return Label(id: plan.cards[index].id, name: plan.cards[index].name, date: date, end: end, y: y)
        }
        // Several cards finishing together would run off the bottom: push them back up.
        var floor = Self.bar + Self.tallest - 14
        for index in result.indices.reversed() {
            result[index].y = min(result[index].y, floor)
            floor = result[index].y - 36
        }
        return result
    }
}

private struct CardTermsEditor: View {
    @Environment(\.dismiss) private var dismiss
    var account: Account
    @State var terms: DebtTerms
    var save: (DebtTerms) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        LabeledContent("Interest rate") {
                            HStack(spacing: 2) {
                                TextField("22", value: $terms.annualRate, format: .number.precision(.fractionLength(0...2)))
                                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                Text("%").foregroundStyle(.inkSecondary)
                            }
                        }
                        LabeledContent("Minimum payment") { CurrencyField("Amount", value: $terms.minimumPayment) }
                    } footer: {
                        Text("Both are on your statement. The rate is called APR for purchases.")
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        terms.annualRate = min(max(terms.annualRate, 0), 99)
                        terms.minimumPayment = max(terms.minimumPayment, 0)
                        save(terms)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
