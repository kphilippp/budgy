import SwiftUI

/// The walkthrough: the app dims, one thing at a time stays lit, and a few words say what it's for.
@Observable
final class Tour {
    /// Something a page can point at.
    enum Part: Hashable {
        case top, stage, list, add, facts, links, toolbar
        /// The page's button in the tab bar.
        case tab
        /// The part of the screen that scrolls, and everything in it.
        case viewport, content
    }

    /// Something to try on the page itself. Taps go through to what's lit.
    enum Action { case openStream, addBill }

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
        var action: Action?
    }

    private struct Place: Equatable {
        /// On screen, or within the page's scrolling content if it scrolls.
        var frame: CGRect
        var scrolls: Bool
    }

    private(set) var stops: [Stop] = []
    private(set) var index = 0
    private(set) var isActive = false
    /// Goes up with each start, so pages go back to their first screen.
    private(set) var starts = 0
    /// The page being opened. Its tab lights up first, so it's clear the page is changing.
    private(set) var opening: AppTab?
    /// What was just tried on this stop: the stream opened, or the bill added.
    private(set) var result: String?
    /// Goes up with every step, for the click.
    private(set) var clicks = 0
    /// Where everything is. Only watched while the walkthrough is on.
    private var places: [Spot: Place] = [:]
    @ObservationIgnored private var latest: [Spot: Place] = [:]
    /// Who reported each one last. A page that's leaving can't clear what the page under it says.
    @ObservationIgnored private var owners: [Spot: ObjectIdentifier] = [:]

    var stop: Stop? { isActive && stops.indices.contains(index) ? stops[index] : nil }
    var isLast: Bool { index >= stops.count - 1 }

    func start(hasCard: Bool, at index: Int = 0) {
        stops = Self.stops(hasCard: hasCard)
        self.index = min(max(index, 0), stops.count - 1)
        places = latest
        opening = nil
        result = nil
        starts += 1
        isActive = true
    }

    func next() { if isLast { end() } else { go(to: index + 1) } }
    func back() { if index > 0 { go(to: index - 1) } }

    func end() {
        isActive = false
        opening = nil
        clicks += 1
    }

    private func go(to new: Int) {
        opening = stops[new].tab == stops[index].tab ? nil : stops[new].tab
        index = new
        result = nil
        clicks += 1
    }

    /// The new page is showing, so point at what's on it.
    func arrive() {
        guard opening != nil else { return }
        opening = nil
        clicks += 1
    }

    func didTry(_ action: Action, _ result: String) {
        if opening == nil, stop?.action == action { self.result = result }
    }

    func report(_ frame: CGRect?, at spot: Spot, from owner: ObjectIdentifier, scrolls: Bool = false) {
        if frame == nil, owners[spot] != owner { return }
        owners[spot] = frame == nil ? nil : owner
        let place = frame.map { Place(frame: $0, scrolls: scrolls) }
        latest[spot] = place
        if isActive, places[spot] != place { places[spot] = place }
    }

    private func place(_ part: Part, in tab: AppTab) -> Place? {
        places[Spot(tab: tab, part: part)].flatMap { $0.frame.height > 1 ? $0 : nil }
    }

    private func firstPart(of stop: Stop) -> Part? { stop.parts.first { place($0, in: stop.tab) != nil } }

    func tabFrame(_ tab: AppTab) -> CGRect? { place(.tab, in: tab)?.frame }

    /// How far down a page has to be for the current stop. Nil when the walkthrough isn't on that page.
    func offset(in tab: AppTab) -> Double? {
        guard let stop, stop.tab == tab, let viewport = place(.viewport, in: tab)?.frame, let content = place(.content, in: tab)?.frame else { return nil }
        var y = 0.0
        if let part = firstPart(of: stop), let place = place(part, in: tab), place.scrolls {
            switch part {
            case .links: y = place.frame.midY - viewport.height / 2
            // High enough for the words to go below, so the list above it stays in view.
            case .add: y = place.frame.maxY - viewport.height * 0.4
            case .facts: y = place.frame.maxY - viewport.height
            // Only when large text has pushed them off the bottom.
            case .stage where place.frame.maxY > viewport.height: y = place.frame.minY - 12
            case .list where stop.parts.first == .list: y = place.frame.minY
            default: break
            }
        }
        return min(max(y, 0), max(content.height - viewport.height, 0)).rounded()
    }

    /// What to light for a stop, and which part that is. This is where it will be once the page has scrolled there,
    /// so the light moves once instead of chasing the page.
    func target(of stop: Stop) -> (part: Part, frame: CGRect)? {
        guard let part = firstPart(of: stop), let place = place(part, in: stop.tab) else { return nil }
        var frame = place.frame
        if place.scrolls, let viewport = self.place(.viewport, in: stop.tab)?.frame {
            frame = frame.offsetBy(dx: viewport.minX, dy: viewport.minY - (offset(in: stop.tab) ?? 0))
            // Lists run on behind the facts at the bottom.
            if frame.maxY > viewport.maxY - 12 { frame.size.height = max(viewport.maxY - 12 - frame.minY, 0) }
        }
        return (part, frame)
    }

    static func stops(hasCard: Bool) -> [Stop] {
        var stops = [
            Stop(tab: .home, parts: [.top], title: "Safe to spend",
                 text: "What you can spend until payday, after savings, bills and cards. If you only check one number, check this one. Tap it to see the math."),
            Stop(tab: .home, parts: [.stage, .list], title: "Where your money goes",
                 text: "Your month's pay splits into bills, spending and saving. Try it: tap the Bills stream to open it.", action: .openStream),
            Stop(tab: .home, parts: [.list], title: "What's inside",
                 text: "These lines are what's in the open stream. Later on, tap any of them for the details."),
            Stop(tab: .home, parts: [.add], title: "Add a bill",
                 text: "Budgy holds the money for your bills so you don't spend it. Tap one you pay, like rent or your phone, then put in the amount and the date. No bills? Tap Not now.", action: .addBill),
            Stop(tab: .home, parts: [.facts], title: "What's coming", text: "Your next bill, your next payday, and what's in checking."),
            Stop(tab: .budget, parts: [.stage, .list], title: "A budget for each group",
                 text: "The river is as wide as what you spend. Past the lines, with a red edge, means more than an even pace. Pinch it sideways, or tap a week, to see each day. Pinch it up and down to make thin streams thicker.",
                 emptyText: "Give each kind of spending a monthly amount, and this river shows how each week is going."),
            Stop(tab: .budget, parts: [.links], title: "Look further ahead",
                 text: "Compare months, see your lowest point in the next 90 days, and find every bill and subscription."),
            Stop(tab: .sort, parts: [.list], title: "Purchases to sort",
                 text: "When Budgy isn't sure what a purchase was for, it waits here in its best guess. Tap any store in the wrong group, then tap where it goes, and approve the rest. Budgy remembers for next time."),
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
                          text: "The speech bubble answers questions about your money. The sliders open Settings, where Help can show you around again. The plus adds a purchase by hand."))
        return stops
    }
}

// MARK: - Pointing at things

extension EnvironmentValues {
    /// The tab a page belongs to, so the walkthrough knows which one it's looking at.
    @Entry var tourTab: AppTab?
    /// Inside the part of the page that scrolls.
    @Entry fileprivate var tourScrolls = false
}

extension View {
    /// Something the walkthrough can light up.
    func tourSpot(_ part: Tour.Part) -> some View { modifier(TourSpotModifier(part: part)) }
    /// Scrolls to what the walkthrough is talking about.
    /// A page that also scrolls itself passes its own position, since a scroll view only listens to one.
    func followsTour(_ position: Binding<ScrollPosition>? = nil) -> some View { modifier(TourScrolling(shared: position)) }
    /// Goes on everything inside that scroll view.
    func tourContent() -> some View {
        tourSpot(.content).coordinateSpace(.named(TourSpotModifier.space)).environment(\.tourScrolls, true)
    }
}

private struct TourSpotModifier: ViewModifier {
    @Environment(Tour.self) private var tour: Tour?
    @Environment(\.tourTab) private var tab
    @Environment(\.tourScrolls) private var scrolls
    @State private var last = Last()
    static let space = "tourContent"
    var part: Tour.Part

    /// The newest frame, kept for when the page comes back without having moved.
    private final class Last { var frame: CGRect? }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { [scrolls] in $0.frame(in: scrolls ? .named(Self.space) : .global) } action: { frame in
                last.frame = frame
                report(frame)
            }
            .onAppear { if let frame = last.frame { report(frame) } }
            .onDisappear { report(nil) }
    }

    private func report(_ frame: CGRect?) {
        if let tab { tour?.report(frame, at: .init(tab: tab, part: part), from: ObjectIdentifier(last), scrolls: scrolls) }
    }
}

private struct TourScrolling: ViewModifier {
    @Environment(Tour.self) private var tour: Tour?
    @Environment(\.tourTab) private var tab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var shared: Binding<ScrollPosition>?
    @State private var own = ScrollPosition()

    func body(content: Content) -> some View {
        let position = shared ?? $own
        content
            .scrollPosition(position)
            .scrollDisabled(tour?.isActive ?? false)
            .tourSpot(.viewport)
            .onChange(of: tab.flatMap { tour?.offset(in: $0) }, initial: true) { _, y in
                guard let y else { return }
                withAnimation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion)) { position.wrappedValue.scrollTo(y: y) }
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
                let hole = lit(stop, target: target, size: size, insets: insets)
                let shown = hole ?? CGRect(x: size.width / 2, y: size.height / 2, width: 0, height: 0)
                let isHandsOn = stop.action != nil && tour.opening == nil
                ZStack(alignment: .top) {
                    Dim(hole: shown)
                        .fill(Color.black.opacity(0.66), style: FillStyle(eoFill: true))
                        .overlay {
                            // In the dark, dimming alone barely shows.
                            Dim(hole: shown, isEdge: true).stroke(Color.inkSecondary.opacity(hole == nil ? 0 : 0.7), lineWidth: 1)
                        }
                        // Something to try has to be reachable, and a near miss shouldn't move on.
                        .contentShape(Dim(hole: isHandsOn ? shown : .zero), eoFill: true)
                        .onTapGesture { if !isHandsOn, tour.opening == nil { move { tour.next() } } }
                        .accessibilityHidden(true)
                    Group {
                        if let tab = tour.opening {
                            pageName(tab).transition(.opacity)
                        } else {
                            card(stop, isEmpty: target?.part != stop.parts.first).frame(maxWidth: 480).transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(height: room(hole, size: size, insets: insets).height, alignment: isBelow(hole, size: size) ? .top : .bottom)
                    .offset(y: room(hole, size: size, insets: insets).minY)
                    // One for each place, so the words fade out here and in there instead of crossing the screen.
                    .id(tour.opening == nil ? "\(stop.tab) \(isBelow(hole, size: size))" : "opening")
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: hole)
                .ignoresSafeArea()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(tour.stop?.action == nil ? .isModal : [])
        .accessibilityAction(.escape) { finish() }
        .onChange(of: tour.starts, initial: true) {
            AppTab.allCases.forEach(navigation.restart)
            if let stop = tour.stop { navigation.selectedTab = stop.tab }
        }
        .onChange(of: tour.opening == nil ? tour.index : nil, initial: true) { _, index in
            if index != nil { isTitleFocused = true }
        }
        .task(id: tour.opening) { await open(tour.opening) }
    }

    /// Light the tab, open its page, then move up to what's on it.
    private func open(_ tab: AppTab?) async {
        guard let tab else { return }
        do {
            try await Task.sleep(for: .seconds(0.6))
            navigation.selectedTab = tab
            try await Task.sleep(for: .seconds(0.75))
            move { tour.arrive() }
        } catch {}
    }

    private func lit(_ stop: Tour.Stop, target: (part: Tour.Part, frame: CGRect)?, size: CGSize, insets: EdgeInsets) -> CGRect? {
        if let tab = tour.opening { return tour.tabFrame(tab)?.insetBy(dx: 2, dy: -3) }
        // The system draws the buttons at the top and doesn't say where, but they're always in this corner.
        if stop.parts.first == .toolbar { return CGRect(x: size.width - 180, y: insets.top - 4, width: 168, height: 52) }
        return target.map { Self.hole(around: $0.frame, part: $0.part, in: size) }
    }

    /// Said while the page changes.
    private func pageName(_ tab: AppTab) -> some View {
        VStack(spacing: 2) {
            Text("Next page").font(.footnote).foregroundStyle(.inkSecondary)
            Text(tab.title).font(.title3.weight(.bold))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Color.canvas, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).stroke(Color.hairline) }
        .foregroundStyle(.ink)
        .accessibilityElement(children: .combine)
    }

    /// The lit area, with a little room around it, never off the screen or so tall there's no place for words.
    static func hole(around frame: CGRect, part: Tour.Part, in size: CGSize) -> CGRect {
        var hole = frame.insetBy(dx: part == .add ? -14 : part == .links ? -6 : 0, dy: part == .add ? -12 : -8)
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
                Button("Skip tour", action: finish)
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
                    Text(tour.isLast ? "Done" : stop.action == .addBill && tour.result == nil ? "Not now" : "Next")
                        .fixedSize()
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
            Text(text(stop, isEmpty: isEmpty)).font(.callout).foregroundStyle(.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ stop: Tour.Stop, isEmpty: Bool) -> String {
        switch (stop.action, tour.result) {
        case (.openStream, let name?): "That's \(name), split into what's in it. Try the others too, or tap Next to see the list."
        case (.addBill, let name?): "\(name) is in, and Budgy is holding the money for it. Add another, or tap Next."
        default: isEmpty ? stop.emptyText ?? stop.text : stop.text
        }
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
