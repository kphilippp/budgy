import SwiftData
import SwiftUI

/// One of the few numbers pinned to the bottom of a page.
struct Fact {
    var title: String
    var value: String
    var detail: String
}

/// The layout every main page shares: key number and streams on top, a list that scrolls, facts that stay put.
struct StreamPage<Top: View, ListHeader: View, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync

    var facts: [Fact]
    @ViewBuilder var top: Top
    @ViewBuilder var listHeader: ListHeader
    @ViewBuilder var content: Content

    var body: some View {
        if typeSize.isAccessibilitySize || verticalSize == .compact {
            // Not enough room to pin anything: the whole page scrolls.
            ScrollView {
                VStack(spacing: 0) {
                    top
                    listHeader
                    list
                    FactStrip(facts: facts)
                }
            }
            .refreshable { await sync.sync(context: context) }
        } else {
            VStack(spacing: 0) {
                // Only the list gives up room on a short screen.
                VStack(spacing: 0) { top }.fixedSize(horizontal: false, vertical: true)
                listHeader
                ScrollView { list }
                    .refreshable { await sync.sync(context: context) }
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                        }
                    }
                FactStrip(facts: facts)
            }
        }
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
                MoneyText(amount, size: 38)
                    .foregroundStyle(amount < 0 ? Color.negative : .ink)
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
