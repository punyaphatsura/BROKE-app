//
//  BROKEApp.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import SwiftUI
import FirebaseCore
import FirebaseAppCheck

class AppDelegate: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
    // shortcut: debug provider on all devices because App Attest needs a paid Apple Developer account.
    // Each device logs "Firebase App Check debug token: '...'" on first launch; register it in Firebase console > App Check.
    // Upgrade to AppAttestProvider if this app is ever distributed.
    FontRegistrar.registerAll()
    AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
    FirebaseApp.configure()
    return true
  }

  func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
    return .portrait
  }
}

@main
struct BROKEApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate

    @StateObject var transactionStore = TransactionStore()
    @StateObject var cardStore: CardStore
    @StateObject var promoRefresher: PromoRefresher
    @StateObject var photoService = PhotoService()
    @StateObject var themeManager = ThemeManager()
    @StateObject var feedback = FeedbackCenter()
    @StateObject var geminiCredit = GeminiCreditStore.shared
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    init() {
        // One CardStore and one PromoRefresher for the app's life: the refresher spends Gemini credit.
        let store = CardStore()
        _cardStore = StateObject(wrappedValue: store)
        _promoRefresher = StateObject(wrappedValue: PromoRefresher(cardStore: store))
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if hasCompletedOnboarding || transactionStore.hadDataAtLaunch {
                    ContentView()
                        .reducibleTransition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    WelcomeView { hasCompletedOnboarding = true }
                        .transition(.opacity)
                }
            }
            .motion(Motion.gentle, value: hasCompletedOnboarding || transactionStore.hadDataAtLaunch)
            .preferredColorScheme(themeManager.preferredColorScheme)
            .environmentObject(transactionStore)
            .environmentObject(cardStore)
            .environmentObject(promoRefresher)
            .environmentObject(photoService)
            .environmentObject(themeManager)
            .environmentObject(feedback)
            .environmentObject(geminiCredit)
        }
    }
}
