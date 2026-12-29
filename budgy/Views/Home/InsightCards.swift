import SwiftUI

/// What Budgy noticed in your transactions. Swipe through them, and tap one to see the charges behind it.
struct InsightCards: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var insights: [Insight]
    var cards: [Account]
    @State private var current: Insight.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "From your transactions")
            if typeSize.isAccessibilitySize {
                // Big text needs the full width and any height, so these stack instead.
                ForEach(insights) { card($0) }
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(insights) { insight in
                            card(insight)
                                .containerRelativeFrame(.horizontal) { width, _ in insights.count > 1 ? width - 28 : width }
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .scrollPosition(id: $current)
                .scrollClipDisabled()
                if insights.count > 1 { dots }
            }
        }
    }

    private func card(_ insight: Insight) -> some View {
        NavigationLink { destination(insight) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(color(insight)).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(insight.title).font(.headline).foregroundStyle(.ink).multilineTextAlignment(.leading)
                }
                Text(insight.detail).font(.subheadline).foregroundStyle(.inkSecondary).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text(insight.action).lineLimit(1)
                    Image(systemName: "chevron.right").imageScale(.small)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.accentInk)
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var dots: some View {
        let open = current ?? insights.first?.id
        return HStack(spacing: 6) {
            ForEach(insights) { insight in
                Capsule().fill(insight.id == open ? Color.ink : .inkTertiary.opacity(0.5)).frame(width: insight.id == open ? 16 : 6, height: 6)
            }
        }
        .animation(Motion.quick, value: open)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func color(_ insight: Insight) -> Color {
        switch insight.kind {
        case .chargedAfterCancel, .chargedTwice, .overUsual: .negative
        case .shortCheck, .priceUp, .cardNearLimit, .fees: .caution
        case .underUsual: .positive
        case .renewing, .habit, .maybeEnded: .accentInk
        }
    }

    @ViewBuilder private func destination(_ insight: Insight) -> some View {
        switch insight.target {
        case .transaction(let transaction): TransactionEditor(transaction: transaction)
        case .charges(let name): TransactionsPage(search: name)
        case .group(let category): GroupDetailView(category: category)
        case .recurring(let item): BillDetailView(item: item)
        case .debt: DebtPayoffView(cards: cards)
        }
    }
}
