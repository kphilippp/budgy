import SwiftUI
import SwiftData

/// Goals: every goal as a block, as big as what it gets each month.
struct GoalsView: View {
    @State private var showNewGoal = false

    var body: some View {
        NavigationStack {
            EngineReader { engine in
                GoalsPage(data: GoalsData(engine: engine), addGoal: { showNewGoal = true })
            }
            .budgyCanvas()
            .navigationTitle("Goals")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Goal", systemImage: "plus") { showNewGoal = true }
                }
            }
            .budgyToolbar()
            .sheet(isPresented: $showNewGoal) { GoalEditor(goal: nil) }
        }
    }
}

/// Everything Goals shows, worked out once when the data changes, so dragging never waits on math.
private struct GoalsData {
    var goals: [Goal]
    var blocks: GoalBlocks
    var fund: EmergencyFundStatus
    var cards: [Account]

    init(engine: FinanceEngine) {
        goals = engine.goals.filter { !$0.isArchived }
        blocks = GoalBlocks(engine: engine, goals: goals, plan: engine.streamPlan())
        fund = engine.emergencyFund
        cards = engine.includedAccounts.filter { $0.kind == .creditCard }
    }
}

private struct GoalsPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("streamColumns") private var columns = false
    var data: GoalsData
    var addGoal: () -> Void

    /// The block that's open.
    @State private var opened: String?
    /// The goal whose own page is showing.
    @State private var detail: Goal?
    @State private var notice: Notice?
    @State private var housekeeping: Task<Void, Never>?
    @State private var moves = 0
    @State private var undone = 0

    /// What just happened, and how each goal was before it.
    private struct Notice {
        var id = UUID()
        var text: String
        var before: [(goal: Goal, perPaycheck: Double, saved: Double)]
        /// Money added so far, when it's the same goal again.
        var added: Double?
    }

    private static let rowHeight = 50.0
    /// Words on the blocks are a fixed size, so very large text gets a list instead.
    private var showsBlocks: Bool { !data.goals.isEmpty && !typeSize.isAccessibilitySize }
    private var hasCards: Bool { !data.cards.isEmpty }

    var body: some View {
        StreamPage {
            StreamHeader(title: "Saved", amount: data.goals.reduce(0) { $0 + $1.savedAmount }) {
                if !data.goals.isEmpty {
                    Text("\(data.blocks.monthly.currencyWhole) a month").contentTransition(.numericText(value: data.blocks.monthly))
                    if data.blocks.unassigned > 0 { Text("\(data.blocks.unassigned.currencyWhole) not assigned").contentTransition(.numericText(value: data.blocks.unassigned)) }
                }
            }
            .animation(Motion.animation(Motion.gentle, reduceMotion: reduceMotion), value: data.blocks.blocks)
        } stage: {
            if showsBlocks { field }
        } listHeader: {
            if data.goals.isEmpty { StreamListHeader(title: "No goals yet", showsColumns: false) }
        } content: {
            if !showsBlocks {
                VStack(alignment: .leading, spacing: 6) {
                    if data.goals.isEmpty {
                        ListNote("Save up for a trip, a laptop, or anything else. Budgy sets part of each paycheck aside and shows when you'll get there.")
                    }
                    StreamList(rows: data.goals.compactMap(row), columns: columns)
                    AddRowButton("Add a goal", action: addGoal)
                }
                .padding(.horizontal, 8)
            }
            VStack(spacing: 0) {
                PlainLinkRow(title: "Emergency fund", value: "\(data.fund.monthsCovered.formatted(.number.precision(.fractionLength(1)))) months", height: Self.rowHeight) { EmergencyFundView(fund: data.fund) }
                if hasCards {
                    PlainLinkRow(title: "Card debt", value: data.cards.reduce(0) { $0 + max($1.balance, 0) }.currencyWhole, height: Self.rowHeight) { DebtPayoffView(cards: data.cards) }
                }
            }
            .padding(.horizontal, 8)
        }
        .overlay(alignment: .bottom) { noticeBar }
        .navigationDestination(item: $detail) { GoalDetailView(goal: $0) }
        .sensoryFeedback(.success, trigger: moves)
        .sensoryFeedback(.impact(weight: .light), trigger: undone)
    }

    // MARK: Blocks

    private var field: some View {
        let count = data.blocks.blocks.count
        // Fills the screen down to the rows below it, so the whole page shows at once.
        let below = 10 + 4 + 32 + Self.rowHeight * (hasCards ? 2 : 1)
        return GeometryReader { proxy in
            let least = BlockArrangement.height(count: count, width: proxy.size.width)
            GoalBlocksField(blocks: data.blocks, size: proxy.size, dragsAnyDirection: proxy.size.height > least + 0.5, opened: $opened,
                            actions: .init(move: move, change: change, add: add, details: { id in detail = goal(id) }))
        }
        .padding(.horizontal, 24)
        .containerRelativeFrame(.vertical) { height, _ in max(height - below, BlockArrangement.height(count: count, width: 354)) }
    }

    private func goal(_ id: String) -> Goal? { data.goals.first { $0.id.uuidString == id } }

    // MARK: Changes

    private func move(from: String, to: String, perPaycheck amount: Double) {
        let changes = [(goal(from), -amount), (goal(to), amount)].compactMap { goal, change in goal.map { (goal: $0, change: change) } }
        guard amount > 0, !changes.isEmpty else { return }
        func name(_ id: String) -> String { goal(id)?.name ?? "not assigned" }
        let text = goal(to) == nil ? "\(name(from)) gets \((amount * data.blocks.paychecks).currencyWhole) less a month"
            : goal(from) == nil ? "\(name(to)) gets \((amount * data.blocks.paychecks).currencyWhole) more a month"
            : "\((amount * data.blocks.paychecks).currencyWhole) a month moved to \(name(to))"
        notice = Notice(text: text, before: changes.map { ($0.goal, $0.goal.contributionPerPaycheck, $0.goal.savedAmount) })
        for (goal, change) in changes { goal.contributionPerPaycheck = max(goal.contributionPerPaycheck + change, 0) }
        moves += 1
        save()
    }

    private func change(_ id: String, steps: Double) {
        guard let goal = goal(id) else { return }
        // Undo would put back an older amount than the one just chosen.
        notice = nil
        goal.contributionPerPaycheck = max(goal.contributionPerPaycheck + steps * GoalBlocks.step, 0)
        save()
    }

    private func add(_ id: String, amount: Double) {
        guard let goal = goal(id), goal.remaining > 0 else { return }
        let amount = min(amount, goal.remaining)
        if var last = notice, let added = last.added, last.before.first?.goal.id == goal.id {
            last.added = added + amount
            last.text = "Added \((added + amount).currencyWhole) to \(goal.name)"
            notice = last
        } else {
            notice = Notice(text: "Added \(amount.currencyWhole) to \(goal.name)", before: [(goal, goal.contributionPerPaycheck, goal.savedAmount)], added: amount)
        }
        goal.savedAmount += amount
        moves += 1
        save()
    }

    private func undo() {
        guard let last = notice else { return }
        notice = nil
        for (goal, perPaycheck, saved) in last.before where goal.modelContext != nil {
            goal.contributionPerPaycheck = perPaycheck
            goal.savedAmount = saved
        }
        undone += 1
        save()
    }

    /// Saves now, and lets everything that depends on it catch up once the taps stop, so the blocks never hitch.
    private func save() {
        try? context.save()
        housekeeping?.cancel()
        housekeeping = Task {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { SyncService.performHousekeeping(context: context) }
        }
    }

    private var noticeBar: some View {
        ZStack {
            if let notice {
                NoticeBar(text: notice.text, undo: undo) { if self.notice?.id == notice.id { self.notice = nil } }
                    .id(notice.id)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .offset(y: 24).combined(with: .opacity))
            }
        }
        .animation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), value: notice?.id)
    }

    // MARK: List

    private func row(_ goal: Goal) -> StreamRow? {
        guard let block = data.blocks.blocks.first(where: { $0.goalID == goal.id }) else { return nil }
        return StreamRow(
            id: block.id, name: block.name, detail: block.isComplete ? "All saved" : "\(block.month.currencyWhole) a month",
            value: block.saved, valueText: block.finish,
            note: "\(block.saved.currencyWhole) of \(block.target.currencyWhole)" + (block.isLate ? ", late" : ""),
            fraction: block.level, color: block.color, destination: .goal(goal)
        )
    }
}

/// A plain line that opens another screen.
private struct PlainLinkRow<Destination: View>: View {
    var title: String
    var value: String
    var height: Double
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                Text(value).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.inkTertiary)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: height)
            .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

private struct EmergencyFundView: View {
    var fund: EmergencyFundStatus

    var body: some View {
        ScrollView {
            EmergencyFundSection(fund: fund).padding(.horizontal, 16).padding(.bottom, 32)
        }
        .budgyCanvas()
        .navigationTitle("Emergency fund")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Emergency savings in months of spending covered, with marks at 3 and 6 months.
private struct EmergencyFundSection: View {
    var fund: EmergencyFundStatus

    private var months: Double { fund.monthsCovered }

    private var status: String {
        if fund.monthlySpending <= 0 { return "Budgy needs some spending history or bills to size this." }
        if !fund.hasStarterCushion { return "Start with \(fund.starterTarget.currencyWhole) so a surprise bill doesn't go on a card." }
        if months < EmergencyFundStatus.solidMonths { return "\((fund.solidTarget - fund.amount).currencyWhole) more reaches 3 months." }
        if months < EmergencyFundStatus.fullMonths { return "Solid. \((fund.fullTarget - fund.amount).currencyWhole) more reaches 6 months, worth aiming for if your pay varies." }
        return "Fully funded. Extra savings can go toward investing."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved").font(.subheadline.weight(.medium)).foregroundStyle(.inkSecondary)
            MoneyText(fund.amount, size: 38)
            VStack(alignment: .leading, spacing: 8) {
                Capsule()
                    .fill(Color.hairline)
                    .frame(height: 8)
                    .overlay {
                        GeometryReader { proxy in
                            Capsule().fill(Color.streamSaving).frame(width: proxy.size.width * min(months / EmergencyFundStatus.fullMonths, 1))
                            Rectangle().fill(Color.canvas).frame(width: 2).offset(x: proxy.size.width / 2 - 1)
                        }
                    }
                    .clipShape(.capsule)
                    .accessibilityHidden(true)
                HStack {
                    Text("\(months.formatted(.number.precision(.fractionLength(1)))) months")
                    Spacer()
                    Text("3")
                    Spacer()
                    Text("6 months")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.inkSecondary)
                Text(status).font(.subheadline)
                if fund.monthlySpending > 0 {
                    Text(fund.spendingIsEstimated
                         ? "Based on \(fund.monthlySpending.currencyWhole) a month from your bills and budgets. Savings set aside for other goals don't count."
                         : "Based on \(fund.monthlySpending.currencyWhole) a month, your average over the last 90 days. Savings set aside for other goals don't count.")
                        .font(.footnote)
                        .foregroundStyle(.inkSecondary)
                }
            }
            .padding(.top, 6)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// On-track status for a goal with a deadline.
struct GoalStatus {
    enum Kind { case complete, onTrack, behind, noDeadline, noPlan }

    var state: Kind
    var requiredPerPaycheck: Double?
    var projectedDate: Date?

    init(goal: Goal, engine: FinanceEngine) {
        requiredPerPaycheck = engine.requiredPerPaycheck(for: goal)
        projectedDate = engine.projectedCompletion(for: goal, perPaycheck: goal.contributionPerPaycheck)
        if goal.isComplete {
            state = .complete
        } else if goal.contributionPerPaycheck <= 0 {
            state = .noPlan
        } else if let required = requiredPerPaycheck {
            state = goal.contributionPerPaycheck + 0.5 >= required ? .onTrack : .behind
        } else {
            state = .noDeadline
        }
    }

    var label: String {
        switch state {
        case .complete: "Complete"
        case .onTrack: "On track"
        case .behind: "Behind"
        case .noDeadline: projectedDate.map { "Done \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? "In progress"
        case .noPlan: "No plan yet"
        }
    }

    var color: Color {
        switch state {
        case .complete, .onTrack: .positive
        case .behind: .caution
        case .noDeadline: .secondary
        case .noPlan: .secondary
        }
    }
}

struct GoalDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var goal: Goal
    @State private var whatIf: Double = 0
    @State private var showEdit = false
    @State private var adjustment: Adjustment?

    enum Adjustment: Identifiable {
        case add, withdraw
        var id: Self { self }
    }

    var body: some View {
        EngineReader { engine in
            let status = GoalStatus(goal: goal, engine: engine)
            let color = BudgyColor.named(goal.colorName)
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 16) {
                        ZStack {
                            ProgressRing(progress: goal.progress, color: color, lineWidth: 7, seed: goal.systemImage.stableHash)
                            VStack(spacing: 2) {
                                Text("\(Int(goal.progress * 100))%")
                                    .heroNumber(size: 46)
                                    .contentTransition(.numericText(value: goal.progress))
                                Text(goal.remaining.currencyWhole + " to go")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 210, height: 210)

                        Text("\(goal.savedAmount.currency) of \(goal.targetAmount.currency)")
                            .font(.display(.headline).monospacedDigit())

                        HStack {
                            Button("Add Money", systemImage: "plus") { adjustment = .add }
                                .buttonStyle(.glassProminent)
                                .tint(.streamSpending)
                                .foregroundStyle(.onStream)
                            Button("Withdraw", systemImage: "minus") { adjustment = .withdraw }
                                .buttonStyle(.glass)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)

                    VStack(alignment: .leading, spacing: 10) {
                        row("Per paycheck", goal.contributionPerPaycheck.currency)
                        if let deadline = goal.deadline {
                            row("Deadline", deadline.formatted(.dateTime.month(.wide).day().year()))
                        }
                        if let required = status.requiredPerPaycheck {
                            row("Needed per paycheck", required.currency)
                        }
                        if let projected = status.projectedDate {
                            row("Projected finish", projected.formatted(.dateTime.month(.wide).year()))
                        }
                        HStack {
                            Text("Status").foregroundStyle(.secondary)
                            Spacer()
                            Text(status.label).fontWeight(.semibold).foregroundStyle(status.color)
                        }
                    }
                    .font(.subheadline)
                    .card()

                    // What-if planner.
                    VStack(alignment: .leading, spacing: 12) {
                        Text("What if…").font(.display(.title3))
                        Text("I put \(whatIf.currencyWhole) toward this each paycheck")
                            .font(.subheadline)
                        Slider(value: $whatIf, in: 0...max(500, goal.contributionPerPaycheck * 2), step: 5)
                            .tint(color)
                        if let finish = engine.projectedCompletion(for: goal, perPaycheck: whatIf) {
                            let current = status.projectedDate
                            Text("You'd finish \(Text(finish.formatted(.dateTime.month(.wide).year())).bold())\(comparison(finish, current))")
                                .font(.subheadline)
                        } else {
                            Text("Move the slider to see when you'd finish.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if abs(whatIf - goal.contributionPerPaycheck) >= 1 {
                            Button("Use \(whatIf.currencyWhole) per paycheck") {
                                withAnimation(Motion.standard) { goal.contributionPerPaycheck = whatIf }
                                try? context.save()
                                SyncService.performHousekeeping(context: context)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    .card()
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .budgyCanvas()
        }
        .navigationTitle(goal.name)
        .toolbar { Button("Edit") { showEdit = true } }
        // Money added to a goal is a moment worth feeling; withdrawals stay quiet.
        .sensoryFeedback(trigger: goal.savedAmount) { old, new in new > old ? .success : nil }
        .animation(Motion.gentle, value: goal.savedAmount)
        .sheet(isPresented: $showEdit) { GoalEditor(goal: goal) }
        .sheet(item: $adjustment) { kind in
            GoalAdjustSheet(goal: goal, isWithdrawal: kind == .withdraw)
        }
        .onAppear { whatIf = goal.contributionPerPaycheck }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }

    private func comparison(_ finish: Date, _ current: Date?) -> String {
        guard let current else { return "." }
        let months = Calendar.current.dateComponents([.month], from: current, to: finish).month ?? 0
        if months < 0 { return ", \(-months) month\(months == -1 ? "" : "s") sooner." }
        if months > 0 { return ", \(months) month\(months == 1 ? "" : "s") later." }
        return "."
    }
}

private struct GoalAdjustSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var goal: Goal
    var isWithdrawal: Bool
    @State private var amount: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Amount", value: $amount, format: .currency(code: "USD"))
                            .keyboardType(.decimalPad)
                            .font(.display(.largeTitle))
                    } footer: {
                        Text(isWithdrawal
                             ? "Un-earmarks money from this goal. Nothing moves in your bank."
                             : "Earmarks money already in your savings for this goal. Nothing moves in your bank.")
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle(isWithdrawal ? "Withdraw" : "Add to \(goal.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        goal.savedAmount = max(goal.savedAmount + (isWithdrawal ? -amount : amount), 0)
                        try? context.save()
                        dismiss()
                    }
                    .disabled(amount <= 0)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct GoalEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var goals: [Goal]

    let goal: Goal?

    @State private var name: String
    @State private var target: Double
    @State private var saved: Double
    @State private var perPaycheck: Double
    @State private var hasDeadline: Bool
    @State private var deadline: Date
    @State private var systemImage: String
    @State private var colorName: String

    private static let icons = ["airplane", "cross.case.fill", "laptopcomputer", "car.fill", "house.fill", "gift.fill", "graduationcap.fill",
                                "heart.fill", "camera.fill", "gamecontroller.fill", "ring", "pawprint.fill", "beach.umbrella.fill", "star.fill",
                                "iphone", "bicycle", "music.note", "sparkles"]

    init(goal: Goal?) {
        self.goal = goal
        self.name = goal?.name ?? ""
        self.target = goal?.targetAmount ?? 1_000
        self.saved = goal?.savedAmount ?? 0
        self.perPaycheck = goal?.contributionPerPaycheck ?? 50
        self.hasDeadline = goal?.deadline != nil
        self.deadline = goal?.deadline ?? Calendar.current.date(byAdding: .month, value: 6, to: .now) ?? .now
        self.systemImage = goal?.systemImage ?? "star.fill"
        self.colorName = goal?.colorName ?? "purple"
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        HStack {
                            IconBadge(systemImage: systemImage, color: BudgyColor.named(colorName), size: 44)
                            TextField("Goal name", text: $name).font(.title3)
                        }
                    }
                    Section {
                        currencyField("Target", $target)
                        currencyField("Already saved", $saved)
                        currencyField("Per paycheck", $perPaycheck)
                    }
                    Section {
                        Toggle("Deadline", isOn: $hasDeadline.animation())
                        if hasDeadline {
                            DatePicker("Finish by", selection: $deadline, in: Date.now..., displayedComponents: .date)
                        }
                    }
                    Section("Icon") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                            ForEach(Self.icons, id: \.self) { icon in
                                Button { systemImage = icon } label: {
                                    IconBadge(systemImage: icon, color: icon == systemImage ? BudgyColor.named(colorName) : .stone.opacity(0.5), size: 38)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(icon)
                            }
                        }
                    }
                    Section("Color") { ColorPickerRow(selection: $colorName) }
                    if let goal {
                        Section {
                            Button(goal.isArchived ? "Unarchive" : "Archive Goal") {
                                goal.isArchived.toggle()
                                try? context.save()
                                dismiss()
                            }
                            Button("Delete Goal", role: .destructive) {
                                context.delete(goal)
                                try? context.save()
                                dismiss()
                            }
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle(goal == nil ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save).disabled(name.isEmpty || target <= 0)
                }
            }
        }
    }

    private func currencyField(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .currency(code: "USD"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }

    private func save() {
        let target = goal ?? {
            let new = Goal(name: name, systemImage: systemImage, colorName: colorName, targetAmount: self.target)
            new.sortOrder = goals.count
            context.insert(new)
            return new
        }()
        target.name = name
        target.targetAmount = self.target
        target.savedAmount = saved
        target.contributionPerPaycheck = perPaycheck
        target.deadline = hasDeadline ? deadline : nil
        target.systemImage = systemImage
        target.colorName = colorName
        try? context.save()
        SyncService.performHousekeeping(context: context)
        dismiss()
    }
}
