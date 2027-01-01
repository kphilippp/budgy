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
    /// How far past its budget. Two columns show this instead of the amount, unless `isOverQuiet`, and the bar marks where the budget ran out.
    var overBy: Double?
    /// Shows being over with a red amount and the bar, not words.
    var isOverQuiet = false
    fileprivate var hasRedAmount: Bool { isOverQuiet && overBy != nil }
}

/// Rows that can regroup into two columns, gliding between the two.
struct StreamList<Menu: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var rows: [StreamRow]
    var columns: Bool
    /// What pressing and holding a row offers.
    @ViewBuilder var menu: (StreamRow.ID) -> Menu

    private var isGrid: Bool { columns && typeSize.fitsColumns }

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
    private let gutter = 16.0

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
            share = Self.share(needs.map { Double($0) }, room: room)
        }
        let tiles = [room * share, room * (1 - share)]
        var rowY = 0.0, tileY = 0.0, tallest = 0.0
        var frames: [CGRect] = []
        let own = subviews.enumerated().map { index, view in
            view.sizeThatFits(ProposedViewSize(width: width + (tiles[index % 2] - width) * progress, height: nil)).height
        }
        for index in subviews.indices {
            let cellWidth = width + (tiles[index % 2] - width) * progress, neighbor = index ^ 1
            let pair = max(own[index], own.indices.contains(neighbor) ? own[neighbor] : 0)
            let height = own[index] + (pair - own[index]) * progress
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

    /// How much of the room the first column gets. When the longest names can't all have one line, they wrap,
    /// and the columns stay close to even so neither is squeezed.
    static func share(_ needs: [Double], room: Double) -> Double {
        guard needs.count == 2, needs[0] + needs[1] > 0, room > 0 else { return 0.5 }
        if needs[0] + needs[1] <= room { return min(max(needs[0] / (needs[0] + needs[1]), 0.42), 0.58) }
        let short = min(max(min(needs[0], needs[1]) / room, 0.48), 0.52)
        return needs[0] <= needs[1] ? short : 1 - short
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
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    name
                    Spacer(minLength: 0)
                    value.layoutPriority(1)
                }
                // Keeps the bars of a pair level when only one name takes two lines.
                .frame(maxHeight: .infinity, alignment: .top)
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
        .accessibilityValue(row.hasRedAmount ? "\((row.overBy ?? 0).currencyWhole) over" : !isCompact ? "" : row.overBy == nil ? row.detail : row.value >= 1 ? "\(row.value.currencyWhole) spent" : "")
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: isCompact ? 5 : 7) {
            if let icon = row.icon {
                Image(systemName: icon.systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(icon.color)
                    .frame(width: typeSize.isAccessibilitySize ? 36 : 20)
                    .accessibilityHidden(true)
            }
            Group {
                if isCompact {
                    // Every name is the same size. One too long for its column takes a second line, never breaking a word.
                    ViewThatFits(in: .horizontal) {
                        Text(row.name).lineLimit(1)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Self.lines(row.name), id: \.self) { Text($0).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                    }
                } else {
                    Text(row.name)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(isTile ? 0.85 : 1)
                }
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    /// Two lines as even as the words allow.
    static func lines(_ name: String) -> [String] {
        let words = name.split(separator: " ").map(String.init)
        guard words.count > 1 else { return [name] }
        let options = (1..<words.count).map { [words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")] }
        return options.min { $0.map(\.count).max() ?? 0 < $1.map(\.count).max() ?? 0 } ?? [name]
    }

    /// The same size in one column or two.
    private var value: some View {
        // In two columns there's no note beside it, so a group that's over says by how much here.
        let over = isCompact && !row.isOverQuiet ? row.overBy : nil, goal = over ?? row.value, hasTurned = (moment?.count ?? 1) > 0.5
        let isRed = hasTurned ? over != nil || row.hasRedAmount : moment?.from.hasRedAmount == true
        let amount = moment.map { $0.from.value + (goal - $0.from.value) * $0.count } ?? goal
        let word = Text(" over").font(.caption.weight(.semibold))
        return Text(over != nil && hasTurned ? "\(Text(amount.currencyWhole))\(word)" : "\(moment == nil ? row.valueText ?? amount.currencyWhole : amount.currencyWhole)")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(isRed ? Color.negative : .ink)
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

    /// How much of the bar is past the budget, never too little to see. `fraction` is what was spent over what was planned.
    static func past(_ fraction: Double, width: Double) -> Double {
        fraction > 1 && width > 0 ? min(max(width * (1 - 1 / fraction), 5), width - 5) : 0
    }

    private var bar: some View {
        Capsule()
            .fill(Color.hairline)
            .frame(height: 4)
            .overlay {
                GeometryReader { proxy in
                    let width = proxy.size.width, past = row.overBy != nil ? Self.past(row.fraction, width: width) : 0
                    if past > 0 {
                        // Its budget in its own color, then what went past it.
                        HStack(spacing: 2) {
                            row.color
                            Color.negative.frame(width: past)
                        }
                        .clipShape(.capsule)
                    } else {
                        Capsule()
                            .fill(row.isOver ? Color.negative : row.color)
                            .frame(width: width * min(max(moment.map { $0.from.fraction + (row.fraction - $0.from.fraction) * $0.count } ?? row.fraction, 0), 1))
                    }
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
extension DynamicTypeSize {
    /// Above this, names would be cut off in two columns, so lists keep to one.
    var fitsColumns: Bool { self < .xxLarge }
}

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
        .sensoryFeedback(.selection, trigger: columns)
        .accessibilityLabel(columns ? "Show one column" : "Show two columns")
    }
}
