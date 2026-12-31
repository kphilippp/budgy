import SwiftData
import SwiftUI

/// One of the few numbers pinned to the bottom of a page.
struct Fact {
    var title: String
    var value: String
    var detail: String
}

/// The layout every page shares: the key number stays put, and the streams, the list and everything else
/// scroll beneath it. Up to three facts stay at the bottom.
struct StreamPage<Top: View, Stage: View, ListHeader: View, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync
    @State private var source = {
        let source = WaterSource()
        source.isPage = true
        return source
    }()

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
            if pins { VStack(spacing: 0) { top }.fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(spacing: 0) {
                    if !pins { top }
                    VStack(spacing: 0) { stage }.tourSpot(.stage).padding(.top, 10)
                    VStack(spacing: 0) {
                        listHeader
                        list
                    }
                    .tourSpot(.list)
                    .arrivesWithPage()
                    if !pins, !facts.isEmpty { FactStrip(facts: facts).tourSpot(.facts) }
                }
                .tourContent()
            }
            .followsTour()
            .holdsWater(source, hides: false)
            .refreshable { await sync.sync(context: context) }
            // Painted over rather than masked, so moving streams never have to be drawn twice.
            .overlay(alignment: .top) { fade(from: .top, to: .bottom, height: 10) }
            .overlay(alignment: .bottom) { if pins, !facts.isEmpty { fade(from: .bottom, to: .top, height: 28) } }
            if pins, !facts.isEmpty { FactStrip(facts: facts).arrivesWithPage().tourSpot(.facts) }
        }
    }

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
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .lastTextBaseline))
        layout {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.inkSecondary)
                PageAmount(amount: amount, size: 38)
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
    var title: String
    var detail = ""
    var showsColumns = true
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
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.inkSecondary)
                .monospacedDigit()
            accessory
            if showsColumns, !typeSize.isAccessibilitySize {
                ColumnsButton(columns: $columns)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 44)
        .padding(.top, 12)
    }

    private var titleText: some View { Text(title).font(.headline.weight(.bold)).lineLimit(1) }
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
            .background(Color.surface, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

/// The facts that stay put at the bottom of the page.
struct FactStrip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var facts: [Fact]

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ForEach(facts.indices, id: \.self) { index in
                let fact = facts[index]
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.title).font(.footnote).foregroundStyle(.inkSecondary)
                    Text(fact.value).font(.callout.weight(.bold)).monospacedDigit().minimumScaleFactor(0.75)
                    Text(fact.detail).font(.footnote).foregroundStyle(.inkSecondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
        .overlay(alignment: .top) { Divider().overlay(Color.hairline).padding(.horizontal, 24) }
    }
}
