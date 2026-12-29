import SwiftUI
import SwiftData

/// Sort: purchases Budgy couldn't place on its own. Drag the card and its stream bends to a group;
/// let go and it pours in.
struct SortView: View {
    @Query(filter: #Predicate<Transaction> { $0.needsCategoryReview }, sort: \Transaction.date, order: .reverse)
    private var pending: [Transaction]
    @Query private var rules: [MerchantRule]

    var body: some View {
        NavigationStack {
            EngineReader { engine in
                SortPage(data: SortData(engine: engine, pending: pending, learned: rules.count))
            }
            .budgyCanvas()
            .navigationTitle("Sort")
            .toolbarTitleDisplayMode(.inlineLarge)
            .budgyToolbar()
        }
    }
}

/// Everything Sort shows, worked out once when the data changes, so dragging never waits on math.
private struct SortData {
    var queue: [Transaction]
    var groups: [Category]
    /// Spent in each group this month.
    var spent: [UUID: Double]
    var budgets: [UUID: Double]
    /// Purchases ever sorted into each group.
    var uses: [UUID: Int]
    var sortedThisMonth: Int
    var learned: Int

    init(engine: FinanceEngine, pending: [Transaction], learned: Int) {
        let plan = engine.streamPlan()
        queue = pending.filter { $0.kind == .expense }
        groups = engine.categories.sorted { $0.sortOrder < $1.sortOrder }
        spent = Dictionary(plan.spending.compactMap { stream in stream.sourceID.map { ($0, stream.actual) } }) { first, _ in first }
        budgets = Dictionary(plan.spending.compactMap { stream in stream.sourceID.map { ($0, stream.planned) } }) { first, _ in first }
        uses = engine.transactions.reduce(into: [:]) { counts, transaction in
            if !transaction.needsCategoryReview, let id = transaction.category?.id { counts[id, default: 0] += 1 }
        }
        sortedThisMonth = engine.includedTransactions.count {
            plan.period.contains($0.date) && $0.kind == .expense && $0.category != nil && !$0.needsCategoryReview
        }
        self.learned = learned
    }
}

private struct SortPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var data: SortData

    @State private var drag: CGSize = .zero
    /// Where the stream was pointing when the finger went down.
    @State private var dragStart = 0
    @GestureState private var isDragging = false
    /// The lane chosen by hand for the purchase on top. Nil points at the suggestion.
    @State private var aimed: Int?
    /// A group picked from the full list, which takes over a lane.
    @State private var picked: Category?
    @State private var isChoosing = false
    /// The purchase on its way into a group. Nothing else can be sorted until it lands.
    @State private var pouring: UUID?
    @State private var sortCount = 0
    @State private var undoCount = 0
    @State private var rememberMerchant = true
    @State private var lastAction: SortAction?
    @State private var showNewGroup = false

    /// Enough to undo one sort.
    struct SortAction {
        var transactions: [(Transaction, Category?, TransactionKind)]
        var rule: MerchantRule?
    }

    private var current: Transaction? { data.queue.first }
    private var lanes: [SortStreams.Lane] {
        let chosen = SortStreams.choose(from: data.groups, uses: data.uses, including: picked ?? current?.category)
        let rest = data.groups.count - chosen.count
        return chosen.map {
            .init(id: $0.id.uuidString, groupID: $0.id, name: $0.name, color: .stream(named: $0.colorName), spent: max(data.spent[$0.id] ?? 0, 0))
        } + [.init(id: SortStreams.allID, name: rest > 0 ? "\(rest) more" : "Other", color: .streamMore, spent: 0)]
    }

    private func resting(_ lanes: [SortStreams.Lane]) -> Int {
        let wanted = (picked ?? current?.category)?.id
        return lanes.firstIndex { $0.groupID != nil && $0.groupID == wanted } ?? lanes.count - 1
    }

    var body: some View {
        let lanes = self.lanes
        let aim = min(aimed ?? resting(lanes), lanes.count - 1)
        let streams = SortStreams(purchaseID: current?.id, lanes: lanes, aimed: aim, drag: drag.width)

        StreamPage(facts: facts) {
            header
            StreamField(height: SortStreams.height, scene: streams.scene) { tap($0, lanes: lanes) }
                .overlay(alignment: .top) { card }
                .padding(.top, 10)
                // At the largest text sizes the page itself scrolls, so sorting is by buttons only.
                .gesture(dragGesture(lanes: lanes, aim: aim), isEnabled: current != nil && !typeSize.isAccessibilitySize)
        } listHeader: {
            if current != nil { action(for: lanes[aim]) }
        } content: {
            if let current {
                if isChoosing { everyGroup(for: current) } else { waiting(current) }
            } else {
                Group { ListNote("Budgy asks here when it isn't sure which group a purchase belongs in.") }.padding(.horizontal, 8)
            }
        }
        .toolbar {
            if lastAction != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                }
            }
        }
        .sheet(isPresented: $showNewGroup) { CategoryEditor(category: nil) }
        .onChange(of: current?.id) { reset() }
        .onChange(of: isDragging) { _, isDragging in
            // The system can take a touch away (a call, a swipe home). Put the card back.
            if !isDragging, drag != .zero { settle() }
        }
        // A tick each time the stream reaches a different group, only while dragging.
        .sensoryFeedback(trigger: aim) { _, _ in isDragging ? .selection : nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: sortCount)
        .sensoryFeedback(.impact(weight: .light), trigger: undoCount)
    }

    // MARK: Top

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(data.queue.isEmpty ? "Nothing waiting" : "\(data.queue.reduce(0) { $0 + $1.amount }.currencyWhole) to place")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.inkSecondary)
            Text(data.queue.isEmpty ? "All sorted" : "\(data.queue.count) left")
                .scaledFont(size: 34, weight: .bold)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(data.queue.count)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: data.queue.count)
    }

    @ViewBuilder private var card: some View {
        ZStack {
            if let current {
                PurchaseCard(transaction: current)
                    .offset(x: SortStreams.cardOffset(drag.width), y: rubberBand(drag.height, dimension: 40))
                    .id(current.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(y: -24).combined(with: .opacity),
                        // Leaves down into the stream it just poured.
                        removal: .offset(y: 46).combined(with: .scale(scale: 0.7)).combined(with: .opacity)
                    ))
            }
        }
        .frame(height: SortStreams.cardHeight)
        .padding(.horizontal, 48)
        // One size with the streams it sits on. The buttons below repeat everything at any size.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Says what letting go will do, and does it with a tap.
    private func action(for lane: SortStreams.Lane) -> some View {
        Button {
            if isChoosing { withAnimation(Motion.standard) { isChoosing = false } } else { choose(lane) }
        } label: {
            Text(isChoosing ? "Back" : lane.groupID == nil ? "Choose a group" : "Add to \(lane.name)")
                .font(.headline)
                .lineLimit(1)
                .contentTransition(.identity)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(isChoosing ? Color.ink : .white)
                .background(isChoosing ? Color.surface : lane.color, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.pressable)
        .animation(Motion.animation(Motion.quick, reduceMotion: reduceMotion), value: lane)
        .disabled(pouring != nil)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    // MARK: Below

    @ViewBuilder private func waiting(_ current: Transaction) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Always sort \(current.displayName) this way", isOn: $rememberMerchant)
                .font(.subheadline)
                .tint(.streamSpending)
                .frame(minHeight: 44)
            if data.queue.count > 1 {
                Text("Up next").font(.headline.weight(.bold)).accessibilityAddTraits(.isHeader).padding(.top, 8)
                ForEach(data.queue.dropFirst().prefix(12)) { purchase in
                    FigureRow(name: purchase.displayName, detail: purchase.date.formatted(.dateTime.month(.abbreviated).day()), value: purchase.amount.currency)
                }
            }
        }
        .padding(.horizontal, 8)
        .transition(.opacity)
    }

    private func everyGroup(for current: Transaction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            StreamList(rows: data.groups.map { group in
                let budget = data.budgets[group.id] ?? 0, spent = data.spent[group.id] ?? 0
                return StreamRow(
                    id: group.id.uuidString, name: group.name,
                    detail: budget <= 0 ? "" : spent > budget ? "\((spent - budget).currencyWhole) over" : "\((budget - spent).currencyWhole) left",
                    value: max(spent, 0), fraction: budget > 0 ? spent / budget : 0, color: .stream(named: group.colorName),
                    isOver: budget > 0 && spent > budget, destination: .action { pick(group) }
                )
            }, columns: true)
            HStack {
                AddRowButton("New group") { showNewGroup = true }
                Spacer()
                Button("Not spending") { pour(current) { markNotSpending(current) } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityHint("For transfers and anything else that isn't a purchase")
            }
        }
        .padding(.horizontal, 8)
        .transition(.opacity)
    }

    private var facts: [Fact] {
        [
            Fact(title: "Sorted", value: "\(data.sortedThisMonth)", detail: "this month"),
            Fact(title: "To sort", value: "\(data.queue.count)", detail: data.queue.count == 1 ? "purchase" : "purchases"),
            Fact(title: "Learned", value: "\(data.learned)", detail: data.learned == 1 ? "place" : "places")
        ]
    }

    // MARK: Aiming

    private func dragGesture(lanes: [SortStreams.Lane], aim: Int) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard pouring == nil else { return }
                if drag == .zero { dragStart = aim }
                drag = value.translation
                aimed = SortStreams.lane(from: dragStart, drag: value.translation.width, count: lanes.count)
            }
            .onEnded { value in
                guard pouring == nil, drag != .zero else { return }
                let isDeliberate = hypot(value.translation.width, value.translation.height) > 24
                // What the stream points at when you let go is what happens. Back where it started means never mind.
                if isDeliberate, let aimed { choose(lanes[aimed]) } else { aimed = nil }
                settle()
            }
    }

    private func settle() {
        withAnimation(Motion.animation(Motion.momentum, reduceMotion: reduceMotion)) { drag = .zero }
    }

    private func tap(_ id: Ribbon.ID, lanes: [SortStreams.Lane]) {
        guard pouring == nil, let index = lanes.indices.first(where: { id == "lane-\($0)-\(lanes[$0].id)" }) else { return }
        aimed = index
        choose(lanes[index], afterBending: true)
    }

    private func choose(_ lane: SortStreams.Lane, afterBending: Bool = false) {
        guard let current else { return }
        if let group = data.groups.first(where: { $0.id == lane.groupID }) {
            pour(current, afterBending: afterBending) { sort(current, into: group) }
        } else {
            withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { isChoosing = true }
        }
    }

    private func pick(_ group: Category) {
        guard let current, pouring == nil else { return }
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
            picked = group
            aimed = nil
            isChoosing = false
        }
        pour(current, afterBending: true) { sort(current, into: group) }
    }

    /// Lets the stream reach the group before the purchase drains into it.
    private func pour(_ transaction: Transaction, afterBending: Bool = false, then action: @escaping () -> Void) {
        guard pouring == nil else { return }
        guard afterBending, !reduceMotion else {
            withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), action)
            return
        }
        pouring = transaction.id
        Task {
            try? await Task.sleep(for: .seconds(0.42))
            pouring = nil
            // It may have been sorted or changed somewhere else (a sync) in the meantime.
            guard current?.id == transaction.id else { return }
            withAnimation(Motion.standard, action)
        }
    }

    private func reset() {
        aimed = nil
        picked = nil
        isChoosing = false
        rememberMerchant = true
        drag = .zero
    }

    // MARK: Actions

    private func sort(_ transaction: Transaction, into group: Category) {
        var changed: [(Transaction, Category?, TransactionKind)] = [(transaction, transaction.category, transaction.kind)]
        transaction.category = group
        transaction.needsCategoryReview = false
        var rule: MerchantRule?
        if rememberMerchant {
            let key = transaction.displayName.merchantKey
            if !key.isEmpty {
                let newRule = MerchantRule(merchantKey: key, categoryID: group.id, kind: .expense)
                context.insert(newRule)
                rule = newRule
                // Sort the rest of this merchant's pending charges the same way.
                for other in data.queue where other.id != transaction.id && other.displayName.merchantKey == key {
                    changed.append((other, other.category, other.kind))
                    other.category = group
                    other.needsCategoryReview = false
                }
            }
        }
        lastAction = SortAction(transactions: changed, rule: rule)
        sortCount += 1
        try? context.save()
    }

    private func markNotSpending(_ transaction: Transaction) {
        lastAction = SortAction(transactions: [(transaction, transaction.category, transaction.kind)], rule: nil)
        transaction.kind = .transfer
        transaction.category = nil
        transaction.needsCategoryReview = false
        sortCount += 1
        try? context.save()
    }

    private func undo() {
        guard let lastAction else { return }
        undoCount += 1
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
            for (transaction, category, kind) in lastAction.transactions {
                transaction.category = category
                transaction.kind = kind
                transaction.needsCategoryReview = true
            }
            if let rule = lastAction.rule { context.delete(rule) }
        }
        self.lastAction = nil
        try? context.save()
    }
}

/// The purchase being sorted.
private struct PurchaseCard: View {
    var transaction: Transaction

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(transaction.displayName).font(.headline.weight(.bold)).lineLimit(1)
            Text([transaction.date.formatted(.dateTime.weekday(.wide).month().day()), transaction.account?.name]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            MoneyText(transaction.amount, size: 34, showsCents: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.surfaceRaised, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}
