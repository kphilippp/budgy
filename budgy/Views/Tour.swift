import SwiftUI

/// The walkthrough: the app dims, one thing at a time stays lit, and a few words say what it's for.
@Observable
final class Tour {
    /// Something a page can point at.
    enum Part: Hashable { case page, top, stage, list, facts, links, toolbar }

    struct Spot: Hashable {
        var tab: AppTab
        var part: Part
    }

    struct Stop: Equatable {
        var tab: AppTab
        /// Lights the first of these that's on the page. An empty page may only have the last one.
        var parts: [Part]
        var title: String
        var text: String
        /// Said instead when the first part isn't there yet.
        var emptyText: String?
    }

    private(set) var stops: [Stop] = []
    private(set) var index = 0
    private(set) var isActive = false
    /// Goes up with each start, so pages go back to their first screen.
    private(set) var starts = 0
    /// Where everything is on screen. Only watched while the walkthrough is on.
    private(set) var frames: [Spot: CGRect] = [:]
    @ObservationIgnored private var latest: [Spot: CGRect] = [:]
    /// Who reported each one last. A page that's leaving can't clear what the page under it says.
    @ObservationIgnored private var owners: [Spot: ObjectIdentifier] = [:]

    var stop: Stop? { isActive && stops.indices.contains(index) ? stops[index] : nil }
    var isLast: Bool { index >= stops.count - 1 }

    func start(hasCard: Bool, at index: Int = 0) {
        stops = Self.stops(hasCard: hasCard)
        self.index = min(max(index, 0), stops.count - 1)
        frames = latest
        starts += 1
        isActive = true
    }

    func next() { if isLast { end() } else { index += 1 } }
    func back() { index = max(index - 1, 0) }
    func end() { isActive = false }

    func report(_ frame: CGRect?, at spot: Spot, from owner: ObjectIdentifier) {
        if frame == nil, owners[spot] != owner { return }
        owners[spot] = frame == nil ? nil : owner
        latest[spot] = frame
        if isActive { frames[spot] = frame }
    }

    /// What to light for a stop, and which part that is.
    func target(of stop: Stop) -> (part: Part, frame: CGRect)? {
        for part in stop.parts {
            guard var frame = frames[Spot(tab: stop.tab, part: part)], frame.height > 1 else { continue }
            // Lists run on behind the facts at the bottom.
            if part != .facts, let facts = frames[Spot(tab: stop.tab, part: .facts)], facts.minY > frame.minY + 60 {
                frame.size.height = min(frame.height, facts.minY - frame.minY - 12)
            }
            return (part, frame)
        }
        return nil
    }

    static func stops(hasCard: Bool) -> [Stop] {
        var stops = [
            Stop(tab: .home, parts: [.top], title: "Safe to spend",
                 text: "What you can spend until payday, after savings, bills and cards. If you only check one number, check this one. Tap it to see the math."),
            Stop(tab: .home, parts: [.stage, .list], title: "Where your money goes",
                 text: "Your month's pay splits into bills, spending and saving. Tap a stream to open it."),
            Stop(tab: .home, parts: [.list], title: "What's inside",
                 text: "Each line belongs to the open stream. Tap one for the details. Open Bills to add yours, so that money is held back."),
            Stop(tab: .home, parts: [.facts], title: "What's coming", text: "Your next bill, your next payday, and what's in checking."),
            Stop(tab: .budget, parts: [.stage, .list], title: "A budget for each group",
                 text: "Each stream fills as you spend. If it's past the dashed line, you're spending faster than an even pace.",
                 emptyText: "Give each kind of spending a monthly amount, and watch it fill as you spend."),
            Stop(tab: .budget, parts: [.links], title: "Look further ahead",
                 text: "Compare months, see your lowest point in the next 90 days, and find every bill and subscription."),
            Stop(tab: .sort, parts: [.stage, .list], title: "Purchases to sort",
                 text: "When Budgy isn't sure what a purchase was for, it waits here. Drag sideways to aim at a group, then let go. Budgy remembers for next time."),
            Stop(tab: .goals, parts: [.stage, .list], title: "Something to save for",
                 text: "Each payday puts a little into every goal. This shows how much, and when you'll get there.",
                 emptyText: "Add a goal, and part of each payday goes to it. Budgy shows when you'll get there."),
            Stop(tab: .accounts, parts: [.stage, .list], title: "What you have and owe",
                 text: "All your accounts in one place. Hold one in the list below to leave it out of Budgy.",
                 emptyText: "Connect a bank or add an account by hand, and everything you have and owe shows up here.")
        ]
        if hasCard {
            stops.append(Stop(tab: .accounts, parts: [.links], title: "Help your credit score",
                              text: "How much of each card you're using, what to pay before the statement closes, and what's due."))
        }
        stops.append(Stop(tab: .home, parts: [.toolbar], title: "Ask, or change anything",
                          text: "The sparkles answer questions about your money. The gear opens Settings, where Help can show you around again. The plus adds a purchase by hand."))
        return stops
    }
}

// MARK: - Pointing at things

extension EnvironmentValues {
    /// The tab a page belongs to, so the walkthrough knows which one it's looking at.
    @Entry var tourTab: AppTab?
}

extension View {
    /// Something the walkthrough can light up.
    func tourSpot(_ part: Tour.Part) -> some View { modifier(TourSpotModifier(part: part)) }
    /// Scrolls to what the walkthrough is talking about.
    func followsTour() -> some View { modifier(TourScrolling()) }
}

private struct TourSpotModifier: ViewModifier {
    @Environment(Tour.self) private var tour: Tour?
    @Environment(\.tourTab) private var tab
    @State private var last = Last()
    var part: Tour.Part

    /// The newest frame, kept for when the page comes back without having moved.
    private final class Last { var frame: CGRect? }

    func body(content: Content) -> some View {
        content
            .id(part)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                last.frame = frame
                report(frame)
            }
            .onAppear { if let frame = last.frame { report(frame) } }
            .onDisappear { report(nil) }
    }

    private func report(_ frame: CGRect?) {
        if let tab { tour?.report(frame, at: .init(tab: tab, part: part), from: ObjectIdentifier(last)) }
    }
}

private struct TourScrolling: ViewModifier {
    @Environment(Tour.self) private var tour: Tour?
    @Environment(\.tourTab) private var tab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stop: Tour.Stop? { tour?.stop.flatMap { $0.tab == tab ? $0 : nil } }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: stop, initial: true) { _, stop in
                guard let stop, let tour, let part = tour.target(of: stop)?.part ?? stop.parts.first else { return }
                withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) {
                    switch part {
                    case .links: proxy.scrollTo(part, anchor: .center)
                    case .facts: proxy.scrollTo(part, anchor: .bottom)
                    case .list where stop.parts.first == .list: proxy.scrollTo(part, anchor: .top)
                    default: proxy.scrollTo(Tour.Part.page, anchor: .top)
                    }
                }
            }
        }
    }
}

// MARK: - The overlay

struct TourOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isTitleFocused: Bool
    var tour: Tour
    var navigation: AppNavigation

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let size = CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
            if let stop = tour.stop {
                let target = tour.target(of: stop)
                // The system draws the buttons at the top and doesn't say where, but they're always in this corner.
                let hole = stop.parts.first == .toolbar
                    ? CGRect(x: size.width - 180, y: insets.top - 4, width: 168, height: 52)
                    : target.map { Self.hole(around: $0.frame, part: $0.part, in: size) }
                ZStack(alignment: .top) {
                    Dim(hole: hole ?? CGRect(x: size.width / 2, y: size.height / 2, width: 0, height: 0))
                        .fill(Color.black.opacity(0.66), style: FillStyle(eoFill: true))
                        .overlay {
                            // In the dark, dimming alone barely shows.
                            Dim(hole: hole ?? CGRect(x: size.width / 2, y: size.height / 2, width: 0, height: 0), isEdge: true).stroke(Color.inkSecondary.opacity(hole == nil ? 0 : 0.7), lineWidth: 1)
                        }
                        .contentShape(.rect)
                        .onTapGesture { move { tour.next() } }
                        .accessibilityHidden(true)
                    card(stop, isEmpty: target?.part != stop.parts.first)
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 20)
                        .frame(height: room(hole, size: size, insets: insets).height, alignment: isBelow(hole, size: size) ? .top : .bottom)
                        .offset(y: room(hole, size: size, insets: insets).minY)
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: hole)
                .ignoresSafeArea()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { finish() }
        .onChange(of: tour.starts, initial: true) { AppTab.allCases.forEach(navigation.restart) }
        .onChange(of: tour.stop, initial: true) { _, stop in
            guard let stop else { return }
            navigation.selectedTab = stop.tab
            isTitleFocused = true
        }
    }

    /// The lit area, with a little room around it, never off the screen or so tall there's no place for words.
    static func hole(around frame: CGRect, part: Tour.Part, in size: CGSize) -> CGRect {
        var hole = frame.insetBy(dx: part == .links ? -6 : 0, dy: -8)
        hole.size.height = min(hole.height, size.height * 0.42)
        return hole.intersection(CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 0))
    }

    private func isBelow(_ hole: CGRect?, size: CGSize) -> Bool { hole.map { $0.midY < size.height / 2 } ?? false }

    /// The larger space above or below what's lit.
    private func room(_ hole: CGRect?, size: CGSize, insets: EdgeInsets) -> CGRect {
        let top = insets.top + 8, bottom = size.height - insets.bottom - 8
        guard let hole, !hole.isNull else { return CGRect(x: 0, y: top, width: size.width, height: max(bottom - top, 0) * 0.7) }
        return isBelow(hole, size: size)
            ? CGRect(x: 0, y: hole.maxY + 14, width: size.width, height: max(bottom - hole.maxY - 14, 0))
            : CGRect(x: 0, y: top, width: size.width, height: max(hole.minY - 14 - top, 0))
    }

    private func card(_ stop: Tour.Stop, isEmpty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // At the largest text sizes the words scroll and the buttons stay.
            ViewThatFits(in: .vertical) {
                words(stop, isEmpty: isEmpty)
                ScrollView { words(stop, isEmpty: isEmpty) }
            }
            HStack(spacing: 4) {
                Button("Skip", action: finish)
                    .foregroundStyle(.inkSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                    .opacity(tour.isLast ? 0 : 1)
                    .disabled(tour.isLast)
                Spacer(minLength: 0)
                if tour.index > 0 {
                    Button("Back") { move { tour.back() } }
                        .frame(minWidth: 60, minHeight: 44)
                        .contentShape(.rect)
                }
                Button { move { tour.next() } } label: {
                    Text(tour.isLast ? "Done" : "Next")
                        .foregroundStyle(.canvas)
                        .padding(.horizontal, 22)
                        .frame(minHeight: 44)
                        .background(Color.ink, in: .capsule)
                }
            }
            .buttonStyle(.pressable)
            .font(.subheadline.weight(.bold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .padding(18)
        .background(Color.canvas, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).stroke(Color.hairline) }
        .foregroundStyle(.ink)
    }

    private func words(_ stop: Tour.Stop, isEmpty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(tour.index + 1) of \(tour.stops.count) · \(stop.tab.title)").font(.footnote).foregroundStyle(.inkSecondary).monospacedDigit()
            Text(stop.title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader).accessibilityFocused($isTitleFocused)
            Text(isEmpty ? stop.emptyText ?? stop.text : stop.text).font(.callout).foregroundStyle(.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func move(_ change: () -> Void) {
        withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) {
            change()
            if !tour.isActive { navigation.selectedTab = .home }
        }
    }

    private func finish() {
        move { tour.end() }
    }
}

/// Everything but a rounded hole, which slides from one thing to the next.
private struct Dim: Shape {
    var hole: CGRect
    /// Only the hole's outline, so the two move as one.
    var isEdge = false
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData> {
        get { AnimatablePair(hole.origin.animatableData, hole.size.animatableData) }
        set { hole.origin.animatableData = newValue.first; hole.size.animatableData = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = isEdge ? Path() : Path(rect)
        if hole.width > 1, hole.height > 1 { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 18, height: 18), style: .continuous) }
        return path
    }
}
