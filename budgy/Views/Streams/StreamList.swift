import SwiftUI

/// One line in the list under the streams.
struct StreamRow: Identifiable {
    enum Destination {
        case recurring(RecurringItem)
        case group(Category)
        case goal(Goal)
        case account(Account)
        case transaction(Transaction)
        case action(() -> Void)
        case tab(AppTab)
        case review
    }

    /// A bill's paid circle. Empty until it's paid.
    struct Check {
        var isPaid: Bool
        /// Only bills you ticked yourself can be unticked; the bank's word stands.
        var toggle: (() -> Void)?
    }

    struct Icon {
        var systemImage: String
        var color: Color

        init(_ systemImage: String, colorName: String) {
            self.systemImage = systemImage
            color = BudgyColor.named(colorName)
        }
    }

    var id: String
    var name: String
    var detail: String
    var value: Double
    /// A group's own icon, before its name.
    var icon: Icon?
    /// Shown instead of the amount, for a date or a figure with cents.
    var valueText: String?
    /// A second line, when there's something to explain.
    var note = ""
    var fraction: Double
    var color: Color
    var isOver = false
    var check: Check?
    var destination: Destination?
}

/// Rows that can regroup into two columns, gliding between the two.
struct StreamList<Menu: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var rows: [StreamRow]
    var columns: Bool
    /// What pressing and holding a row offers.
    @ViewBuilder var menu: (StreamRow.ID) -> Menu
    @Environment(\.self) private var environment
    @State private var bars = RowBars()

    private var isGrid: Bool { columns && !typeSize.isAccessibilitySize }

    var body: some View {
        RowsOrColumns(progress: isGrid ? 1 : 0) {
            ForEach(rows) { row in
                if Menu.self == EmptyView.self {
                    StreamRowView(row: row, isTile: isGrid, bars: bars)
                } else {
                    StreamRowView(row: row, isTile: isGrid, bars: bars).contextMenu { menu(row.id) }
                }
            }
        }
        .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: isGrid)
        .coordinateSpace(.named(RowBars.space))
        .holdsWater(bars.source, hides: false)
        .onChange(of: rows.map(\.id), initial: true) { bars.set(rows, environment) }
        .onAppear { bars.set(rows, environment) }
    }
}

/// Where each row's bar is, so a page change can carry it to a row on the next page.
private final class RowBars {
    static let space = "streamList"
    let source = WaterSource()
    var frames: [StreamRow.ID: CGRect] = [:]

    func set(_ rows: [StreamRow], _ environment: EnvironmentValues) {
        source.bands = { [weak self] in
            guard let self else { return [] }
            // A long list only needs what could be on screen.
            return rows.prefix(24).compactMap { row in
                guard let frame = self.frames[row.id] else { return nil }
                let width = frame.width * min(max(row.fraction, 0), 1)
                return WaterBand(kind: .bar, color: row.barColor.components(in: environment), box: CGRect(x: frame.minX, y: frame.minY, width: width, height: frame.height))
            }
        }
    }
}

private extension StreamRow {
    var barColor: Color { isOver ? .negative : color }
}

extension StreamList where Menu == EmptyView {
    init(rows: [StreamRow], columns: Bool) {
        self.init(rows: rows, columns: columns) { _ in EmptyView() }
    }
}

/// Lays its views out as full-width rows at 0, two columns at 1, and anywhere between while animating.
private struct RowsOrColumns: Layout {
    var progress: Double
    private let gutter = 22.0

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private func frames(width: Double, subviews: Subviews) -> (frames: [CGRect], height: Double) {
        let tileWidth = (width - gutter) / 2
        let cellWidth = width + (tileWidth - width) * progress
        var rowY = 0.0, tileY = 0.0, tallest = 0.0
        var frames: [CGRect] = []
        for (index, view) in subviews.enumerated() {
            let height = view.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
            let column = Double(index % 2)
            if index % 2 == 0 { tileY += tallest; tallest = 0 }
            tallest = max(tallest, height)
            frames.append(CGRect(
                x: column * (tileWidth + gutter) * progress,
                y: rowY + (tileY - rowY) * progress,
                width: cellWidth, height: height
            ))
            rowY += height
        }
        return (frames, rowY + (tileY + tallest - rowY) * progress)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: frames(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

private struct StreamRowView: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.tourTab) private var tab
    var row: StreamRow
    var isTile: Bool
    var bars: RowBars

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            if let check = row.check { PaidCircle(name: row.name, check: check, color: row.color) }
            link
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var link: some View {
        switch row.destination {
        case .recurring(let item): NavigationLink { BillDetailView(item: item) } label: { label }.buttonStyle(.pressable)
        case .group(let category): NavigationLink { GroupDetailView(category: category) } label: { label }.buttonStyle(.pressable)
        case .goal(let goal): NavigationLink { GoalDetailView(goal: goal) } label: { label }.buttonStyle(.pressable)
        case .account(let account): NavigationLink { AccountDetailView(account: account) } label: { label }.buttonStyle(.pressable)
        case .transaction(let transaction): NavigationLink { TransactionEditor(transaction: transaction) } label: { label }.buttonStyle(.pressable)
        case .action(let action): Button(action: action) { label }.buttonStyle(.pressable)
        case .review: NavigationLink { FoundView() } label: { label }.buttonStyle(.pressable)
        case .tab(let tab): Button { navigation.selectedTab = tab } label: { label }.buttonStyle(.pressable)
        case nil: label
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 7) {
            if isTile || typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 1) {
                    name
                    HStack(alignment: .firstTextBaseline) {
                        value
                        Spacer(minLength: 4)
                        detail.font(.footnote)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name.layoutPriority(1)
                    Spacer(minLength: 0)
                    detail.font(.subheadline)
                    value.frame(minWidth: 62, alignment: .trailing)
                }
            }
            bar
            if !row.note.isEmpty {
                Text(row.note)
                    .font(.footnote)
                    .foregroundStyle(.inkSecondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 9)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let icon = row.icon {
                Image(systemName: icon.systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(icon.color)
                    .frame(width: typeSize.isAccessibilitySize ? 36 : 20)
                    .accessibilityHidden(true)
            }
            Text(row.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(isTile ? 0.85 : 1)
        }
    }
    /// The same size in one column or two.
    private var value: some View { Text(row.valueText ?? row.value.currencyWhole).font(.subheadline.weight(.bold)).monospacedDigit().lineLimit(1) }
    private var detail: some View {
        Text(row.detail)
            .foregroundStyle(row.isOver ? Color.negative : .inkSecondary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var bar: some View {
        Capsule()
            .fill(Color.hairline)
            .frame(height: 4)
            .overlay {
                GeometryReader { proxy in
                    Capsule()
                        .fill(row.barColor)
                        .frame(width: proxy.size.width * min(max(row.fraction, 0), 1))
                }
                .opacity(tab != nil && navigation.flow.hidden == tab ? 0 : 1)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RowBars.space)) } action: { bars.frames[row.id] = $0 }
            .accessibilityHidden(true)
    }
}

private struct PaidCircle: View {
    var name: String
    var check: StreamRow.Check
    var color: Color

    var body: some View {
        Group {
            if let toggle = check.toggle {
                Button(action: toggle) { circle }
                    .buttonStyle(.plain)
                    .accessibilityLabel(check.isPaid ? "Mark \(name) as not paid" : "Mark \(name) as paid")
            } else {
                circle.accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.success, trigger: check.isPaid) { _, isPaid in isPaid }
    }

    private var circle: some View {
        Image(systemName: check.isPaid ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(check.isPaid ? color : .inkTertiary)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 34, height: 44, alignment: .leading)
            .contentShape(.rect)
    }
}

/// The small icon that switches a list between rows and two columns.
struct ColumnsButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var columns: Bool

    var body: some View {
        Button { columns.toggle() } label: {
            ZStack {
                ForEach(0..<4) { index in
                    let tile = CGSize(width: Double(index % 2) * 10.5 - 5.25, height: Double(index / 2) * 9.5 - 4.75)
                    let line = CGSize(width: 0, height: Double(index) * 4.9 - 7.35)
                    RoundedRectangle(cornerRadius: 1.5)
                        .frame(width: columns ? 18.5 : 8, height: columns ? 2.2 : 7)
                        .offset(columns ? line : tile)
                }
            }
            .animation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), value: columns)
            .frame(width: 44, height: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(columns ? "Show one column" : "Show two columns")
    }
}
