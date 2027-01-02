import SwiftUI
import UIKit

/// Every goal as a block. The bigger the block, the more it gets each month.
struct GoalBlocks {
    struct Block: Identifiable, Equatable {
        var id: String
        /// Nil for saving no goal has claimed.
        var goalID: UUID?
        var name: String
        var color: Color
        var perPaycheck: Double
        var month: Double
        var saved = 0.0
        var target = 0.0
        /// "Jun 2027", "Paused" or "Done".
        var finish = ""
        /// The same, short enough for a small block.
        var shortFinish = ""
        var isLate = false
        /// The widest word of the name for each point of text size, so a name is never cut mid-word.
        var widestWord = 0.0
        /// The whole name, measured the same way.
        var nameWidth = 0.0

        var isOpenMoney: Bool { goalID == nil }
        var remaining: Double { max(target - saved, 0) }
        var isComplete: Bool { target > 0 && saved >= target }
        var level: Double { target > 0 ? min(max(saved / target, 0), 1) : 0 }
    }

    static let openID = "saving-open"
    /// What a drag from one block to another moves, each month.
    static let dragMonthly = 50.0
    /// What the plus and minus buttons change, per paycheck.
    static let step = 5.0

    /// Biggest first.
    var blocks: [Block]
    var paychecks: Double

    init(engine: FinanceEngine, goals: [Goal], plan: StreamPlan) {
        let paychecks = Double(max(engine.paychecksPerMonth, 1))
        self.paychecks = paychecks
        var blocks = goals.map { goal in
            // A finished goal takes no more money, whatever it's still set to.
            let perPaycheck = goal.isComplete ? 0 : max(goal.contributionPerPaycheck, 0)
            let status = GoalStatus(goal: goal, engine: engine), date = status.projectedDate
            let word = goal.isComplete ? "Done" : perPaycheck <= 0 ? "Paused" : date == nil ? "50+ years" : nil
            return Block(
                id: goal.id.uuidString, goalID: goal.id, name: goal.name, color: .stream(named: goal.colorName),
                perPaycheck: perPaycheck, month: perPaycheck * paychecks, saved: goal.savedAmount, target: goal.targetAmount,
                finish: word ?? date?.formatted(.dateTime.month(.abbreviated).year()) ?? "",
                shortFinish: word ?? date.map { "\($0.formatted(.dateTime.month(.abbreviated))) ’\($0.formatted(.dateTime.year(.twoDigits)))" } ?? "",
                isLate: status.state == .behind, widestWord: Self.widestWord(in: goal.name), nameWidth: Self.width(of: goal.name)
            )
        }
        .enumerated().sorted { ($0.element.month, $1.offset) > ($1.element.month, $0.offset) }.map(\.element)
        if let open = plan.saving.first(where: { $0.id == Self.openID }) {
            blocks.append(Block(id: Self.openID, name: "Not assigned", color: .streamFree, perPaycheck: open.planned / paychecks, month: open.planned,
                                widestWord: Self.widestWord(in: "Not assigned"), nameWidth: Self.width(of: "Not assigned")))
        }
        self.blocks = blocks
    }

    /// What goals get each month. Money no goal has claimed is counted apart.
    var monthly: Double { blocks.reduce(0) { $0 + ($1.isOpenMoney ? 0 : $1.month) } }
    var unassigned: Double { blocks.first(where: \.isOpenMoney)?.month ?? 0 }

    /// What a drag out of this block would move, per paycheck: the usual amount, or all it has left.
    func movable(from block: Block) -> Double { min(Self.dragMonthly / paychecks, block.perPaycheck) }

    private static func widestWord(in name: String) -> Double { name.split(separator: " ").map { width(of: String($0)) }.max() ?? 0 }

    /// For each point of text size.
    private static func width(of text: String) -> Double {
        let font = UIFont(name: "Figtree-Bold", size: 100) ?? .systemFont(ofSize: 100, weight: .bold)
        return Double(NSAttributedString(string: text, attributes: [.font: font]).size().width) / 100
    }
}

/// Which blocks share a row or a column. It's kept while amounts change, so moving money slides the
/// edges instead of shuffling every block.
struct BlockArrangement: Equatable {
    struct Group: Equatable {
        /// Side by side across the top of what's left, or stacked down its left side.
        var isRow: Bool
        var ids: [String]
    }

    private(set) var groups: [Group] = []
    /// The least room any block gets. It goes up when one goal takes nearly everything, so the rest aren't squeezed into a strip.
    private(set) var floor = smallest
    var ids: [String] { groups.flatMap(\.ids) }

    /// Every block is at least about this big, so it can be read and touched however little it gets.
    static let smallest = 3_300.0
    /// A block smaller than this either way can't be read or touched well. Names need the width most.
    static let least = CGSize(width: 64, height: 44)

    /// Tall enough for the smallest blocks to take up no more than half of it.
    static func height(count: Int, width: Double) -> Double { max(Double(count) * smallest * 2 / max(width, 1), 320) }

    private static func areas(_ amounts: [(id: String, amount: Double)], in size: CGSize, least: Double) -> [String: Double] {
        let all = size.width * size.height, total = amounts.reduce(0) { $0 + max($1.amount, 0) }, count = Double(max(amounts.count, 1))
        let floor = total > 0 ? min(least, all / count) : all / count
        let shared = all - floor * count
        var result: [String: Double] = [:]
        for (id, amount) in amounts { result[id] = floor + (total > 0 ? shared * max(amount, 0) / total : 0) }
        return result
    }

    /// Packs the blocks as close to square as they'll go, biggest first.
    init(_ amounts: [(id: String, amount: Double)], in size: CGSize) {
        var best: (arrangement: BlockArrangement, comfort: Double)?
        for floor in Self.floors {
            for lean in [1, 0.7, 1.4] {
                let next = BlockArrangement(amounts, in: size, floor: floor, lean: lean), comfort = next.comfort(amounts, in: size)
                if best.map({ comfort > $0.comfort }) ?? true { best = (next, comfort) }
                if comfort >= 1 { self = next; return }
            }
        }
        self = best?.arrangement ?? BlockArrangement(amounts, in: size, floor: Self.smallest, lean: 1)
    }

    private static let floors = [1, 1.25, 1.6, 2, 2.5, 3].map { $0 * smallest }

    /// How close the tightest block is to being big enough. 1 or more is fine.
    func comfort(_ amounts: [(id: String, amount: Double)], in size: CGSize) -> Double {
        frames(amounts, in: size).values.map { min($0.width / Self.least.width, $0.height / Self.least.height) }.min() ?? 0
    }

    /// A higher `lean` starts more rows across; a lower one, more columns down.
    private init(_ amounts: [(id: String, amount: Double)], in size: CGSize, floor: Double, lean: Double) {
        self.floor = floor
        guard size.width > 0, size.height > 0 else { return }
        let areas = Self.areas(amounts, in: size, least: floor)
        var left = amounts.enumerated().sorted { ($0.element.amount, $1.offset) > ($1.element.amount, $0.offset) }.map(\.element.id)[...], width = size.width, height = size.height
        while !left.isEmpty {
            let isRow = width <= height * lean, side = max(isRow ? width : height, 0.001)
            var ids: [String] = [], sizes: [Double] = [], best = Double.infinity
            while let next = left.first, let area = areas[next] {
                let sum = sizes.reduce(area, +)
                // How long and thin the worst of them would be. 1 is a square.
                let thickness = sum / side
                var worst = 1.0
                for one in sizes + [area] {
                    let shape = one / (thickness * thickness)
                    worst = max(worst, shape, 1 / shape)
                }
                if worst > best { break }
                best = worst
                ids.append(next)
                sizes.append(area)
                left.removeFirst()
            }
            guard !ids.isEmpty else { return }
            let thickness = sizes.reduce(0, +) / side
            groups.append(Group(isRow: isRow, ids: ids))
            if isRow { height -= thickness } else { width -= thickness }
        }
    }

    func frames(_ amounts: [(id: String, amount: Double)], in size: CGSize) -> [String: CGRect] {
        let areas = Self.areas(amounts, in: size, least: floor)
        var space = CGRect(origin: .zero, size: size), result: [String: CGRect] = [:]
        for group in groups {
            let sum = group.ids.reduce(0) { $0 + (areas[$1] ?? 0) }
            guard sum > 0 else { continue }
            let thickness = sum / max(group.isRow ? space.width : space.height, 0.001)
            var along = group.isRow ? space.minX : space.minY
            for id in group.ids {
                let length = (areas[id] ?? 0) / max(thickness, 0.001)
                result[id] = group.isRow ? CGRect(x: along, y: space.minY, width: length, height: thickness)
                    : CGRect(x: space.minX, y: along, width: thickness, height: length)
                along += length
            }
            if group.isRow { space.origin.y += thickness; space.size.height -= thickness } else { space.origin.x += thickness; space.size.width -= thickness }
        }
        return result
    }

    /// The same arrangement with blocks that are gone taken out. It starts over only when a goal
    /// was added or a block got too slim to use.
    func updated(for amounts: [(id: String, amount: Double)], in size: CGSize) -> BlockArrangement {
        let wanted = Set(amounts.map(\.id))
        var next = self
        next.groups = groups.compactMap { group in
            let ids = group.ids.filter(wanted.contains)
            return ids.isEmpty ? nil : Group(isRow: group.isRow, ids: ids)
        }
        let fresh = BlockArrangement(amounts, in: size)
        let missing = wanted.subtracting(next.ids)
        // Money that has just been freed up joins the blocks at the end.
        if missing == [GoalBlocks.openID], !next.groups.isEmpty { next.groups[next.groups.count - 1].ids.append(GoalBlocks.openID) }
        else if !missing.isEmpty { return fresh }
        // Giving the small ones more room only slides edges, so that comes before starting over.
        let enough = min(1, fresh.comfort(amounts, in: size)) - 0.001
        for floor in Self.floors {
            next.floor = floor
            if next.comfort(amounts, in: size) >= enough { return next }
        }
        return fresh
    }
}
