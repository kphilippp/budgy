import SwiftUI
import UIKit

/// The Home Screen icon. The colors inside the app are `ThemePicker`.
struct IconPicker: View {
    /// Icons with Budgy's earlier logo.
    private static let older = ["Midnight", "Sunset", "Ocean", "Mono"]

    @State private var icon = UIApplication.shared.alternateIconName
    @State private var problem: String?
    @ScaledMetric(relativeTo: .caption) private var smallest = 84.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(LogoStyle.allCases) { option in
                        choice(option.title, isOn: icon == option.iconName) { LogoIcon(logo: option.logo) } action: { use(option.iconName) }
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
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.negative).padding(.vertical, 12).frame(maxWidth: .infinity).background(Color.canvas)
            }
        }
        .sensoryFeedback(.selection, trigger: icon)
        .budgyCanvas()
        .navigationTitle("App icon")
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
}

/// The icon, drawn rather than loaded, so all eighteen appear at once.
struct LogoIcon: View {
    var logo: LogoStyle.Logo

    var body: some View {
        ZStack {
            Color(light: logo.background, dark: logo.background)
            LogoBar(index: 0).fill(Color(light: logo.top, dark: logo.top))
            LogoBar(index: 1).fill(Color(light: logo.bottom, dark: logo.bottom))
        }
    }
}
