//
//  SwipeAway.swift
//  boringNotch
//
//  A row that two fingers can push out to the right.
//

import AppKit
import Defaults
import SwiftUI

extension View {
    /// `action` runs once the row is out of sight, and has to take it out of the list.
    func swipeAway(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        modifier(SwipeAway(title: title, symbol: symbol, action: action))
    }
}

private struct SwipeAway: ViewModifier {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var isLeaving = false

    /// From here on it goes when the fingers are lifted.
    private var goal: CGFloat { min(width * 0.35, 110) }
    private var isFarEnough: Bool { isLeaving || (offset > 0 && offset >= goal) }

    func body(content: Content) -> some View {
        content
            .opacity(1 - 0.5 * min(1, offset / max(goal * 2, 1)))
            .offset(x: offset)
            .background(alignment: .leading) { sign }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(SwipeReader(onMove: move, onEnd: end))
            .sensoryFeedback(trigger: isFarEnough) { _, _ in Defaults[.enableHaptics] ? .alignment : nil }
            .accessibilityAction(named: title, action)
    }

    /// Fills the room the row leaves.
    private var sign: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white.opacity(isFarEnough ? 1 : 0.7))
        .fixedSize()
        .scaleEffect(isFarEnough ? 1.08 : 0.92)
        .opacity(min(1, max(0, (offset - 20) / 40)))
        .frame(width: max(0, offset - 5))
        .frame(maxHeight: .infinity)
        .background(.white.opacity(isFarEnough ? 0.2 : 0.09))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(Motion.hover, value: isFarEnough)
        .accessibilityHidden(true)
    }

    private func move(_ distance: CGFloat) {
        guard !isLeaving else { return }
        offset = max(0, distance)
    }

    private func end(_ speed: CGFloat) {
        guard !isLeaving else { return }
        // Fingers that turn back at the end mean no.
        guard offset >= goal ? speed > -300 : offset > 30 && speed > 500 else { return withAnimation(Motion.release) { offset = 0 } }
        isLeaving = true
        withAnimation(.easeOut(duration: 0.2)) { offset = width + 5 } completion: { action() }
    }
}

/// Notices two fingers that move to the right over it. Any other movement scrolls as usual.
private struct SwipeReader: NSViewRepresentable {
    /// How far the fingers are from where they started.
    let onMove: (CGFloat) -> Void
    /// How fast they were when they let go, in points per second.
    let onEnd: (CGFloat) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.start()
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) { (view.onMove, view.onEnd) = (onMove, onEnd) }
    static func dismantleNSView(_ view: ReaderView, coordinator: ()) { view.stop() }

    final class ReaderView: NSView {
        var onMove: (CGFloat) -> Void = { _ in }
        var onEnd: (CGFloat) -> Void = { _ in }

        private enum Step { case waiting, undecided, swiping, coasting }
        private var step = Step.waiting
        private var travel = CGSize.zero
        /// Where the fingers were in the last moment. How fast they are at the very end says little: they slow down when they lift.
        private var trail: [(time: TimeInterval, distance: CGFloat)] = []
        private var monitor: Any?

        /// Clicks and tooltips are for what's in front of it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// For as long as the view exists. SwiftUI may take it out of the window and put it back in the middle of a swipe.
        func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.follow(event) == true ? nil : event
            }
        }

        func stop() {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }

        /// True for what belongs to the swipe, so that nothing else reacts to it.
        private func follow(_ event: NSEvent) -> Bool {
            if event.phase.contains(.began) {
                let point = convert(event.locationInWindow, from: nil)
                // The visible part alone won't do: it reaches beyond the view where nothing clips it.
                let isHere = event.window === window && bounds.contains(point) && visibleRect.contains(point)
                (step, travel, trail) = (isHere && event.hasPreciseScrollingDeltas ? .undecided : .waiting, .zero, [])
            }
            switch step {
            case .waiting:
                return false
            case .undecided, .swiping:
                trail.removeAll { event.timestamp - $0.time > 0.1 }
                if !event.phase.isDisjoint(with: [.ended, .cancelled]) {
                    if step == .swiping {
                        onEnd(trail.first.map { (travel.width - $0.distance) / max(event.timestamp - $0.time, 0.02) } ?? 0)
                        step = .coasting
                    } else {
                        step = .waiting
                    }
                    // The list has seen the start, so it has to see the end.
                    return false
                }
                // Where the fingers go, not the content.
                let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
                trail.append((event.timestamp, travel.width))
                travel.width += event.scrollingDeltaX * direction
                travel.height += event.scrollingDeltaY
                if step == .undecided {
                    guard abs(travel.width) + abs(travel.height) >= 4 else { return false }
                    step = travel.width > abs(travel.height) * 1.5 ? .swiping : .waiting
                }
                guard step == .swiping else { return false }
                onMove(travel.width)
                return true
            case .coasting:
                if event.momentumPhase.contains(.ended) { step = .waiting }
                return !event.momentumPhase.isEmpty
            }
        }
    }
}
