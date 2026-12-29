import SwiftUI
import UIKit

/// Colors for the app, and the Home Screen icon to go with them.
struct ColorStylePicker: View {
    /// Icons with Budgy's earlier logo. They change the icon only.
    private static let older = ["Midnight", "Sunset", "Ocean", "Mono"]

    @State private var store = StyleStore.shared
    @State private var icon = UIApplication.shared.alternateIconName
    @State private var problem: String?
    @ScaledMetric(relativeTo: .caption) private var smallest = 84.0

    var body: some View {
        let style = store.style, isMatching = icon == style.iconName
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StreamField(height: 150) { Self.scene(style, width: $0) } onTap: { _ in }
                    .accessibilityHidden(true)
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(ColorStyle.allCases) { option in
                        choice(option.title, isOn: option == style) { LogoIcon(logo: option.logo) } action: {
                            withAnimation(Motion.standard) { store.choose(option) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                LedgerHeading(title: "Older icons").padding(.horizontal, 24)
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(Self.older, id: \.self) { name in
                        choice(name, isOn: icon == "AppIcon-\(name)") { Image("IconPreview-\(name)").resizable() } action: { use("AppIcon-\(name)") }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if let problem { Text(problem).font(.footnote).foregroundStyle(.negative) }
                Button(isMatching ? "\(style.title) icon is on" : "Use the \(style.title) icon") { use(style.iconName) }
                    .buttonStyle(StageButtonStyle(isQuiet: isMatching))
                    .disabled(isMatching)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(Color.canvas)
        }
        .sensoryFeedback(.selection, trigger: style)
        .budgyCanvas()
        .navigationTitle("Colors and icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: smallest), spacing: 8, alignment: .top)] }

    private func choice(_ title: String, isOn: Bool, @ViewBuilder icon: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                icon()
                    .frame(width: 60, height: 60)
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.ink, lineWidth: 2.5).padding(-5).opacity(isOn ? 1 : 0)
                    }
                Text(title).font(.caption.weight(isOn ? .bold : .medium)).foregroundStyle(isOn ? .ink : .inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func use(_ name: String?) {
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(name)
                withAnimation(Motion.quick) { icon = name }
                problem = nil
            } catch {
                problem = "The icon didn't change. Try again in a moment."
            }
        }
    }

    /// A made-up month, to try the colors on.
    private static func scene(_ style: ColorStyle, width fullWidth: Double) -> StreamScene {
        let width = fullWidth - 48, amounts = [34.0, 30, 24, 12]
        let parts = [("Bills", Color.streamBills), ("Spending", .streamSpending), ("Saving", .streamSaving), ("Free", .streamFree)]
        let tops = StreamMath.proportional(amounts, start: 24, width: width)
        let landings = StreamMath.roomy(amounts, start: 24, width: width, gap: 8, minimum: 54)
        return StreamScene(
            source: StreamSource(x: 24, width: width, y: 8, height: 30, title: style.title, value: ""),
            ribbons: parts.enumerated().map { index, part in
                Ribbon(id: part.0, x0: tops[index].start, w0: tops[index].width, y0: 38, x1: landings[index].start, w1: landings[index].width, y1: 96, tail: 54, color: part.1,
                       title: part.0, value: "", labelY: 124, isPale: part.0 == "Free", accessibilityLabel: part.0, fitsTitle: true)
            }, height: 150
        )
    }
}

/// The icon, drawn rather than loaded, so all eighteen appear at once.
struct LogoIcon: View {
    var logo: ColorStyle.Logo

    var body: some View {
        ZStack {
            Color(light: logo.background, dark: logo.background)
            LogoBar(index: 0).fill(Color(light: logo.top, dark: logo.top))
            LogoBar(index: 1).fill(Color(light: logo.bottom, dark: logo.bottom))
        }
    }
}
