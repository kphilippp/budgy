import SwiftUI

// Liquid Glass mode (Settings > Liquid Glass): panels, buttons and bars turn to glass over a soft wash of the theme's colors,
// and pages scroll beneath their headers. Off, Budgy is flat. Everything that differs between the two lives here or asks `Color.isGlass`.

extension Color {
    /// Reading it from a view's body makes that view follow the switch.
    static var isGlass: Bool { StyleStore.shared.isGlass }
}

/// Glass needs something behind it to bend, so the page gets a soft wash of the theme's own colors.
struct GlassWash: View {
    @Environment(\.colorScheme) private var colorScheme

    /// The most of any color that's mixed into the page.
    static func strength(isDark: Bool) -> Double { isDark ? 0.3 : 0.2 }

    var body: some View {
        let strength = Self.strength(isDark: colorScheme == .dark)
        func tone(_ color: Color, _ share: Double) -> Color { Color.canvas.mix(with: color, by: strength * share) }
        return MeshGradient(width: 3, height: 4, points: [
            [0, 0], [0.5, 0], [1, 0], [0, 0.3], [0.62, 0.26], [1, 0.34], [0, 0.66], [0.4, 0.7], [1, 0.64], [0, 1], [0.5, 1], [1, 1]
        ], colors: [
            tone(.streamSpending, 1), tone(.streamSpending, 0.55), tone(.streamSaving, 1),
            tone(.streamFree, 0.7), tone(.canvas, 1), tone(.streamSaving, 0.45),
            tone(.streamBills, 0.45), tone(.canvas, 1), tone(.streamFree, 0.7),
            tone(.streamBills, 0.9), tone(.streamSaving, 0.6), tone(.streamSpending, 1)
        ])
    }
}

extension View {
    /// A small panel: the theme's surface color, or glass.
    func panel(cornerRadius: CGFloat = 12) -> some View {
        modifier(Panel(shape: .rect(cornerRadius: Color.isGlass ? max(cornerRadius, 20) : cornerRadius, style: .continuous)))
    }

    func panel(in shape: some Shape) -> some View { modifier(Panel(shape: shape)) }

    /// Glass that floats over a scrolling page: frosted enough that words passing under it don't tangle with its own.
    func floatingGlass(in shape: some Shape) -> some View { glassEffect(.regular.tint(Color(light: 0xFFFFFF, dark: 0x000000).mix(with: .canvas, by: 0.8).opacity(0.5)), in: shape) }

    /// Lists sit straight on the page, except in Liquid Glass, where each gets a panel. It grows outward, so nothing inside moves.
    func glassPanel(_ outset: CGFloat = 14) -> some View { modifier(GlassPanel(outset: outset)) }
}

private struct Panel<S: Shape>: ViewModifier {
    var shape: S

    func body(content: Content) -> some View {
        if Color.isGlass { content.glassEffect(.regular, in: shape) } else { content.background(Color.surface, in: shape) }
    }
}

private struct GlassPanel: ViewModifier {
    var outset: CGFloat

    func body(content: Content) -> some View {
        content.background {
            if Color.isGlass {
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous)).padding(.horizontal, -outset).padding(.vertical, -6)
            }
        }
    }
}

extension EnvironmentValues {
    /// Room a page leaves at its end for the floating tab bar. Sheets have no tab bar, so they set it to 0.
    @Entry var tabBarRoom = 0.0
}

/// Insets set on a navigation stack don't reach the pages in it, so each page makes the room itself.
struct TabBarRoom: ViewModifier {
    @Environment(\.tabBarRoom) private var room

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { if room > 0 { Color.clear.frame(height: room) } }
    }
}

/// A button for an action inside a page. Prominent is the one thing to do there.
struct ActionButtonStyle: PrimitiveButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        if !Color.isGlass {
            Button(configuration).buttonStyle(FlatButtonStyle(isProminent: isProminent))
        } else if isProminent {
            Button(configuration).buttonStyle(.glassProminent).tint(.streamSpending).foregroundStyle(.onStream)
        } else {
            Button(configuration).buttonStyle(.glass)
        }
    }
}

private struct FlatButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isProminent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(isProminent ? AnyShapeStyle(Color.onStream) : AnyShapeStyle(.tint))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isProminent ? Color.streamSpending : .ink.opacity(0.07), in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

extension PrimitiveButtonStyle where Self == ActionButtonStyle {
    static var action: ActionButtonStyle { ActionButtonStyle() }
    static var actionProminent: ActionButtonStyle { ActionButtonStyle(isProminent: true) }
}

extension View {
    /// In Liquid Glass, what's pinned above and below a scroll view floats over it instead of sitting beside it.
    /// Always the same scroll view, so flipping the switch never loses your place.
    func floatingBars(hidesEdges: Bool, @ViewBuilder top: () -> some View, @ViewBuilder bottom: () -> some View) -> some View {
        modifier(FloatingBars(hidesEdges: hidesEdges, top: top(), bottom: bottom()))
    }
}

private struct FloatingBars<Top: View, Bottom: View>: ViewModifier {
    var hidesEdges: Bool
    var top: Top
    var bottom: Bottom
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .top, spacing: 0) { if Color.isGlass { top.background { frost } } }
            .safeAreaBar(edge: .bottom, spacing: 0) { if Color.isGlass { bottom } }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .scrollEdgeEffectHidden(hidesEdges && !Color.isGlass, for: .all)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 4 } action: { isScrolled = $1 }
    }

    /// Comes in once something is under the header, so rows passing beneath don't tangle with its words.
    private var frost: some View {
        VStack(spacing: 0) {
            Color.canvas
            LinearGradient(colors: [.canvas, .canvas.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 18).padding(.bottom, -18)
        }
        .ignoresSafeArea(edges: [.top, .horizontal])
        .opacity(isScrolled ? 0.86 : 0)
        .animation(Motion.standard, value: isScrolled)
        .allowsHitTesting(false)
    }
}
