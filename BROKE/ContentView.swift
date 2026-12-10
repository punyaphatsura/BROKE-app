// BROKE/ContentView.swift
import SwiftUI

struct ContentView: View {
    @State private var selectedTab = 0
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView()
                .tag(0)

            NavigationStack {
                AnalyticsView()
            }
            .tag(1)

            SettingsView()
                .tag(2)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea(.container, edges: .bottom)  // top safe area respected; bottom ignored for full-bleed
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassTabBar(selectedTab: $selectedTab)
                .padding(.bottom, 8)
        }
        .background(theme.bg.ignoresSafeArea())
        .tint(theme.accent)
        .toastHost()
        .overlay { CelebrationLayer() }
        .geminiLowCreditAlert()
    }
}

#Preview {
    ContentView()
        .environmentObject(TransactionStore())
        .environmentObject(CardStore())
        .environmentObject(PhotoService())
        .environmentObject(ThemeManager())
        .environmentObject(FeedbackCenter())
        .environmentObject(GeminiCreditStore())
}
