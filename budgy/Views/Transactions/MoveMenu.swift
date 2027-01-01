import SwiftUI
import SwiftData

extension Transaction {
    /// Bills, paychecks and transfers aren't in a spending group, so there's nowhere to move them.
    var canMove: Bool { (kind == .expense || kind == .refund) && recurringItem == nil }
}

// MARK: - Moving

/// A place remembered as always going to one group, and what was remembered before.
struct RuleChange {
    private let key: String
    private let old: (groupID: UUID?, kind: String)?

    init(key: String, group: Category, context: ModelContext) {
        self.key = key
        if let rule = Self.rule(for: key, in: context) {
            old = (rule.categoryID, rule.kindRaw)
            rule.categoryID = group.id
            rule.kindRaw = TransactionKind.expense.rawValue
        } else {
            old = nil
            context.insert(MerchantRule(merchantKey: key, categoryID: group.id, kind: .expense))
        }
    }

    func undo(context: ModelContext) {
        guard let rule = Self.rule(for: key, in: context) else { return }
        if let old { (rule.categoryID, rule.kindRaw) = (old.groupID, old.kind) } else { context.delete(rule) }
    }

    private static func rule(for key: String, in context: ModelContext) -> MerchantRule? {
        try? context.fetch(FetchDescriptor<MerchantRule>(predicate: #Predicate { $0.merchantKey == key })).first
    }
}

/// One purchase put in another group, and how to put it back.
struct GroupMove {
    private(set) var place: String
    private(set) var group: Category
    /// Every purchase from this place goes here from now on.
    private(set) var isAlways = false
    private let transaction: Transaction
    private var before: [(transaction: Transaction, group: Category?, needsReview: Bool)]
    private var rule: RuleChange?

    var canBeAlways: Bool { !isAlways && !transaction.displayName.merchantKey.isEmpty }

    init(_ transaction: Transaction, to group: Category, context: ModelContext) {
        self.transaction = transaction
        self.group = group
        place = transaction.displayName
        before = [(transaction, transaction.category, transaction.needsCategoryReview)]
        transaction.category = group
        transaction.needsCategoryReview = false
        try? context.save()
    }

    mutating func always(context: ModelContext) {
        guard canBeAlways else { return }
        isAlways = true
        let key = transaction.displayName.merchantKey
        rule = RuleChange(key: key, group: group, context: context)
        for other in (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        where other.id != transaction.id && other.canMove && other.displayName.merchantKey == key {
            before.append((other, other.category, other.needsCategoryReview))
            other.category = group
            other.needsCategoryReview = false
        }
        try? context.save()
    }

    func undo(context: ModelContext) {
        for (transaction, group, needsReview) in before where transaction.modelContext != nil {
            transaction.category = group
            transaction.needsCategoryReview = needsReview
        }
        rule?.undo(context: context)
        try? context.save()
    }
}

/// The menu that fans out of a transaction while you hold it, and what happened last.
@Observable
final class MoveMenu {
    /// What Sort does instead of filing a purchase right away: it stays on the page until it's approved.
    struct Sorter {
        /// No group means it goes back to needing one.
        var put: (Transaction, Category?) -> Void
        var notSpending: (Transaction) -> Void
    }

    struct Session {
        var transaction: Transaction
        /// The groups on offer, in their usual order. "More" comes after them when some are left out.
        var groups: [Category]
        var hasMore: Bool
        var row: CGRect
        var ring: MoveRing
        var showsDate: Bool
        var isSorting: Bool
        /// Opened with a tap, or let go of without choosing: waits for a tap on a group.
        var isStaying = false
    }

    static let limit = 6

    fileprivate(set) var session: Session?
    fileprivate(set) var target: Int?
    fileprivate(set) var move: GroupMove?
    /// Choosing from every group in a list instead.
    fileprivate(set) var choosing: Transaction?
    fileprivate var sorter: Sorter?
    fileprivate var undos = 0
    /// Where the menu may draw, in the window.
    fileprivate var bounds = CGRect.zero

    func open(_ transaction: Transaction, row: CGRect, touch: CGPoint, showsDate: Bool, sorter: Sorter? = nil, context: ModelContext) {
        guard sorter != nil || transaction.canMove else { return }
        let all = ((try? context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? [])
        func uses(_ group: Category) -> Int {
            let id = group.id
            return (try? context.fetchCount(FetchDescriptor<Transaction>(predicate: #Predicate { $0.category?.id == id }))) ?? 0
        }
        let groups = Self.choices(for: transaction, from: all, uses: Dictionary(uniqueKeysWithValues: all.map { ($0.id, uses($0)) }))
        guard !groups.isEmpty else { return }
        let hasMore = groups.count < all.count { $0.id != transaction.category?.id }
        session = Session(transaction: transaction, groups: groups, hasMore: hasMore, row: row,
                          ring: MoveRing(count: groups.count + (hasMore ? 1 : 0), row: row, touch: touch, bounds: bounds), showsDate: showsDate, isSorting: sorter != nil)
        self.sorter = sorter
        target = nil
        move = nil
    }

    func drag(to finger: CGPoint) {
        guard let next = session.map({ $0.ring.target(for: finger) }), next != target else { return }
        target = next
    }

    /// Leaves the circle open for a tap.
    func stay() { session?.isStaying = true }

    fileprivate func tap(at point: CGPoint, context: ModelContext) {
        guard let session, session.isStaying else { return }
        target = session.ring.choice(at: point)
        release(isCancelled: target == nil, context: context)
    }

    /// Opens the full list for the purchase being held.
    func chooseFromList() {
        choosing = session?.transaction
        session = nil
    }

    func choose(_ transaction: Transaction, sorter: Sorter? = nil) {
        self.sorter = sorter
        choosing = transaction
    }

    func release(isCancelled: Bool, context: ModelContext) {
        if !isCancelled, target == nil, session?.isSorting == true { stay(); return }
        defer { session = nil; target = nil }
        guard !isCancelled, let session, let target else { return }
        if session.groups.indices.contains(target) {
            put(session.transaction, in: session.groups[target], context: context)
        } else {
            choosing = session.transaction
        }
    }

    func put(_ transaction: Transaction, in group: Category, context: ModelContext) {
        guard transaction.modelContext != nil, group.modelContext != nil else { return }
        if let sorter { sorter.put(transaction, group); return }
        move = GroupMove(transaction, to: group, context: context)
    }

    func always(context: ModelContext) { move?.always(context: context) }

    func undo(context: ModelContext) {
        move?.undo(context: context)
        move = nil
        undos += 1
    }

    func forget() { move = nil }

    /// The other groups, or the ones used most when there are too many to fit.
    static func choices(for transaction: Transaction, from groups: [Category], uses: [UUID: Int]) -> [Category] {
        let others = groups.filter { $0.id != transaction.category?.id }
        guard others.count > limit else { return others }
        // Bills and subscriptions mostly sort themselves, so everyday groups go first.
        func rank(_ group: Category) -> (Int, Int, Int) { (group.systemRole.isEmpty ? 1 : 0, uses[group.id] ?? 0, -group.sortOrder) }
        return Array(others.sorted { rank($0) > rank($1) }.prefix(limit - 1))
            .sorted { $0.sortOrder < $1.sortOrder }
    }
}

/// Where each choice sits: evenly around a circle centered on the finger. And which one a drag points at.
struct MoveRing {
    static let size = 36.0, pickedSize = 46.0
    private static let radius = 78.0

    private(set) var points: [CGPoint] = []
    private(set) var title: CGPoint
    /// The middle of the circle, on the row unless that would run off the screen.
    private(set) var center: CGPoint
    private var start: CGPoint

    init(count: Int, row: CGRect, touch: CGPoint, bounds: CGRect) {
        start = touch
        let half = Self.radius + Self.pickedSize / 2 + 6, titleRoom = 34.0
        func fit(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), max(high, low)) }
        // It may dip into the strip under the tab bar, which keeps it centered on the lowest rows.
        center = CGPoint(x: fit(touch.x, bounds.minX + half, bounds.maxX - half),
                         y: fit(row.midY, bounds.minY + half + titleRoom, bounds.maxY + 30 - half))
        title = CGPoint(x: fit(center.x, bounds.minX + 130, bounds.maxX - 130), y: center.y - Self.radius - Self.pickedSize / 2 - 18)
        // Four would put two of them right on the row, so they turn to sit in its corners.
        let first = count == 4 ? -135.0 : -90
        for index in 0..<count {
            let angle = (first + 360 * Double(index) / Double(count)) * .pi / 180
            points.append(CGPoint(x: center.x + Self.radius * cos(angle), y: center.y + Self.radius * sin(angle)))
        }
    }

    /// The choice a tap landed on.
    func choice(at point: CGPoint) -> Int? {
        points.indices.first { hypot(points[$0].x - point.x, points[$0].y - point.y) < 26 }
    }

    /// The choice the finger is on, or else the one it's heading toward. Nil back where it started, or far outside.
    func target(for finger: CGPoint) -> Int? {
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
        guard distance(start, finger) > 18, distance(center, finger) < 190 else { return nil }
        if let touching = points.indices.min(by: { distance(points[$0], finger) < distance(points[$1], finger) }), distance(points[touching], finger) < 26 { return touching }
        let heading = atan2(finger.y - start.y, finger.x - start.x)
        func turn(_ index: Int) -> Double {
            let angle = atan2(points[index].y - start.y, points[index].x - start.x) - heading
            return abs(atan2(sin(angle), cos(angle)))
        }
        guard let ahead = points.indices.min(by: { turn($0) < turn($1) }), turn(ahead) < 40 * .pi / 180 else { return nil }
        return ahead
    }
}

// MARK: - The row

/// A transaction you can tap to open, or hold to move to another group.
struct TransactionLink: View {
    var transaction: Transaction
    var showsDate = true
    var showsDivider = false

    var body: some View {
        HoldToMove(transaction: transaction, showsDate: showsDate) {
            TransactionRow(transaction: transaction, showsDate: showsDate, showsDivider: showsDivider)
        }
    }
}

/// The same tap and hold for a transaction drawn any other way.
struct HoldToMove<Row: View>: View {
    @Environment(\.modelContext) private var context
    @Environment(MoveMenu.self) private var menu: MoveMenu?
    var transaction: Transaction
    var showsDate = true
    @ViewBuilder var row: Row
    @State private var size = CGSize.zero

    var body: some View {
        NavigationLink { TransactionEditor(transaction: transaction) } label: {
            row
                // Inside the link, so holding comes before tapping. Letting go early still opens it.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .gesture(Hold(isEnabled: menu != nil && transaction.canMove) { point, inRow in
                    let row = CGRect(origin: CGPoint(x: point.x - inRow.x, y: point.y - inRow.y), size: size)
                    menu?.open(transaction, row: row, touch: point, showsDate: showsDate, context: context)
                } onMove: {
                    menu?.drag(to: $0)
                } onEnd: {
                    menu?.release(isCancelled: $0, context: context)
                })
        }
        .buttonStyle(.pressable)
        .accessibilityActions {
            if menu != nil, transaction.canMove { Button("Move to another group") { menu?.choose(transaction) } }
        }
    }
}

/// A press that keeps following the finger. Moving before it takes hold scrolls the page as usual.
struct Hold: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var onBegin: (_ point: CGPoint, _ inRow: CGPoint) -> Void
    var onMove: (CGPoint) -> Void
    var onEnd: (_ isCancelled: Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.3
        press.isEnabled = isEnabled
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) {
        if press.isEnabled != isEnabled { press.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .global)
        switch press.state {
        case .began: onBegin(point, context.converter.localLocation)
        case .changed: onMove(point)
        case .ended: onEnd(false)
        case .cancelled, .failed: onEnd(true)
        default: break
        }
    }
}

/// A tap that says where it landed, on screen and in the row.
struct TapAt: UIGestureRecognizerRepresentable {
    var onTap: (_ point: CGPoint, _ inRow: CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer { UITapGestureRecognizer() }

    func handleUIGestureRecognizerAction(_ tap: UITapGestureRecognizer, context: Context) {
        if tap.state == .ended { onTap(context.converter.location(in: .global), context.converter.localLocation) }
    }
}

// MARK: - On screen

extension View {
    /// Lets the transactions inside be held and moved. Goes at the very top, so the menu can cover the bars.
    func movesTransactions() -> some View { modifier(MoveHost()) }
}

private struct MoveHost: ViewModifier {
    @Environment(\.modelContext) private var context
    @State private var menu = MoveMenu()

    func body(content: Content) -> some View {
        content
            .environment(menu)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menu.bounds = $0 }
            .overlay { MoveLayer(menu: menu) }
            .sheet(item: $menu.choosing) { transaction in
                GroupChooser(transaction: transaction, sorter: menu.sorter) { menu.put(transaction, in: $0, context: context) }
            }
    }
}

/// Apart from the host, so dragging redraws only this.
private struct MoveLayer: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var menu: MoveMenu

    private var moveStage: Int { menu.move.map { $0.isAlways ? 2 : 1 } ?? 0 }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let session = menu.session {
                MoveFan(session: session, target: menu.target)
                    .gesture(SpatialTapGesture(coordinateSpace: .global).onEnded { menu.tap(at: $0.location, context: context) })
                    .transition(.opacity)
            }
            if let move = menu.move {
                MoveNotice(menu: menu, move: move)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 72)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(Motion.animation(Motion.quick, reduceMotion: reduceMotion), value: menu.session == nil)
        .animation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), value: menu.move == nil)
        .sensoryFeedback(trigger: menu.session == nil) { _, isClosed in isClosed ? nil : .impact(weight: .medium) }
        .sensoryFeedback(trigger: menu.target) { _, target in target == nil || menu.session?.isStaying == true ? nil : .selection }
        // Filed, made a habit, or put back.
        .sensoryFeedback(trigger: moveStage) { _, stage in
            switch stage {
            case 1: .impact(flexibility: .solid, intensity: 0.8)
            case 2: .success
            default: nil
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: menu.undos)
    }
}

private struct MoveFan: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var session: MoveMenu.Session
    var target: Int?
    @State private var isOut = false

    var body: some View {
        let ring = session.ring
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                Color.canvas.opacity(0.84)
                lifted
                    .padding(.horizontal, 10)
                    .background(Color.surfaceRaised, in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline) }
                    .frame(width: session.row.width + 20)
                    .position(x: session.row.midX, y: session.row.minY + (session.isSorting ? SortPurchaseRow.height : TransactionRow.height) / 2)
                ForEach(ring.points.indices, id: \.self) { index in
                    choice(index)
                        .position(isOut || reduceMotion ? ring.points[index] : ring.center)
                        .opacity(isOut ? 1 : 0)
                        .zIndex(index == target ? 1 : 0)
                        .animation(Motion.animation(Motion.quick, reduceMotion: reduceMotion).delay(reduceMotion ? 0 : Double(index) * 0.012), value: isOut)
                }
                Text(target.map(name) ?? "Move to…")
                    .font(.headline)
                    .foregroundStyle(target == nil ? Color.inkSecondary : .ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.canvas, in: .capsule)
                    .frame(width: 250)
                    .position(ring.title)
            }
            .offset(x: -origin.x, y: -origin.y)
        }
        .ignoresSafeArea()
        .dynamicTypeSize(.large)
        .accessibilityHidden(true)
        .onAppear { isOut = true }
    }

    @ViewBuilder private var lifted: some View {
        if session.isSorting {
            SortPurchaseRow(purchase: session.transaction)
        } else {
            TransactionRow(transaction: session.transaction, showsDate: session.showsDate)
        }
    }

    private func choice(_ index: Int) -> some View {
        let group = session.groups.indices.contains(index) ? session.groups[index] : nil, isPicked = index == target
        return Image(systemName: group?.systemImage ?? "ellipsis")
            .font(.fixedFigtree(15, weight: .semibold))
            .foregroundStyle(.onStream)
            .frame(width: MoveRing.size, height: MoveRing.size)
            .background(group.map { .stream(named: $0.colorName) } ?? Color.streamMore, in: .circle)
            .overlay { Circle().strokeBorder(Color.ink, lineWidth: 1.5).padding(-3).opacity(isPicked ? 1 : 0) }
            .scaleEffect(isPicked ? MoveRing.pickedSize / MoveRing.size : 1)
            .animation(Motion.quick, value: isPicked)
    }

    private func name(_ index: Int) -> String {
        session.groups.indices.contains(index) ? session.groups[index].name : "More groups"
    }
}

private struct MoveNotice: View {
    @Environment(\.modelContext) private var context
    var menu: MoveMenu
    var move: GroupMove

    var body: some View {
        NoticeBar(text: move.isAlways ? "\(move.place) always goes to \(move.group.name)" : "\(move.place) moved to \(move.group.name)",
                  extra: move.canBeAlways ? .init(title: "Always", hint: "Sorts every purchase from \(move.place) this way") { menu.always(context: context) } : nil) {
            menu.undo(context: context)
        } onLeave: {
            menu.forget()
        }
    }
}

/// What just happened, with a way back. Leaves on its own.
private struct NoticePlate: ViewModifier {
    func body(content: Content) -> some View {
        if Color.isGlass { content.floatingGlass(in: .rect(cornerRadius: 22, style: .continuous)) } else {
            content.background(Color.surfaceRaised, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline) }
        }
    }
}

struct NoticeBar: View {
    struct Extra {
        var title: String
        var hint: String
        var action: () -> Void
    }

    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    var text: String
    var extra: Extra?
    var undo: () -> Void
    var onLeave: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.subheadline.weight(.medium)).lineLimit(2)
            Spacer(minLength: 8)
            if let extra { Button(extra.title, action: extra.action).accessibilityHint(extra.hint) }
            Button("Undo", action: undo)
        }
        .buttonStyle(NoticeButtonStyle())
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .modifier(NoticePlate())
        .task(id: text) {
            AccessibilityNotification.Announcement(text).post()
            try? await Task.sleep(for: .seconds(isVoiceOverOn ? 20 : 6))
            if !Task.isCancelled { onLeave() }
        }
    }
}

private struct NoticeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.accentInk)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Every group, for when the fan can't hold them all, and for VoiceOver.
private struct GroupChooser: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var groups: [Category]
    var transaction: Transaction
    var sorter: MoveMenu.Sorter?
    var choose: (Category) -> Void
    @State private var showNewGroup = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(groups.filter { $0.id != transaction.category?.id }) { group in
                        line(group.name, group.systemImage, BudgyColor.named(group.colorName)) { choose(group); dismiss() }
                    }
                    if let sorter {
                        line("New group", "plus", .accentInk) { showNewGroup = true }
                        if transaction.category != nil { line("Not sure yet", "questionmark", .inkSecondary) { sorter.put(transaction, nil); dismiss() } }
                        line("Not spending, like a transfer", "arrow.left.arrow.right", .inkSecondary) { sorter.notSpending(transaction); dismiss() }
                    }
                }
                .padding(.horizontal, 24)
            }
            .budgyCanvas()
            .navigationTitle("Move \(transaction.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .foregroundStyle(.ink)
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $showNewGroup) { CategoryEditor(category: nil) }
    }

    @ViewBuilder private func line(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 28)
                Text(title)
                Spacer(minLength: 0)
            }
            .font(.callout.weight(.medium))
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        Divider().overlay(Color.hairline).padding(.leading, 40)
    }
}
