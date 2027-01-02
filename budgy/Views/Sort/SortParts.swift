import SwiftUI

// MARK: - A store as a row

struct SortStoreRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var store: SortStore
    var picked: Set<UUID>
    var isOpen: Bool
    var isChecked: Bool
    var isLast: Bool
    var spots: SortSpots
    var onToggle: () -> Void
    var onPick: (Transaction) -> Void
    var onOpen: () -> Void

    var body: some View {
        let count = store.purchases.count { picked.contains($0.id) }
        VStack(spacing: 0) {
            Button(action: onToggle) { heading(count) }
                .buttonStyle(.pressable)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(store.name), \(details), \(store.total.currencyWhole)")
                .accessibilityAddTraits(count == store.purchases.count ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint("Picks it, to move to another group")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SortSpots.list)) } action: { spots.rows[store.id] = $0 }
                .accessibilityActions { if store.purchases.count > 1 { Button("Pick only some purchases", action: onOpen) } }
            if isOpen {
                ForEach(store.purchases) { purchase in
                    SortPurchaseLine(purchase: purchase, isPicked: picked.contains(purchase.id)) { onPick(purchase) }
                        .padding(.leading, typeSize.isAccessibilitySize ? 0 : 46)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SortSpots.list)) } action: { spots.rows[purchase.id.uuidString] = $0 }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .bottom) { if !isLast { Divider().overlay(Color.hairline).padding(.horizontal, 20) } }
    }

    private func heading(_ count: Int) -> some View {
        HStack(spacing: 12) {
            SortGroupIcon(group: store.group, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(store.name).font(.callout.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                Text(details)
                    .font(.footnote)
                    .foregroundStyle(store.group == nil ? Color.negative : .inkSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .contentTransition(.opacity)
                if typeSize.isAccessibilitySize { total }
            }
            Spacer(minLength: 6)
            if !typeSize.isAccessibilitySize { total }
            SortCheck(state: isChecked ? .filed(.stream(named: store.group?.colorName ?? "")) : count == 0 ? .off : count == store.purchases.count ? .on : .some)
        }
        .monospacedDigit()
        .padding(.vertical, 8)
        .frame(minHeight: 58)
        .contentShape(.rect)
    }

    private var total: some View { Text(store.total.currencyWhole).font(.callout.weight(.semibold)).fixedSize() }

    private var details: String {
        let count = store.purchases.count
        return (count == 1 ? store.purchases[0].date.formatted(.dateTime.month(.abbreviated).day()) : "\(count) purchases") + " · " + (store.group?.name ?? "Needs a group")
    }
}

/// One purchase from a store: when and how much. Tap to pick only that one.
struct SortPurchaseLine: View {
    var purchase: Transaction
    var isPicked: Bool
    /// A store with one purchase has nothing to pick from.
    var canPick = true
    static let height = 42.0
    var onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 12) {
                Text(purchase.date.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(.inkSecondary)
                Spacer(minLength: 8)
                Text(purchase.signedText).fontWeight(.medium)
                if canPick { SortCheck(state: isPicked ? .on : .off, size: 20).frame(width: 24) }
            }
            .font(.callout)
            .monospacedDigit()
            .frame(minHeight: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .allowsHitTesting(canPick)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

struct SortCheck: View {
    enum State: Equatable { case off, some, on, filed(Color) }

    var state: State
    var size = 24.0

    var body: some View {
        let color: Color = if case .filed(let color) = state { color } else { .ink }
        let isFull = state != .off
        ZStack {
            Circle().strokeBorder(Color.inkTertiary, lineWidth: 1.5).opacity(isFull ? 0 : 1)
            Circle().fill(color).scaleEffect(isFull ? 1 : 0.4).opacity(isFull ? 1 : 0)
            Image(systemName: state == .some ? "minus" : "checkmark")
                .font(.fixedFigtree(size * 0.46, weight: .bold))
                .foregroundStyle(color == .ink ? Color.canvas : .onStream)
                .opacity(isFull ? 1 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct SortGroupIcon: View {
    var group: Category?
    var size: Double
    /// Behind the question mark of one with no group.
    var plate = Color.surface

    var body: some View {
        Image(systemName: group?.systemImage ?? "questionmark")
            .font(.fixedFigtree(size * 0.43, weight: .semibold))
            .foregroundStyle(group == nil ? Color.ink : .onStream)
            .frame(width: size, height: size)
            .background(group.map { .stream(named: $0.colorName) } ?? plate, in: .circle)
            .accessibilityHidden(true)
    }
}

// MARK: - A store as a card

struct SortCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var store: SortStore
    var picked: Set<UUID>
    var onPick: (Transaction) -> Void

    static let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                SortGroupIcon(group: store.group, size: 46, plate: .canvas)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.name).font(.title2.weight(.bold)).lineLimit(2).minimumScaleFactor(0.8)
                    Text("\(store.purchases.count) purchase\(store.purchases.count == 1 ? "" : "s") · \(store.total.currencyWhole)")
                        .font(.subheadline)
                        .foregroundStyle(.inkSecondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if typeSize.isAccessibilitySize { lines } else {
                CappedHeight(cap: SortPurchaseLine.height * 5.5) { ViewThatFits(in: .vertical) { lines; ScrollView { lines.padding(.bottom, 16) }.scrollIndicatorsFlash(onAppear: true).mask { fade } } }
            }
        }
        .padding(20)
        .background { SortCardPlate() }
        .clipShape(Self.shape)
    }

    /// The last line on show fades, so it's clear there are more.
    private var fade: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 30)
        }
    }

    private var lines: some View {
        LazyVStack(spacing: 0) {
            ForEach(store.purchases) { purchase in
                SortPurchaseLine(purchase: purchase, isPicked: picked.contains(purchase.id), canPick: store.purchases.count > 1) { onPick(purchase) }
                    .overlay(alignment: .top) { Divider().overlay(Color.hairline) }
            }
        }
    }
}

private struct SortCardPlate: View {
    var body: some View {
        ZStack {
            SortCard.shape.fill(Color.canvas)
            SortCard.shape.fill(Color.surface)
            SortCard.shape.strokeBorder(Color.hairline)
        }
    }
}

/// The tops of the cards still to come.
struct SortCardEdges: View {
    var count: Int

    var body: some View {
        ZStack {
            ForEach(Array((0..<max(count, 0)).reversed()), id: \.self) { index in
                let depth = Double(index + 1)
                SortCardPlate()
                    .padding(.horizontal, 14 * depth)
                    .offset(y: -9 * depth)
                    .opacity(1 - 0.25 * depth)
                    .transition(.opacity)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The groups

/// One button in the grid of places a purchase can go.
enum SortTile: Identifiable {
    case group(Category), notSpending, new

    var id: String {
        switch self {
        case .group(let group): group.id.uuidString
        case .notSpending: "notSpending"
        case .new: "new"
        }
    }

    var title: String {
        switch self {
        case .group(let group): group.name
        case .notSpending: "Not spending"
        case .new: "New group"
        }
    }

    var symbol: String {
        switch self {
        case .group(let group): group.systemImage
        case .notSpending: "arrow.left.arrow.right"
        case .new: "plus"
        }
    }

    var color: Color {
        switch self {
        case .group(let group): .stream(named: group.colorName)
        case .notSpending: .streamMore
        case .new: .ink
        }
    }
}

struct SortTiles: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var groups: [Category]
    /// The group it's in now.
    var current: Category?
    var landings: [SortTile.ID: Int]
    var spots: SortSpots
    var maxHeight: Double
    var onChoose: (SortTile) -> Void

    var body: some View {
        CappedHeight(cap: maxHeight) { ViewThatFits(in: .vertical) { grid; ScrollView { grid } } }
    }

    private var grid: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            ForEach(groups.map(SortTile.group) + [.notSpending, .new]) { tile($0) }
        }
    }

    private func tile(_ tile: SortTile) -> some View {
        let isCurrent = tile.id == current?.id.uuidString
        return Button { onChoose(tile) } label: {
            VStack(spacing: 5) {
                Image(systemName: tile.symbol)
                    .font(.fixedFigtree(13, weight: .semibold))
                    .foregroundStyle(tile.id == "new" ? Color.canvas : .onStream)
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? 0 : landings[tile.id, default: 0])
                    .frame(width: 30, height: 30)
                    .background(tile.color, in: .circle)
                    .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { spots.tiles[tile.id] = $0 }
                Text(tile.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.surface, in: .rect(cornerRadius: 15))
            .overlay { if isCurrent { RoundedRectangle(cornerRadius: 15).strokeBorder(Color.ink, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.title)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// As tall as what's inside, up to a limit.
private struct CappedHeight: Layout {
    var cap: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let room = min(cap, proposal.height ?? cap)
        return subviews.first?.sizeThatFits(.init(width: proposal.width, height: room)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }
}
