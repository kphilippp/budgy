import SwiftUI
import UIKit

/// A drag that lives happily inside a scrolling page: moving sideways drags, moving up or down scrolls.
/// Once it has begun, the page holds still until the finger lifts.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    var isEnabled = true
    /// Grips take any direction, because a finger on one can only mean to drag it.
    var anyDirection = false
    /// Off where a swipe right should still go back a page.
    var allowsRight = true
    /// Where the finger first went down, just before the first `onChange`.
    var onStart: (CGPoint) -> Void = { _ in }
    var onChange: (CGSize) -> Void
    /// How fast it was moving sideways, just before `onEnd`.
    var onSpeed: (Double) -> Void = { _ in }
    /// Where it was let go, or nil if the system took the touch away (a call, a swipe home).
    var onEnd: (CGSize?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        update(pan, context.coordinator)
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { update(pan, context.coordinator) }

    private func update(_ pan: UIPanGestureRecognizer, _ coordinator: Coordinator) {
        coordinator.anyDirection = anyDirection
        coordinator.allowsRight = allowsRight
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // Measured against the window, because what's being dragged may itself move.
        let moved = pan.translation(in: nil), size = CGSize(width: moved.x, height: moved.y)
        switch pan.state {
        case .began:
            let point = context.converter.localLocation
            onStart(CGPoint(x: point.x - moved.x, y: point.y - moved.y))
            onChange(size)
        case .changed: onChange(size)
        case .ended:
            onSpeed(pan.velocity(in: nil).x)
            onEnd(size)
        case .cancelled, .failed: onEnd(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var anyDirection = false
        var allowsRight = true

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: nil)
            return anyDirection || abs(speed.x) > abs(speed.y) && (allowsRight || speed.x < 0)
        }

        /// The page only scrolls once this has decided it isn't a drag.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard other is UIPanGestureRecognizer else { return false }
            // The same goes for swiping back, which the page's container listens for.
            return other.view is UIScrollView || other.view?.next is UINavigationController
        }
    }
}
