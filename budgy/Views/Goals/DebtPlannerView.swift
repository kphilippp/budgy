import SwiftUI

struct DebtPlannerView: View {
    var cards: [Account]
    @AppStorage("debtPlanner.extraMonthly") private var extraMonthly = 200.0
    @State private var terms: [String: DebtTerms] = [:]

    private var debts: [DebtInput] {
        cards.filter { $0.balance > 0 }.map { card in
            let saved = terms[card.id.uuidString] ?? DebtTerms()
            return DebtInput(id: card.id, name: card.name, balance: card.balance,
                             annualRate: saved.annualRate, minimumPayment: saved.minimumPayment)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                DebtPlannerHeader(total: debts.reduce(0) { $0 + $1.balance })
                DebtTermsCard(cards: cards, terms: $terms, save: saveTerms)
                ExtraPaymentCard(extraMonthly: $extraMonthly)

                if debts.isEmpty {
                    ContentUnavailableView("No card debt", systemImage: "checkmark.seal.fill",
                                           description: Text("Included credit cards with balances appear here."))
                } else if debts.contains(where: { $0.annualRate <= 0 || $0.minimumPayment <= 0 }) {
                    Label("Add the APR and minimum payment for every card to compare payoff plans accurately.",
                          systemImage: "info.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .card()
                } else {
                    let snowball = DebtSimulator.simulate(debts: debts, extraMonthly: extraMonthly, strategy: .snowball)
                    let avalanche = DebtSimulator.simulate(debts: debts, extraMonthly: extraMonthly, strategy: .avalanche)
                    DebtComparisonCard(snowball: snowball, avalanche: avalanche)
                    DebtOrderCard(title: "Avalanche order", subtitle: "Highest APR first — usually the least interest",
                                  names: debts.sorted { $0.annualRate > $1.annualRate }.map(\.name), color: .blue)
                    DebtOrderCard(title: "Snowball order", subtitle: "Smallest balance first — quicker early wins",
                                  names: debts.sorted { $0.balance < $1.balance }.map(\.name), color: .purple)
                }
            }
            .padding()
        }
        .budgyCanvas()
        .navigationTitle("Debt Payoff")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadTerms)
    }

    private func loadTerms() {
        guard let data = UserDefaults.standard.data(forKey: "debtPlanner.terms"),
              let decoded = try? JSONDecoder().decode([String: DebtTerms].self, from: data) else { return }
        terms = decoded
    }

    private func saveTerms() {
        guard let data = try? JSONEncoder().encode(terms) else { return }
        UserDefaults.standard.set(data, forKey: "debtPlanner.terms")
    }
}

private struct DebtTerms: Codable {
    var annualRate = 0.0
    var minimumPayment = 0.0
}

private struct DebtInput: Identifiable {
    var id: UUID
    var name: String
    var balance: Double
    var annualRate: Double
    var minimumPayment: Double
}

private enum DebtStrategy {
    case snowball, avalanche
}

private struct DebtResult {
    var months: Int
    var interest: Double
    var payoffDate: Date
}

private enum DebtSimulator {
    static func simulate(debts: [DebtInput], extraMonthly: Double, strategy: DebtStrategy) -> DebtResult {
        var balances = Dictionary(uniqueKeysWithValues: debts.map { ($0.id, $0.balance) })
        var totalInterest = 0.0
        var month = 0

        while balances.values.contains(where: { $0 > 0.005 }) && month < 600 {
            month += 1
            for debt in debts where (balances[debt.id] ?? 0) > 0 {
                let interest = (balances[debt.id] ?? 0) * debt.annualRate / 100 / 12
                balances[debt.id, default: 0] += interest
                totalInterest += interest
            }

            var availableExtra = max(extraMonthly, 0)
            for debt in debts where (balances[debt.id] ?? 0) > 0 {
                let payment = min(debt.minimumPayment, balances[debt.id] ?? 0)
                balances[debt.id, default: 0] -= payment
                availableExtra += max(debt.minimumPayment - payment, 0)
            }

            while availableExtra > 0.005,
                  let target = targetDebt(debts: debts, balances: balances, strategy: strategy) {
                let payment = min(availableExtra, balances[target.id] ?? 0)
                balances[target.id, default: 0] -= payment
                availableExtra -= payment
            }
        }

        let payoffDate = Calendar.current.date(byAdding: .month, value: month, to: .now) ?? .now
        return DebtResult(months: month, interest: totalInterest, payoffDate: payoffDate)
    }

    private static func targetDebt(debts: [DebtInput], balances: [UUID: Double], strategy: DebtStrategy) -> DebtInput? {
        let active = debts.filter { (balances[$0.id] ?? 0) > 0.005 }
        switch strategy {
        case .snowball:
            return active.min { (balances[$0.id] ?? 0) < (balances[$1.id] ?? 0) }
        case .avalanche:
            return active.max { $0.annualRate < $1.annualRate }
        }
    }
}

private struct DebtPlannerHeader: View {
    var total: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Credit-card payoff plan", systemImage: "arrow.down.right.circle.fill")
                .font(.headline)
                .foregroundStyle(.secondary)
            MoneyText(total, size: 46)
            Text("Compare the fastest motivational wins with the lowest-interest route.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct DebtTermsCard: View {
    var cards: [Account]
    @Binding var terms: [String: DebtTerms]
    var save: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Card terms").font(.headline)
            ForEach(cards.filter { $0.balance > 0 }) { card in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(card.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(card.balance.currency).font(.subheadline.monospacedDigit())
                    }
                    HStack {
                        LabeledContent("APR") {
                            TextField("0", value: rateBinding(for: card), format: .number.precision(.fractionLength(0...2)))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                            Text("%").foregroundStyle(.secondary)
                        }
                        LabeledContent("Minimum") {
                            TextField("$0", value: minimumBinding(for: card), format: .currency(code: "USD"))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 92)
                        }
                    }
                    .font(.caption)
                }
                if card.id != cards.filter({ $0.balance > 0 }).last?.id { Divider() }
            }
        }
        .card()
    }

    private func rateBinding(for card: Account) -> Binding<Double> {
        Binding(get: { terms[card.id.uuidString]?.annualRate ?? 0 }, set: { value in
            var entry = terms[card.id.uuidString] ?? DebtTerms()
            entry.annualRate = max(value, 0)
            terms[card.id.uuidString] = entry
            save()
        })
    }

    private func minimumBinding(for card: Account) -> Binding<Double> {
        Binding(get: { terms[card.id.uuidString]?.minimumPayment ?? 0 }, set: { value in
            var entry = terms[card.id.uuidString] ?? DebtTerms()
            entry.minimumPayment = max(value, 0)
            terms[card.id.uuidString] = entry
            save()
        })
    }
}

private struct ExtraPaymentCard: View {
    @Binding var extraMonthly: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Extra each month").font(.headline)
                Spacer()
                Text(extraMonthly.currencyWhole).font(.headline.monospacedDigit())
            }
            Slider(value: $extraMonthly, in: 0...2_000, step: 25)
            Text("This is added after every card's minimum payment.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }
}

private struct DebtComparisonCard: View {
    var snowball: DebtResult
    var avalanche: DebtResult

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Plan comparison").font(.headline)
            DebtResultRow(name: "Avalanche", result: avalanche, color: .blue)
            Divider()
            DebtResultRow(name: "Snowball", result: snowball, color: .purple)
            if avalanche.interest < snowball.interest {
                Text("Avalanche saves \((snowball.interest - avalanche.interest).currencyWhole) in estimated interest.")
                    .font(.caption.weight(.semibold)).foregroundStyle(.positive)
            }
        }
        .card()
    }
}

private struct DebtResultRow: View {
    var name: String
    var result: DebtResult
    var color: Color

    var body: some View {
        HStack {
            IconBadge(systemImage: "flag.checkered", color: color, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.semibold))
                Text("Debt-free (result.payoffDate.formatted(.dateTime.month(.abbreviated).year()))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(result.months) months").font(.subheadline.weight(.semibold))
                Text("\(result.interest.currencyWhole) interest").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct DebtOrderCard: View {
    var title: String
    var subtitle: String
    var names: [String]
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            ForEach(names.enumerated(), id: \.element) { index, name in
                HStack {
                    Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(color, in: .circle)
                    Text(name).font(.subheadline)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
