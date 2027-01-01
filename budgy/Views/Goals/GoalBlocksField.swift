import SwiftUI

/// The blocks on screen: tap one to open it over the others, or drag from one to another to move money.
struct GoalBlocksField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var blocks: GoalBlocks
    var size: CGSize
    /// Off when the page is taller than the screen, where moving up or down has to scroll.
    var dragsAnyDirection: Bool
    @Binding var opened: String?
    var actions: Actions

    struct Actions {
        /// Moves this much per paycheck from one block to another.
        var move: (_ from: String, _ to: String, _ perPaycheck: Double) -> Void
        /// Changes what a goal gets, in steps.
        var change: (_ id: String, _ steps: Double) -> Void
        var add: (_ id: String, _ amount: Double) -> Void
        var details: (_ id: String) -> Void
    }

    private struct Drag: Equatable {
        var from: GoalBlocks.Block
        var start: CGPoint
        var point: CGPoint
        var to: String?
        var amount: Double
    }

    @State private var arrangement: BlockArrangement?
    @State private var drag: Drag?
    /// The chip stays drawn while it fades into the block it landed on.
    @State private var chip: (text: String, point: CGPoint) = ("", .zero)
    /// The last block opened stays in front until it has closed.
    @State private var front: String?
    @State private var opens = 0

    private var amounts: [(id: String, amount: Double)] { blocks.blocks.map { ($0.id, $0.month) } }
    private func motion(_ animation: Animation) -> Animation { Motion.animation(animation, reduceMotion: reduceMotion) }

    var body: some View {
        let arrangement = (arrangement ?? BlockArrangement(amounts, in: size)).updated(for: amounts, in: size)
        let frames = arrangement.frames(amounts, in: size)
        ZStack(alignment: .topLeading) {
            ForEach(blocks.blocks) { block in
                let isOpen = opened == block.id, closed = frames[block.id] ?? .zero
                GoalBlockView(block: block, frame: isOpen ? Self.openFrame(over: closed, in: size) : closed, openness: isOpen ? 1 : 0, level: block.level,
                              isTarget: drag?.to == block.id, fullWidth: size.width, isBehind: opened != nil && !isOpen, moves: moves(from: block), actions: actions) { toggle(block) }
                    .opacity(opened != nil && !isOpen ? 0.28 : drag?.from.id == block.id ? 0.7 : 1)
                    .zIndex(front == block.id ? 1 : 0)
                    .transition(.opacity)
            }
            chipView.zIndex(2)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(.rect)
        .gesture(pan(frames))
        .animation(motion(Motion.gentle), value: frames)
        .animation(motion(Motion.gentle), value: opened)
        .animation(motion(Motion.gentle), value: blocks.blocks)
        .animation(motion(Motion.quick), value: drag?.to)
        .onChange(of: arrangement, initial: true) { self.arrangement = arrangement }
        .onChange(of: blocks.blocks.map(\.id)) { if let id = opened, !blocks.blocks.contains(where: { $0.id == id }) { opened = nil } }
        .sensoryFeedback(.selection, trigger: drag?.to) { _, new in new != nil }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: opens)
        .accessibilityAction(.escape) { opened = nil }
    }

    /// Full width, and always wholly inside the field.
    static func openFrame(over frame: CGRect, in size: CGSize) -> CGRect {
        let height = min(max(GoalBlockView.openHeight, frame.width > size.width - 1 ? frame.height : 0), size.height)
        return CGRect(x: 0, y: min(max(frame.midY - height / 2, 0), size.height - height), width: size.width, height: height)
    }

    private func toggle(_ block: GoalBlocks.Block) {
        // With one open, a tap anywhere else puts it away.
        guard opened == nil, !block.isOpenMoney else { opened = nil; return }
        front = block.id
        opened = block.id
        opens += 1
    }

    // MARK: Moving money

    private func pan(_ frames: [String: CGRect]) -> SidewaysPan {
        func block(at point: CGPoint) -> GoalBlocks.Block? { blocks.blocks.first { frames[$0.id]?.contains(point) == true } }
        return SidewaysPan(isEnabled: opened == nil && blocks.blocks.count > 1, anyDirection: dragsAnyDirection) { start in
            guard let from = block(at: start), blocks.movable(from: from) > 0 else { return }
            let amount = blocks.movable(from: from)
            chip = ((amount * blocks.paychecks).currencyWhole, start)
            withAnimation(motion(Motion.quick)) { drag = Drag(from: from, start: start, point: start, amount: amount) }
        } onChange: { moved in
            guard var next = drag else { return }
            next.point = CGPoint(x: next.start.x + moved.width, y: next.start.y + moved.height)
            let over = block(at: next.point)?.id
            next.to = over == next.from.id ? nil : over
            drag = next
            chip.point = next.point
        } onEnd: { moved in
            guard let ended = drag else { return }
            let to = moved == nil ? nil : ended.to
            withAnimation(motion(Motion.standard)) {
                drag = nil
                // It lands in the block, or goes back to where it came from.
                if let frame = frames[to ?? ended.from.id] { chip.point = CGPoint(x: frame.midX, y: frame.midY + 50) }
            }
            if let to { actions.move(ended.from.id, to, ended.amount) }
        }
    }

    private var chipView: some View {
        Text(chip.text)
            .font(.fixedFigtree(16, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Color.canvas)
            .padding(.horizontal, 13)
            .frame(height: 38)
            .background(Color.ink, in: .rect(cornerRadius: 10))
            .scaleEffect(drag == nil && !reduceMotion ? 0.6 : 1)
            .opacity(drag == nil ? 0 : 1)
            // Above the finger, where it can be seen.
            .position(x: min(max(chip.point.x, 34), size.width - 34), y: chip.point.y - 50)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// What dragging does, for anyone who can't drag.
    private func moves(from block: GoalBlocks.Block) -> [BlockMove] {
        let amount = blocks.movable(from: block)
        guard amount > 0 else { return [] }
        return blocks.blocks.filter { $0.id != block.id }.map { other in
            BlockMove(id: other.id, title: "Move \((amount * blocks.paychecks).currencyWhole) a month to \(other.name)") { actions.move(block.id, other.id, amount) }
        }
    }
}

private struct BlockMove: Identifiable {
    var id: String
    var title: String
    var action: () -> Void
}

/// A closed block reads as one button. Its open form is left alone, so its own buttons can be reached.
private struct ClosedBlockAccess: ViewModifier {
    var label: String
    var isButton: Bool
    var moves: [BlockMove]
    var onTap: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isButton ? .isButton : [])
            .accessibilityAction { onTap() }
            .accessibilityActions { ForEach(moves) { Button($0.title, action: $0.action) } }
    }
}

/// One block, drawn at every size on its way from small to open so its words never jump.
private struct GoalBlockView: View, Animatable {
    static let openHeight = 300.0

    var block: GoalBlocks.Block
    var frame: CGRect
    /// 0 small, 1 open.
    var openness: Double
    var level: Double
    var isTarget: Bool
    /// How wide it is once open.
    var fullWidth: Double
    /// Another block is open over it.
    var isBehind: Bool
    var moves: [BlockMove]
    var actions: GoalBlocksField.Actions
    var onTap: () -> Void

    var animatableData: AnimatablePair<CGRect.AnimatableData, AnimatablePair<Double, Double>> {
        get { AnimatablePair(frame.animatableData, AnimatablePair(openness, level)) }
        set {
            frame.animatableData = newValue.first
            openness = newValue.second.first
            level = newValue.second.second
        }
    }

    private var ink: Color { block.isOpenMoney ? .ink : .onStream }

    var body: some View {
        // Two points between neighbors.
        let width = max(frame.width - 2, 1), height = max(frame.height - 2, 1)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(block.color)
            if openness < 0.5 { small(width: width, height: height).opacity(1 - StreamMath.smooth(openness * 2)).modifier(ClosedBlockAccess(label: label, isButton: !block.isOpenMoney, moves: moves, onTap: onTap)).accessibilityHidden(isBehind) }
            if openness > 0.35 { open.opacity(StreamMath.smooth((openness - 0.4) / 0.6)).accessibilityElement(children: .contain).accessibilityLabel(block.name) }
            if !block.isOpenMoney { bar.padding(.horizontal, 9 + 7 * openness).padding(.bottom, 9 + 5 * openness).frame(maxHeight: .infinity, alignment: .bottom).opacity(StreamMath.smooth((height - 55) / 3)) }
        }
        .foregroundStyle(ink)
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.ink, lineWidth: 3).opacity(isTarget ? 1 : 0) }
        .contentShape(.rect)
        .onTapGesture(perform: onTap)
        .offset(x: frame.minX, y: frame.minY)
    }

    private var label: String {
        if block.isOpenMoney { return "Not assigned to a goal, \(block.month.currencyWhole) a month" }
        let end = block.isComplete || block.month <= 0 ? block.finish : "\(block.finish)\(block.isLate ? ", late" : "")"
        return "\(block.name), \(block.remaining.currencyWhole) to go, \(block.month.currencyWhole) a month, \(end)"
    }

    private var bar: some View {
        Capsule().fill(ink.opacity(0.28)).frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(ink).frame(width: $0.size.width * level) }
            }
            .clipShape(.capsule)
            .accessibilityHidden(true)
    }

    private func small(width: Double, height: Double) -> some View {
        // Done or paused, said where the amount would be.
        let isIdle = !block.isOpenMoney && (block.isComplete || block.month <= 0)
        let wanted = min(max(min(width / 7.2, height / 4.2), 12.5), 18)
        let text = max(min(wanted, (width - 18) / max(block.widestWord, 0.1)), 10)
        // A word is never broken across lines: one too long for the block is cut short instead.
        let hasTwoLines = height > text * 3.7 + 22 && block.widestWord * text <= width - 18
        // A little early, so a name that only just fits counts as two lines.
        let wraps = hasTwoLines && block.nameWidth * text * 1.05 > width - 18
        // Where the amount ends, and then a line for the date and the bar under it.
        let needed = 9 + text * 1.22 * (wraps ? 3 : 2) + 36
        return VStack(alignment: .leading, spacing: 0) {
            Text(block.name).font(.fixedFigtree(text, weight: .bold)).lineLimit(hasTwoLines ? 2 : 1)
            Text(isIdle ? block.finish : block.month.currencyWhole).font(.fixedFigtree(text, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !block.isOpenMoney, !isIdle {
                // Fades in once there's room for it, instead of popping.
                Text(block.isLate ? width > 104 ? "\(block.shortFinish), late" : "Late" : block.shortFinish)
                    .font(.fixedFigtree(13, weight: .semibold))
                    .lineLimit(1)
                    .opacity(StreamMath.smooth((height - needed) / 3))
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 9)
        .padding(.top, 9)
        .padding(.bottom, block.isOpenMoney || height < 58 ? 4 : 18)
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private var open: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(block.name).font(.fixedFigtree(18, weight: .bold))
                Spacer(minLength: 12)
                Text(block.finish + (block.isLate ? ", late" : "")).font(.fixedFigtree(16, weight: .bold)).layoutPriority(1)
            }
            .lineLimit(1)
            .frame(height: 46)
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                let amount = block.isComplete ? block.saved : block.remaining
                Text(amount.currencyWhole)
                    .font(.fixedFigtree(50, weight: .bold))
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText(value: amount))
                Text(block.isComplete ? "saved" : "to go").font(.fixedFigtree(17, weight: .semibold))
            }
            .lineLimit(1)
            .padding(.bottom, 10)
            if !block.isComplete {
                row("Each month") {
                    button("minus", label: "Less each month") { actions.change(block.id, -1) }.disabled(block.perPaycheck <= 0).opacity(block.perPaycheck <= 0 ? 0.5 : 1)
                    Text(block.month.currencyWhole).contentTransition(.numericText(value: block.month)).frame(minWidth: 58).padding(.horizontal, 2)
                    button("plus", label: "More each month") { actions.change(block.id, 1) }
                }
                row("Add now") {
                    ForEach([50.0, 100, 250], id: \.self) { amount in
                        Button { actions.add(block.id, amount) } label: { Text("+\(amount.currencyWhole)").padding(.horizontal, 14).frame(minWidth: 44, minHeight: 44).background(ink.opacity(0.18), in: .rect(cornerRadius: 12)) }
                            .accessibilityLabel("Add \(amount.currencyWhole) now")
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text("\(block.saved.currencyWhole) of \(block.target.currencyWhole)").contentTransition(.numericText(value: block.saved))
                Spacer()
                Button { actions.details(block.id) } label: {
                    HStack(spacing: 5) { Text("Details"); Image(systemName: "chevron.right").font(.fixedFigtree(12, weight: .bold)) }
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect)
                }
            }
            .padding(.bottom, 18)
        }
        .font(.fixedFigtree(16, weight: .semibold))
        .monospacedDigit()
        .buttonStyle(.pressable)
        .padding(.horizontal, 16)
        // Already as wide as it will be once open, so nothing wraps on the way. The block uncovers it.
        .frame(width: max(fullWidth - 2, 1), height: max(frame.height, Self.openHeight) - 2, alignment: .topLeading)
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).fixedSize()
            Spacer(minLength: 0)
            content()
        }
        .frame(height: 50)
    }

    private func button(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.fixedFigtree(16, weight: .bold)).frame(width: 44, height: 44).background(ink.opacity(0.18), in: .rect(cornerRadius: 12))
        }
        .accessibilityLabel(label)
    }
}
