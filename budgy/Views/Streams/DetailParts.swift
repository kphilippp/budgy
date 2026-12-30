import SwiftUI

// Parts shared by the screens you open from a tab: bills, transactions, history, debt, settings.

/// The line that sums a screen up, with a little context beside it.
struct DetailHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var title: String
    var detail = ""
    var note = ""
    var color: Color = .ink

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 2) {
            layout {
                Text(title)
                    .scaledFont(size: 25, weight: .bold, relativeTo: .title2)
                    .foregroundStyle(color)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.isHeader)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if !detail.isEmpty {
                    Text(detail).font(.subheadline.weight(.semibold)).foregroundStyle(.inkSecondary).lineLimit(1).contentTransition(.numericText())
                }
            }
            if !note.isEmpty {
                Text(note).font(.subheadline).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 2)
        .animation(Motion.gentle, value: title)
    }
}

/// One quiet line for something waiting on you.
struct NoticeLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var text: String
    var trailing = ""
    var color: Color = .streamBills

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.subheadline.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            Spacer(minLength: 4)
            if !trailing.isEmpty { Text(trailing).font(.subheadline).foregroundStyle(.inkSecondary) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.inkTertiary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .background(Color.surface, in: .rect(cornerRadius: 12))
        .frame(minHeight: 44)
        .contentShape(.rect)
        .padding(.horizontal, 20)
    }
}

/// Words you switch between, with a line under the one that's open.
struct TextTabs<Value: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var line
    var options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 20))
        layout {
            ForEach(options, id: \.value) { option in
                let isOpen = option.value == selection
                Button {
                    withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.subheadline.weight(isOpen ? .bold : .medium))
                        .foregroundStyle(isOpen ? Color.ink : .inkSecondary)
                        .padding(.bottom, 6)
                        .overlay(alignment: .bottom) {
                            if isOpen { Capsule().fill(Color.ink).frame(height: 2.5).matchedGeometryEffect(id: "line", in: line) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// A line in a plain list: a color, a name, and an amount.
struct LedgerRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var name: String
    var note = ""
    var dot: Color?
    var detail = ""
    var detailColor: Color = .inkSecondary
    var value = ""
    var valueColor: Color = .ink
    var valueNote = ""
    /// A setting's value reads quieter than money.
    var isQuiet = false
    var showsChevron = false
    var showsDivider = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let dot { Capsule().fill(dot).frame(width: 4, height: 20).accessibilityHidden(true) }
                if typeSize.isAccessibilitySize { stacked } else { sideBySide }
                if showsChevron {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.inkTertiary).accessibilityHidden(true)
                }
            }
            .padding(.vertical, note.isEmpty && valueNote.isEmpty ? 11 : 8)
            .frame(minHeight: 46)
            if showsDivider { Divider().overlay(Color.hairline).padding(.leading, dot == nil ? 0 : 14) }
        }
        .monospacedDigit()
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var sideBySide: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                title.lineLimit(1)
                if !note.isEmpty { noteText.lineLimit(2) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if !detail.isEmpty { detailText.lineLimit(1) }
            if !value.isEmpty || !valueNote.isEmpty {
                VStack(alignment: .trailing, spacing: 2) {
                    valueText.lineLimit(1)
                    if !valueNote.isEmpty { Text(valueNote).font(.footnote).foregroundStyle(.inkSecondary).lineLimit(1) }
                }
                .frame(minWidth: detail.isEmpty ? 0 : 62, alignment: .trailing)
                // A long name gives way, never the amount.
                .fixedSize(horizontal: !isQuiet, vertical: false)
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            title
            if !note.isEmpty { noteText }
            if !value.isEmpty { valueText }
            if !detail.isEmpty { detailText }
            if !valueNote.isEmpty { Text(valueNote).font(.footnote).foregroundStyle(.inkSecondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View { Text(name).font(.subheadline.weight(.semibold)) }
    private var noteText: some View { Text(note).font(.footnote).foregroundStyle(.inkSecondary) }
    private var detailText: some View { Text(detail).font(.subheadline).foregroundStyle(detailColor) }
    private var valueText: some View {
        Text(value).font(.subheadline.weight(isQuiet ? .medium : .bold)).foregroundStyle(isQuiet ? Color.inkSecondary : valueColor)
    }
}

/// A line with a control at its end.
struct ControlRow<Control: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var title: String
    var note = ""
    var showsDivider = true
    @ViewBuilder var control: Control

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(spacing: 0) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.inkSecondary).fixedSize(horizontal: false, vertical: true) }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                control.font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.vertical, note.isEmpty ? 0 : 6)
            if showsDivider { Divider().overlay(Color.hairline) }
        }
    }
}

/// A heading inside a plain list.
struct LedgerHeading: View {
    var title: String
    var trailing = ""
    var size: Font = .headline
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Side by side, the largest text sizes break words in the middle.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            Text(title).font(size.weight(.bold)).accessibilityAddTraits(.isHeader)
            if !typeSize.isAccessibilitySize { Spacer() }
            if !trailing.isEmpty { Text(trailing).font(.subheadline).foregroundStyle(.inkSecondary).monospacedDigit() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }
}

/// Amounts over time as streams hanging from one bar: the longer it hangs, the more it was.
struct HistoryStreams {
    struct Bar: Identifiable, Equatable {
        var id: String
        /// Nil keeps the place of a month with no history.
        var amount: Double?
        var caption: String
        var label: String
        /// Still to come, so it's only outlined.
        var isPlanned = false
    }

    var title: String
    var value: String
    var bars: [Bar]
    var selection: Bar.ID?
    var color: Color

    static let height = 242.0
    private static let top = 28.0, landing = 92.0

    func scene(width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48
        let amounts = bars.compactMap(\.amount)
        let most = amounts.max() ?? 0, least = (amounts.min() ?? 0) * 0.6
        // Months with no history still hold a little room, so the bar never looks torn.
        let quiet = max(amounts.reduce(0, +) / Double(max(amounts.count, 1)) * 0.5, 1)
        let tops = StreamMath.proportional(bars.map { max($0.amount ?? quiet, quiet * 0.2) }, start: 24, width: width)
        let landings = StreamMath.proportional(bars.map { _ in 1 }, start: 24, width: width, gap: bars.count > 8 ? 4 : 6)
        let ribbons = bars.enumerated().map { index, bar in
            let isOpen = bar.id == selection, share = most > least ? ((bar.amount ?? 0) - least) / (most - least) : 1
            let hasMoney = (bar.amount ?? 0) > 0.005
            return Ribbon(
                id: bar.id, x0: tops[index].start, w0: tops[index].width, y0: Self.top,
                x1: landings[index].start, w1: landings[index].width, y1: Self.landing, tail: hasMoney ? 28 + 86 * max(share, 0) : 12,
                color: !hasMoney ? .hairline : bar.isPlanned ? color.opacity(0.28) : color,
                flows: hasMoney && !bar.isPlanned, accessibilityLabel: bar.amount == nil ? "" : bar.label, isSelected: isOpen,
                caption: .init(text: bar.caption, y: 230, isStrong: isOpen), tag: isOpen ? bar.amount?.currencyWhole : nil
            )
        }
        return StreamScene(source: StreamSource(x: 24, width: width, y: 0, height: Self.top, title: title, value: value), ribbons: ribbons, height: Self.height)
    }
}
