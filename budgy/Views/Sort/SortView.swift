import SwiftUI
import SwiftData

/// The two ways to go through what's waiting.
enum SortStyle: String, CaseIterable {
    /// A row for every store: pick the wrong ones, move them together, approve the rest.
    case pick
    /// A card for every store.
    case cards

    var title: String { self == .pick ? "Pick and move" : "One store at a time" }
    var icon: BarIcon.Kind { self == .pick ? .pick : .cards }
}

/// Sort: new purchases already in Budgy's best guess of a group, by store. Everything to tap is at the bottom, near the thumb.
struct SortView: View {
    @Query(filter: #Predicate<Transaction> { $0.needsCategoryReview }, sort: \Transaction.date, order: .reverse)
    private var pending: [Transaction]

    var body: some View {
        NavigationStack {
            SortPage(waiting: pending.filter { $0.kind == .expense })
                .budgyCanvas()
                .navigationTitle("Sort")
                .toolbarTitleDisplayMode(.inlineLarge)
                .budgyToolbar()
        }
    }
}

/// Where things are on screen. Not watched: a card on its way reads it every frame.
final class SortSpots {
    /// The middle of each group's button.
    var tiles: [SortTile.ID: CGPoint] = [:]
    var card = CGPoint.zero
    static let list = "sortList"
    /// Each store's and purchase's row, and the part of the page on screen, both measured from the top of the list.
    var rows: [String: CGRect] = [:]
    var visible = CGRect.zero
    /// The row to keep in sight while the groups come up.
    var pushed: String?
    /// Where each store's card went, so Undo can bring it back from there.
    var flights: [SortStore.ID: SortTile.ID] = [:]
}

private struct SortPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(SyncService.self) private var sync
    @Query(sort: \Category.sortOrder) private var groups: [Category]
    @AppStorage("sortStyle") private var style = SortStyle.pick

    private let waiting: [Transaction]
    private let stores: [SortStore]

    /// Purchases, not stores, so part of a store can be picked.
    @State private var picked: Set<UUID> = []
    /// The store showing its purchases, to pick only some.
    @State private var opened: SortStore.ID?
    /// Every change, so Undo can go back one at a time.
    @State private var steps: [SortStep] = []
    /// Stores whose check has filled in, just before they leave.
    @State private var checked: Set<SortStore.ID> = []
    /// Cards put off, in order. They come up again at the end.
    @State private var skipped: [SortStore.ID] = []
    @State private var notice: Notice?
    /// The row last tapped, kept clear of the groups as they come up.
    @State private var focus: String?
    @State private var position = ScrollPosition()
    @State private var spots = SortSpots()
    /// Goes up each time purchases land in a group, to nudge its icon.
    @State private var landings: [SortTile.ID: Int] = [:]
    @State private var feel = Feel()
    @State private var height = 0.0
    @State private var showsNewGroup = false

    /// What just happened.
    private struct Notice: Equatable {
        var id = UUID()
        var text: String
    }

    /// Counts that set off a tap you can feel.
    private struct Feel: Equatable { var picked = 0, landed = 0, checked = 0, approved = 0, undone = 0 }

    init(waiting: [Transaction]) {
        self.waiting = waiting
        stores = SortStore.all(from: waiting)
    }

    private func motion(_ animation: Animation) -> Animation { Motion.animation(animation, reduceMotion: reduceMotion) }
    private var isBusy: Bool { !checked.isEmpty }

    /// The card on top.
    private var current: SortStore? { stores.first { !skipped.contains($0.id) } ?? skipped.lazy.compactMap { id in stores.first { $0.id == id } }.first }
    private var pickedPurchases: [Transaction] { waiting.filter { picked.contains($0.id) } }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        VStack(spacing: 0) {
            if !isLarge, !waiting.isEmpty, !Color.isGlass { header }
            Group {
                if style == .cards, !isLarge, !waiting.isEmpty { deck } else { scroller }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { if waiting.isEmpty { allSorted.transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity)) } }
            if !waiting.isEmpty { tray.layoutPriority(1).transition(.opacity) }
        }
        .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
        .toolbar {
            if !waiting.isEmpty {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { SortStyleSwitch(style: style) { change(to: $0) } }
                    .sharedBackgroundVisibility(Color.isGlass ? .automatic : .hidden)
            }
        }
        .sheet(isPresented: $showsNewGroup) { CategoryEditor(category: nil) }
        .task(id: notice) {
            guard let notice else { return }
            AccessibilityNotification.Announcement(notice.text).post()
            try? await Task.sleep(for: .seconds(isVoiceOverOn ? 20 : 6))
            if !Task.isCancelled { withAnimation(motion(Motion.standard)) { self.notice = nil } }
        }
        .sensoryFeedback(.selection, trigger: feel.picked)
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.8), trigger: feel.landed)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: feel.checked)
        .sensoryFeedback(.success, trigger: feel.approved)
        .sensoryFeedback(.impact(weight: .light), trigger: feel.undone)
    }

    // MARK: Top

    private var header: some View {
        let places = Set(stores.map(\.key)).count
        return HStack(alignment: .firstTextBaseline) {
            Text("\(waiting.count) left")
                .font(.title2.weight(.bold))
                .contentTransition(.numericText(value: Double(waiting.count)))
            Spacer(minLength: 8)
            Text("\(places) store\(places == 1 ? "" : "s")")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.inkSecondary)
                .contentTransition(.numericText(value: Double(places)))
        }
        .monospacedDigit()
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }

    // MARK: Middle

    private var scroller: some View {
        scrollingPage
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: {
                spots.visible = $1
                // The groups come up a little each frame, pushing the row just picked ahead of them.
                if let id = spots.pushed, let row = spots.rows[id], row.maxY + 20 - $1.height > $1.minY { position.scrollTo(y: row.maxY + 20 - $1.height) }
            }
            .onChange(of: picked.isEmpty) {
                spots.pushed = picked.isEmpty ? nil : focus
                guard !picked.isEmpty else { return }
                Task {
                    try? await Task.sleep(for: .seconds(0.7))
                    spots.pushed = nil
                }
            }
            .onChange(of: opened) {
                guard let opened, let row = spots.rows[opened], row.maxY + SortPurchaseLine.height * 4 > spots.visible.maxY else { return }
                withAnimation(motion(Motion.gentle)) { position.scrollTo(y: max(row.minY - row.height * 1.5, 0)) }
            }
    }

    private var scrollingPage: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if !waiting.isEmpty, typeSize.isAccessibilitySize || Color.isGlass { header }
                if style == .pick { list } else if let current { card(current).padding(.horizontal, 16) }
            }
            // With nothing left to sort, the page would shrink to no width and squeeze the message on it.
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)
            .tourSpot(.list)
            .tourContent()
            .coordinateSpace(.named(SortSpots.list))
        }
        // A short list rests at the bottom, within reach.
        .defaultScrollAnchor(.bottom, for: .alignment)
        .followsTour($position)
        .refreshable { await sync.sync(context: context) }
        // Fades the rows themselves, so it works over Liquid Glass's colored page too.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 20)
            }
        }
    }

    private var list: some View {
        ForEach(stores) { store in
            SortStoreRow(store: store, picked: picked, isOpen: opened == store.id, isChecked: checked.contains(store.id), isLast: store.id == stores.last?.id, spots: spots) {
                focus = store.id
                toggle(store.purchases)
            } onPick: {
                focus = $0.id.uuidString
                toggle([$0])
            } onOpen: {
                openPurchases(of: store)
            }
            .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
        }
    }

    private var deck: some View {
        VStack(spacing: 0) {
            if Color.isGlass { header }
            Spacer(minLength: 20)
            ZStack(alignment: .bottom) {
                if let current {
                    card(current)
                        .id(current.id)
                        .zIndex(Double(stores.count))
                        .transition(reduceMotion ? .opacity : .modifier(active: CardFlight(progress: 1, id: current.id, spots: spots), identity: CardFlight(progress: 0, id: current.id, spots: spots)))
                }
            }
            .background { SortCardEdges(count: min(stores.count - 1, 2)) }
            .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { spots.card = $0 }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .tourSpot(.list)
        }
        // The card passes over the groups on its way into one.
        .zIndex(1)
    }

    private func card(_ store: SortStore) -> some View {
        SortCard(store: store, picked: picked) { toggle([$0]) }
    }

    private var allSorted: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.accentInk)
                .symbolEffect(.bounce, options: .nonRepeating, value: feel.approved)
            Text("All sorted").font(.title3.weight(.bold))
            Text("New purchases wait here for a quick look when Budgy isn't sure where they go.")
                .font(.subheadline)
                .foregroundStyle(.inkSecondary)
                .multilineTextAlignment(.center)
            if !steps.isEmpty {
                Button("Undo", action: undo)
                    .font(.headline)
                    .foregroundStyle(.accentInk)
                    .frame(minWidth: 88, minHeight: 48)
                    .contentShape(.rect)
                    .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, 48)
    }

    // MARK: Bottom

    private var showsGroups: Bool { style == .cards || !picked.isEmpty }

    private var tray: some View {
        VStack(spacing: 8) {
            caption
            if showsGroups {
                SortTiles(groups: groups, current: style == .cards ? current?.group : nil, landings: landings, spots: spots, maxHeight: height * 0.46) { choose($0) }
                    .transition(reduceMotion ? .opacity : .offset(y: 16).combined(with: .opacity))
            }
            if style == .cards || picked.isEmpty {
                HStack(spacing: 8) {
                    if !steps.isEmpty { undoButton.transition(.opacity) }
                    if style == .cards { keepButton } else { approveButton }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .disabled(isBusy)
    }

    private var caption: some View {
        HStack(spacing: 0) {
            Text(captionText)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(picked.isEmpty ? Color.inkSecondary : .ink)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .monospacedDigit()
                .contentTransition(.opacity)
            Spacer(minLength: 8)
            if style == .pick, let store = wholeStorePicked, store.purchases.count > 1 { Button("Only some") { openPurchases(of: store) } }
            if !picked.isEmpty || opened != nil { Button(picked.isEmpty ? "Close" : "Cancel", action: clear) }
        }
        .buttonStyle(NoticeButtonStyle())
        .padding(.leading, 8)
        .frame(minHeight: 44)
    }

    private var captionText: String {
        if !picked.isEmpty {
            if let store = wholeStorePicked { return "Move \(store.name) to" }
            let whole = stores.filter { $0.purchases.allSatisfy { picked.contains($0.id) } }
            return whole.reduce(0) { $0 + $1.purchases.count } == picked.count ? "Move \(whole.count) stores to" : "Move \(picked.count) purchase\(picked.count == 1 ? "" : "s") to"
        }
        if let notice { return notice.text }
        if opened != nil { return "Tap the purchases to move" }
        if style == .pick { return "Tap any store in the wrong group" }
        return (current?.purchases.count ?? 0) > 1 ? "Tap a group, or a purchase to split it off" : "Tap the group it belongs in"
    }

    /// The one store picked, when that's all that is.
    private var wholeStorePicked: SortStore? {
        stores.first { $0.purchases.count == picked.count && $0.purchases.allSatisfy { picked.contains($0.id) } }
    }

    private var undoButton: some View {
        Button(action: undo) {
            BarIcon(kind: .undo)
                .frame(width: 22, height: 22)
                .frame(width: 58, height: 50)
                .modifier(SortPlate(color: .surface))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Undo")
    }

    private var approveButton: some View {
        let ready = stores.filter { $0.group != nil }, count = ready.reduce(0) { $0 + $1.purchases.count }
        return bigButton(count == 0 ? "Nothing to approve yet" : count == waiting.count && count > 1 ? "Approve all \(count)" : "Approve \(count)", isOn: count > 0) { approve(ready) }
            .contentTransition(.numericText(value: Double(count)))
    }

    /// Leaves the card where it is, or puts off one that has no group.
    private var keepButton: some View {
        let group = current?.group
        let some = picked.isEmpty ? "" : " \(picked.count)"
        return bigButton(group.map { "Keep\(some) in \($0.name)" } ?? (stores.count > 1 ? "Skip for now" : "Pick a group"), isOn: group != nil || stores.count > 1, isQuiet: group == nil) {
            if let group { file(in: group) } else { skip() }
        }
    }

    private func bigButton(_ title: String, isOn: Bool, isQuiet: Bool = false, action: @escaping () -> Void) -> some View {
        let isSolid = isOn && !isQuiet
        return Button(action: action) {
            Text(title)
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isSolid ? Color.canvas : isOn ? .ink : .inkSecondary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .modifier(SortPlate(color: isSolid ? .ink : .surface))
        }
        .buttonStyle(.pressable)
        .disabled(!isOn)
    }

    // MARK: Picking

    private func change(to new: SortStyle) {
        guard new != style, !isBusy else { return }
        feel.picked += 1
        withAnimation(motion(Motion.standard)) {
            style = new
            picked = []
            opened = nil
            notice = nil
        }
    }

    private func toggle(_ purchases: [Transaction]) {
        guard !isBusy else { return }
        let ids = Set(purchases.map(\.id))
        feel.picked += 1
        withAnimation(motion(Motion.standard)) {
            notice = nil
            if ids.isSubset(of: picked) { picked.subtract(ids) } else { picked.formUnion(ids) }
        }
    }

    private func openPurchases(of store: SortStore) {
        guard !isBusy else { return }
        withAnimation(motion(Motion.gentle)) {
            picked = []
            opened = store.id
            notice = nil
        }
    }

    private func clear() {
        withAnimation(motion(Motion.standard)) {
            picked = []
            opened = nil
        }
    }

    // MARK: Changes

    private func choose(_ tile: SortTile) {
        guard !isBusy else { return }
        switch tile {
        case .new: showsNewGroup = true
        case .group(let group): if style == .cards { file(in: group) } else { move(to: group) }
        case .notSpending: setAside()
        }
    }

    private func move(to group: Category) {
        let purchases = pickedPurchases
        guard !purchases.isEmpty, group.modelContext != nil else { return }
        withAnimation(motion(Motion.gentle)) {
            steps.append(.move(purchases, to: group, context: context))
            finish("\(purchases.count) moved to \(group.name)")
        }
        land(on: SortTile.group(group).id)
    }

    /// Files the card on top, or only what's picked on it.
    private func file(in group: Category) {
        guard group.modelContext != nil else { return }
        leaveCard(for: .group(group)) { purchases, isKept in
            steps.append(.approve(purchases, in: group, waiting: waiting.filter { $0.modelContext != nil }, context: context))
            finish("\(purchases.count) \(isKept ? "kept in" : "moved to") \(group.name)")
        }
    }

    /// Transfers and anything else that isn't a purchase.
    private func setAside() {
        func change(_ purchases: [Transaction]) {
            steps.append(.notSpending(purchases, context: context))
            finish(purchases.count == 1 ? "1 isn't spending" : "\(purchases.count) aren't spending")
        }
        if style == .cards {
            leaveCard(for: .notSpending) { purchases, _ in change(purchases) }
        } else {
            let purchases = pickedPurchases
            guard !purchases.isEmpty else { return }
            withAnimation(motion(Motion.gentle)) { change(purchases) }
            land(on: SortTile.notSpending.id)
        }
    }

    private func leaveCard(for tile: SortTile, change: ([Transaction], _ isKept: Bool) -> Void) {
        guard let current else { return }
        let purchases = picked.isEmpty ? current.purchases : pickedPurchases
        guard !purchases.isEmpty else { return }
        var isKept = false
        if case .group(let group) = tile { isKept = group.id == current.group?.id }
        spots.flights[current.id] = tile.id
        withAnimation(motion(.smooth(duration: 0.42)), completionCriteria: .logicallyComplete) { change(purchases, isKept) } completion: { land(on: tile.id) }
    }

    private func finish(_ text: String) {
        picked = []
        opened = nil
        notice = Notice(text: text)
    }

    private func land(on tile: SortTile.ID) {
        landings[tile, default: 0] += 1
        feel.landed += 1
    }

    private func skip() {
        guard let current else { return }
        feel.picked += 1
        spots.flights[current.id] = nil
        withAnimation(motion(Motion.gentle)) {
            skipped.removeAll { $0 == current.id }
            skipped.append(current.id)
            picked = []
            notice = nil
        }
    }

    /// The checks fill in one after another, then everything approved leaves together.
    private func approve(_ leaving: [SortStore]) {
        guard !isBusy, !leaving.isEmpty else { return }
        notice = nil
        // Exactly what was on screen: a sync may change things before the checks are done.
        let promised = leaving.flatMap { store in store.purchases.map { (purchase: $0, group: store.group?.id) } }
        Task {
            let pause = min(0.05, 0.5 / Double(leaving.count))
            for store in leaving {
                withAnimation(motion(Motion.standard)) { _ = checked.insert(store.id) }
                feel.checked += 1
                try? await Task.sleep(for: .seconds(pause))
            }
            try? await Task.sleep(for: .seconds(0.2))
            let purchases = promised.filter { $0.purchase.modelContext != nil && $0.purchase.needsCategoryReview && $0.purchase.category?.id == $0.group }.map(\.purchase)
            withAnimation(motion(Motion.gentle)) {
                if !purchases.isEmpty {
                    steps.append(.approve(purchases, waiting: waiting.filter { $0.modelContext != nil }, context: context))
                    finish("\(purchases.count) approved")
                }
                checked = []
            }
            if !purchases.isEmpty { feel.approved += 1 }
        }
    }

    private func undo() {
        guard !isBusy, let step = steps.popLast() else { return }
        withAnimation(motion(Motion.gentle)) {
            picked = []
            opened = nil
            notice = nil
            skipped = []
            step.undo(context: context)
        }
        feel.undone += 1
    }
}

struct SortPlate: ViewModifier {
    var color: Color

    func body(content: Content) -> some View {
        if Color.isGlass { content.modifier(StageButtonPlate(color: color)) } else { content.background(color, in: .rect(cornerRadius: 15)) }
    }
}

// MARK: - Switching

/// Two small icons at the top: the rows, and the cards.
private struct SortStyleSwitch: View {
    var style: SortStyle
    var onChange: (SortStyle) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SortStyle.allCases, id: \.self) { item in
                Button { onChange(item) } label: {
                    BarIcon(kind: item.icon)
                        .frame(width: 17, height: 17)
                        .opacity(item == style ? 1 : 0.4)
                        .frame(width: 36, height: 30)
                        .background { if item == style { Capsule().fill(Color.canvas).padding(2) } }
                        .frame(height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(item == style ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(item.title) }
            }
        }
        .background { if !Color.isGlass { Capsule().fill(Color.surface).frame(height: 30) } }
    }
}

// MARK: - A card on its way

/// Goes into the button it was filed with, shrinking as it gets there. One that isn't going anywhere sinks back into the stack.
private struct CardFlight: ViewModifier, Animatable {
    var progress: Double
    var id: SortStore.ID
    var spots: SortSpots

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let end = spots.flights[id].flatMap { spots.tiles[$0] }
        content
            .scaleEffect(end == nil ? 1 - 0.06 * progress : 1 - 0.9 * progress)
            .opacity(end == nil ? 1 - progress : min(1, (1 - progress) * 3))
            .offset(x: end.map { ($0.x - spots.card.x) * progress } ?? 0, y: end.map { ($0.y - spots.card.y) * progress } ?? -10 * progress)
    }
}
