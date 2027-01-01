import SwiftData
import SwiftUI

/// How much of each card is used, and your score, side by side under the groups. Both open Credit.
struct TodayCredit: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var plans: [CardPlan]
    @Query(sort: \CreditScore.date) private var scores: [CreditScore]
    @State private var isOpen = false
    @State private var isAddingScore = false

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            if !plans.isEmpty { Button { isOpen = true } label: { used } }
            score.frame(maxWidth: plans.isEmpty || typeSize.isAccessibilitySize ? .infinity : 136)
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 4)
        .navigationDestination(isPresented: $isOpen) { CreditView() }
        .sheet(isPresented: $isAddingScore) { ScoreEditor() }
    }

    @ViewBuilder private var used: some View {
        let streams = CreditStreams(plans: plans, page: 0)
        let total = streams.cards.reduce(0) { $0 + $1.used * $1.limit }, limits = streams.cards.reduce(0) { $0 + $1.limit }
        NumberTileLabel(title: "Credit", value: streams.overall.map { "\(CardPlan.percent($0)) used" } ?? "Add a limit",
                        detail: streams.overall == nil ? "to see how much you use" : "\(total.currencyWhole) of \(limits.currencyWhole)", size: .title3)
            .overlay(alignment: .trailing) { CardLevels(used: streams.cards.map(\.used)).padding(.trailing, 14) }
    }

    private var score: some View {
        let history = CreditHistory(scores: scores, cards: [])
        return Button { if history.latest == nil { isAddingScore = true } else { isOpen = true } } label: {
            if let latest = history.latest {
                let change = history.change.map { $0.points == 0 ? "" : ", \($0.points > 0 ? "up" : "down") \(abs($0.points))" } ?? ""
                NumberTileLabel(title: "Score", value: latest.score.formatted(.number.grouping(.never)), detail: CreditHistory.band(latest.score) + change, size: .title3)
            } else {
                NumberTileLabel(title: "Score", value: "Add it", detail: "once a month", size: .title3)
            }
        }
    }
}

/// Each card as a small glass, as full as it's used. Past the dashed line, 30%, it starts to hurt a score.
private struct CardLevels: View {
    /// 0 to 1, one for each card.
    var used: [Double]
    private let height = 48.0

    var body: some View {
        // The fullest ones, when there are more than fit.
        let shown = used.count > 5 ? Array(used.sorted(by: >).prefix(5)) : used
        HStack(spacing: 5) {
            ForEach(shown.indices, id: \.self) { index in
                let color: Color = shown[index] >= 0.295 ? .streamBills : .streamSpending
                color.opacity(0.2)
                    .overlay(alignment: .bottom) { color.frame(height: height * min(max(shown[index], 0), 1)) }
                    .clipShape(.rect(cornerRadius: 3))
                    .frame(width: shown.count > 3 ? 13 : 18, height: height)
            }
        }
        .overlay(alignment: .bottom) {
            if !shown.isEmpty {
                DashedLine().stroke(Color.ink, style: StrokeStyle(lineWidth: 1.4, dash: [3, 2.5]))
                    .frame(height: 1).padding(.horizontal, -3).offset(y: -height * 0.3)
            }
        }
        .accessibilityHidden(true)
    }

    private struct DashedLine: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}
