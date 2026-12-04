// BROKE/Design/Motion.swift
// The only place animation curves are defined. Everything else uses these tokens.
import SwiftUI
import UIKit

enum Motion {
    /// Default: layout, insert/remove, expand.
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.86)
    /// Toggles, segmented thumbs, chips, tab pill.
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.9)
    /// Theme change, welcome to app, month swap.
    static let gentle = Animation.spring(response: 0.6, dampingFraction: 0.9)
    /// Button press scale.
    static let press = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)
    /// Reduce Motion substitute: still a change over time, never a cut.
    static let fade = Animation.easeInOut(duration: 0.2)

    /// One half of a continuous idle loop (bob, flap, twinkle) with a full cycle of `period` seconds.
    static func loop(period: Double) -> Animation {
        .easeInOut(duration: period / 2)
    }

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? fade : animation
    }
}

/// `withAnimation` that honours Reduce Motion.
@MainActor @discardableResult
func withMotion<R>(_ animation: Animation = Motion.spring, _ body: () throws -> R) rethrows -> R {
    try withAnimation(Motion.resolve(animation, reduceMotion: UIAccessibility.isReduceMotionEnabled), body)
}

extension AnyTransition {
    static var lift: AnyTransition {
        .opacity
            .combined(with: .scale(scale: 0.96, anchor: .top))
            .combined(with: .offset(y: 8))
    }

    static func monthSlide(forward: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .offset(x: forward ? 24 : -24).combined(with: .opacity),
            removal: .offset(x: forward ? -24 : 24).combined(with: .opacity)
        )
    }
}

private struct ReducibleTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let transition: AnyTransition

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : transition)
    }
}

private struct MotionAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V

    func body(content: Content) -> some View {
        content.animation(Motion.resolve(animation, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// Any transition, degraded to a cross-fade under Reduce Motion.
    func reducibleTransition(_ transition: AnyTransition) -> some View {
        modifier(ReducibleTransition(transition: transition))
    }

    func liftTransition() -> some View {
        modifier(ReducibleTransition(transition: .lift))
    }

    func monthSlideTransition(forward: Bool) -> some View {
        modifier(ReducibleTransition(transition: .monthSlide(forward: forward)))
    }

    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionAnimation(animation: animation, value: value))
    }

    func rollingNumber(_ value: Double) -> some View {
        contentTransition(.numericText(value: value))
    }
}
