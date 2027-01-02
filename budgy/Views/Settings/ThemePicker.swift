import SwiftUI

/// The colors inside the app, each shown as a small month of money. The Home Screen icon is `IconPicker`.
struct ThemePicker: View {
    @State private var store = StyleStore.shared
    @ScaledMetric(relativeTo: .subheadline) private var smallest = 150.0

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: smallest), spacing: 14, alignment: .top)], spacing: 22) {
                ForEach(ColorTheme.allCases) { theme in choice(theme) }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            Text("Red still means over, in every theme.")
                .font(.footnote).foregroundStyle(.inkSecondary).padding(.bottom, 24)
        }
        .sensoryFeedback(.selection, trigger: store.theme)
        .budgyCanvas()
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ theme: ColorTheme) -> some View {
        let isOn = theme == store.theme
        return Button { withAnimation(Motion.standard) { store.choose(theme) } } label: {
            VStack(alignment: .leading, spacing: 10) {
                ThemePreview(palette: .of(theme))
                    .frame(height: 132)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1) }
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.ink, lineWidth: 2.5).padding(-4).opacity(isOn ? 1 : 0)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title).font(.subheadline.weight(.bold)).foregroundStyle(.ink)
                    Text(theme.detail).font(.caption).foregroundStyle(.inkSecondary).multilineTextAlignment(.leading)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Income into bills, spending and saving, then spending into its groups, in a theme's own colors.
private struct ThemePreview: View {
    var palette: ThemePalette

    var body: some View {
        Canvas { context, size in
            let left = 14.0, width = size.width - 28
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.canvas))
            context.fill(Path(roundedRect: CGRect(x: left, y: 14, width: width, height: 13), cornerRadius: 2), with: .color(palette.ink))
            let main = [(palette.bills, 0.36), (palette.spending, 0.40), (palette.saving, 0.24)]
            let below = StreamMath.roomy([30, 42, 28], start: left, width: width, gap: 5, minimum: 20)
            var x = left
            for (index, part) in main.enumerated() {
                pour(from: (x, width * part.1), to: below[index], top: 27, bottom: 62, tail: 10, color: part.0, in: context)
                x += width * part.1
            }
            let groups = ["green", "orange", "blue", "pink", "red"].compactMap { palette.streams[$0] } + [palette.free]
            let lanes = StreamMath.roomy([1, 1, 1, 1, 1, 1], start: left, width: width, gap: 4, minimum: 8)
            let share = below[1].width / Double(groups.count)
            for (index, color) in groups.enumerated() {
                pour(from: (below[1].start + share * Double(index), share), to: lanes[index], top: 72, bottom: 104, tail: 40, color: color, in: context)
            }
        }
        .accessibilityHidden(true)
    }

    private func pour(from start: (start: Double, width: Double), to end: StreamMath.Span, top: Double, bottom: Double, tail: Double, color: Color, in context: GraphicsContext) {
        let middle = (top + bottom) / 2
        let path = Path { path in
            path.move(to: CGPoint(x: start.start, y: top))
            path.addCurve(to: CGPoint(x: end.start, y: bottom), control1: CGPoint(x: start.start, y: middle), control2: CGPoint(x: end.start, y: middle))
            path.addLine(to: CGPoint(x: end.start, y: bottom + tail))
            path.addLine(to: CGPoint(x: end.start + end.width, y: bottom + tail))
            path.addLine(to: CGPoint(x: end.start + end.width, y: bottom))
            path.addCurve(to: CGPoint(x: start.start + start.width, y: top), control1: CGPoint(x: end.start + end.width, y: middle), control2: CGPoint(x: start.start + start.width, y: middle))
            path.closeSubpath()
        }
        context.fill(path, with: .color(color))
    }
}
