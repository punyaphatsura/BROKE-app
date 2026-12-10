// BROKE/Views/BottomTabBar.swift
import SwiftUI

/// Floating glass pill. The selected tab is an ink capsule that morphs between positions.
struct GlassTabBar: View {
    @Binding var selectedTab: Int
    @EnvironmentObject var theme: ThemeManager
    @Namespace private var ns

    private struct TabItem {
        let tag: Int
        let label: String
        let icon: String
    }

    private let items: [TabItem] = [
        TabItem(tag: 0, label: "Home", icon: "house"),
        TabItem(tag: 1, label: "Insights", icon: "chart.pie"),
        TabItem(tag: 2, label: "Cards", icon: "creditcard"),
        TabItem(tag: 3, label: "Me", icon: "person"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.tag) { item in
                let selected = selectedTab == item.tag
                Button {
                    guard !selected else { return }
                    withMotion { selectedTab = item.tag }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: selected ? item.icon + ".fill" : item.icon)
                            .font(.system(size: 19, weight: .medium))
                            .contentTransition(.symbolEffect(.replace))
                        if selected {
                            Text(item.label)
                                .font(.jakarta(14, .semibold))
                                .lineLimit(1)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, selected ? 18 : 0)
                    .frame(minWidth: 48, minHeight: 48)
                    .foregroundStyle(selected ? theme.bg : theme.muted)
                    .background {
                        if selected {
                            Capsule().fill(theme.ink).matchedGeometryEffect(id: "tabPill", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(6)
        .background(Capsule().fill(.ultraThinMaterial))
        .background(Capsule().fill(theme.glass))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 20, y: 12)
        .sensoryFeedback(.selection, trigger: selectedTab)
        // The bar floats over content; past xxLarge it would cover the list, and VoiceOver reads the labels anyway.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
