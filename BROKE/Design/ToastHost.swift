// BROKE/Design/ToastHost.swift
import SwiftUI

private struct ToastHost: ViewModifier {
    @EnvironmentObject var feedback: FeedbackCenter
    @EnvironmentObject var theme: ThemeManager

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let text = feedback.toast {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().fill(theme.accent)
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(theme.onAccent)
                        }
                        .frame(width: 30, height: 30)
                        Text(text)
                            .font(.jakarta(14, .semibold))
                            .contentTransition(.opacity)
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 16)
                    .padding(.vertical, 6)
                    .foregroundStyle(theme.bg)
                    .background(Capsule().fill(theme.ink))
                    .shadow(color: .black.opacity(0.2), radius: 16, y: 10)
                    .padding(.bottom, 108)
                    .reducibleTransition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .combine)
                }
            }
            .onChange(of: feedback.toast) { _, text in
                if let text { AccessibilityNotification.Announcement(text).post() }
            }
            .sensoryFeedback(trigger: feedback.haptic) { _, new in
                switch new?.kind {
                case .success: return .success
                case .warning: return .warning
                case .light: return .impact(weight: .light)
                case nil: return nil
                }
            }
    }
}

extension View {
    /// Shows FeedbackCenter toasts above the tab bar and plays its haptics.
    func toastHost() -> some View {
        modifier(ToastHost())
    }
}
