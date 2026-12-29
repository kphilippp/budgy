import SwiftUI
import SwiftData

/// Goals: monthly saving pouring into each goal, and when you'll get there.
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
    var engine: FinanceEngine
    var goals: [Goal]
    var plan: StreamPlan
    var fund: EmergencyFundStatus
    var cards: [Account]

    init(engine: FinanceEngine) {
        self.engine = engine
        goals = engine.goals.filter { !$0.isArchived }
        plan = engine.streamPlan()
        fund = engine.emergencyFund
        cards = engine.includedAccounts.filter { $0.kind == .creditCard }
    }
}

private struct GoalsPage: View {
    @Environment(\.modelContext) private var context
    @AppStorage("streamColumns") private var columns = false
    var data: GoalsData
    var addGoal: () -> Void

    @State private var page = 0
    @State private var shift: GoalStreams.Shift?
    /// The goal opened by tapping its tank.
    @State private var opened: Goal?
    @State private var moves = 0

    private var engine: FinanceEngine { data.engine }

    var body: some View {
        let streams = GoalStreams(goals: data.goals, plan: data.plan, paychecks: engine.paychecksPerMonth, page: page, shift: shift)
        let target = data.goals.reduce(0) { $0 + $1.targetAmount }

        StreamPage(facts: facts(streams)) {
            StreamHeader(title: "Saved toward goals", amount: data.goals.reduce(0) { $0 + $1.savedAmount }) {
                if !data.goals.isEmpty {
                    Text("of \(target.currencyWhole)")
                    Text("\(streams.monthly.currencyWhole) a month")
                }
            }
            if !data.goals.isEmpty {
                StreamField(height: GoalStreams.height, scene: streams.scene) { tap($0) }
                    .overlay { GoalHandles(streams: streams, shift: $shift, commit: commit) }
                    .padding(.top, 10)
            }
        } listHeader: {
            if data.goals.isEmpty {
                StreamListHeader(title: "No goals yet", showsColumns: false)
            } else {
                StreamListHeader(title: "When you'll get there", detail: "", showsColumns: data.goals.count > 2)
            }
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                if data.goals.isEmpty {
                    ListNote("Save up for a trip, a laptop, or anything else. Budgy sets part of each paycheck aside and shows when you'll get there.")
                }
                StreamList(rows: data.goals.map { row($0, streams: streams) }, columns: columns)
                if streams.goals.count > 1, streams.monthly > 0 {
                    ListNote("Drag the round handles to move money between goals.")
                }
                AddRowButton("Add a goal", action: addGoal)
            }
            .padding(.horizontal, 8)

            EmergencyFundSection(fund: data.fund)
            if !data.cards.isEmpty {
                LinkRow(title: "Debt payoff planner", detail: "Compare ways to pay down your cards") { DebtPlannerView(cards: data.cards) }
            }
        }
        .navigationDestination(item: $opened) { GoalDetailView(goal: $0) }
        .sensoryFeedback(.success, trigger: moves)
    }

    private func tap(_ id: Ribbon.ID) {
        if id == GoalStreams.moreID { page += 1 }
        else if let goal = data.goals.first(where: { $0.id.uuidString == id }) { opened = goal }
    }

    /// Saves where the handle was let go. Whatever one goal gains, its neighbor gives up.
    private func commit(_ shift: GoalStreams.Shift) {
        defer { self.shift = nil }
        guard abs(shift.amount) >= 0.01 else { return }
        for (id, change) in [(shift.from, shift.amount), (shift.to, -shift.amount)] {
            guard let goal = data.goals.first(where: { $0.id.uuidString == id }) else { continue }
            goal.contributionPerPaycheck = max(goal.contributionPerPaycheck + change, 0)
        }
        moves += 1
        try? context.save()
        SyncService.performHousekeeping(context: context)
    }

    private func row(_ goal: Goal, streams: GoalStreams) -> StreamRow {
        // While dragging, show the amount it would land on.
        var perPaycheck = goal.isComplete ? 0 : goal.contributionPerPaycheck
        if let shift {
            if shift.from == goal.id.uuidString { perPaycheck += shift.amount }
            if shift.to == goal.id.uuidString { perPaycheck -= shift.amount }
        }
        let finish = engine.projectedCompletion(for: goal, perPaycheck: perPaycheck)
        let required = engine.requiredPerPaycheck(for: goal)
        var detail = "\((perPaycheck * streams.paychecks).currencyWhole) a month"
        if let required, perPaycheck + 0.5 < required { detail = "Needs \((required * streams.paychecks).currencyWhole) a month" }
        return StreamRow(
            id: goal.id.uuidString, name: goal.name,
            detail: goal.isComplete ? "All saved" : detail,
            value: goal.savedAmount,
            valueText: goal.isComplete ? "Done" : perPaycheck <= 0 ? "Paused" : finish?.formatted(.dateTime.month(.abbreviated).year()) ?? "50+ years",
            note: "\(goal.savedAmount.currencyWhole) of \(goal.targetAmount.currencyWhole)" + (goal.deadline.map { " by \($0.formatted(.dateTime.month(.abbreviated).day().year()))" } ?? ""),
            fraction: goal.progress, color: .stream(named: goal.colorName), destination: .goal(goal)
        )
    }

    private func facts(_ streams: GoalStreams) -> [Fact] {
        let toGoals = streams.goals.reduce(0) { $0 + $1.perPaycheck }
        return [
            Fact(title: "Fund lasts", value: "\(data.fund.monthsCovered.formatted(.number.precision(.fractionLength(1)))) months", detail: "with no income"),
            Fact(title: "Saving", value: data.plan.income > 0 ? (data.plan.savingTotal / data.plan.income).formatted(.percent.precision(.fractionLength(0))) : data.plan.savingTotal.currencyWhole,
                 detail: data.plan.income > 0 ? "of your income" : "a month"),
            engine.schedule == nil
                ? Fact(title: "Next deposit", value: "Not set", detail: "add your payday")
                : Fact(title: "Next deposit", value: toGoals.currencyWhole, detail: engine.nextPayday.relativeDayText)
        ]
    }
}

/// The round grips on the edges between streams.
private struct GoalHandles: View {
    var streams: GoalStreams
    @Binding var shift: GoalStreams.Shift?
    var commit: (GoalStreams.Shift) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ForEach(streams.handles(width: width)) { handle in
                GoalHandle(handle: handle, streams: streams, width: width, shift: $shift, commit: commit)
                    .position(x: handle.x, y: 37)
            }
        }
    }
}

private struct GoalHandle: View {
    var handle: GoalStreams.Handle
    var streams: GoalStreams
    var width: Double
    @Binding var shift: GoalStreams.Shift?
    var commit: (GoalStreams.Shift) -> Void

    /// What each side had when the finger went down.
    @State private var start: (left: Double, right: Double)?
    @GestureState private var isDown = false

    var body: some View {
        ZStack {
            Circle().fill(Color.canvas).frame(width: 28, height: 28)
            Circle().fill(Color.ink).frame(width: 22, height: 22)
            HStack(spacing: 4) {
                Capsule().frame(width: 1.6, height: 8)
                Capsule().frame(width: 1.6, height: 8)
            }
            .foregroundStyle(.canvas)
        }
        .scaleEffect(isDown ? 1.18 : 1)
        .animation(Motion.quick, value: isDown)
        .frame(width: 44, height: 44)
        .contentShape(.circle)
        .gesture(drag)
        .onChange(of: isDown) { _, isDown in
            // The system can take a touch away (a call, a swipe home). Put everything back.
            if !isDown, start != nil { start = nil; shift = nil }
        }
        .sensoryFeedback(.selection, trigger: isDown) { _, isDown in isDown }
        .accessibilityElement()
        .accessibilityLabel("Split between \(handle.left.name) and \(handle.right.name)")
        .accessibilityValue("\((handle.left.perPaycheck * streams.paychecks).currencyWhole) and \((handle.right.perPaycheck * streams.paychecks).currencyWhole) a month")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? GoalStreams.step : -GoalStreams.step
            commit(moved(by: step, left: handle.left.perPaycheck, right: handle.right.perPaycheck))
        }
    }

    private func moved(by amount: Double, left: Double, right: Double) -> GoalStreams.Shift {
        GoalStreams.Shift(from: handle.left.id, to: handle.right.id, amount: GoalStreams.stepped(amount, left: left, right: right))
    }

    private var drag: some Gesture {
        // Measured against the page, because the handle itself moves with the finger.
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .updating($isDown) { _, state, _ in state = true }
            .onChanged { value in
                let start = start ?? (handle.left.perPaycheck, handle.right.perPaycheck)
                self.start = start
                let next = moved(by: value.translation.width * streams.dollarsPerPoint(width: width), left: start.left, right: start.right)
                if next != shift { shift = next }
            }
            .onEnded { value in
                guard let start else { return }
                self.start = nil
                commit(moved(by: value.translation.width * streams.dollarsPerPoint(width: width), left: start.left, right: start.right))
            }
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
        PageSection(title: "Emergency fund", trailing: "\(fund.amount.currencyWhole) saved") {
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
                                .foregroundStyle(.white)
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
                            Text("You'd finish **\(finish.formatted(.dateTime.month(.wide).year()))**" + comparison(finish, current))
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
