import SwiftData
import SwiftUI

/// One of the few numbers pinned to the bottom of a page.
struct Fact {
    /// Left empty when the line under the number says it all.
    var title = ""
    var value: String
    var detail: String
    /// The end of the detail, kept whole when a long name before it has to be cut.
    var ending = ""
}

/// The layout every page shares: the key number stays put, and the streams, the list and everything else
/// scroll beneath it. Up to three facts stay at the bottom.
struct StreamPage<Top: View, Stage: View, ListHeader: View, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync

    var facts: [Fact] = []
    /// The title and key number.
    @ViewBuilder var top: Top
    /// The streams.
    @ViewBuilder var stage: Stage
    @ViewBuilder var listHeader: ListHeader
    @ViewBuilder var content: Content

    var body: some View {
        // Not enough room to pin anything: the whole page scrolls.
        let pins = !typeSize.isAccessibilitySize && verticalSize != .compact
        VStack(spacing: 0) {
            if pins, !Color.isGlass { pinnedTop }
            ScrollView {
                VStack(spacing: 0) {
                    if !pins { top }
                    VStack(spacing: 0) { stage }.tourSpot(.stage).padding(.top, 10)
                    VStack(spacing: 0) {
                        listHeader
                        list
                    }
                    .tourSpot(.list)
                    if !pins, !facts.isEmpty { FactStrip(facts: facts).tourSpot(.facts) }
                }
                .tourContent()
            }
            .followsTour()
            .refreshable { await sync.sync(context: context) }
            .floatingBars(hidesEdges: pins) { if pins { pinnedTop.padding(.bottom, 6) } } bottom: { if pins, !facts.isEmpty { FactStrip(facts: facts).tourSpot(.facts) } }
            // Painted over rather than masked, so moving streams never have to be drawn twice.
            .overlay(alignment: .top) { if !Color.isGlass { fade(from: .top, to: .bottom, height: 10) } }
            .overlay(alignment: .bottom) { if pins, !facts.isEmpty, !Color.isGlass { fade(from: .bottom, to: .top, height: 28) } }
            if pins, !facts.isEmpty, !Color.isGlass { FactStrip(facts: facts).tourSpot(.facts) }
        }
    }

    private var pinnedTop: some View { VStack(spacing: 0) { top }.fixedSize(horizontal: false, vertical: true) }

    private func fade(from start: UnitPoint, to end: UnitPoint, height: Double) -> some View {
        LinearGradient(colors: [.canvas, .canvas.opacity(0)], startPoint: start, endPoint: end)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 32)
    }
}

/// The page's key number, with a line or two of context beside it.
struct StreamHeader<Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var title: String
    var amount: Double
    /// Beside the amount, like what it's out of.
    var note = ""
    var isOver = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .lastTextBaseline))
        layout {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.inkSecondary)
                HStack(alignment: .lastTextBaseline, spacing: 7) {
                    MoneyText(amount, size: 38)
                        .foregroundStyle(amount < 0 || isOver ? Color.negative : .ink)
                        .layoutPriority(1)
                    if !note.isEmpty {
                        Text(note).font(.subheadline.weight(.medium)).foregroundStyle(.inkSecondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) { trailing }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.inkSecondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .animation(Motion.gentle, value: amount)
    }
}

/// The line above a list: what it shows, a summary, and the columns switch.
struct StreamListHeader<Accessory: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("streamColumns") private var columns = false
    @AppStorage(SettingsKeys.groupColumns) private var groupColumns = true
    var title: String
    var detail = ""
    var showsColumns = true
    /// Groups have their own choice, and start in two columns.
    var isGroups = false
    /// What it said on the page it's coming from, on its way from Today to Budget.
    var moment: HeaderMoment?
    var onBack: (() -> Void)?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let onBack {
                Button(action: onBack) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                        titleText
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to all, from \(title)")
            } else {
                titleText.accessibilityAddTraits(.isHeader)
            }
            Spacer()
            ReelText(text: detail, from: moment?.detail, time: moment.map { $0.time - 0.02 }, alignment: .trailing)
                .font(.subheadline)
                .foregroundStyle(.inkSecondary)
                .monospacedDigit()
            accessory
            if showsColumns, typeSize.fitsColumns {
                ColumnsButton(columns: isGroups ? $groupColumns : $columns)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 44)
        .padding(.top, isGroups ? 4 : 12)
    }

    private var titleText: some View { ReelText(text: title, from: moment?.title, time: moment?.time, alignment: .leading).font(.headline.weight(.bold)).lineLimit(1) }
}

/// "+" beside a list of groups.
struct AddGroupButton: View {
    var action: () -> Void

    var body: some View {
        Button("Add a group", systemImage: "plus", action: action)
            .labelStyle(.iconOnly)
            .font(.callout.weight(.bold))
            .buttonStyle(.plain)
            .frame(width: 40, height: 36)
            .contentShape(.rect)
            .padding(.trailing, -10)
    }
}

/// A number worth knowing, and the screen that explains it.
struct NumberTile<Destination: View>: View {
    var title: String
    var value: String
    var detail: String
    var color: Color = .ink
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) { NumberTileLabel(title: title, value: value, detail: detail, color: color) }
            .buttonStyle(.pressable)
    }
}

struct NumberTileLabel: View {
    var title: String
    var value: String
    var detail: String
    var color: Color = .ink
    var size = Font.callout

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.footnote).foregroundStyle(.inkSecondary)
            Text(value).font(size.weight(.bold)).foregroundStyle(color).monospacedDigit().minimumScaleFactor(0.7)
            Text(detail).font(.footnote).foregroundStyle(.inkSecondary).monospacedDigit().minimumScaleFactor(0.8)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .panel(cornerRadius: 12)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension StreamListHeader where Accessory == EmptyView {
    init(title: String, detail: String = "", showsColumns: Bool = true, onBack: (() -> Void)? = nil) {
        self.init(title: title, detail: detail, showsColumns: showsColumns, onBack: onBack) { EmptyView() }
    }
}

/// "+ Add a …" under a list.
struct AddRowButton: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
    }
}

/// A quiet sentence under a list.
struct ListNote: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }
}

/// A titled block below the main list.
struct PageSection<Content: View>: View {
    var title: String
    var trailing = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(trailing).font(.subheadline).foregroundStyle(.inkSecondary).monospacedDigit()
            }
            .padding(.bottom, 4)
            content
        }
        .padding(.horizontal, 8)
        .padding(.top, 14)
        .overlay(alignment: .top) { Divider().overlay(Color.hairline).padding(.horizontal, 8) }
    }
}

/// A plain name, detail and amount, for totals that aren't streams.
struct FigureRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var name: String
    var detail = ""
    var value: String
    var color: Color = .ink

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(name).font(.subheadline.weight(.semibold))
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(detail).font(.subheadline).foregroundStyle(.inkSecondary)
            Text(value).font(.subheadline.weight(.bold)).foregroundStyle(color).frame(minWidth: 62, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
        }
        .monospacedDigit()
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// A line that opens another screen.
struct LinkRow<Destination: View>: View {
    var title: String
    var detail: String
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(.inkSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.inkTertiary)
            }
            .padding(14)
            .panel(cornerRadius: 12)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

/// The facts that stay put at the bottom of the page.
struct FactStrip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var facts: [Fact]
    private var isUneven: Bool { !typeSize.isAccessibilitySize && facts.contains { !$0.ending.isEmpty } }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: isUneven ? 22 : 12))
        layout {
            ForEach(facts.indices, id: \.self) { index in
                let fact = facts[index]
                VStack(alignment: .leading, spacing: 1) {
                    if !fact.title.isEmpty { Text(fact.title).font(.footnote).foregroundStyle(.inkSecondary) }
                    Text(fact.value).font(.callout.weight(.bold)).monospacedDigit().minimumScaleFactor(0.75)
                    HStack(spacing: 0) {
                        Text(fact.detail)
                        if !fact.ending.isEmpty { Text(fact.ending).layoutPriority(1) }
                    }
                    .font(.footnote)
                    .foregroundStyle(.inkSecondary)
                }
                .lineLimit(1)
                // A long name takes the room the short ones don't need.
                .fixedSize(horizontal: isUneven && index > 0, vertical: false)
                .frame(maxWidth: isUneven && index > 0 ? nil : .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Color.isGlass ? 18 : 24)
        .padding(.vertical, 9)
        .overlay(alignment: .top) { if !Color.isGlass { Divider().overlay(Color.hairline).padding(.horizontal, 24) } }
        .modifier(FloatingStrip())
    }
}

/// In Liquid Glass the facts are a strip of glass over the page.
private struct FloatingStrip: ViewModifier {
    func body(content: Content) -> some View {
        if Color.isGlass { content.floatingGlass(in: .rect(cornerRadius: 24, style: .continuous)).padding(.horizontal, 12).padding(.bottom, 8) } else { content }
    }
}
