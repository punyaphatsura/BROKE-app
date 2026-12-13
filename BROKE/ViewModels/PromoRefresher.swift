//
//  PromoRefresher.swift
//  BROKE
//

import Foundation
import Combine

/// Runs the automatic monthly promo fetch and manual refreshes, one card at a time.
@MainActor final class PromoRefresher: ObservableObject {
    enum CardRunState: Equatable { case loading, done(count: Int), failed(String) }
    typealias FetchClosure = (PromoFetchRequest) async throws -> PromoFetch

    @Published private(set) var states: [UUID: CardRunState] = [:]
    @Published private(set) var isRunning = false
    @Published private(set) var depleted = false

    private let cardStore: CardStore
    private let autoFetchDisabled: Bool
    private let fetch: FetchClosure

    nonisolated static var defaultAutoFetchDisabled: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || UserDefaults.standard.bool(forKey: "promoAutoFetchDisabled")
    }

    init(cardStore: CardStore,
         autoFetchDisabled: Bool = PromoRefresher.defaultAutoFetchDisabled,
         fetch: @escaping FetchClosure = { try await CardPromoService().fetch($0) }) {
        self.cardStore = cardStore
        self.autoFetchDisabled = autoFetchDisabled
        self.fetch = fetch
    }

    /// Active cards not fetched this month and not already attempted today, in cards order.
    func cardsDue(now: Date) -> [CreditCard] {
        let month = CardStore.monthKey(now), day = CardStore.dayKey(now)
        return cardStore.cards.filter {
            $0.isActive && cardStore.fetchInfo[$0.id]?.month != month && cardStore.attemptDays[$0.id] != day
        }
    }

    func runAutomatic(now: Date = .now) async {
        guard !autoFetchDisabled, !isRunning else { return }
        await run(cardsDue(now: now), now: now, automatic: true)
    }

    func refreshAll(now: Date = .now) async {
        guard !isRunning else { return }
        await run(cardStore.cards.filter(\.isActive), now: now, automatic: false)
    }

    func retry(_ cardId: UUID, now: Date = .now) async {
        guard !isRunning, let card = cardStore.cards.first(where: { $0.id == cardId }) else { return }
        await run([card], now: now, automatic: false)
    }

    /// The bank's own pages for the card: the card's page and the promotions page a fetch named, then the issuer pages
    /// its base rates and standing benefits (promos with no end date) came from, since a standing benefit is kept only
    /// from one. At most three.
    static func cardPages(_ card: CreditCard, rules: [CardRule]) -> [String] {
        var pages = [card.pageURL, card.promotionsPageURL].compactMap { $0 }
        for rule in rules where rule.cardId == card.id && (rule.kind == .base || rule.validTo == nil) {
            if let url = rule.sourceURL, CardPromoService.isIssuerPage(url), !pages.contains(url) { pages.append(url) }
        }
        return Array(pages.prefix(3))
    }

    func refreshCostTHB(costPerFetch: Double) -> Double {
        Double(cardStore.cards.filter(\.isActive).count) * costPerFetch
    }

    private func run(_ cards: [CreditCard], now: Date, automatic: Bool) async {
        guard !cards.isEmpty else { return }
        isRunning = true
        depleted = false
        for card in cards { states[card.id] = .loading }
        let day = CardStore.dayKey(now)
        for (index, card) in cards.enumerated() {
            let base = cardStore.approvedRules.filter { $0.cardId == card.id && $0.kind == .base }
            let includeBase = base.isEmpty
            let everyday = base.first { $0.spendCategory == .other && $0.merchants.isEmpty }?.reward
            let request = PromoFetchRequest(card: card, includeBase: includeBase, everyday: everyday,
                                            cardPages: Self.cardPages(card, rules: cardStore.rules), month: now)
            // Stamp first so a killed app does not bill the same card again on relaunch.
            if automatic { cardStore.markAttempted([card.id], day: day) }
            do {
                let result = try await fetch(request)
                cardStore.applyFetch(result, month: CardStore.monthKey(now), now: now)
                states[card.id] = .done(count: cardStore.listedRules(for: card.id, on: now).count)
            } catch {
                let message = error.localizedDescription
                states[card.id] = .failed(message)
                if message == SlipExtractionService.creditsDepletedMessage {
                    depleted = true
                    let rest = cards[(index + 1)...]
                    cardStore.markAttempted([card.id] + rest.map(\.id), day: day)
                    for other in rest { states[other.id] = nil }
                    break
                }
            }
        }
        isRunning = false
    }
}
