import SwiftUI

extension AppTab: CaseIterable {
    static let allCases: [AppTab] = [.home, .budget, .sort, .goals, .accounts]

    var title: String {
        switch self {
        case .home: "Today"
        case .budget: "Budget"
        case .sort: "Sort"
        case .goals: "Goals"
        case .accounts: "Accounts"
        }
    }
}

/// Budgy's tab bar. A custom one, so each icon can pour in when you open its page.
struct StreamTabBar: View {
    @Binding var selection: AppTab
    var unsortedCount: Int
    /// Tapping the page you're on goes back to its first screen.
    var onReselect: (AppTab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var lens

    /// How much of the page it floats over in Liquid Glass.
    static let floatingHeight = 62.0

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                TabButton(tab: tab, isSelected: selection == tab, badge: tab == .sort ? unsortedCount : 0) {
                    if selection == tab { onReselect(tab) } else { selection = tab }
                }
                .background {
                    if Color.isGlass, selection == tab {
                        Capsule().fill(Color.ink.opacity(0.09)).padding(.horizontal, 2).padding(.vertical, -2).matchedGeometryEffect(id: "lens", in: lens)
                    }
                }
                .tourSpot(.tab)
                .environment(\.tourTab, tab)
            }
        }
        .animation(Motion.animation(Motion.momentum, reduceMotion: reduceMotion), value: selection)
        .modifier(TabBarPlate())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// The bar's own ground: the page, or a floating capsule of glass.
private struct TabBarPlate: ViewModifier {
    func body(content: Content) -> some View {
        if Color.isGlass {
            content.padding(.horizontal, 6).padding(.vertical, 7).floatingGlass(in: .capsule).padding(.horizontal, 12)
        } else {
            content.padding(.top, 7).padding(.bottom, 2).background { Color.canvas.ignoresSafeArea() }
                .overlay(alignment: .top) { Divider().overlay(Color.hairline) }
        }
    }
}

private struct TabButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tab: AppTab
    var isSelected: Bool
    var badge: Int
    var action: () -> Void
    @State private var pour = 1.0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                StreamIcon(tab: tab, isSelected: isSelected, pour: pour)
                    .frame(width: 27, height: 27)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(badge > 99 ? "99+" : "\(badge)")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .fixedSize()
                                .foregroundStyle(.onStream)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(Color.streamBills, in: .capsule)
                                .alignmentGuide(.trailing) { $0.width / 2 }
                                .offset(y: -5)
                        }
                    }
                Text(tab.title)
                    .font(.caption2.weight(isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? Color.ink : Color.inkSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityValue(badge > 0 ? "\(badge) to sort" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Text(tab.title)
        }
        .onChange(of: isSelected) { _, selected in
            guard selected, !reduceMotion else { return }
            pour = 0
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.85)) { pour = 1 }
        }
    }
}

/// The five tab icons, drawn from small streams on a 24-point grid.
struct StreamIcon: View, Animatable {
    var tab: AppTab
    var isSelected: Bool
    /// 0 is empty, 1 is fully poured.
    var pour: Double

    var animatableData: Double {
        get { pour }
        set { pour = newValue }
    }

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            switch tab {
            case .home: drawToday(context)
            case .budget: drawBudget(context)
            case .sort: drawSort(context)
            case .goals: drawGoals(context)
            case .accounts: drawAccounts(context)
            }
        }
        .accessibilityHidden(true)
    }

    private func tone(_ color: Color) -> GraphicsContext.Shading { .color(isSelected ? color : .inkSecondary) }

    private func bar(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: Color, in context: GraphicsContext, opacity: Double = 1) {
        var context = context
        context.opacity = opacity
        context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: 1.5), with: tone(color))
    }

    private struct Strand { var x0, w0, x1, w1: Double; var color: Color; var opacity = 1.0 }

    private func strands(_ strands: [Strand], from top: Double, to bottom: Double, in context: GraphicsContext) {
        var context = context
        context.clip(to: Path(CGRect(x: -1, y: top, width: 26, height: (bottom - top) * pour)))
        let middle = (top + bottom) / 2
        for s in strands {
            let shape = Path { path in
                path.move(to: CGPoint(x: s.x0, y: top))
                path.addCurve(to: CGPoint(x: s.x1, y: bottom), control1: CGPoint(x: s.x0, y: middle), control2: CGPoint(x: s.x1, y: middle))
                path.addLine(to: CGPoint(x: s.x1 + s.w1, y: bottom))
                path.addCurve(to: CGPoint(x: s.x0 + s.w0, y: top), control1: CGPoint(x: s.x1 + s.w1, y: middle), control2: CGPoint(x: s.x0 + s.w0, y: middle))
                path.closeSubpath()
            }
            context.opacity = s.opacity
            context.fill(shape, with: tone(s.color))
        }
    }

    private func drawToday(_ context: GraphicsContext) {
        bar(2, 2.5, 20, 4, .ink, in: context)
        strands([
            Strand(x0: 2, w0: 6, x1: 0.5, w1: 5.4, color: .streamBills),
            Strand(x0: 8.6, w0: 7, x1: 7.5, w1: 9, color: .streamSpending),
            Strand(x0: 16.2, w0: 5.8, x1: 18.1, w1: 5.4, color: .streamSaving)
        ], from: 7.4, to: 21.5, in: context)
    }

    private func drawBudget(_ context: GraphicsContext) {
        for (x, level, color) in [(2.0, 0.8, Color.streamSpending), (9.2, 0.42, .stream(named: "green")), (16.4, 0.62, .stream(named: "teal"))] {
            bar(x, 2.5, 5.6, 19, color, in: context, opacity: 0.28)
            bar(x, 2.5, 5.6, 19 * level * pour, color, in: context)
        }
    }

    private func drawSort(_ context: GraphicsContext) {
        bar(7, 2.5, 10, 5, .ink, in: context)
        let sway = sin(pour * .pi) * 2
        strands([
            Strand(x0: 12.2, w0: 4.8, x1: 16 - sway, w1: 6, color: .stream(named: "teal"), opacity: 0.35),
            Strand(x0: 7, w0: 4.8, x1: 2 + sway, w1: 6.4, color: .streamSpending)
        ], from: 8.4, to: 21.5, in: context)
    }

    private func drawGoals(_ context: GraphicsContext) {
        strands([Strand(x0: 9, w0: 6, x1: 9.8, w1: 4.4, color: .streamSaving)], from: 1.5, to: 10, in: context)
        bar(3, 10, 18, 11.5, .streamSaving, in: context, opacity: 0.28)
        var context = context
        context.clip(to: Path(roundedRect: CGRect(x: 3, y: 10, width: 18, height: 11.5), cornerRadius: 2.5))
        let surface = 21.5 - 7.5 * pour
        let water = Path { path in
            path.move(to: CGPoint(x: 3, y: 22))
            for step in 0...18 {
                path.addLine(to: CGPoint(x: 3 + Double(step), y: surface + sin(Double(step) * 0.6 + pour * 6) * 0.45))
            }
            path.addLine(to: CGPoint(x: 21, y: 22))
            path.closeSubpath()
        }
        context.fill(water, with: tone(.streamSaving))
    }

    private func drawAccounts(_ context: GraphicsContext) {
        strands([
            Strand(x0: 1.5, w0: 5.6, x1: 2.4, w1: 6.2, color: .stream(named: "teal")),
            Strand(x0: 9.2, w0: 5.6, x1: 9, w1: 6, color: .streamSaving),
            Strand(x0: 16.9, w0: 5.6, x1: 15.4, w1: 6.2, color: .streamSpending)
        ], from: 2.5, to: 16.4, in: context)
        bar(2, 17.3, 20, 4.2, .ink, in: context)
    }
}
