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
    /// How far past its budget, for where that's the number to show.
    var overBy: Double?
}

/// Rows that can regroup into two columns, gliding between the two.
struct StreamList<Menu: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var rows: [StreamRow]
    var columns: Bool
    /// What pressing and holding a row offers.
    @ViewBuilder var menu: (StreamRow.ID) -> Menu

    private var isGrid: Bool { columns && !typeSize.isAccessibilitySize }

    var body: some View {
        RowsOrColumns(progress: isGrid ? 1 : 0, fitsNames: rows.allSatisfy { $0.icon != nil }) {
            ForEach(rows) { row in
                if Menu.self == EmptyView.self {
                    StreamRowView(row: row, isTile: isGrid)
                } else {
                    StreamRowView(row: row, isTile: isGrid).contextMenu { menu(row.id) }
                }
            }
        }
        .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: isGrid)
    }
}

extension StreamList where Menu == EmptyView {
    init(rows: [StreamRow], columns: Bool) {
        self.init(rows: rows, columns: columns) { _ in EmptyView() }
    }
}

/// Lays its views out as full-width rows at 0, two columns at 1, and anywhere between while animating.
struct RowsOrColumns: Layout {
    var progress: Double
    /// Gives the column with the longer names more of the width.
    var fitsNames = false
    private let gutter = 18.0

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private func frames(width: Double, subviews: Subviews) -> (frames: [CGRect], height: Double) {
        let room = width - gutter
        var share = 0.5
        if fitsNames, progress > 0 {
            let needs = (0..<2).map { column in
                subviews.indices.filter { $0 % 2 == column }.map { subviews[$0].sizeThatFits(.unspecified).width }.max() ?? 0
            }
            if needs[0] + needs[1] > 0 { share = min(max(needs[0] / (needs[0] + needs[1]), 0.42), 0.58) }
        }
        let tiles = [room * share, room * (1 - share)]
        var rowY = 0.0, tileY = 0.0, tallest = 0.0
        var frames: [CGRect] = []
        for (index, view) in subviews.enumerated() {
            let cellWidth = width + (tiles[index % 2] - width) * progress
            let height = view.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
            let column = Double(index % 2)
            if index % 2 == 0 { tileY += tallest; tallest = 0 }
            tallest = max(tallest, height)
            frames.append(CGRect(
                x: column * (tiles[0] + gutter) * progress,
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

/// A row on its way from Today to Budget: what it said, and how far its words and amount have got.
struct RowMoment {
    var from: StreamRow
    var swap: Double
    var count: Double
}

struct StreamRowView: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var typeSize
    var row: StreamRow
    var isTile: Bool
    var moment: RowMoment?

    /// A group in two columns: one line, since its name, amount and bar say enough.
    private var isCompact: Bool { isTile && row.icon != nil && !typeSize.isAccessibilitySize }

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
        case .transaction(let transaction): HoldToMove(transaction: transaction) { label }
        case .action(let action): Button(action: action) { label }.buttonStyle(.pressable)
        case .review: NavigationLink { FoundView() } label: { label }.buttonStyle(.pressable)
        case .tab(let tab): Button { navigation.selectedTab = tab } label: { label }.buttonStyle(.pressable)
        case nil: label
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 7) {
            if isCompact {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name
                    Spacer(minLength: 0)
                    value.layoutPriority(1)
                }
            } else if isTile || typeSize.isAccessibilitySize {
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
                    // Before the spacer gets any room, or it shrinks for no reason.
                    detail.font(.subheadline).layoutPriority(0.5)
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
        .padding(.vertical, isCompact ? 6.5 : 9)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCompact ? row.detail : "")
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
                .font((isCompact ? Font.footnote : .subheadline).weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(isCompact ? 0.75 : isTile ? 0.85 : 1)
        }
    }
    /// The same size in one column or two.
    private var value: some View {
        // In two columns there's no note beside it, so a group that's over says by how much here.
        let over = isCompact ? row.overBy : nil, goal = over ?? row.value, hasTurned = (moment?.count ?? 1) > 0.5
        let amount = moment.map { $0.from.value + (goal - $0.from.value) * $0.count } ?? goal
        let word = Text(" over").font(.caption.weight(.semibold))
        return Text(over != nil && hasTurned ? "\(Text(amount.currencyWhole))\(word)" : "\(moment == nil ? row.valueText ?? amount.currencyWhole : amount.currencyWhole)")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(over != nil && hasTurned ? Color.negative : .ink)
            .monospacedDigit()
            .lineLimit(1)
    }
    private var detail: some View {
        detail(row)
            .opacity(moment.map { StreamMath.smooth($0.swap * 1.5 - 0.5) } ?? 1)
            .offset(y: moment.map { (1 - $0.swap) * 9 } ?? 0)
            .overlay(alignment: .trailing) {
                if let moment {
                    detail(moment.from).fixedSize().opacity(1 - StreamMath.smooth(moment.swap * 1.5)).offset(y: moment.swap * -9)
                }
            }
    }

    private func detail(_ row: StreamRow) -> some View {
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
                        .fill(row.isOver ? Color.negative : row.color)
                        .frame(width: proxy.size.width * min(max(moment.map { $0.from.fraction + (row.fraction - $0.from.fraction) * $0.count } ?? row.fraction, 0), 1))
                }
            }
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
