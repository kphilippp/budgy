import Charts
import SwiftData
import SwiftUI

/// Your score over time, above how much of your limits you used each month.
struct CreditScoreSection: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var history: CreditHistory
    var update: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Credit score").font(.headline.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if history.latest != nil {
                    Button(action: update) {
                        Text("Update").font(.subheadline.weight(.semibold)).padding(.vertical, 12).padding(.leading, 24).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.accentInk)
                    .padding(.vertical, -12)
                }
            }
            .padding(.top, 16)
            if let latest = history.latest {
                number(latest)
                if history.months.contains(where: { $0.score != nil }) { scoreChart }
            } else {
                ListNote("Your bank doesn't share your score with Budgy. Most card apps show it free, and looking at it there never lowers it. Type it in once a month to see it move.")
                AddRowButton("Add your score", action: update)
            }
            if showsUse { usedChart }
        }
        .monospacedDigit()
    }

    /// One month alone says nothing the streams above don't.
    private var showsUse: Bool { history.months.count { $0.used != nil } > 1 }

    private func number(_ latest: CreditScore) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return VStack(alignment: .leading, spacing: 0) {
            layout {
                Text(latest.score, format: .number.grouping(.never))
                    .scaledFont(size: 38, weight: .bold, relativeTo: .largeTitle)
                    .contentTransition(.numericText(value: Double(latest.score)))
                Text(CreditHistory.band(latest.score)).font(.subheadline.weight(.semibold))
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let change = history.change {
                    Text(change.points == 0 ? "Same as \(day(change.since))" : "\(change.points > 0 ? "Up" : "Down") \(abs(change.points)) since \(day(change.since))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(change.points > 0 ? Color.positive : .inkSecondary)
                }
            }
            Text("You entered this for \(day(latest.date)).").font(.footnote).foregroundStyle(.inkSecondary)
        }
        .animation(Motion.gentle, value: latest.score)
        .accessibilityElement(children: .combine)
    }

    private func day(_ date: Date) -> String {
        let isThisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(isThisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    private func name(_ month: Date) -> String { month.formatted(.dateTime.month(.abbreviated)) }

    private var scoreChart: some View {
        let points = history.months.compactMap { month in month.score.map { (month: name(month.id), score: $0) } }
        let low = points.map(\.score).min() ?? 300, high = points.map(\.score).max() ?? 850
        return Chart(points, id: \.month) { point in
            LineMark(x: .value("Month", point.month), y: .value("Score", point.score))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            PointMark(x: .value("Month", point.month), y: .value("Score", point.score))
                .symbolSize(50)
                .annotation(position: .top, spacing: 4) {
                    Text(point.score, format: .number.grouping(.never)).font(.footnote.weight(.semibold)).foregroundStyle(.ink)
                }
        }
        .foregroundStyle(Color.streamSaving)
        .chartXScale(domain: history.months.map { name($0.id) })
        // Room for the numbers, and never so close in that a few points look like a cliff.
        .chartYScale(domain: (low - 15)...max(high + 20, low + 45))
        // The bars below name the months when they're there.
        .chartXAxis { AxisMarks { _ in if !showsUse { AxisValueLabel().foregroundStyle(Color.inkSecondary) } } }
        .chartYAxis(.hidden)
        .frame(height: 110)
        .padding(.top, 10)
        .accessibilityElement()
        .accessibilityLabel("Score by month")
        .accessibilityValue(points.map { "\($0.month) \($0.score)" }.joined(separator: ", "))
    }

    private var usedChart: some View {
        let points = history.months.compactMap { month in month.used.map { (month: name(month.id), used: $0) } }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Limits used each month").font(.footnote).foregroundStyle(.inkSecondary)
            Chart {
                ForEach(points, id: \.month) { point in
                    BarMark(x: .value("Month", point.month), y: .value("Used", point.used), width: .ratio(0.7))
                        .foregroundStyle(point.used >= 0.295 ? Color.streamBills : .streamSpending)
                        .cornerRadius(4)
                }
                RuleMark(y: .value("Goal", 0.3))
                    .foregroundStyle(Color.inkTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            .chartXScale(domain: history.months.map { name($0.id) })
            .chartYScale(domain: 0...max((points.map(\.used).max() ?? 0) * 1.1, 0.36))
            // The numbers go under the bars, where the 30% line can't cross them.
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let month = value.as(String.self) {
                            VStack(spacing: 1) {
                                Text(points.first { $0.month == month }.map { CardPlan.percent($0.used) } ?? " ").font(.footnote.weight(.semibold)).foregroundStyle(.ink)
                                Text(month).font(.caption).foregroundStyle(.inkSecondary)
                            }
                        }
                    }
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 110)
            .accessibilityElement()
            .accessibilityLabel("Limits used by month")
            .accessibilityValue(points.map { "\($0.month) \(CardPlan.percent($0.used))" }.joined(separator: ", "))
            Text("The dashed line is 30%. Earlier months are measured against today's limits.").font(.footnote).foregroundStyle(.inkSecondary)
        }
        .padding(.top, 14)
    }
}

/// Types in a score, and fixes earlier ones.
struct ScoreEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CreditScore.date, order: .reverse) private var scores: [CreditScore]
    @State private var text = ""
    @State private var date = Date.now
    @FocusState private var isTyping: Bool

    private var score: Int? { Int(text).flatMap { CreditScore.range.contains($0) ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Your score", text: $text, prompt: Text("720"))
                            .scaledFont(size: 38, weight: .bold, relativeTo: .largeTitle)
                            .keyboardType(.numberPad)
                            .focused($isTyping)
                            .monospacedDigit()
                            .onChange(of: text) { _, new in
                                let digits = String(new.filter(\.isNumber).prefix(3))
                                if digits != new { text = digits }
                            }
                        DatePicker("As of", selection: $date, in: ...Date.now, displayedComponents: .date)
                    } footer: {
                        if text.count == 3, score == nil {
                            Text("Scores run from 300 to 850.").foregroundStyle(.negative)
                        } else {
                            Text("Use the same app each time. Different apps use different scores, so they rarely match. Scores stay on this iPhone.")
                        }
                    }
                    if !scores.isEmpty {
                        Section("Earlier") {
                            ForEach(scores) { entry in
                                LabeledContent(entry.date.formatted(date: .abbreviated, time: .omitted)) {
                                    Text(entry.score, format: .number.grouping(.never)).monospacedDigit()
                                }
                            }
                            .onDelete { rows in
                                rows.map { scores[$0] }.forEach(context.delete)
                                try? context.save()
                            }
                        }
                    }
                }
                .budgyRows()
            }
            .budgyList()
            .navigationTitle("Credit score")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", systemImage: "checkmark", action: save).disabled(score == nil) }
            }
            .onAppear { isTyping = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let score else { return }
        CreditScore.record(score, on: date, in: context)
        Haptics.success()
        dismiss()
    }
}
