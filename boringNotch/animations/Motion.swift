//
//  Motion.swift
//  boringNotch
//
//  The notch's shared animations, so everything moves alike.
//

import SwiftUI

enum Motion {
    static let open = Animation.spring(duration: 0.48, bounce: 0.2)
    static let close = Animation.spring(duration: 0.36, bounce: 0)
    static let tab = Animation.spring(duration: 0.42, bounce: 0.14)
    /// What makes room for something new, out of the way before the two can be read over each other.
    static let leave = Animation.smooth(duration: 0.2)
    static let quick = Animation.spring(duration: 0.24, bounce: 0.1)

    /// Something small answering the pointer.
    static let hover = Animation.spring(duration: 0.3, bounce: 0.3)
    static let press = Animation.spring(duration: 0.14, bounce: 0)
    /// A pressed control springing back.
    static let release = Animation.spring(duration: 0.38, bounce: 0.45)
    /// Levels, colours and pictures easing to a new value.
    static let value = Animation.smooth(duration: 0.35)

    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// Pages move sideways in the direction of the tab that was chosen. They keep their size: a list that is put in place
/// while it's drawn smaller stays scrolled by a few points.
struct TabSlide: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        // Read when the move happens: the page that leaves was drawn before the direction was known.
        let direction = MainActor.assumeIsolated { BoringViewCoordinator.shared.tabDirection }
        let distance: CGFloat = Motion.isReduced ? 0 : 70 * direction
        content
            .offset(x: phase == .willAppear ? distance : phase == .didDisappear ? -distance : 0)
            .blur(radius: phase.isIdentity ? 0 : 6)
            .opacity(phase.isIdentity ? 1 : 0)
    }

    static var transition: AnyTransition { .quickLeave(TabSlide()) }
}

extension AnyTransition {
    static func quickLeave(_ transition: some Transition) -> AnyTransition {
        .asymmetric(insertion: AnyTransition(transition).animation(Motion.tab), removal: AnyTransition(transition).animation(Motion.leave))
    }
}

/// The open notch's content settles down out of the camera area.
struct NotchReveal: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .scaleEffect(phase.isIdentity || Motion.isReduced ? 1 : 0.9, anchor: .top)
            .offset(y: phase.isIdentity || Motion.isReduced ? 0 : -14)
            .blur(radius: phase.isIdentity ? 0 : 10)
            .opacity(phase.isIdentity ? 1 : 0)
    }

    /// Content leaves faster than the notch shrinks, so it is never squeezed.
    static var transition: AnyTransition {
        .asymmetric(
            insertion: AnyTransition(NotchReveal()).animation(Motion.open.delay(0.04)),
            removal: AnyTransition(NotchReveal()).animation(.easeOut(duration: 0.14)))
    }
}

/// Something beside the main content comes in from its own side.
struct SideSlide: Transition {
    var distance: CGFloat = 28

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .offset(x: phase.isIdentity || Motion.isReduced ? 0 : distance)
            .blur(radius: phase.isIdentity ? 0 : 6)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

/// Buttons sink a little under the pointer and spring back.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        configuration.label
            .scaleEffect(isPressed && !Motion.isReduced ? scale : 1)
            .opacity(isPressed ? 0.8 : 1)
            .animation(isPressed ? Motion.press : Motion.release, value: isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
    static func pressable(_ scale: CGFloat) -> PressableButtonStyle { PressableButtonStyle(scale: scale) }
}

private struct Cascade: ViewModifier {
    let index: Int
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        content
            .offset(y: hasArrived || Motion.isReduced ? 0 : 9)
            .blur(radius: hasArrived ? 0 : 3)
            .opacity(hasArrived ? 1 : 0)
            .onAppear {
                // Long lists shouldn't keep anyone waiting for the last rows.
                withAnimation(Motion.open.delay(0.03 + 0.035 * Double(min(index, 7)))) { hasArrived = true }
            }
    }
}

extension View {
    /// The parts of a page arrive one shortly after the other.
    func cascade(_ index: Int) -> some View { modifier(Cascade(index: index)) }

    /// Rows shrink and fade slightly where a list scrolls out of sight.
    func softScrollEdges(_ axis: Axis = .vertical) -> some View {
        scrollTransition(.interactive, axis: axis) { content, phase in
            content.scaleEffect(phase.isIdentity ? 1 : 0.94).opacity(phase.isIdentity ? 1 : 0.35)
        }
    }
}
