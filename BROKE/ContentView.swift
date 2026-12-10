// BROKE/ContentView.swift
import SwiftUI

struct ContentView: View {
    @State private var selectedTab = 0
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var refresher: PromoRefresher
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(openCards: { withMotion { selectedTab = 2 } })
                .tag(0)

            NavigationStack {
                AnalyticsView()
            }
            .tag(1)

            CardsTabView()
                .tag(2)

            SettingsView()
                .tag(3)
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
        .task { await refresher.runAutomatic() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresher.runAutomatic() } }
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(PromoRefresher(cardStore: CardStore(defaults: UserDefaults(suiteName: "preview")!), autoFetchDisabled: true))
        .environmentObject(TransactionStore())
        .environmentObject(CardStore())
        .environmentObject(PhotoService())
        .environmentObject(ThemeManager())
        .environmentObject(FeedbackCenter())
        .environmentObject(GeminiCreditStore())
}
