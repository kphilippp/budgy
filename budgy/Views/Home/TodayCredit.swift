import SwiftData
import SwiftUI

/// Each card as a tiny picture of itself, its abbreviation and how full it is, then a line and the score.
/// Tap either side for the Credit page. Hold the cards to change one.
struct TodayCredit: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var plans: [CardPlan]
    @Query(sort: \CreditScore.date) private var scores: [CreditScore]
    @State private var isOpen = false
    @State private var isAddingScore = false
    @State private var editing: Account?

    var body: some View {
        let summary = CardSummary(plans: plans)
        VStack(alignment: .leading, spacing: 0) {
            // Side by side, or one over the other when the text is large.
            let isLarge = typeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                if !summary.shown.isEmpty {
                    Button { isOpen = true } label: { cards(summary).contentShape(.rect) }
                        .contextMenu {
                            ForEach(plans) { plan in Button("Change \(summary.label(of: plan))", systemImage: "pencil") { editing = plan.card } }
                        }
                    Color.hairline.frame(width: isLarge ? nil : 1, height: isLarge ? 1 : nil).padding(isLarge ? .horizontal : .vertical, 10)
                }
                score(isBeside: !summary.shown.isEmpty && !isLarge, isTall: summary.shown.count > 1)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let missing = summary.missingText {
                Button { editing = summary.missing.first?.card } label: {
                    HStack(spacing: 8) {
                        Text(missing).foregroundStyle(.inkSecondary).lineLimit(isLarge ? nil : 1)
                        Text("Add").fontWeight(.bold)
                        Spacer(minLength: 0)
                    }
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .padding(.top, -8)
            }
        }
        .buttonStyle(.pressable)
        .panel(cornerRadius: 12)
        .padding(.horizontal, 4)
        .navigationDestination(isPresented: $isOpen) { CreditView() }
        .sheet(isPresented: $isAddingScore) { ScoreEditor() }
        .sheet(item: $editing) { AccountEditor(account: $0) }
    }

    private func cards(_ summary: CardSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 7) {
                ForEach(summary.shown) { CardUse(card: $0.card, label: summary.label(of: $0), name: summary.name(of: $0), used: $0.used) }
            }
            if let rest = summary.restText { Text(rest).font(.footnote).foregroundStyle(.inkSecondary) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func score(isBeside: Bool, isTall: Bool) -> some View {
        let latest = CreditHistory(scores: scores, cards: []).latest
        let layout = isBeside && isTall ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
        return Button { if latest == nil { isAddingScore = true } else { isOpen = true } } label: {
            layout {
                if !isBeside { Text("Credit score").foregroundStyle(.inkSecondary) }
                if let latest {
                    Text(latest.score.formatted(.number.grouping(.never))).font(isBeside ? .title3.weight(.bold) : .subheadline.weight(.bold)).monospacedDigit()
                    Text(CreditHistory.band(latest.score)).foregroundStyle(.inkSecondary)
                } else {
                    Text(isBeside ? "Add score" : "Add").fontWeight(.bold)
                }
            }
            .font(.footnote)
            .lineLimit(1)
            .padding(.horizontal, isBeside ? 16 : 12)
            .padding(.vertical, isBeside ? 0 : 11)
            .frame(maxWidth: isBeside ? nil : .infinity, maxHeight: isBeside ? .infinity : nil, alignment: isBeside ? .center : .leading)
            .contentShape(.rect)
        }
        .accessibilityLabel(latest.map { "Credit score \($0.score), \(CreditHistory.band($0.score))" } ?? "Add your credit score")
    }
}

/// Which cards Today lists: the fullest first, and a line about any that don't fit or have no limit yet.
struct CardSummary {
    var shown: [CardPlan]
    var rest: [CardPlan]
    /// Left out of the total until Budgy knows their limit.
    var missing: [CardPlan]
    private var names: [String]
    private var labels: [String]

    init(plans: [CardPlan]) {
        let known = plans.filter { $0.limit > 0 }.sorted { $0.used > $1.used }
        // One more than three takes no more room than a line about it.
        let count = known.count > 4 ? 3 : known.count
        shown = Array(known.prefix(count))
        rest = Array(known.dropFirst(count))
        missing = plans.filter { $0.limit <= 0 }
        names = plans.map(\.card.name)
        labels = plans.map(\.card.shortLabel)
    }

    /// Two cards with the same name are told apart by their last digits.
    func name(of plan: CardPlan) -> String {
        names.count { $0 == plan.card.name } > 1 && !plan.card.mask.isEmpty ? "••\(plan.card.mask) \(plan.card.name)" : plan.card.name
    }

    /// The abbreviation, with the last digits if another card has the same one.
    func label(of plan: CardPlan) -> String {
        let label = plan.card.shortLabel
        return labels.count { $0 == label } > 1 && !plan.card.mask.isEmpty ? "\(label) \(plan.card.mask)" : label
    }

    var restText: String? {
        guard !rest.isEmpty else { return nil }
        let high = rest.count { $0.used >= CardUse.high }
        return "\(rest.count) more, " + (high == 0 ? "all under 30%" : high == rest.count ? "all over 30%" : "\(high) over 30%")
    }

    var missingText: String? {
        guard let first = missing.first else { return nil }
        return missing.count == 1 ? "\(name(of: first)) needs a limit" : "\(missing.count) cards need a limit"
    }
}

/// A row of the grid: the card, its abbreviation, how full it is, and a mark at 30%, where it starts to hurt a score.
private struct CardUse: View {
    /// Shows as 30%.
    static let high = 0.295

    var card: Account
    var label: String
    var name: String
    /// 0 to 1.
    var used: Double

    var body: some View {
        let isHigh = used >= Self.high
        GridRow {
            CardIcon(product: card.product)
                .accessibilityHidden(false)
                .accessibilityLabel("\(name), \(CardPlan.percent(used)) used")
            Text(label).fontWeight(.bold).lineLimit(1).fixedSize().accessibilityHidden(true)
            bar(isHigh).accessibilityHidden(true)
            Text(CardPlan.percent(used)).fontWeight(.bold).monospacedDigit().foregroundStyle(isHigh ? Color.negative : .ink)
                .fixedSize()
                .gridColumnAlignment(.trailing)
                .accessibilityHidden(true)
        }
        .font(.footnote)
    }

    private func bar(_ isHigh: Bool) -> some View {
        Color.hairline
            .overlay {
                GeometryReader { proxy in
                    (isHigh ? Color.streamBills : .streamSpending).frame(width: proxy.size.width * min(max(used, 0), 1))
                    Color.ink.frame(width: 1.5).offset(x: proxy.size.width * 0.3)
                }
            }
            .frame(height: 6)
            .clipShape(.rect(cornerRadius: 2))
    }
}
