import SwiftUI

/// The room streams have on a full-screen moment.
struct StageSpace: Equatable {
    var width: Double
    /// Just under the words.
    var top: Double
    /// Just above the buttons.
    var floor: Double
    /// The bottom edge of the screen.
    var bottom: Double

    static let margin = 24.0
    var left: Double { Self.margin }
    var inner: Double { width - Self.margin * 2 }
}

/// One question or moment at a time: words on top, streams below, buttons in front. The streams belong to
/// the stage, not the step, so going to the next step bends the same water into a new shape.
struct StreamStage<Step: Hashable, Words: View, Controls: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var step: Step
    var isForward = true
    var landsOpening = false
    var scene: (StageSpace) -> StreamScene
    /// Sideways drags on the streams: how far, or nil when the finger lifts.
    var onDrag: ((_ distance: Double?, _ space: StageSpace) -> Void)?
    var onTap: (Ribbon.ID) -> Void = { _ in }
    /// Where to show a grip on the streams.
    var grip: ((StageSpace) -> CGPoint?)?
    @ViewBuilder var words: Words
    @ViewBuilder var controls: Controls

    @State private var wordsHeight = 0.0
    @State private var controlsHeight = 0.0
    @GestureState private var isDown = false

    /// Not enough room to pin anything: the whole step scrolls, and buttons replace dragging.
    static func scrolls(_ typeSize: DynamicTypeSize, _ verticalSize: UserInterfaceSizeClass?) -> Bool {
        typeSize.isAccessibilitySize || verticalSize == .compact
    }

    var body: some View {
        if Self.scrolls(typeSize, verticalSize) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    words.padding(.horizontal, StageSpace.margin)
                    StreamField(height: 300, landsOpening: landsOpening) { scene(StageSpace(width: $0, top: 0, floor: 300, bottom: 300)) } onTap: { onTap($0) }
                    controls.padding(.horizontal, StageSpace.margin)
                }
                .padding(.vertical, 12)
            }
            .id(step)
        } else {
            GeometryReader { proxy in
                let bottom = proxy.size.height + proxy.safeAreaInsets.bottom
                let space = StageSpace(width: proxy.size.width, top: wordsHeight + 16, floor: proxy.size.height - controlsHeight - 14, bottom: bottom)
                ZStack(alignment: .top) {
                    if wordsHeight > 0, controlsHeight > 0 {
                        StreamField(height: bottom, landsOpening: landsOpening) { _ in scene(space) } onTap: { onTap($0) }
                            .gesture(drag(in: space), isEnabled: onDrag != nil)
                        if let point = grip?(space) {
                            StreamGrip().position(point).allowsHitTesting(false).transition(.opacity)
                        }
                    }
                    words
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, StageSpace.margin)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { wordsHeight = $0 }
                        .id(step)
                        .transition(change)
                    controls
                        .padding(.horizontal, StageSpace.margin)
                        .padding(.bottom, 10)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { controlsHeight = $0 }
                        .id(step)
                        .transition(.opacity)
                        .frame(height: proxy.size.height, alignment: .bottom)
                }
            }
            .ignoresSafeArea(.keyboard)
            // A touch the system takes back (a call, a swipe home) never ends on its own.
            .onChange(of: isDown) { _, isDown in
                if !isDown { onDrag?(nil, StageSpace(width: 0, top: 0, floor: 0, bottom: 0)) }
            }
        }
    }

    /// The old words are gone before the new ones settle, so they never overlap.
    private var change: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: isForward ? 28 : -28).combined(with: .opacity).animation(Motion.standard.delay(0.1)),
            removal: .opacity.animation(Motion.quick)
        )
    }

    private func drag(in space: StageSpace) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .updating($isDown) { _, state, _ in state = true }
            .onChanged { onDrag?($0.translation.width, space) }
    }
}

/// The round grip on an edge that can be dragged.
struct StreamGrip: View {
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
        .accessibilityHidden(true)
    }
}

/// The main button on a stage. Page-colored when it sits on a stream, ink when it sits on the page.
struct StageButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isOnStream = false
    /// Already done: still there, no longer asking.
    var isQuiet = false
    var height = 54.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.bold))
            .foregroundStyle(isOnStream || isQuiet ? Color.ink : .canvas)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: height)
            .modifier(StageButtonPlate(color: isOnStream ? .canvas : isQuiet ? .surface : .ink))
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(isEnabled || isQuiet ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// The quieter choice under it.
struct StageLinkStyle: ButtonStyle {
    var isOnStream = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isOnStream ? Color.onStream : .inkSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A stage's title, and a line under it.
struct StageTitle: View {
    var title: String
    var detail = ""

    init(_ title: String, detail: String = "") {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.display(.largeTitle)).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What a page's main button sits on: a solid capsule, or glass tinted the same color.
struct StageButtonPlate: ViewModifier {
    var color: Color

    func body(content: Content) -> some View {
        if Color.isGlass { content.glassEffect(.regular.tint(color.opacity(0.9)).interactive(), in: .capsule) } else { content.background(color, in: .capsule) }
    }
}
