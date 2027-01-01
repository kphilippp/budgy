import SwiftData
import SwiftUI

/// How much of each card is used, by name, with the score beside the total. Tap either for the Credit page.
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
            // One line for both, or one each when the text is large.
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                if !plans.isEmpty {
                    Button { isOpen = true } label: { total.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                }
                score
            }
            if !summary.shown.isEmpty {
                Button { isOpen = true } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(summary.shown) { CardUse(name: summary.name(of: $0), used: $0.used) }
                        if let rest = summary.restText { Text(rest).font(.footnote).foregroundStyle(.inkSecondary) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .contentShape(.rect)
                }
            }
            if let missing = summary.missingText {
                Button { editing = summary.missing.first?.card } label: {
                    HStack(spacing: 8) {
                        Text(missing).foregroundStyle(.inkSecondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        Text("Add").fontWeight(.bold)
                        Spacer(minLength: 0)
                    }
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .padding(.top, summary.shown.isEmpty ? -6 : -10)
            }
        }
        .buttonStyle(.pressable)
        .background(Color.surface, in: .rect(cornerRadius: 12))
        .padding(.horizontal, 4)
        .navigationDestination(isPresented: $isOpen) { CreditView() }
        .sheet(isPresented: $isAddingScore) { ScoreEditor() }
        .sheet(item: $editing) { AccountEditor(account: $0) }
    }

    private var total: some View {
        figure("Credit", CreditStreams(plans: plans).overall.map { "\(CardPlan.percent($0)) used" } ?? "")
    }

    private var score: some View {
        let latest = CreditHistory(scores: scores, cards: []).latest
        return Button { if latest == nil { isAddingScore = true } else { isOpen = true } } label: {
            figure("Score", latest?.score.formatted(.number.grouping(.never)) ?? "Add it", latest.map { CreditHistory.band($0.score) } ?? "")
                .frame(maxWidth: plans.isEmpty || typeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                .contentShape(.rect)
        }
    }

    private func figure(_ title: String, _ value: String, _ detail: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(title).font(.footnote).foregroundStyle(.inkSecondary)
            Text(value).font(.subheadline.weight(.bold)).monospacedDigit()
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.inkSecondary) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 7)
        .accessibilityElement(children: .combine)
    }
}

/// Which cards Today lists: the fullest first, and a line about any that don't fit or have no limit yet.
struct CardSummary {
    var shown: [CardPlan]
    var rest: [CardPlan]
    /// Left out of the total until Budgy knows their limit.
    var missing: [CardPlan]
    private var names: [String]

    init(plans: [CardPlan]) {
        let known = plans.filter { $0.limit > 0 }.sorted { $0.used > $1.used }
        // One more than three takes no more room than a line about it.
        let count = known.count > 4 ? 3 : known.count
        shown = Array(known.prefix(count))
        rest = Array(known.dropFirst(count))
        missing = plans.filter { $0.limit <= 0 }
        names = plans.map(\.card.name)
    }

    /// Two cards with the same name are told apart by their last digits.
    func name(of plan: CardPlan) -> String {
        names.count { $0 == plan.card.name } > 1 && !plan.card.mask.isEmpty ? "••\(plan.card.mask) \(plan.card.name)" : plan.card.name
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

/// One card's name, how full it is, and a mark at 30%, where it starts to hurt a score.
private struct CardUse: View {
    /// Shows as 30%.
    static let high = 0.295

    @Environment(\.dynamicTypeSize) private var typeSize
    var name: String
    /// 0 to 1.
    var used: Double

    var body: some View {
        let isHigh = used >= Self.high
        let percent = Text(CardPlan.percent(used)).fontWeight(.bold).monospacedDigit().foregroundStyle(isHigh ? Color.negative : .ink)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(name).fontWeight(.semibold); Spacer(minLength: 8); percent }
                    bar(isHigh)
                }
            } else {
                HStack(spacing: 10) {
                    Text(name).fontWeight(.semibold).lineLimit(1).frame(width: 108, alignment: .leading)
                    bar(isHigh)
                    percent.frame(minWidth: 36, alignment: .trailing)
                }
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(CardPlan.percent(used)) used")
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
