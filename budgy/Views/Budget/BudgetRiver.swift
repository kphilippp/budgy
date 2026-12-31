import SwiftUI

/// The month as one river: as wide as you were spending, between two banks that mark an even day.
struct BudgetRiver: Equatable {
    struct Group: Equatable {
        var id: String
        var color: Color
        var budget: Double
        /// What went out on each day of the month.
        var days: [Double]
    }

    /// Changes with the month, so turning to another one pours a new river.
    var id: String
    var start: Date
    var dayCount: Int
    /// Days gone by, today included.
    var elapsed: Int
    var groups: [Group]

    static let weekLength = 7

    var budget: Double { groups.reduce(0) { $0 + $1.budget } }
    var spent: Double { groups.reduce(0) { $0 + $1.days.reduce(0, +) } }
    var left: Double { budget - spent }
    var daysLeft: Int { dayCount - elapsed }
    /// Spending the same every day: how far apart the banks are.
    var evenDay: Double { budget / Double(dayCount) }
    /// What each day still to come can have.
    var dayAhead: Double { daysLeft > 0 ? max(left, 0) / Double(daysLeft) : 0 }

    /// The whole month's weeks. The last one is whatever days remain.
    var weeks: [Range<Int>] {
        stride(from: 0, to: dayCount, by: Self.weekLength).map { $0..<min($0 + Self.weekLength, dayCount) }
    }

    /// One group on its own, between its own banks.
    func only(_ id: String?) -> BudgetRiver {
        guard let id, groups.contains(where: { $0.id == id }) else { return self }
        var river = self
        river.groups = groups.map { group in
            var group = group
            if group.id != id { group.budget = 0; group.days = group.days.map { _ in 0 } }
            return group
        }
        return river
    }

    func spent(on day: Int) -> Double { groups.reduce(0) { $0 + $1.days[day] } }
    func spent(in days: Range<Int>) -> Double { days.reduce(0) { $0 + spent(on: $1) } }
    func isAhead(_ day: Int) -> Bool { day >= elapsed }
    /// What's written under a stretch of days: spent so far, or what it can have if it's all still to come.
    func amount(in days: Range<Int>) -> Double { isAhead(days.lowerBound) ? dayAhead * Double(days.count) : spent(in: days) }
    /// Faster than an even pace, counting only the days that have happened. The river has a red edge in the same places.
    func isOver(_ days: Range<Int>) -> Bool { budget > 0 && !isAhead(days.lowerBound) && spent(in: days) > evenDay * Double(days.clamped(to: 0..<elapsed).count) + 0.5 }

    func date(_ day: Int) -> Date { Calendar.current.date(byAdding: .day, value: day, to: start) ?? start }

    /// The one line above the river.
    var advice: String {
        guard budget > 0 else { return "" }
        if elapsed == 0 { return "\((evenDay * 7).currencyWhole) a week planned" }
        if daysLeft == 0 { return left < -0.5 ? "Finished \((-left).currencyWhole) over" : "Finished with \(left.currencyWhole) left" }
        if left < -0.5 { return "\((-left).currencyWhole) over for the month" }
        if left < 0.5 { return "Nothing left this month" }
        return daysLeft >= 7 ? "Keep it to \((dayAhead * 7).currencyWhole) a week from here" : "\(left.currencyWhole) for the last \(daysLeft == 1 ? "day" : "\(daysLeft) days")"
    }

    func label(_ days: Range<Int>) -> String {
        let style = Date.FormatStyle.dateTime.month(.wide).day(), first = date(days.lowerBound).formatted(style)
        let name = days.count == 1 ? first : "\(first) to \(date(days.upperBound - 1).formatted(style))"
        let amount = amount(in: days).currencyWhole
        if isAhead(days.lowerBound) { return budget > 0 ? "\(name), \(amount) to spend" : "\(name), still to come" }
        return "\(name), \(amount) spent" + (isOver(days) ? ", faster than an even pace" : "")
    }

    // MARK: Shape

    /// Points a day the wide view is measured at.
    static let detail = 4

    /// Each week as a whole: level all the way across at that week's average day, bending only where one week meets the next.
    /// `kept` is each week's share left after money back. See `kept(in:)`.
    static func weekly(_ days: [Double], elapsed: Int, kept: [Double]? = nil) -> [Double] {
        let known = min(elapsed, days.count)
        // This week counts the days it's had so far.
        let weeks = stride(from: 0, to: known, by: weekLength).map { $0..<min($0 + weekLength, known) }
        let levels = weeks.enumerated().map { index, week in max(week.reduce(0) { $0 + days[$1] }, 0) / Double(week.count) * (kept?[index] ?? 1) }
        return (0...(days.count * detail)).map { step in
            guard var width = levels.first else { return 0 }
            let at = Double(step) / Double(detail)
            for index in weeks.indices.dropFirst() {
                let start = Double(weeks[index].lowerBound), before = 1.75, after = min(1.75, Double(weeks[index].count) / 2)
                width += (levels[index] - levels[index - 1]) * StreamMath.smooth((at - start + before) / (before + after))
            }
            return max(width, 0)
        }
    }

    /// A group with more money back than spent has no stream, so the others narrow to share it.
    /// That way the river is always as wide as the amount written under it.
    func kept(in days: Range<Int>) -> Double {
        let gone = groups.reduce(0) { sum, group in sum + max(days.reduce(0) { $0 + group.days[$1] }, 0) }
        return gone > 0 ? min(max(spent(in: days), 0) / gone, 1) : 1
    }

    /// How evenly groups share the river's width: true amounts would be 1, and equal shares 0.
    /// The first is for the river at its normal height. Making it taller eases to the second, so small groups open up soonest.
    static let sharing = [0.5, 0.35]

    /// What to multiply each group's amount by so small ones can be seen beside a big one.
    /// Bigger stays bigger, and together they come to `total`, so the river's own width is still what was spent.
    static func sharing(_ amounts: [Double], total: Double, power: Double) -> [Double] {
        let eased = amounts.map { $0 > 0 ? pow($0, power) : 0 }, sum = eased.reduce(0, +)
        return zip(amounts, eased).map { $0 > 0 ? $1 / sum * total / $0 : 0 }
    }

    /// Everything the drawing eases between, in one list so one spring can carry it all.
    struct Shape: Equatable {
        var values: [Double]
        var groupCount: Int
        var dayCount: Int

        private var samples: Int { dayCount * BudgetRiver.detail + 1 }
        private var view: Int { samples + dayCount }
        private var stride: Int { view * BudgetRiver.sharing.count }
        private var tail: Int { groupCount * stride }
        /// Dollars a day between the banks, and in each day ahead.
        var evenDay: Double { values[tail] }
        var dayAhead: Double { values[tail + 1] }
        var widestMonth: Double { values[tail + 2] }
        var widestDay: Double { values[tail + 3] }

        /// Dollars a day of width for one group at a moment, from the wide view (`zoom` 0) to day by day (1),
        /// and from the river's normal height (`openness` 0) to stretched tall (1).
        func rate(_ group: Int, at day: Double, zoom: Double, openness: Double = 0) -> Double {
            let normal = openness < 1 ? rate(from: group * stride, at: day, zoom: zoom) : 0
            let tall = openness > 0 ? rate(from: group * stride + view, at: day, zoom: zoom) : 0
            return normal + (tall - normal) * openness
        }

        private func rate(from base: Int, at day: Double, zoom: Double) -> Double {
            var wide = 0.0, close = 0.0
            if zoom < 1 {
                let at = min(max(day, 0), Double(dayCount)) * Double(BudgetRiver.detail), index = min(Int(at), samples - 2)
                wide = values[base + index] + (values[base + index + 1] - values[base + index]) * (at - Double(index))
            }
            if zoom > 0 {
                // Level through the middle of each day, so its width is exactly what was spent.
                let at = min(max(day - 0.5, 0), Double(dayCount - 1)), index = min(Int(at), max(dayCount - 2, 0)), next = min(index + 1, dayCount - 1)
                let across = StreamMath.smooth((at - Double(index) - 0.22) / 0.56)
                close = values[base + samples + index] + (values[base + samples + next] - values[base + samples + index]) * across
            }
            return wide + (close - wide) * zoom
        }
    }

    var shape: Shape {
        var values: [Double] = [], month = [Double](repeating: 0, count: dayCount * Self.detail + 1)
        /// Each group's multiplier over some days, in the order the groups are in.
        func sharing(_ days: Range<Int>, _ power: Double) -> [Double] {
            let amounts = groups.map { group in max(days.reduce(0) { $0 + group.days[$1] }, 0) }
            return Self.sharing(amounts, total: amounts.reduce(0, +) * kept(in: days), power: power)
        }
        let shares = Self.sharing.map { power in
            (weeks: weeks.map { sharing($0.clamped(to: 0..<elapsed), power) }, days: (0..<dayCount).map { sharing($0..<$0 + 1, power) })
        }
        for (place, group) in groups.enumerated() {
            for (index, share) in shares.enumerated() {
                let whole = Self.weekly(group.days, elapsed: elapsed, kept: share.weeks.map { $0[place] })
                if index == 0 { for step in whole.indices { month[step] += whole[step] } }
                // The last day known runs on, so today's edge isn't already bending toward an empty tomorrow.
                let last = elapsed > 0 ? max(group.days[elapsed - 1], 0) * share.days[elapsed - 1][place] : 0
                values += whole + group.days.enumerated().map { $0 < elapsed ? max($1, 0) * share.days[$0][place] : last }
            }
        }
        let floor = max(evenDay, dayAhead)
        let busiest = (0..<elapsed).map { max(spent(on: $0), 0) }.max() ?? 0
        values += [evenDay, dayAhead, max(month.max() ?? 0, floor), max(busiest, floor)]
        return Shape(values: values, groupCount: groups.count, dayCount: dayCount)
    }
}

/// Where the river is being looked at: how close, and which day is under which point.
/// Everything is measured from one day held at one spot, so a pinch, a drag and settling all move the same thing.
struct RiverLens {
    static let inset = 24.0
    static let daysShown = 7.0

    var width: Double
    var dayCount: Int
    /// 0 is the whole month, 1 is day by day. A pinch can pull a little past either end.
    private(set) var zoom = 0.0
    private(set) var isDaily = false
    private(set) var isHeld = false
    private var zoomSpeed = 0.0
    private var heldDay = 0.0, heldX = 0.0, xGoal = 0.0, xSpeed = 0.0
    private var zoomAtStart = 0.0, xAtStart = 0.0

    init(width: Double, dayCount: Int) {
        self.width = width
        self.dayCount = dayCount
    }

    private var room: Double { max(width - Self.inset * 2, 1) }
    private var ratio: Double { max(Double(dayCount) / Self.daysShown, 1.01) }
    private func dayWidth(at zoom: Double) -> Double { room / Double(dayCount) * pow(ratio, zoom) }
    var dayWidth: Double { dayWidth(at: zoom) }
    /// How much of the day-by-day shape shows, eased at both ends.
    var detail: Double { StreamMath.smooth(zoom) }
    var isSettled: Bool { !isHeld && zoom == (isDaily ? 1 : 0) && heldX == xGoal }

    /// The day at the left margin.
    var offset: Double {
        let raw = heldDay - heldX / dayWidth
        // Fully in, a drag may pull past the ends. Anywhere else the month's ends stay at the margins.
        if zoom == 1 { return raw }
        let most = Double(dayCount) - room / dayWidth
        return most < 0 ? most / 2 : min(max(raw, 0), most)
    }

    func x(_ day: Double) -> Double { Self.inset + (day - offset) * dayWidth }
    func day(at x: Double) -> Double { offset + (x - Self.inset) / dayWidth }

    private mutating func hold(at x: Double) {
        heldDay = day(at: x)
        heldX = x - Self.inset
        xGoal = heldX
        xSpeed = 0
        zoomSpeed = 0
    }

    // MARK: Pinching

    mutating func beginPinch(at x: Double) {
        hold(at: x)
        zoomAtStart = zoom
        isHeld = true
    }

    /// Follows the fingers exactly. Reaching either end counts as arriving, without letting go.
    mutating func pinch(scale: Double, at x: Double) {
        guard isHeld, scale > 0 else { return }
        let asked = zoomAtStart + log(scale) / log(ratio)
        zoom = asked > 1 ? 1 + rubberBand(asked - 1, dimension: 0.25) : asked < 0 ? rubberBand(asked, dimension: 0.12) : asked
        heldX = x - Self.inset
        if asked >= 1 { isDaily = true } else if asked <= 0 { isDaily = false }
    }

    /// Letting go finishes the move: on to the view it was heading for, or back if it had barely begun.
    mutating func endPinch(speed: Double) {
        guard isHeld else { return }
        let heading = zoom + speed / log(ratio) * 0.12
        settle(daily: heading > (isDaily ? 0.65 : 0.35))
    }

    // MARK: Dragging along the days

    mutating func beginDrag() {
        guard isDaily else { return }
        hold(at: width / 2)
        xAtStart = heldX
        isHeld = true
    }

    mutating func drag(by distance: Double) {
        guard isHeld else { return }
        // Catching it mid-zoom finishes the zoom.
        zoom = 1
        let limits = xLimits
        let asked = xAtStart + distance
        heldX = asked > limits.upperBound ? limits.upperBound + rubberBand(asked - limits.upperBound, dimension: room)
            : asked < limits.lowerBound ? limits.lowerBound + rubberBand(asked - limits.lowerBound, dimension: room) : asked
    }

    mutating func endDrag(speed: Double) {
        guard isHeld else { return }
        settle(daily: true, carrying: speed)
    }

    /// Where the held day can sit with the month still filling the view.
    private var xLimits: ClosedRange<Double> {
        let most = max(Double(dayCount) - Self.daysShown, 0), wide = dayWidth(at: 1)
        return (heldDay - most) * wide...heldDay * wide
    }

    // MARK: Settling

    /// Zooms to a week starting on `day`, or out to the whole month.
    mutating func show(daily: Bool, from day: Int = 0) {
        if daily {
            let first = min(max(Double(day), 0), max(Double(dayCount) - Self.daysShown, 0))
            hold(at: x(first + Self.daysShown / 2))
        } else { hold(at: width / 2) }
        settle(daily: daily)
        if daily { xGoal = room / 2 }
    }

    private mutating func settle(daily: Bool, carrying speed: Double = 0) {
        isHeld = false
        isDaily = daily
        xSpeed = speed
        let wide = dayWidth(at: daily ? 1 : 0)
        guard daily else { xGoal = heldDay * wide; return }
        // Rests with whole days showing, a little further along if it was flicked.
        let most = max(Double(dayCount) - Self.daysShown, 0)
        let first = min(max((heldDay - (heldX + speed * 0.22) / wide).rounded(), 0), most)
        xGoal = (heldDay - first) * wide
    }

    mutating func finish() {
        zoom = isDaily ? 1 : 0
        heldX = xGoal
        zoomSpeed = 0
        xSpeed = 0
    }

    mutating func step(_ dt: Double) {
        guard !isSettled, !isHeld else { return }
        let goal = isDaily ? 1.0 : 0
        StreamMath.spring(&zoom, &zoomSpeed, to: goal, stiffness: 10, dt: dt)
        StreamMath.spring(&heldX, &xSpeed, to: xGoal, stiffness: 10, dt: dt)
        if abs(zoom - goal) < 0.0005, abs(zoomSpeed) < 0.01 { zoom = goal; zoomSpeed = 0 }
        if abs(heldX - xGoal) < 0.05, abs(xSpeed) < 1 { heldX = xGoal; xSpeed = 0 }
    }
}

/// Which way a pinch is going. Fingers nearly always rest at a slant, so it's how they move that counts, not how they sit.
struct PinchDirection {
    private var start: (across: Double, down: Double)?
    private(set) var isUpright: Bool?

    /// Takes how far apart the fingers are each way. Answers once they've moved enough to tell, then never changes its mind.
    mutating func move(across: Double, down: Double) -> Bool? {
        if let isUpright { return isUpright }
        guard let start else { self.start = (across, down); return nil }
        let sideways = abs(across - start.across), upright = abs(down - start.down)
        guard max(sideways, upright) >= 6 else { return nil }
        isUpright = upright >= sideways
        return isUpright
    }
}

/// How tall the river is drawn, and which part of it shows. Works like `RiverLens`, up and down.
struct RiverHeight {
    static let most = 10.0

    /// The middle of the window, and half the river's height before it's stretched.
    var middle: Double
    var half: Double
    private(set) var scale = 1.0
    private(set) var isHeld = false
    private var lift = 0.0, liftSpeed = 0.0, liftGoal = 0.0
    private var scaleGoal = 1.0, scaleSpeed = 0.0
    private var scaleAtStart = 1.0, liftAtStart = 0.0, held = 0.0

    init(middle: Double, half: Double) {
        self.middle = middle
        self.half = half
    }

    /// Where the middle of the river is drawn.
    var center: Double { middle + lift }
    var isTall: Bool { scaleGoal > 1 }
    /// How far small streams have opened up, from 0 at the normal height to 1 at three times it.
    var openness: Double { min(max((scale - 1) / 2, 0), 1) }
    /// How far it can move before its edge is in view.
    private func room(at scale: Double) -> Double { max(half * scale - half, 0) }

    func canMove(_ direction: Double) -> Bool {
        guard isTall else { return false }
        return direction > 0 ? lift < room(at: scale) - 0.5 : lift > 0.5 - room(at: scale)
    }

    mutating func beginPinch(at y: Double) {
        isHeld = true
        scaleAtStart = scale
        // The part of the river under the fingers stays under them.
        held = (y - center) / scale
    }

    mutating func pinch(scale by: Double, at y: Double) {
        guard isHeld, by > 0 else { return }
        let asked = scaleAtStart * by
        scale = asked > Self.most ? Self.most + rubberBand(asked - Self.most, dimension: 1) : asked < 1 ? 1 + rubberBand(asked - 1, dimension: 0.15) : asked
        lift = min(max(y - held * scale - middle, -room(at: scale)), room(at: scale))
        scaleGoal = asked > 1.12 ? min(asked, Self.most) : 1
    }

    mutating func endPinch() {
        guard isHeld else { return }
        isHeld = false
        scaleSpeed = 0
        liftSpeed = 0
        liftGoal = min(max(lift, -room(at: scaleGoal)), room(at: scaleGoal))
    }

    mutating func beginDrag() {
        guard isTall else { return }
        isHeld = true
        scale = scaleGoal
        liftAtStart = lift
    }

    mutating func drag(by distance: Double) {
        guard isHeld else { return }
        let asked = liftAtStart + distance, limit = room(at: scale)
        lift = asked > limit ? limit + rubberBand(asked - limit, dimension: half) : asked < -limit ? -limit + rubberBand(asked + limit, dimension: half) : asked
    }

    mutating func endDrag(speed: Double) {
        guard isHeld else { return }
        isHeld = false
        liftSpeed = speed
        liftGoal = min(max(lift + speed * 0.2, -room(at: scale)), room(at: scale))
    }

    mutating func reset() {
        isHeld = false
        scaleGoal = 1
        liftGoal = 0
    }

    mutating func finish() {
        scale = scaleGoal
        lift = liftGoal
        scaleSpeed = 0
        liftSpeed = 0
    }

    mutating func step(_ dt: Double) {
        guard !isHeld, scale != scaleGoal || lift != liftGoal else { return }
        StreamMath.spring(&scale, &scaleSpeed, to: scaleGoal, stiffness: 10, dt: dt)
        StreamMath.spring(&lift, &liftSpeed, to: liftGoal, stiffness: 10, dt: dt)
        if abs(scale - scaleGoal) < 0.0005, abs(lift - liftGoal) < 0.05, abs(liftSpeed) < 1 { finish() }
    }
}
