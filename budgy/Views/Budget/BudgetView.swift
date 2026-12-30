import SwiftUI
import SwiftData

/// Budget: what's left in each group, against spending evenly through the month.
struct BudgetView: View {
    /// Months back (negative) or ahead of this one.
    @State private var offset = 0

    var body: some View {
        NavigationStack {
            EngineReader { engine in
                BudgetPage(month: BudgetMonth(engine: engine, offset: offset), offset: $offset)
            }
            .budgyCanvas()
            .navigationTitle("Budget")
            .toolbarTitleDisplayMode(.inlineLarge)
            .budgyToolbar()
        }
    }
}

/// Everything Budget shows for one month, worked out once when the data changes.
private struct BudgetMonth {
    var engine: FinanceEngine
    var offset: Int
    var plan: StreamPlan
    var purchases: [Transaction]
    var received: Double
    var hasBonusPaycheck: Bool
    var unsorted: Int

    init(engine: FinanceEngine, offset: Int) {
        self.engine = engine
        self.offset = offset
        plan = engine.streamPlan(offset: offset)
        let period = plan.period
        let month = engine.includedTransactions.filter { period.contains($0.date) }
        purchases = month.filter { $0.recurringItem == nil && $0.spendingAmount != 0 }.sorted { $0.date > $1.date }
        received = max(month.filter { $0.kind == .income }.reduce(0) { $0 - $1.amount }, 0)
        hasBonusPaycheck = engine.payCycle.paydays(from: period.start, to: period.end).count > engine.paychecksPerMonth
        // Everything waiting, whatever month it's from, to match the badge on Sort.
        unsorted = engine.transactions.count { $0.needsCategoryReview && $0.kind == .expense }
    }

    var isCurrent: Bool { offset == 0 }
    var daysLeft: Int { max(plan.period.dayCount - Int((plan.pace * Double(plan.period.dayCount)).rounded()), 0) }
    var name: String {
        let last = Calendar.current.date(byAdding: .day, value: -1, to: plan.period.end) ?? plan.period.end
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(plan.period.start.formatted(style)) – \(last.formatted(style))"
    }
}

private struct BudgetPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppNavigation.self) private var navigation
    @AppStorage("streamColumns") private var columns = false
    var month: BudgetMonth
    @Binding var offset: Int

    @State private var selection: StreamPlan.Stream.ID?
    @State private var page = 0
    @State private var editing: Category?
    @State private var showNewGroup = false

    private var plan: StreamPlan { month.plan }

    var body: some View {
        // The open group may not exist in the month you turned to, or may have just been deleted.
        let open = plan.spending.first { $0.id == selection }
        let streams = BudgetStreams(plan: plan, selection: open?.id, page: page, isCurrentMonth: month.isCurrent)

        StreamPage(facts: facts(streams)) {
            StreamHeader(title: streams.budgeted > 0 ? "Left to spend" : "Spent", amount: streams.budgeted > 0 ? streams.left : plan.spent) {
                MonthStepper(name: month.name, offset: $offset)
            }
            .contentShape(.rect)
            .onTapGesture { close() }
        } stage: {
            StreamField(height: streams.height, scene: streams.scene, onTap: { tap($0, isOpen: open != nil) }, onTapOutside: close)
                .sensoryFeedback(.selection, trigger: selection)
        } listHeader: {
            if let open {
                StreamListHeader(title: open.name, detail: open.planned > 0 ? "\(abs(open.left).currencyWhole) \(open.isOver ? "over" : "left of") \(open.planned.currencyWhole)" : "\(open.actual.currencyWhole) spent",
                                 showsColumns: false, onBack: { select(nil) }) {
                    if let category = category(of: open) {
                        Button("Edit") { editing = category }
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    }
                }
            } else {
                StreamListHeader(title: "Groups", detail: month.offset > 0 ? "planned" : "left in each", showsColumns: streams.groups.count > 2)
            }
        } content: {
            Group {
                if let open { purchases(in: open) } else { groups }
            }
            .padding(.horizontal, 8)
            .id(open?.id ?? "all")
            .transition(.opacity)

            if open == nil {
                wholeMonth
                VStack(spacing: 8) {
                    LinkRow(title: "Spending by month", detail: "Where your money went, against your usual") { SpendingByMonthView() }
                    LinkRow(title: "Next 90 days", detail: "Every bill and paycheck coming, and your lowest point") { NextDaysView() }
                    LinkRow(title: "Bills and subscriptions", detail: "What repeats, what it costs, and what's due") { BillsPage() }
                }
                .tourSpot(.links)
            }
        }
        .sheet(item: $editing) { CategoryEditor(category: $0) }
        .sheet(isPresented: $showNewGroup) { CategoryEditor(category: nil) }
    }

    // MARK: Opening a group

    /// While a group is open, a tap anywhere on the streams closes it: the others have no names to choose by.
    private func tap(_ id: Ribbon.ID, isOpen: Bool) {
        if isOpen {
            close()
        } else if id == BudgetStreams.moreID {
            page += 1
        } else {
            open(id)
        }
    }

    private func open(_ id: StreamPlan.Stream.ID) {
        if id == BudgetStreams.unsortedID {
            navigation.selectedTab = .sort
        } else {
            select(id == selection ? nil : id)
        }
    }

    private func close() {
        if selection != nil { select(nil) }
    }

    private func select(_ id: StreamPlan.Stream.ID?) {
        if let id { page = BudgetStreams.page(of: id, in: plan) }
        withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { selection = id }
    }

    private func category(of stream: StreamPlan.Stream) -> Category? {
        month.engine.categories.first { $0.id == stream.sourceID }
    }

    // MARK: Lists

    @ViewBuilder private var groups: some View {
        VStack(alignment: .leading, spacing: 6) {
            StreamList(rows: plan.spending.sorted { $0.amount > $1.amount }.map(row), columns: columns)
            if plan.spending.isEmpty { ListNote("Give each kind of spending a monthly amount, and its stream empties as you spend.") }
            AddRowButton("Add a group") { showNewGroup = true }
        }
    }

    private func row(_ group: StreamPlan.Stream) -> StreamRow {
        let hasBudget = group.planned > 0
        return StreamRow(
            id: group.id, name: group.name,
            detail: group.id == BudgetStreams.unsortedID ? "Tap to sort" : month.offset > 0 ? "" : month.isCurrent ? BudgetStreams.paceText(group, pace: plan.pace)
                : !hasBudget ? "No budget" : group.isOver ? "\((-group.left).currencyWhole) over" : "\(group.actual.currencyWhole) spent",
            value: !hasBudget ? group.actual : max(group.left, 0), icon: .init(group.systemImage, colorName: group.colorName),
            fraction: hasBudget ? group.actual / group.planned : 1,
            color: .stream(named: group.colorName),
            isOver: hasBudget && group.isOver, destination: .action { open(group.id) }
        )
    }

    @ViewBuilder private func purchases(in group: StreamPlan.Stream) -> some View {
        let rows = month.purchases.filter { $0.category?.id == group.sourceID }.map { purchase in
            StreamRow(
                id: purchase.id.uuidString, name: purchase.displayName,
                detail: purchase.date.formatted(.dateTime.month(.abbreviated).day()),
                value: purchase.spendingAmount, valueText: purchase.spendingAmount.currency,
                fraction: group.actual > 0 ? purchase.spendingAmount / group.actual : 0,
                color: .stream(named: group.colorName), destination: .transaction(purchase)
            )
        }
        VStack(alignment: .leading, spacing: 6) {
            StreamList(rows: rows, columns: false)
            if rows.isEmpty { ListNote(month.offset > 0 ? "Nothing here yet." : "Nothing spent here this month.") }
        }
    }

    // MARK: The whole month

    private var wholeMonth: some View {
        PageSection(title: "The whole month") {
            FigureRow(name: "Income", detail: month.received > 0 ? "\(month.received.currencyWhole) received" : "", value: plan.income > 0 ? plan.income.currencyWhole : "Not set")
            FigureRow(name: "Bills", value: plan.billsTotal.currencyWhole)
            FigureRow(name: "Spending", value: plan.spendingTotal.currencyWhole)
            FigureRow(name: "Saving", value: plan.savingTotal.currencyWhole)
            if plan.income > 0 {
                Divider().overlay(Color.hairline)
                if plan.overBy >= 1 {
                    FigureRow(name: "Over your income", value: plan.overBy.currencyWhole, color: .negative)
                } else {
                    FigureRow(name: "No job yet", value: plan.unplanned.currencyWhole)
                }
            }
            if month.hasBonusPaycheck {
                ListNote("An extra paycheck lands this month. It isn't in your budget, so it can go straight to a goal.")
            }
        }
    }

    private func facts(_ streams: BudgetStreams) -> [Fact] {
        let days = plan.period.dayCount - month.daysLeft
        let toSort = Fact(title: "To sort", value: "\(month.unsorted)", detail: month.unsorted == 1 ? "purchase" : "purchases")
        if month.isCurrent {
            return [
                Fact(title: "Spent", value: plan.spent.currencyWhole, detail: "in \(days) \(days == 1 ? "day" : "days")"),
                Fact(title: "Budget a day", value: (max(streams.left, 0) / Double(max(month.daysLeft, 1))).currencyWhole,
                     detail: month.daysLeft == 0 ? "last day" : "for \(month.daysLeft) more"),
                toSort
            ]
        }
        return [
            Fact(title: "Spent", value: plan.spent.currencyWhole, detail: "of \(streams.budgeted.currencyWhole)"),
            Fact(title: "Received", value: month.received.currencyWhole, detail: "in income"),
            toSort
        ]
    }
}

/// Turns the page to another month.
private struct MonthStepper: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var name: String
    @Binding var offset: Int

    var body: some View {
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
            Text(offset == 0 ? "This month" : offset < 0 ? "Past month" : "Coming up").padding(.trailing, 4)
            HStack(spacing: 0) {
                step("Previous month", "chevron.left", by: -1)
                Text(name).foregroundStyle(.ink)
                step("Next month", "chevron.right", by: 1)
            }
            .padding(.trailing, -12)
        }
    }

    private func step(_ title: String, _ symbol: String, by amount: Int) -> some View {
        Button {
            withAnimation(Motion.animation(Motion.standard, reduceMotion: reduceMotion)) { offset += amount }
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold))
                .frame(width: 34, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .padding(.vertical, -10)
    }
}

struct CategoryEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var categories: [Category]

    let category: Category?

    @State private var name: String
    @State private var budget: Double
    @State private var systemImage: String
    @State private var colorName: String

    private static let icons = ["cart.fill", "fork.knife", "car.fill", "bag.fill", "sparkles", "heart.fill", "house.fill", "gift.fill",
                                "pawprint.fill", "gamecontroller.fill", "book.fill", "cup.and.saucer.fill", "tshirt.fill", "graduationcap.fill",
                                "airplane", "wrench.and.screwdriver.fill", "stroller.fill", "square.grid.2x2.fill"]

    init(category: Category?) {
        self.category = category
        self.name = category?.name ?? ""
        self.budget = category?.monthlyBudget ?? 50
        self.systemImage = category?.systemImage ?? "tag.fill"
        self.colorName = category?.colorName ?? "blue"
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        HStack {
                            IconBadge(systemImage: systemImage, color: BudgyColor.named(colorName), size: 44)
                            TextField("Group name", text: $name).font(.title3)
                        }
                    }
                    Section {
                        LabeledContent("Per month") {
                            TextField("Amount", value: $budget, format: .currency(code: "USD"))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                    } header: {
                        Text("Budget")
                    } footer: {
                        Text("About \((budget / 30).currencyWhole) a day over a budget month.")
                    }
                    Section("Icon") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                            ForEach(Self.icons, id: \.self) { icon in
                                Button {
                                    systemImage = icon
                                } label: {
                                    IconBadge(systemImage: icon, color: icon == systemImage ? BudgyColor.named(colorName) : .stone.opacity(0.5), size: 38)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(icon)
                            }
                        }
                    }
                    Section("Color") {
                        ColorPickerRow(selection: $colorName)
                    }
                    if let category {
                        Section {
                            Button("Delete Group", role: .destructive) {
                                category.deleteGroup(context: context)
                                try? context.save()
                                dismiss()
                            }
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle(category == nil ? "New Group" : "Edit Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        let target = category ?? {
                            let new = Category(name: name, systemImage: systemImage, colorName: colorName, monthlyBudget: budget, sortOrder: categories.count)
                            context.insert(new)
                            return new
                        }()
                        target.name = name
                        target.monthlyBudget = budget
                        target.systemImage = systemImage
                        target.colorName = colorName
                        try? context.save()
                        dismiss()
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
    }
}

struct ColorPickerRow: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
            ForEach(BudgyColor.palette, id: \.self) { name in
                Button {
                    selection = name
                } label: {
                    Pebble(seed: name.stableHash)
                        .fill(BudgyColor.named(name))
                        .frame(width: 32, height: 32)
                        .overlay {
                            Pebble(seed: name.stableHash)
                                .stroke(Color.ink.opacity(selection == name ? 0.7 : 0), lineWidth: 2)
                                .padding(-5)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(selection == name ? .isSelected : [])
            }
        }
    }
}
