// BROKE/Design/SmoothSheet.swift
// Every sheet in the app goes through here: it zooms out of the view that opened it.
import SwiftUI

private struct SmoothSheetStyle: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var theme: ThemeManager
    let source: AnyHashable
    let namespace: Namespace.ID
    let detents: Set<PresentationDetent>

    func body(content: Content) -> some View {
        Group {
            if reduceMotion {
                content
            } else {
                content.navigationTransition(.zoom(sourceID: source, in: namespace))
            }
        }
        .presentationBackground(theme.bg)
        .presentationCornerRadius(40)
        .presentationDragIndicator(.visible)
        .presentationDetents(detents)
    }
}

/// Runs `body` once the sheet's dismissal has been applied and its zoom-back is under way,
/// so a change made in the sheet animates in behind it instead of landing in the same update.
@MainActor
func afterSheetDismiss(delay: Duration = .milliseconds(150), _ body: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(for: delay)
        body()
    }
}

private struct ZoomPush: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let source: AnyHashable
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.navigationTransition(.zoom(sourceID: source, in: namespace))
        }
    }
}

extension View {
    /// Navigation destination that zooms out of the tapped row (`.matchedTransitionSource(id:in:)`).
    func zoomPush(from source: some Hashable, in ns: Namespace.ID) -> some View {
        modifier(ZoomPush(source: AnyHashable(source), namespace: ns))
    }

    /// Sheet that zooms from the view marked `.matchedTransitionSource(id: source, in: ns)`.
    func smoothSheet<Content: View>(
        isPresented: Binding<Bool>,
        source: some Hashable,
        in ns: Namespace.ID,
        detents: Set<PresentationDetent> = [.large],
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let source = AnyHashable(source)
        return sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().modifier(SmoothSheetStyle(source: source, namespace: ns, detents: detents))
        }
    }

    func smoothSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        source: @escaping (Item) -> AnyHashable,
        in ns: Namespace.ID,
        detents: Set<PresentationDetent> = [.large],
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { value in
            content(value).modifier(SmoothSheetStyle(source: source(value), namespace: ns, detents: detents))
        }
    }
}
