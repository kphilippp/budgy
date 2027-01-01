import SwiftUI
import SwiftData

/// Sort: new purchases already in Budgy's best guess of a group. Look them over, move any that are wrong, approve the rest.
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

private struct ApprovePlate: ViewModifier {
    var color: Color

    func body(content: Content) -> some View {
        if Color.isGlass { content.modifier(StageButtonPlate(color: color)) } else { content.background(color, in: .rect(cornerRadius: 15)) }
    }
}

private struct SortPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(SyncService.self) private var sync
    @Environment(MoveMenu.self) private var menu: MoveMenu?

    private let waiting: [Transaction]
    private let piles: [SortPile]

    @State private var open: Set<String> = [SortPile.unplacedID]
    /// Every change, so Undo can go back one at a time.
    @State private var steps: [SortStep] = []
    /// Groups whose check has filled in, just before they leave.
    @State private var checked: Set<String> = []
    @State private var notice: Notice?
    @State private var flights: [Flight] = []
    @State private var spots = SortSpots()
    /// Goes up each time a purchase lands in a group, to nudge its icon.
    @State private var landings: [String: Int] = [:]
    @State private var feel = Feel()

    /// What just happened.
    struct Notice: Equatable {
        var id = UUID()
        var text: String
        /// The other purchases from the same place, and where they could go too.
        var others: [Transaction] = []
        var group: Category?
    }

    /// Counts that set off a tap you can feel.
    struct Feel: Equatable { var opened = 0, landed = 0, checked = 0, approved = 0, undone = 0 }

    init(waiting: [Transaction]) {
        self.waiting = waiting
        piles = SortPile.all(from: waiting)
    }

    private var ready: [SortPile] { piles.filter { $0.group != nil } }
    private var unplaced: Int { waiting.count { $0.category == nil } }
    private func motion(_ animation: Animation) -> Animation { Motion.animation(animation, reduceMotion: reduceMotion) }

    var body: some View {
        let pins = !typeSize.isAccessibilitySize
        VStack(spacing: 0) {
            if pins, !waiting.isEmpty, !Color.isGlass { header }
            ScrollView {
                VStack(spacing: 0) {
                    if !pins, !waiting.isEmpty { header }
                    list
                }
                .padding(.bottom, 28)
                .tourSpot(.list)
                .tourContent()
            }
            .followsTour()
            .refreshable { await sync.sync(context: context) }
            .floatingBars(hidesEdges: pins) { if pins, !waiting.isEmpty { header } } bottom: { if !waiting.isEmpty { approveButton } }
            .overlay(alignment: .top) { if !Color.isGlass { fade(from: .top, to: .bottom, height: 8) } }
            .overlay(alignment: .bottom) { if !waiting.isEmpty, !Color.isGlass { fade(from: .bottom, to: .top, height: 24) } }
            .overlay { if waiting.isEmpty { allSorted.transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity)) } }
            .overlay(alignment: .bottom) { noticeBar.padding(.bottom, Color.isGlass && !waiting.isEmpty ? 68 : 0) }
            if !waiting.isEmpty, !Color.isGlass { approveButton.transition(.opacity) }
        }
        .overlay { SortFlights(flights: flights, spots: spots) { land($0) } }
        .toolbar {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                BarButton("Undo", .undo) { undo() }
                    .disabled(steps.isEmpty || !checked.isEmpty)
            }
            .sharedBackgroundVisibility(Color.isGlass ? .automatic : .hidden)
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: feel.opened)
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.8), trigger: feel.landed)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: feel.checked)
        .sensoryFeedback(.success, trigger: feel.approved)
        .sensoryFeedback(.impact(weight: .light), trigger: feel.undone)
    }

    // MARK: Top and bottom

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(waiting.count) left")
                .font(.title2.weight(.bold))
                .contentTransition(.numericText(value: Double(waiting.count)))
            Spacer(minLength: 8)
            Text(unplaced == 0 ? "Every one has a group" : "\(unplaced) need\(unplaced == 1 ? "s" : "") a group")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.inkSecondary)
                .contentTransition(.numericText(value: Double(unplaced)))
        }
        .monospacedDigit()
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }

    private var approveButton: some View {
        let count = ready.reduce(0) { $0 + $1.purchases.count }
        return Button { approve(ready) } label: {
            Text(count == 0 ? "Nothing to approve yet" : unplaced == 0 && count > 1 ? "Approve all \(count)" : "Approve \(count)")
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(count)))
                .foregroundStyle(count == 0 ? Color.inkSecondary : .canvas)
                .frame(maxWidth: .infinity, minHeight: 50)
                .modifier(ApprovePlate(color: count == 0 ? .surface : .ink))
        }
        .buttonStyle(.pressable)
        .disabled(count == 0 || !checked.isEmpty)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 12)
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
        }
        .padding(.horizontal, 48)
        .accessibilityElement(children: .combine)
    }

    private func fade(from start: UnitPoint, to end: UnitPoint, height: Double) -> some View {
        LinearGradient(colors: [.canvas, .canvas.opacity(0)], startPoint: start, endPoint: end)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var noticeBar: some View {
        ZStack {
            if let notice {
                NoticeBar(text: notice.text,
                          extra: notice.others.isEmpty ? nil : .init(title: "All \(notice.others.count + 1)", hint: "Moves the rest from the same place too") { moveRest(notice) },
                          undo: undo) { dismiss(notice) }
                    .id(notice.id)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .offset(y: 24).combined(with: .opacity))
            }
        }
        .animation(motion(Motion.standard), value: notice)
    }

    // MARK: The groups

    private var list: some View {
        ForEach(piles) { pile in
            SortPileView(pile: pile, isOpen: open.contains(pile.id), isChecked: checked.contains(pile.id), isLast: pile.id == piles.last?.id,
                         landings: landings[pile.id, default: 0], spots: spots) {
                feel.opened += 1
                withAnimation(motion(Motion.gentle)) { open.formSymmetricDifference([pile.id]) }
            } onApprove: {
                approve([pile])
            } row: { purchase in
                SortPurchaseLink(purchase: purchase, sorter: sorter) { spots.lifted = $0 }
            }
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 10).combined(with: .opacity), removal: .scale(scale: 0.96).combined(with: .opacity)))
        }
    }

    // MARK: Changes

    private var sorter: MoveMenu.Sorter {
        .init { move($0, to: $1) } notSpending: { purchase in
            guard checked.isEmpty else { return }
            notice = nil
            let name = purchase.displayName
            withAnimation(motion(Motion.gentle)) { steps.append(.notSpending(purchase, context: context)) }
            feel.landed += 1
            notice = Notice(text: "\(name) isn't spending")
        }
    }

    private func move(_ purchase: Transaction, to group: Category?) {
        guard checked.isEmpty, purchase.modelContext != nil, purchase.category?.id != group?.id else { return }
        let name = purchase.displayName, key = name.merchantKey
        let others = key.isEmpty ? [] : waiting.filter { $0.id != purchase.id && $0.displayName.merchantKey == key && $0.category?.id != group?.id }
        withAnimation(motion(Motion.gentle)) { steps.append(.move([purchase], to: group, context: context)) }
        notice = Notice(text: group.map { "\(name) moved to \($0.name)" } ?? "\(name) needs a group", others: others, group: group)
        let pile = group?.id.uuidString ?? SortPile.unplacedID
        if let start = spots.lifted, let group, !reduceMotion {
            flights.append(Flight(pile: pile, name: name, color: .stream(named: group.colorName), start: start))
        } else {
            landings[pile, default: 0] += 1
            feel.landed += 1
        }
        spots.lifted = nil
    }

    private func land(_ flight: Flight) {
        flights.removeAll { $0.id == flight.id }
        landings[flight.pile, default: 0] += 1
        feel.landed += 1
    }

    private func moveRest(_ last: Notice) {
        guard checked.isEmpty else { return }
        let others = last.others.filter { $0.modelContext != nil && $0.needsCategoryReview }
        guard !others.isEmpty, last.group?.modelContext != nil || last.group == nil else { notice = nil; return }
        withAnimation(motion(Motion.gentle)) { steps.append(.move(others, to: last.group, context: context)) }
        landings[last.group?.id.uuidString ?? SortPile.unplacedID, default: 0] += 1
        feel.landed += 1
        notice = Notice(text: "\(others.count) more moved to \(last.group?.name ?? "Needs a group")")
    }

    /// The checks fill in one after another, then everything approved leaves together.
    private func approve(_ leaving: [SortPile]) {
        guard checked.isEmpty, !leaving.isEmpty else { return }
        notice = nil
        // Exactly what was on screen: a sync may change things before the checks are done.
        let promised = leaving.flatMap { pile in pile.purchases.map { (purchase: $0, group: pile.group?.id) } }
        Task {
            for pile in leaving {
                withAnimation(motion(Motion.standard)) { _ = checked.insert(pile.id) }
                feel.checked += 1
                try? await Task.sleep(for: .seconds(0.075))
            }
            try? await Task.sleep(for: .seconds(0.2))
            let purchases = promised.filter { $0.purchase.modelContext != nil && $0.purchase.needsCategoryReview && $0.purchase.category?.id == $0.group }.map(\.purchase)
            withAnimation(motion(Motion.gentle)) {
                if !purchases.isEmpty { steps.append(.approve(purchases, waiting: waiting.filter { $0.modelContext != nil }, context: context)) }
                open.subtract(leaving.map(\.id))
                checked = []
            }
            guard !purchases.isEmpty else { return }
            feel.approved += 1
            notice = Notice(text: "\(purchases.count) approved")
        }
    }

    private func undo() {
        guard checked.isEmpty, let step = steps.popLast() else { return }
        notice = nil
        flights = []
        withAnimation(motion(Motion.gentle)) { step.undo(context: context) }
        feel.undone += 1
    }

    private func dismiss(_ old: Notice) { if notice?.id == old.id { notice = nil } }
}

// MARK: - One group

private struct SortPileView<Row: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pile: SortPile
    var isOpen: Bool
    var isChecked: Bool
    var isLast: Bool
    var landings: Int
    var spots: SortSpots
    var onOpen: () -> Void
    var onApprove: () -> Void
    @ViewBuilder var row: (Transaction) -> Row
    /// A long list opens a part at a time, so it opens smoothly.
    @State private var shown = Self.batch

    private static var batch: Int { 40 }

    private var name: String { pile.group?.name ?? "Needs a group" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onOpen) { heading }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(name), \(pile.purchases.count) purchase\(pile.purchases.count == 1 ? "" : "s"), \(pile.total.currencyWhole)")
                    .accessibilityValue(isOpen ? "Open" : "Closed")
                    .accessibilityAddTraits(.isButton)
                if pile.group != nil { approve } else { Color.clear.frame(width: 48, height: 1) }
            }
            if isOpen {
                VStack(spacing: 0) {
                    ForEach(pile.purchases.prefix(shown)) { row($0).transition(.opacity) }
                    if pile.purchases.count > shown {
                        Button("Show \(min(pile.purchases.count - shown, Self.batch)) more") {
                            withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) { shown += Self.batch }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.accentInk)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.leading, SortPurchaseRow.indent)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 10)
                .transition(reduceMotion ? .opacity : .offset(y: -14).combined(with: .opacity))
            }
        }
        // The rows come out from under the heading, and go back the same way.
        .clipped()
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .glassPanel(-12)
        .padding(.vertical, Color.isGlass ? 10 : 0)
        .overlay(alignment: .bottom) { if !isLast, !Color.isGlass { Divider().overlay(Color.hairline).padding(.leading, 20).padding(.trailing, 20) } }
        .onChange(of: isOpen) { if !isOpen { shown = Self.batch } }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(name).font(.callout.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    Text("\(pile.purchases.count)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.inkSecondary)
                        .contentTransition(.numericText(value: Double(pile.purchases.count)))
                }
                if !isOpen {
                    Text(places).font(.footnote).foregroundStyle(.inkSecondary).lineLimit(1).transition(.opacity)
                }
                if typeSize.isAccessibilitySize { total }
            }
            Spacer(minLength: 6)
            if !typeSize.isAccessibilitySize { total }
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.inkSecondary)
                .rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .monospacedDigit()
        .frame(minHeight: 56)
        .contentShape(.rect)
    }

    private var total: some View {
        Text(pile.total.currencyWhole)
            .font(.callout.weight(.semibold))
            .contentTransition(.numericText(value: pile.total))
            .fixedSize()
    }

    private var places: String {
        let more = pile.places.count - 3
        return pile.places.prefix(3).joined(separator: ", ") + (more > 0 ? " +\(more)" : "")
    }

    private var icon: some View {
        Image(systemName: pile.group?.systemImage ?? "questionmark")
            .font(.fixedFigtree(13, weight: .semibold))
            .foregroundStyle(pile.group == nil ? Color.ink : .onStream)
            .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? 0 : landings)
            .frame(width: 30, height: 30)
            .background(pile.group.map { .stream(named: $0.colorName) } ?? Color.surface, in: .circle)
            .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { spots.icons[pile.id] = $0 }
    }

    private var approve: some View {
        Button(action: onApprove) {
            Image(systemName: "checkmark")
                .font(.fixedFigtree(12, weight: .bold))
                .foregroundStyle(isChecked ? Color.onStream : .inkSecondary)
                .frame(width: 30, height: 30)
                .background {
                    Circle().strokeBorder(Color.inkTertiary, lineWidth: 1.5)
                    Circle().fill(Color.stream(named: pile.group?.colorName ?? "")).scaleEffect(isChecked || reduceMotion ? 1 : 0.3).opacity(isChecked ? 1 : 0)
                }
                .scaleEffect(isChecked && !reduceMotion ? 1.1 : 1)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Approve \(name)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - One purchase

/// Tap or hold to move it.
private struct SortPurchaseLink: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(MoveMenu.self) private var menu: MoveMenu?
    var purchase: Transaction
    var sorter: MoveMenu.Sorter
    var onLift: (CGRect) -> Void
    @State private var size = CGSize.zero

    var body: some View {
        SortPurchaseRow(purchase: purchase)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .gesture(Hold(isEnabled: menu != nil) { point, inRow in
                lift(at: point, inRow: inRow)
            } onMove: {
                menu?.drag(to: $0)
            } onEnd: {
                menu?.release(isCancelled: $0, context: context)
            })
            .gesture(TapAt { point, inRow in
                lift(at: point, inRow: inRow)
                // The circle is a fixed size, so large text gets the list instead.
                if typeSize.isAccessibilitySize { menu?.chooseFromList() } else { menu?.stay() }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(purchase.displayName), \(purchase.signedText), \(purchase.date.formatted(.dateTime.month(.wide).day()))")
            .accessibilityHint("Moves it to another group")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { menu?.choose(purchase, sorter: sorter) }
    }

    private func lift(at point: CGPoint, inRow: CGPoint) {
        let row = CGRect(origin: CGPoint(x: point.x - inRow.x, y: point.y - inRow.y), size: size)
        onLift(row)
        menu?.open(purchase, row: row, touch: point, showsDate: true, sorter: sorter, context: context)
    }
}

/// A line inside a group: what, when and how much.
struct SortPurchaseRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var purchase: Transaction

    static let height = 42.0, indent = 42.0

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        // In bigger text the date goes under the name, so the name keeps the room.
        let words = typeSize.fitsColumns ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            words {
                Text(purchase.displayName).font(.callout).lineLimit(isLarge ? 2 : 1)
                Text(purchase.date.formatted(.dateTime.month(.abbreviated).day())).font(.footnote).foregroundStyle(.inkSecondary).fixedSize()
            }
            if !isLarge { Spacer(minLength: 8) }
            Text(purchase.signedText).font(.callout.weight(.medium)).fixedSize()
        }
        .monospacedDigit()
        .padding(.vertical, typeSize.fitsColumns ? 0 : isLarge ? 8 : 5)
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
        .padding(.leading, isLarge ? 0 : Self.indent)
        .padding(.trailing, isLarge ? 0 : 56)
        .contentShape(.rect)
    }
}

// MARK: - On its way to a group

/// Where things are on screen. Not watched: the flight reads it every frame as it goes.
private final class SortSpots {
    var icons: [String: CGPoint] = [:]
    /// The row being moved.
    var lifted: CGRect?
}

private struct Flight: Identifiable {
    let id = UUID()
    var pile: String
    var name: String
    var color: Color
    var start: CGRect
}

private struct SortFlights: View {
    var flights: [Flight]
    var spots: SortSpots
    var onLand: (Flight) -> Void

    var body: some View {
        GeometryReader { proxy in
            let page = proxy.frame(in: .global)
            ForEach(flights) { flight in
                FlightChip(flight: flight, spots: spots, page: page) { onLand(flight) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FlightChip: View {
    var flight: Flight
    var spots: SortSpots
    var page: CGRect
    var onLand: () -> Void
    @State private var hasLeft = false

    var body: some View {
        Text(flight.name)
            .font(.fixedFigtree(14, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(.onStream)
            .padding(.horizontal, 13)
            .frame(height: 32)
            .background(flight.color, in: .capsule)
            .fixedSize()
            .modifier(FlightPath(progress: hasLeft ? 1 : 0, flight: flight, spots: spots, page: page))
            .onAppear {
                withAnimation(.smooth(duration: 0.46), completionCriteria: .logicallyComplete) { hasLeft = true } completion: { onLand() }
            }
    }
}

/// Curves from the row into the group's icon, shrinking as it goes in. The icon may still be settling, so it's looked up each frame.
private struct FlightPath: ViewModifier, Animatable {
    var progress: Double
    var flight: Flight
    var spots: SortSpots
    var page: CGRect

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let start = CGPoint(x: flight.start.minX + SortPurchaseRow.indent + 50, y: flight.start.midY)
        let icon = spots.icons[flight.pile] ?? start
        // A group scrolled out of sight is headed for, not reached.
        let end = CGPoint(x: icon.x, y: min(max(icon.y, page.minY + 20), page.maxY - 90))
        let bend = sin(progress * .pi) * min(abs(end.y - start.y) * 0.12, 26)
        content
            .scaleEffect(1 - 0.6 * progress)
            .opacity(min(1, (1 - progress) * 4))
            .position(x: start.x + (end.x - start.x) * progress + bend - page.minX, y: start.y + (end.y - start.y) * progress - page.minY)
    }
}
