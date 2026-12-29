import SwiftUI
import SwiftData

/// Found for you: a charge that keeps repeating, its past payments joining into one stream. Say what it is, and it pours in.
/// Holds no data itself. A pushed page that owns a `@Query` counts as changed every time navigation rebuilds it,
/// which redraws it, which rebuilds it: the app freezes.
struct FoundView: View {
    var body: some View { FoundPage() }
}

private struct FoundPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(filter: #Predicate<RecurringItem> { $0.needsReview }, sort: \RecurringItem.nextDueDate) private var waiting: [RecurringItem]
    @Query private var categories: [Category]

    /// The kind chosen by hand for the one on screen. Nil keeps Budgy's guess.
    @State private var chosen: RecurringKind?
    @State private var drag: Double?
    @State private var checked = 0

    private var current: RecurringItem? { waiting.first }

    var body: some View {
        let kind = chosen ?? current?.kind ?? .bill
        let streams = FoundStreams(item: current, kind: kind, drag: drag ?? 0)
        StreamStage(step: current?.id, scene: streams.scene, onDrag: dragged, onTap: tap) {
            words
        } controls: {
            controls(kind)
        }
        .budgyCanvas()
        .navigationTitle("Found for you")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if waiting.count > 1 {
                Button("Keep all") { keepAll() }.fontWeight(.semibold).accessibilityHint("Confirms every one as Budgy sorted it")
            }
        }
        .onChange(of: current?.id) { chosen = nil; drag = nil }
        .sensoryFeedback(.selection, trigger: kind) { _, _ in drag != nil }
        .sensoryFeedback(.success, trigger: checked)
    }

    @ViewBuilder private var words: some View {
        if let current {
            DetailHeader(title: current.name, detail: waiting.count > 1 ? "\(waiting.count) to check" : "Last one", note: FoundStreams.explanation(current))
                .padding(.horizontal, -24)
        } else {
            DetailHeader(title: "All checked", note: "New bills show up here when Budgy spots them.").padding(.horizontal, -24)
        }
    }

    @ViewBuilder private func controls(_ kind: RecurringKind) -> some View {
        if let current {
            VStack(spacing: 4) {
                Text("Looks like a \(current.kind.plain).").font(.headline.weight(.bold))
                Text(current.kind == .payYourselfFirst ? "It counts as saving, not spending." : "Budgy already holds money back for it.")
                    .font(.subheadline).foregroundStyle(.inkSecondary)
                Button("It's not a repeat charge") { reject(current) }.buttonStyle(StageLinkStyle()).padding(.top, 8)
                Button("Yes, it's a \(kind.plain)") { confirm(current, kind) }.buttonStyle(StageButtonStyle())
            }
            .multilineTextAlignment(.center)
        } else {
            BackToBills()
        }
    }

    // MARK: Choosing

    private func dragged(_ distance: Double?, in space: StageSpace) {
        guard let current, FoundStreams.kinds(current).count > 1 else { return }
        guard let distance else { drag = nil; return }
        drag = distance
        if abs(distance) > 36 { chosen = distance > 0 ? .subscription : .bill }
    }

    private func tap(_ id: String) {
        if id.hasPrefix("lane-"), let kind = RecurringKind(rawValue: String(id.dropFirst(5))) { chosen = kind }
    }

    private func confirm(_ item: RecurringItem, _ kind: RecurringKind) {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { accept(item, as: kind) }
        finish()
    }

    private func keepAll() {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { waiting.forEach { accept($0, as: $0.kind) } }
        finish()
    }

    private func accept(_ item: RecurringItem, as kind: RecurringKind) {
        if item.systemImage == item.kind.systemImage || item.systemImage == RecurringKind.subscription.systemImage { item.systemImage = kind.systemImage }
        item.kind = kind
        item.needsReview = false
        CategoryRole.applyGroup(for: item, categories: categories)
    }

    /// Keeps it, switched off, so Budgy doesn't suggest it again. Its charges go back to being ordinary spending.
    private func reject(_ item: RecurringItem) {
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) {
            item.needsReview = false
            item.isActive = false
            for transaction in item.transactions ?? [] where transaction.kind == .expense {
                transaction.recurringItem = nil
                transaction.category = nil
                transaction.needsCategoryReview = true
            }
        }
        finish()
    }

    private func finish() {
        checked += 1
        try? context.save()
        SyncService.performHousekeeping(context: context)
    }
}

/// Reads `dismiss` on its own, so the page isn't redrawn whenever navigation changes.
private struct BackToBills: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { Button("Back to bills") { dismiss() }.buttonStyle(StageButtonStyle()) }
}

extension RecurringKind {
    var plain: String {
        switch self {
        case .bill: "bill"
        case .subscription: "subscription"
        case .payYourselfFirst: "savings transfer"
        }
    }
}

/// Past charges pouring into one bar, and that bar into what it is.
struct FoundStreams {
    var item: RecurringItem?
    var kind: RecurringKind
    var drag = 0.0

    static func kinds(_ item: RecurringItem?) -> [RecurringKind] { item?.kind == .payYourselfFirst ? [.payYourselfFirst] : [.bill, .subscription] }

    static func explanation(_ item: RecurringItem) -> String {
        let count = item.transactions?.count ?? 0
        if item.hasPriceIncrease { return "It went up from \(item.previousAmount.currency)." }
        let words = ["", "", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"]
        guard count > 1 else { return "This looks like it repeats." }
        return "\(words.indices.contains(count) ? words[count] : "\(count)") charges, one steady stream."
    }

    func scene(_ space: StageSpace) -> StreamScene {
        let kinds = Self.kinds(item), tall = max(space.floor - space.top, 160)
        let lanes = StreamMath.proportional(kinds.map { _ in 1 }, start: space.left, width: space.inner, gap: 8)
        let laneTop = space.floor - 58
        func color(_ kind: RecurringKind) -> Color { kind == .bill ? .streamBills : .streamSaving }

        var ribbons = zip(kinds, lanes).map { lane, span in
            let isAimed = lane == kind && item != nil
            return Ribbon(id: "lane-\(lane.rawValue)", x0: span.start, w0: span.width, y0: laneTop, x1: span.start, w1: span.width, y1: laneTop + 4, tail: 54,
                          color: color(lane).opacity(isAimed || item == nil ? 1 : 0.35), title: lane.plain.capitalizedFirst, labelY: laneTop + 30,
                          flows: false, isPale: !isAimed && item != nil, accessibilityLabel: "It's a \(lane.plain)", isSelected: isAimed)
        }
        guard let item else { return StreamScene(ribbons: ribbons, height: space.bottom) }

        let charges = (item.transactions ?? []).sorted { $0.date < $1.date }.suffix(4)
        let barTop = space.top + tall * 0.34
        let tops = StreamMath.proportional(charges.map { _ in 1 }, start: space.left, width: space.inner, gap: 8)
        let joins = StreamMath.proportional(charges.map { _ in 1 }, start: space.left, width: space.inner)
        for (index, charge) in charges.enumerated() {
            ribbons.append(Ribbon(
                id: "\(item.id)-\(index)", x0: tops[index].start, w0: tops[index].width, y0: space.top, x1: joins[index].start, w1: joins[index].width, y1: barTop,
                color: color(kind), title: charge.date.formatted(.dateTime.month(.abbreviated).day()), value: abs(charge.amount).currency, labelY: space.top + 24,
                fitsTitle: true, labelsAtTop: true
            ))
        }
        // Trails the finger a little, so it's clear what's being bent.
        let middle = space.left + space.inner / 2 + rubberBand(drag, dimension: 70)
        if let aim = kinds.firstIndex(of: kind) {
            ribbons.append(Ribbon(
                id: "\(item.id)-one", x0: middle - 90, w0: 180, y0: barTop + 30, x1: lanes[aim].start, w1: lanes[aim].width, y1: laneTop + 1,
                color: color(kind), isHeld: drag != 0, drainDelay: 0.16, stiffness: drag == 0 ? StreamMath.stiffness : 26
            ))
        }
        let day = item.nextDueDate.formatted(.dateTime.day())
        let rhythm = item.frequency == .monthly ? "Every month on day \(day)" : item.frequency.plain.capitalizedFirst
        return StreamScene(source: StreamSource(x: space.left, width: space.inner, y: barTop, height: 30, title: rhythm, value: item.amount.currency), ribbons: ribbons, height: space.bottom)
    }
}
