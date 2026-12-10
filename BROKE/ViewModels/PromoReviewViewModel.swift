//
//  PromoReviewViewModel.swift
//  BROKE
//

import Foundation

@MainActor
final class PromoReviewViewModel: ObservableObject {
    enum CardState: Equatable {
        case loading
        case failed(String)
        case loaded(PromoFetch)
    }

    typealias FetchClosure = (CreditCard, Bool) async throws -> PromoFetch

    @Published var states: [UUID: CardState] = [:]
    @Published var approved: Set<UUID> = []

    let cardStore: CardStore
    private let fetcher: FetchClosure

    init(cardStore: CardStore,
         fetch: @escaping FetchClosure = { card, includeBase in
             try await CardPromoService().fetch(card: card, includeBase: includeBase, month: Date())
         }) {
        self.cardStore = cardStore
        self.fetcher = fetch
    }

    var activeCards: [CreditCard] { cardStore.cards.filter(\.isActive) }

    // MARK: - Fetching

    /// No-op once any card has a state, so a second call cannot bill a second fetch.
    func start() {
        guard states.isEmpty else { return }
        Task { await load() }
    }

    @discardableResult
    func retry(_ cardId: UUID) -> Task<Void, Never>? {
        if case .loading = states[cardId] { return nil }
        states[cardId] = .loading
        return Task { await reload(cardId) }
    }

    /// Fetches every active card concurrently.
    func load() async {
        let cards = activeCards
        for card in cards { states[card.id] = .loading }
        await withTaskGroup(of: Void.self) { group in
            for card in cards { group.addTask { await self.reload(card.id) } }
        }
    }

    func reload(_ cardId: UUID) async {
        guard let card = cardStore.cards.first(where: { $0.id == cardId }) else { return }
        states[cardId] = .loading
        let includeBase = !hasApprovedBase(cardId)
        do {
            states[cardId] = .loaded(try await fetcher(card, includeBase))
        } catch {
            states[cardId] = .failed(error.localizedDescription)
        }
    }

    private func hasApprovedBase(_ cardId: UUID) -> Bool {
        cardStore.approvedRules.contains { $0.cardId == cardId && $0.kind == .base }
    }

    // MARK: - Review

    func issue(for rule: CardRule, in fetch: PromoFetch) -> String? {
        CardPromoService.validationIssue(rule,
                                         unknownCategory: fetch.unknownCategoryRuleIds.contains(rule.id),
                                         unknownKind: fetch.unknownKindRuleIds.contains(rule.id))
    }

    func isDuplicate(_ rule: CardRule) -> Bool { cardStore.isDuplicateOfApproved(rule) }

    func approveAll(_ cardId: UUID) {
        guard case .loaded(let fetch) = states[cardId] else { return }
        for rule in fetch.rules where issue(for: rule, in: fetch) == nil && !isDuplicate(rule) {
            approved.insert(rule.id)
        }
    }

    func toggle(_ ruleId: UUID) {
        if approved.contains(ruleId) { approved.remove(ruleId) } else { approved.insert(ruleId) }
    }

    /// Replaces the rule in its card's fetch, keeping the cap group unchanged.
    func update(_ rule: CardRule) {
        mutateFetch(containing: rule.id) { fetch in
            guard let i = fetch.rules.firstIndex(where: { $0.id == rule.id }) else { return }
            fetch.rules[i] = rule
            fetch.unknownKindRuleIds.remove(rule.id)
            fetch.unknownCategoryRuleIds.remove(rule.id)
            if issue(for: rule, in: fetch) != nil { approved.remove(rule.id) }
        }
    }

    /// Replaces the rule and sets its cap (nil removes it). The owner has fixed the rule, so its unknown flags clear.
    func update(_ rule: CardRule, capTHB: Double?) {
        var edited = rule
        mutateFetch(containing: rule.id) { fetch in
            if let cap = capTHB {
                let oldId = edited.capGroupId
                let oldCap = oldId.flatMap { id in (fetch.capGroups + cardStore.capGroups).first { $0.id == id }?.rewardCapTHB }
                let shared = oldId.map { id in
                    fetch.rules.contains { $0.id != edited.id && $0.capGroupId == id }
                        || cardStore.rules.contains { $0.cardId == fetch.cardId && $0.id != edited.id && $0.capGroupId == id }
                } ?? false
                let id = (shared && oldCap != cap)
                    ? "\(fetch.cardId.uuidString)-review-\(edited.id.uuidString)"
                    : (oldId ?? "review-\(edited.id.uuidString)")
                edited.capGroupId = id
                if let g = fetch.capGroups.firstIndex(where: { $0.id == id }) {
                    fetch.capGroups[g].rewardCapTHB = cap
                } else {
                    fetch.capGroups.append(CapGroup(id: id, cardId: fetch.cardId, rewardCapTHB: cap))
                }
            } else {
                edited.capGroupId = nil
            }
        }
        update(edited)
    }

    func delete(_ ruleId: UUID) {
        mutateFetch(containing: ruleId) { $0.rules.removeAll { $0.id == ruleId } }
        approved.remove(ruleId)
    }

    private func mutateFetch(containing ruleId: UUID, _ body: (inout PromoFetch) -> Void) {
        for (cardId, state) in states {
            if case .loaded(var fetch) = state, fetch.rules.contains(where: { $0.id == ruleId }) {
                body(&fetch)
                states[cardId] = .loaded(fetch)
                return
            }
        }
    }

    var hasFailure: Bool {
        states.values.contains { if case .failed = $0 { return true }; return false }
    }

    /// Whether finishing would seed this card's statement day / point value (no approved base yet).
    func seedsCardFields(_ fetch: PromoFetch) -> Bool {
        (fetch.statementDay != nil || fetch.pointValueTHB != nil) && !hasApprovedBase(fetch.cardId)
    }

    func finish(now: Date = Date()) {
        for (_, state) in states {
            guard case .loaded(let fetch) = state else { continue }
            let valid = Set(fetch.rules.filter { issue(for: $0, in: fetch) == nil }.map(\.id))
            cardStore.applyReview(fetch, approvedIds: approved.intersection(valid),
                                  applyCardFields: seedsCardFields(fetch), now: now)
        }
        let allLoaded = !states.values.contains { if case .loaded = $0 { return false }; return true }
        if allLoaded && !states.isEmpty { cardStore.markRefreshed(month: Self.monthKey(now)) }
    }

    static func monthKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM"
        return f.string(from: date)
    }

    // MARK: - Description

    func describe(_ rule: CardRule, in fetch: PromoFetch) -> String {
        let card = cardStore.cards.first { $0.id == fetch.cardId }
        return Self.describe(rule, card: card ?? CreditCard(name: "", searchName: ""),
                             capGroups: fetch.capGroups + cardStore.capGroups)
    }

    static func describe(_ rule: CardRule, card: CreditCard, capGroups: [CapGroup] = []) -> String {
        if rule.kind == .info { return rule.note }
        var parts: [String] = []
        parts.append(rule.merchants.isEmpty ? rule.spendCategory.thaiName : rule.merchants.joined(separator: ", "))
        var reward: String?
        switch rule.reward {
        case .cashbackPercent(let v)?: reward = "เงินคืน \(num(v))%"
        case .pointsPerTHB(let v)?: reward = "x\(num(v)) แต้ม/บาท"
        case nil: break
        }
        if rule.stacksOnBase { reward = [reward, "เพิ่มจากปกติ"].compactMap { $0 }.joined(separator: " ") }
        if let reward { parts.append(reward) }
        if let id = rule.capGroupId, let cap = capGroups.first(where: { $0.id == id }) {
            parts.append("สูงสุด \(num(cap.rewardCapTHB))฿/รอบ")
        }
        if let min = rule.minSpendPerTxn { parts.append("ขั้นต่ำ \(num(min))฿") }
        if rule.requiresRegistration { parts.append("ต้องลงทะเบียน") }
        return parts.joined(separator: " · ")
    }

    static func num(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(v)
    }
}
