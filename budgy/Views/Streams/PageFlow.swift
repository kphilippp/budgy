import SwiftUI
import UIKit

/// A piece of water anywhere on screen: two edges, sampled the same number of times along the way it flows.
struct WaterBand: Equatable {
    /// Bands only turn into others of their own kind.
    enum Kind: CaseIterable { case faint, water, ink, bar }

    static let samples = 28

    var kind = Kind.water
    var color: SIMD4<Double>
    /// Left and right of the flow. For water going across the page, that's below and above.
    var left: [CGPoint]
    var right: [CGPoint]

    /// Built from a function giving both edges at each step along, 0 to 1.
    init(kind: Kind = .water, color: SIMD4<Double>, edges: (Double) -> (left: CGPoint, right: CGPoint)) {
        self.kind = kind
        self.color = color
        let pairs = (0..<Self.samples).map { edges(Double($0) / Double(Self.samples - 1)) }
        left = pairs.map(\.left)
        right = pairs.map(\.right)
    }

    /// A plain box whose edges run across the page.
    init(kind: Kind, color: SIMD4<Double>, box: CGRect) {
        self.init(kind: kind, color: color) { along in
            let x = box.minX + box.width * along
            return (CGPoint(x: x, y: box.minY), CGPoint(x: x, y: box.maxY))
        }
    }

    /// How wide it is on average, which is how much money it stands for.
    var width: Double { zip(left, right).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } / Double(left.count) }

    func edge(_ fraction: Double) -> [CGPoint] { zip(left, right).map { Self.mix($0, $1, fraction) } }

    /// Part of the way across, all the way along.
    func slice(_ from: Double, _ to: Double) -> WaterBand {
        var slice = self
        slice.left = edge(from)
        slice.right = edge(to)
        return slice
    }

    /// Shrunk to where it starts, or where it ends.
    func gathered(atStart: Bool) -> WaterBand {
        var band = self
        let index = atStart ? 0 : left.count - 1
        band.left = left.map { _ in left[index] }
        band.right = right.map { _ in right[index] }
        return band
    }

    var faded: WaterBand {
        var band = self
        band.color.w = 0
        return band
    }

    func mixed(with other: WaterBand, _ amount: Double) -> WaterBand {
        var band = self
        band.color += (other.color - color) * min(max(amount, 0), 1)
        band.left = zip(left, other.left).map { Self.mix($0, $1, amount) }
        band.right = zip(right, other.right).map { Self.mix($0, $1, amount) }
        return band
    }

    func moved(by offset: CGPoint) -> WaterBand {
        var band = self
        band.left = left.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
        band.right = right.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
        return band
    }

    static func mix(_ a: CGPoint, _ b: CGPoint, _ amount: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * amount, y: a.y + (b.y - a.y) * amount) }

    // MARK: Pairing

    struct Move: Equatable { var from: WaterBand, to: WaterBand }

    /// Turns one page's water into another's with none left over: one stream can split into several, and several can join.
    static func moves(from old: [WaterBand], to new: [WaterBand]) -> [Move] {
        Kind.allCases.flatMap { kind -> [Move] in
            let old = old.filter { $0.kind == kind }, new = new.filter { $0.kind == kind }
            // With nothing to become, water pours in or drains away. Anything else fades where it is.
            if old.isEmpty { return new.map { Move(from: kind == .water || kind == .bar ? $0.gathered(atStart: true) : $0.faded, to: $0) } }
            if new.isEmpty { return old.map { Move(from: $0, to: kind == .water || kind == .bar ? $0.gathered(atStart: kind == .bar) : $0.faded) } }
            // A list's bars go one to one, in order.
            if kind == .bar {
                return (0..<max(old.count, new.count)).map { index in
                    if index >= old.count { return Move(from: new[index].gathered(atStart: true), to: new[index]) }
                    if index >= new.count { return Move(from: old[index], to: old[index].gathered(atStart: true)) }
                    return Move(from: old[index], to: new[index])
                }
            }
            return old.count <= new.count ? split(old, into: new) : split(new, into: old).map { Move(from: $0.to, to: $0.from) }
        }
    }

    /// Each of `few` divides into neighbors among `many`, choosing the closest colors and places.
    private static func split(_ few: [WaterBand], into many: [WaterBand]) -> [Move] {
        func places(_ bands: [WaterBand]) -> [Double] {
            let total = max(bands.reduce(0) { $0 + $1.width }, 0.001)
            var passed = 0.0
            return bands.map { band in defer { passed += band.width }; return (passed + band.width / 2) / total }
        }
        let fewAt = places(few), manyAt = places(many)
        func cost(_ i: Int, _ j: Int) -> Double {
            let gap = few[i].color - many[j].color
            return (gap * gap).sum().squareRoot() + abs(fewAt[i] - manyAt[j])
        }
        var best = Array(repeating: Array(repeating: Double.infinity, count: many.count), count: few.count)
        var stays = Array(repeating: Array(repeating: false, count: many.count), count: few.count)
        for j in many.indices {
            for i in few.indices where i <= j {
                if j == 0 { best[i][j] = cost(i, j); continue }
                let stay = best[i][j - 1], move = i > 0 ? best[i - 1][j - 1] : .infinity
                stays[i][j] = stay <= move
                best[i][j] = min(stay, move) + cost(i, j)
            }
        }
        var owner = Array(repeating: 0, count: many.count), i = few.count - 1
        for j in many.indices.reversed() {
            owner[j] = i
            if j > 0, !stays[i][j] { i -= 1 }
        }
        return few.indices.flatMap { i -> [Move] in
            let mine = many.indices.filter { owner[$0] == i }, total = mine.reduce(0) { $0 + max(many[$1].width, 0.01) }
            var passed = 0.0
            return mine.map { j in
                let share = max(many[j].width, 0.01) / total
                defer { passed += share }
                return Move(from: few[i].slice(passed, min(passed + share, 1)), to: many[j])
            }
        }
    }
}

extension Color {
    func components(in environment: EnvironmentValues) -> SIMD4<Double> {
        let color = resolve(in: environment)
        return SIMD4(Double(color.red), Double(color.green), Double(color.blue), Double(color.opacity))
    }
}

/// Where one drawing is on screen, and what water it holds. Each stream, river and list keeps one up to date.
final class WaterSource {
    var frame = CGRect.zero
    /// The part of the screen it scrolls within.
    var viewport = CGRect.zero
    /// In its own space, exactly as it looks once it's settled.
    var bands: () -> [WaterBand] = { [] }
    /// A page holds no water itself. It says the page is laid out.
    var isPage = false
    /// Its drawing is all water, so none of it belongs in the picture of the old page.
    var isDrawing = false

    /// Where it's been placed, both on screen.
    nonisolated struct Place: Equatable, Sendable { var frame: CGRect, viewport: CGRect }

    nonisolated static func place(_ proxy: GeometryProxy) -> Place {
        let frame = proxy.frame(in: .global)
        guard let size = proxy.bounds(of: .scrollView(axis: .vertical))?.size else { return Place(frame: frame, viewport: frame) }
        let inside = proxy.frame(in: .scrollView(axis: .vertical))
        return Place(frame: frame, viewport: CGRect(origin: CGPoint(x: frame.minX - inside.minX, y: frame.minY - inside.minY), size: size))
    }
}

/// Turns one page into the next. The old page's water bends into the new page's, the big number counts on,
/// and the words change underneath.
@Observable
final class PageFlow {
    /// The page being turned into. Its own water stays hidden until this has become it.
    private(set) var hidden: AppTab?
    /// Its words haven't come in yet.
    private(set) var wordless: AppTab?
    /// The new page takes over exactly where this leaves off, so nothing pours twice.
    private(set) var settling: AppTab?
    private(set) var isActive = false
    private(set) var picture: Picture?
    private(set) var pictureOpacity = 0.0
    private(set) var waterOpacity = 0.0
    /// The number the last page showed, for the next to count from.
    private(set) var amount: Double?

    struct Picture {
        var view: UIView, frame: CGRect
        /// Where the old streams were. The moving water has taken their place.
        var holes: [CGRect] = []
    }

    @ObservationIgnored private var sources: [AppTab: [WaterSource]] = [:]
    @ObservationIgnored var amounts: [AppTab: Double] = [:]
    @ObservationIgnored private var old: [WaterBand] = []
    @ObservationIgnored private var oldTop = 0.0
    @ObservationIgnored private var target: AppTab?
    /// Seconds of movement shown so far. Nil until the new page is ready.
    @ObservationIgnored private var clock: Double?
    @ObservationIgnored private var lastFrame: Date?
    @ObservationIgnored private var run: Task<Void, Never>?
    /// Nothing changes shape until the logo has landed.
    @ObservationIgnored var isReady = false

    static let duration = 0.72
    private static let stagger = 0.022, mostStagger = 0.13

    // MARK: What's on each page

    func add(_ source: WaterSource, to tab: AppTab?) {
        guard let tab, !sources[tab, default: []].contains(where: { $0 === source }) else { return }
        sources[tab, default: []].append(source)
    }

    func remove(_ source: WaterSource, from tab: AppTab?) {
        guard let tab else { return }
        sources[tab]?.removeAll { $0 === source }
    }

    private func water(on tab: AppTab) -> [WaterBand] {
        var found: [WaterBand] = []
        for source in sources[tab, default: []].sorted(by: { $0.frame.minY < $1.frame.minY }) where !source.isPage && source.frame.width > 0 {
            for band in source.bands() {
                let band = band.moved(by: source.frame.origin), y = band.left[0].y
                // Bars off the screen would only fly past.
                if band.kind != .bar || (y > source.viewport.minY && y < source.viewport.maxY) { found.append(band) }
            }
        }
        return found
    }

    private func top(of tab: AppTab) -> Double? {
        sources[tab, default: []].first(where: { $0.isPage && $0.frame.width > 0 }).map { Double($0.viewport.minY) }
    }

    // MARK: Changing page

    /// Called just before the page changes, while the old one is still on screen.
    func leave(_ tab: AppTab, for next: AppTab) {
        guard isReady, !UIAccessibility.isReduceMotionEnabled, let top = top(of: tab) ?? (isActive ? oldTop : nil), var picture = Self.takePicture() else { return cancel() }
        picture.holes = sources[tab, default: []].filter(\.isDrawing).map { $0.frame.intersection($0.viewport) }.filter { !$0.isNull && !$0.isEmpty }
        // Changing again partway carries on from the shapes on screen.
        old = isActive ? shapes() : water(on: tab)
        oldTop = top
        target = next
        clock = nil
        lastFrame = nil
        amount = amounts[tab]
        run?.cancel()
        self.picture = picture
        pictureOpacity = 1
        waterOpacity = 1
        hidden = next
        wordless = next
        settling = next
        isActive = true
        run = Task { await play(next) }
    }

    private func play(_ tab: AppTab) async {
        // The first visit takes a moment to lay out.
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(8))
            if Task.isCancelled { return }
            if self.top(of: tab) != nil { break }
        }
        clock = 0
        withAnimation(.easeOut(duration: 0.12)) { pictureOpacity = 0 }
        withAnimation(Motion.gentle.delay(0.1)) { wordless = nil }
        let end = Date.now.addingTimeInterval(2)
        while let clock, clock < Self.duration + Self.mostStagger, Date.now < end {
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
        // The real water is now exactly underneath.
        hidden = nil
        withAnimation(.easeInOut(duration: 0.22)) { waterOpacity = 0 }
        try? await Task.sleep(for: .seconds(0.25))
        if Task.isCancelled { return }
        cancel()
    }

    private func cancel() {
        run?.cancel()
        run = nil
        old = []
        clock = nil
        lastFrame = nil
        guard isActive else { return }
        hidden = nil
        wordless = nil
        settling = nil
        picture = nil
        isActive = false
    }

    // MARK: Drawing

    /// Quick to set off and slow to settle, with no bounce.
    private static func ease(_ seconds: Double) -> Double {
        func spring(_ t: Double) -> Double { 1 - (1 + 9 * t) * exp(-9 * t) }
        return min(spring(min(max(seconds, 0), duration)) / spring(duration), 1)
    }

    /// Read afresh each frame, so it still lands exactly if the new page moves or its numbers change on the way.
    private func shapes() -> [WaterBand] {
        guard let target, let time = clock else { return old }
        return WaterBand.moves(from: old, to: water(on: target)).enumerated().map { index, move in
            move.from.mixed(with: move.to, Self.ease(time - min(Double(index) * Self.stagger, Self.mostStagger)))
        }
    }

    func draw(in base: GraphicsContext, size: CGSize, origin: CGPoint, at date: Date) {
        // Counted in frames shown, so a slow one pauses the movement instead of skipping part of it.
        if let now = clock { clock = now + min(max(date.timeIntervalSince(lastFrame ?? date), 0), 1 / 30) }
        lastFrame = date
        var context = base
        context.translateBy(x: -origin.x, y: -origin.y)
        let along = clock.map { Self.ease($0) } ?? 0
        let top = oldTop + ((target.flatMap { self.top(of: $0) } ?? oldTop) - oldTop) * along
        context.clip(to: Path(CGRect(x: origin.x, y: top, width: size.width, height: max(origin.y + size.height - top, 0))))
        let time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
        for (index, band) in shapes().enumerated() { Self.draw(band, index: index, time: time, in: context) }
    }

    private static func draw(_ band: WaterBand, index: Int, time: Double, in context: GraphicsContext) {
        let color = Color(.sRGB, red: band.color.x, green: band.color.y, blue: band.color.z, opacity: band.color.w)
        if band.kind == .bar {
            guard let from = band.left.first, let to = band.right.last, to.x - from.x > 0.2 else { return }
            context.fill(Path(roundedRect: CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y), cornerRadius: 2), with: .color(color))
            return
        }
        let shape = Path { path in
            path.addLines(band.left + band.right.reversed())
            path.closeSubpath()
        }
        context.fill(shape, with: .color(color))
        guard band.kind == .water else { return }
        var inside = context
        inside.clip(to: shape)
        let width = band.width
        for lane in 0..<min(Int((width / 15).rounded(.up)), 16) {
            let on = Double(13 + (lane * 7 + index * 3) % 4 * 7), off = Double(56 + (lane * 5 + index) % 5 * 14)
            let phase = (time * Double(32 + (lane + index) % 4 * 9) + Double(lane * 37 + index * 19)).truncatingRemainder(dividingBy: on + off)
            inside.stroke(Path { $0.addLines(band.edge(StreamMath.lane(lane))) }, with: .color(.white.opacity(0.4 * StreamMath.smooth(width / 15 - Double(lane)))),
                          style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: [on, off], dashPhase: -phase))
        }
    }

    /// The pages as they look now, without the tab bar or anything laid over them.
    private static func takePicture() -> Picture? {
        func pages(under controller: UIViewController?) -> UITabBarController? {
            guard let controller else { return nil }
            if let tabs = controller as? UITabBarController { return tabs }
            return controller.children.lazy.compactMap { pages(under: $0) }.first
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard let view = windows.lazy.compactMap({ pages(under: $0.rootViewController)?.view }).first, let picture = view.snapshotView(afterScreenUpdates: false) else { return nil }
        return Picture(view: picture, frame: view.convert(view.bounds, to: nil))
    }
}

/// Lies over the pages while one turns into another.
struct PageFlowOverlay: View {
    var flow: PageFlow

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if flow.isActive {
                ZStack(alignment: .topLeading) {
                    if let picture = flow.picture {
                        PictureView(view: picture.view)
                            .frame(width: picture.frame.width, height: picture.frame.height)
                            .mask {
                                Path { path in
                                    path.addRect(CGRect(origin: .zero, size: picture.frame.size))
                                    for hole in picture.holes { path.addRect(hole.offsetBy(dx: -picture.frame.minX, dy: -picture.frame.minY)) }
                                }
                                .fill(style: FillStyle(eoFill: true))
                            }
                            .offset(x: picture.frame.minX - origin.x, y: picture.frame.minY - origin.y)
                            .opacity(flow.pictureOpacity)
                            .id(ObjectIdentifier(picture.view))
                    }
                    TimelineView(.animation) { timeline in
                        Canvas { context, size in flow.draw(in: context, size: size, origin: origin, at: timeline.date) }
                    }
                    .opacity(flow.waterOpacity)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
            }
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PictureView: UIViewRepresentable {
    var view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Keeps a source's place up to date and tells the page's flow about it.
private struct HoldsWater: ViewModifier {
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    @Environment(\.tourTab) private var tab
    var source: WaterSource
    var hides: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hides && tab != nil && navigation?.flow.hidden == tab ? 0 : 1)
            .onGeometryChange(for: WaterSource.Place.self, of: WaterSource.place) { place in
                source.frame = place.frame
                source.viewport = place.viewport
            }
            .onAppear {
                source.isDrawing = hides
                navigation?.flow.add(source, to: tab)
            }
            .onDisappear { navigation?.flow.remove(source, from: tab) }
    }
}

/// Words and handles that come in once the old page's have gone.
private struct ArrivesWithPage: ViewModifier {
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    @Environment(\.tourTab) private var tab

    func body(content: Content) -> some View {
        let isAway = tab != nil && navigation?.flow.wordless == tab
        content.opacity(isAway ? 0 : 1).offset(y: isAway ? 10 : 0)
    }
}

extension View {
    /// This view draws water that turns into the next page's.
    func holdsWater(_ source: WaterSource, hides: Bool = true) -> some View { modifier(HoldsWater(source: source, hides: hides)) }
    func arrivesWithPage() -> some View { modifier(ArrivesWithPage()) }
}

/// A page's big number. When the page changes it counts on from the last page's.
struct PageAmount: View {
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    @Environment(\.tourTab) private var tab
    var amount: Double
    var size: Double
    @State private var shown: Double?

    var body: some View {
        MoneyText(shown ?? amount, size: size)
            .foregroundStyle((shown ?? amount) < 0 ? Color.negative : .ink)
            .onChange(of: amount, initial: true) { if let tab { navigation?.flow.amounts[tab] = amount } }
            .onChange(of: isArriving, initial: true) { _, isArriving in
                if isArriving { shown = navigation?.flow.amount } else if shown != nil { withAnimation(Motion.gentle) { shown = nil } }
            }
    }

    private var isArriving: Bool { tab != nil && navigation?.flow.wordless == tab }
}
