import SwiftUI

/// The next 90 days: checking as a river, with every bill leaving it and every paycheck joining.
struct NextDaysView: View {
    var body: some View {
        EngineReader { engine in NextDaysContent(forecast: engine.cashForecast(), hasPay: engine.schedule != nil) }
            .budgyCanvas()
            .navigationTitle("Next 90 days")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NextDaysContent: View {
    var forecast: CashForecast
    var hasPay: Bool

    var body: some View {
        let low = forecast.lowest
        StreamPage(facts: facts) {
            DetailHeader(
                title: low.balance < 0 ? "\((-low.balance).currencyWhole) short" : "\(low.balance.currencyWhole) at the lowest",
                detail: Calendar.current.isDateInToday(low.date) ? "today" : "on \(low.date.formatted(.dateTime.month(.abbreviated).day()))",
                note: hasPay ? "If you spend \(forecast.daily.currencyWhole) a day and pay off your cards." : "Add your paycheck in Settings to see money coming in too.",
                color: low.balance < 0 ? .negative : .ink
            )
        } stage: {
            CashRiver(forecast: forecast)
        } listHeader: {
            EmptyView()
        } content: {
            ListNote("Paychecks count your base pay after savings. Bills count what you've added and what Budgy found.").padding(.horizontal, 8)
        }
    }

    private var facts: [Fact] {
        [
            Fact(title: "Paychecks", value: "\(forecast.paychecks)", detail: "coming in"),
            Fact(title: "Bills", value: forecast.billsTotal.currencyWhole, detail: "going out"),
            Fact(title: "Saved", value: forecast.saved.currencyWhole, detail: "along the way")
        ]
    }
}

/// Drawn one event at a time, so a long river only ever draws the part on screen.
private struct CashRiver: View {
    var forecast: CashForecast
    @State private var start = Date.now

    var body: some View {
        let most = max(forecast.events.map(\.balance).max() ?? 0, forecast.start, 1)
        LazyVStack(spacing: 0) {
            Text("Today, \(forecast.start.currencyWhole)")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: CashRow.opening, alignment: .leading)
                .riverSide(.init(before: forecast.start, change: forecast.start, after: forecast.start, most: most, origin: 0, start: start))
            ForEach(forecast.events) { event in
                let previous = event.id > 0 ? forecast.events[event.id - 1].balance : forecast.start
                CashRow(event: event)
                    .riverSide(.init(before: previous, change: event.balance - event.amount, after: event.balance, most: most, kind: event.kind,
                                     origin: CashRow.opening + Double(event.id) * CashRow.height, start: start))
            }
        }
        .monospacedDigit()
    }
}

private struct CashRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    static let opening = 30.0, height = 60.0
    var event: CashForecast.Event

    var body: some View {
        let date = event.date.formatted(.dateTime.month(.abbreviated).day())
        // Very large words need a line each.
        let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 2) {
            line {
                Text(event.name).font(.subheadline.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if event.kind != .low {
                    Text("\(event.amount > 0 ? "+" : "−")\(abs(event.amount).currencyWhole)")
                        .font(.subheadline.weight(.bold)).foregroundStyle(event.amount > 0 ? Color.positive : .ink)
                        .layoutPriority(1)
                }
            }
            line {
                Text(event.isLowest && event.kind != .low ? "\(date), lowest" : date)
                    .fontWeight(event.isLowest ? .bold : .regular).foregroundStyle(event.isLowest ? Color.caution : .inkSecondary)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(event.balance < 0 ? "\((-event.balance).currencyWhole) short" : "\(event.balance.currencyWhole) left")
                    .foregroundStyle(event.balance < 0 ? Color.negative : .inkSecondary)
            }
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: Self.height - 6, alignment: .leading)
        .background { if event.isLowest { RoundedRectangle(cornerRadius: 12).fill(Color.surface) } }
        .padding(.horizontal, -10)
        .frame(minHeight: Self.height)
        .accessibilityElement(children: .combine)
    }
}

private struct RiverPiece {
    /// Balances: after the last event, just before this one, and just after it.
    var before: Double
    var change: Double
    var after: Double
    var most: Double
    var kind: CashForecast.Event.Kind = .low
    var origin: Double
    var start: Date
}

private extension View {
    /// Puts this piece of the river to the left of a line of words.
    func riverSide(_ piece: RiverPiece) -> some View {
        HStack(spacing: 0) {
            // As tall as the words, whatever size they are.
            Color.clear.frame(width: RiverCanvas.width).overlay { RiverCanvas(piece: piece) }
            self.padding(.leading, 14).padding(.trailing, 24)
        }
    }
}

private struct RiverCanvas: View {
    static let width = 158.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    var piece: RiverPiece

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { timeline in
            Canvas { context, size in draw(in: context, size: size, time: timeline.date.timeIntervalSince(piece.start)) }
        }
        .id(isPaused)
        .transition(.identity)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .accessibilityHidden(true)
    }

    /// A new timeline for each start: one that begins paused can miss being started. See StreamField.
    private var isPaused: Bool { reduceMotion || !isVisible || scenePhase != .active }

    private func draw(in base: GraphicsContext, size: CGSize, time: Double) {
        let scale = 116 / piece.most
        func width(_ balance: Double) -> Double { max(balance * scale, 0) }
        var context = base
        if !reduceMotion, time < 1.2 {
            // Pours in from the top the first time you see it.
            context.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: max(StreamMath.smooth(time / 1.2) * 900 - piece.origin, 0))))
        }
        let turn = size.height * 0.28, end = size.height * 0.74
        let amount = abs(piece.after - piece.change)
        if piece.kind != .low, amount > 0 {
            // A bill leaves to the right; a paycheck comes in from there.
            let isIn = piece.after > piece.change, thick = min(max(amount * scale * 0.3, 2.5), 16)
            let inside = max(24 + width(max(piece.after, piece.change)) - 6, 25), y = size.height * 0.36
            let river = isIn ? end : turn, middle = (inside + size.width) / 2
            let branch = Path { path in
                path.move(to: CGPoint(x: size.width, y: y - thick / 2))
                path.addCurve(to: CGPoint(x: inside, y: river - thick * 0.7), control1: CGPoint(x: middle, y: y - thick / 2), control2: CGPoint(x: middle, y: river - thick * 0.7))
                path.addLine(to: CGPoint(x: inside, y: river + thick * 0.7))
                path.addCurve(to: CGPoint(x: size.width, y: y + thick / 2), control1: CGPoint(x: middle, y: river + thick * 0.7), control2: CGPoint(x: middle, y: y + thick / 2))
                path.closeSubpath()
            }
            context.fill(branch, with: .color(isIn ? .streamFree : piece.kind == .saving ? .streamSaving : .streamBills))
        }
        // Run dry: a dashed bed where the river should be, for as long as checking is short.
        if min(piece.before, piece.change, piece.after) < 0 {
            let from = piece.before < 0 ? 0 : turn, to = piece.after < 0 ? size.height : end
            let bed = Path { path in
                path.move(to: CGPoint(x: 25, y: from))
                path.addLine(to: CGPoint(x: 25, y: to))
            }
            context.stroke(bed, with: .color(.negative), style: StrokeStyle(lineWidth: 2, dash: [4, 4], dashPhase: piece.origin + from))
        }
        let levels = [(0, piece.before), (turn, piece.change), (end, piece.after), (size.height, piece.after)]
            .map { River.level(y: $0.0, x: 24, widths: [width($0.1)]) }
        context.draw(River(colors: [.streamSpending], levels: levels), time: time, origin: piece.origin, widest: 120)
    }
}
