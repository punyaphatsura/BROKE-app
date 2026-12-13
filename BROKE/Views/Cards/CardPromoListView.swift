//
//  CardPromoListView.swift
//  BROKE
//

import SwiftUI

/// The card pager loops: three copies of the cards, starting in the middle, and a settled swipe outside
/// the middle copy jumps to the same card in it. One card does not loop.
enum CardLoop {
    static func slots(count: Int) -> Int { count > 1 ? count * 3 : count }
    static func start(count: Int) -> Int { count > 1 ? count : 0 }
    static func card(at slot: Int, count: Int) -> Int { count > 0 ? slot % count : 0 }

    /// The middle-copy slot showing the same card, or nil when `slot` is already there.
    static func recentered(_ slot: Int, count: Int) -> Int? {
        guard count > 1, !(count..<2 * count).contains(slot) else { return nil }
        return count + slot % count
    }
}

/// Swipe through the active cards; the selected card's promos show below, then inactive cards and "+ เพิ่มบัตร".
struct CardPromoListView: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var refresher: PromoRefresher
    @EnvironmentObject var theme: ThemeManager
    /// The pager's slot; the card is `CardLoop.card(at:count:)`.
    @State private var slot: Int?
    @State private var editing: CreditCard?
    @State private var isAdding = false
    @State private var detail: CardRule?

    private static let artSize = CGSize(width: 276, height: 174)

    var body: some View {
        let now = Date()
        let active = cardStore.cards.filter(\.isActive)
        let inactive = cardStore.cards.filter { !$0.isActive }
        let current = active.isEmpty ? nil : active[CardLoop.card(at: slot ?? 0, count: active.count)]
        VStack(spacing: 14) {
            if let current {
                VStack(spacing: 12) {
                    pager(active)
                    if active.count > 1 { dots(active, current: current) }
                    title(current)
                }
                panel(current, now: now)
                Text("แตะโปรเพื่อดูเงื่อนไขเต็ม")
                    .font(.jakarta(12.5))
                    .foregroundStyle(theme.muted)
            }
            if !inactive.isEmpty { inactiveList(inactive) }
            Button { isAdding = true } label: {
                Text("+ เพิ่มบัตร")
                    .font(.jakarta(14.5, .semibold))
                    .foregroundStyle(theme.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .overlay(Capsule().strokeBorder(theme.ring, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .sheet(item: $editing) { CardEditForm(card: $0, isNew: false) }
        .addCardFlow(isPresented: $isAdding)
        .sheet(item: $detail) { PromoDetailSheet(rule: $0) }
    }

    // MARK: - Pager

    private func pager(_ cards: [CreditCard]) -> some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(Array(0..<CardLoop.slots(count: cards.count)), id: \.self) { slot in
                        let card = cards[CardLoop.card(at: slot, count: cards.count)]
                        Button { editing = card } label: { CardArtView(card: card, size: Self.artSize) }
                            .buttonStyle(PressableStyle())
                            .scrollTransition { content, phase in
                                content.opacity(phase.isIdentity ? 1 : 0.45).scaleEffect(phase.isIdentity ? 1 : 0.9)
                            }
                            .accessibilityLabel(card.name)
                            .accessibilityHint("แตะเพื่อแก้ไขบัตร ปัดซ้ายขวาเพื่อเปลี่ยนบัตร")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollPosition(id: $slot)
            .onScrollPhaseChange { _, phase in
                guard phase == .idle, let s = slot, let middle = CardLoop.recentered(s, count: cards.count) else { return }
                var jump = SwiftUI.Transaction()
                jump.disablesAnimations = true
                withTransaction(jump) { slot = middle }
            }
            .onAppear { if slot == nil { slot = CardLoop.start(count: cards.count) } }
            .onChange(of: cards.count) { _, count in slot = CardLoop.start(count: count) }
            .contentMargins(.horizontal, max(0, (geo.size.width - Self.artSize.width) / 2), for: .scrollContent)
        }
        .frame(height: Self.artSize.height + 12)
        .padding(.horizontal, -16)
    }

    private func dots(_ cards: [CreditCard], current: CreditCard) -> some View {
        HStack(spacing: 6) {
            ForEach(cards) { card in
                Capsule()
                    .fill(card.id == current.id ? theme.ink : theme.ink.opacity(0.22))
                    .frame(width: card.id == current.id ? 18 : 6, height: 6)
            }
        }
        .animation(Motion.press, value: current.id)
        .accessibilityHidden(true)
    }

    private func title(_ card: CreditCard) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                Text(card.name).font(.jakarta(18, .bold)).foregroundStyle(theme.ink).lineLimit(1)
                switch refresher.states[card.id] {
                case .loading?:
                    ProgressView()
                case .failed?:
                    Button("ลองใหม่") { Task { await refresher.retry(card.id) } }
                        .font(.jakarta(13, .semibold))
                        .foregroundStyle(theme.accentText)
                        .frame(minHeight: 44)
                        .disabled(refresher.isRunning)
                default:
                    EmptyView()
                }
            }
            if let sub = PromoLine.cardSubline(card: card, base: everydayBase(card)) {
                Text(sub).font(.jakarta(13)).foregroundStyle(theme.muted).lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func everydayBase(_ card: CreditCard) -> CardRule? {
        cardStore.approvedRules.first {
            $0.cardId == card.id && $0.kind == .base && $0.spendCategory == .other && $0.merchants.isEmpty
        }
    }

    // MARK: - Promo panel

    private func panel(_ card: CreditCard, now: Date) -> some View {
        let info = cardStore.fetchInfo[card.id]
        let isThisMonth = info?.month == CardStore.monthKey(now)
        let monthly = cardStore.listedRules(for: card.id, on: now)
        let hidden = cardStore.hiddenRules(for: card.id, on: now)
        // Merchant and category rates first; the everyday rate last.
        let always = cardStore.approvedRules
            .filter { $0.cardId == card.id && $0.kind == .base && CardRewards.isValid($0, on: now) }
            .sorted { !isEveryday($0) && isEveryday($1) }
        return BezelCard {
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle("โปรเดือนนี้")
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(monthly) { row($0, now: now, accent: true) }
                }
                .opacity(isThisMonth ? 1 : 0.55)
                if monthly.isEmpty {
                    Text(isThisMonth ? "เดือนนี้ไม่มีโปรพิเศษ" : "ยังไม่ได้หาโปรเดือนนี้")
                        .font(.jakarta(14)).foregroundStyle(theme.muted).padding(.vertical, 8)
                }
                if !always.isEmpty {
                    sectionTitle("ได้ตลอด").padding(.top, 10)
                    ForEach(always) { row($0, now: now, accent: false) }
                }
                if !hidden.isEmpty {
                    DisclosureGroup {
                        ForEach(hidden) { row($0, now: now, accent: false) }
                    } label: {
                        Text("ซ่อนไว้ \(hidden.count) รายการ").font(.jakarta(13)).foregroundStyle(theme.muted)
                    }
                    .tint(theme.muted)
                    .padding(.top, 10)
                }
                if let info { sources(info) }
            }
        }
    }

    private func isEveryday(_ rule: CardRule) -> Bool { rule.spendCategory == .other && rule.merchants.isEmpty }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.jakarta(13, .semibold))
            .foregroundStyle(theme.muted)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ rule: CardRule, now: Date, accent: Bool) -> some View {
        let line = PromoLine.make(rule, capGroups: cardStore.capGroups, now: now)
        return Button { detail = rule } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.place).font(.jakarta(15, .semibold)).foregroundStyle(theme.ink).lineLimit(2)
                    if line.needsRegistration || !line.condition.isEmpty {
                        conditionText(line).font(.jakarta(12.5)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let amount = line.amount {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(amount.value)
                            .font(.jakarta(17, .heavy))
                            .foregroundStyle(accent ? theme.accentText : theme.ink)
                        Text(amount.per).font(.jakarta(12)).foregroundStyle(theme.muted)
                    }
                    .lineLimit(1)
                    .fixedSize()
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 11)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func conditionText(_ line: PromoLine) -> Text {
        let tag = line.needsRegistration ? Text("ต้องลงทะเบียน").foregroundStyle(theme.warnFg) : Text("")
        let gap = line.needsRegistration && !line.condition.isEmpty ? " · " : ""
        return Text("\(tag)\(gap)\(line.condition)").foregroundStyle(theme.muted)
    }

    // MARK: - Inactive cards

    private func inactiveList(_ cards: [CreditCard]) -> some View {
        BezelCard {
            DisclosureGroup {
                ForEach(cards) { card in
                    Button { editing = card } label: {
                        HStack(spacing: 12) {
                            CardArtView(card: card, size: CGSize(width: 42, height: 27))
                            Text(card.name).font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } label: {
                Text("ปิดใช้งาน \(cards.count) ใบ").font(.jakarta(14, .semibold)).foregroundStyle(theme.muted)
            }
            .tint(theme.muted)
        }
    }

    // MARK: - Sources

    @ViewBuilder
    private func sources(_ info: CardFetchInfo) -> some View {
        // Grounding puts the domain in `title`; `uri` is a redirect. One chip per label, first kept.
        var seen = Set<String>()
        let links = info.sources.compactMap { source -> (label: String, url: URL)? in
            guard let url = URL(string: source.uri) else { return nil }
            let host = url.host ?? ""
            let label = source.title.isEmpty ? (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) : source.title
            guard !label.isEmpty, seen.insert(label).inserted else { return nil }
            return (label, url)
        }
        if !links.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("ที่มา").font(.jakarta(12.5)).foregroundStyle(theme.muted)
                    ForEach(links, id: \.label) { link in
                        Link(destination: link.url) {
                            Text(link.label)
                                .font(.jakarta(12.5))
                                .foregroundStyle(theme.accentText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(theme.pillBg))
                        }
                    }
                }
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
            .padding(.top, 10)
        }
        if let html = info.searchSuggestionsHTML, !html.isEmpty {
            SearchSuggestionsView(html: html).frame(height: 60).padding(.top, 8)
        }
    }
}

/// A card's bundled or downloaded art, or a plain navy card with its name when it has none.
struct CardArtView: View {
    let card: CreditCard
    let size: CGSize

    var body: some View {
        let radius = size.width * 0.05
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if let asset = card.artAssetName {
                Image(decorative: asset).resizable().scaledToFill()
            } else if let art = CardArtStore.shared.image(for: card.id) {
                Image(uiImage: art).resizable().scaledToFill().accessibilityHidden(true)
            } else {
                LinearGradient(colors: [Color(hex: "1D2A55"), Color(hex: "0D1328")],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(alignment: .bottomLeading) {
                        if size.width > 100 {
                            Text(card.shortName)
                                .font(.jakarta(15, .bold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(16)
                        }
                    }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(size.width > 100 ? 0.45 : 0), radius: 14, y: 10)
    }
}

/// Full detail of one promo: its name, every merchant, how to register, every condition, the note, its page, and hide or show.
struct PromoDetailSheet: View {
    let rule: CardRule
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let line = PromoLine.make(rule, capGroups: cardStore.capGroups, now: Date())
        let card = cardStore.cards.first { $0.id == rule.cardId }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let card { Text(card.name).font(.jakarta(13)).foregroundStyle(theme.muted) }
                        Text(rule.title ?? (rule.merchants.isEmpty ? line.place : rule.merchants.joined(separator: ", ")))
                            .font(.jakarta(20, .bold)).foregroundStyle(theme.ink)
                        if let amount = line.amount {
                            Text("\(amount.value) \(amount.per)")
                                .font(.jakarta(17, .heavy)).foregroundStyle(theme.accentText)
                        }
                    }
                    if rule.title != nil && !rule.merchants.isEmpty {
                        detailBlock("ร้านที่ร่วม", rule.merchants.joined(separator: ", "))
                    }
                    if let how = rule.registrationHow {
                        detailBlock("วิธีลงทะเบียน", how)
                    }
                    let terms = conditions
                    if !terms.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(terms, id: \.self) { term in
                                Label(term, systemImage: "checkmark")
                                    .font(.jakarta(14))
                                    .foregroundStyle(term == Self.registration ? theme.warnFg : theme.ink)
                            }
                        }
                    }
                    // A blank line before each bold section line ("**ได้อะไร**"); item lines start with "• ".
                    if let details = rule.details?.replacingOccurrences(of: "\n**", with: "\n\n**"),
                       let styled = try? AttributedString(markdown: details, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                        // Bold section lines and amounts, "[n]" links to the page each fact came from.
                        Text(styled)
                            .font(.jakarta(14))
                            .foregroundStyle(theme.ink)
                            .lineSpacing(4)
                            .tint(theme.accentText)
                            .textSelection(.enabled)
                    } else if !rule.note.isEmpty {
                        Text(rule.note).font(.jakarta(14)).foregroundStyle(theme.muted)
                    }
                    if let source = rule.sourceURL.flatMap(URL.init(string:)) {
                        Link("อ่านรายละเอียดเต็ม", destination: source)
                            .font(.jakarta(14, .semibold)).foregroundStyle(theme.accentText)
                    }
                    if rule.kind != .base {
                        let hidden = rule.status == .hidden
                        PillButton(hidden ? "แสดงโปรนี้" : "ซ่อนโปรนี้", systemImage: hidden ? "eye" : "eye.slash") {
                            if hidden { cardStore.unhideRule(id: rule.id) } else { cardStore.hideRule(id: rule.id) }
                            dismiss()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(theme.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("ปิด") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private static let registration = "ต้องลงทะเบียนก่อนใช้"

    /// A labelled block; the text can be selected, so an SMS code can be copied.
    private func detailBlock(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.jakarta(12.5, .semibold)).foregroundStyle(theme.muted)
            Text(text).font(.jakarta(14)).foregroundStyle(theme.ink).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.core2))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.ring, lineWidth: 1))
    }

    private var conditions: [String] {
        var terms: [String] = []
        if rule.requiresRegistration { terms.append(Self.registration) }
        if rule.redeemsPoints == true { terms.append("ต้องแลกคะแนนก่อนรับ") }
        if let weekdays = rule.weekdays { terms.append(PromoLine.days(weekdays)) }
        if rule.stacksOnBase { terms.append("ได้เพิ่มจากอัตราปกติ") }
        if let min = rule.minSpendPerTxn { terms.append("ขั้นต่ำ \(CardFormat.baht(min)) ต่อครั้ง") }
        if let id = rule.capGroupId, let cap = cardStore.capGroups.first(where: { $0.id == id }) {
            terms.append("ได้สูงสุด \(CardFormat.baht(cap.rewardCapTHB)) ต่อรอบบัตร")
        }
        switch (rule.validFrom, rule.validTo) {
        case let (from?, to?): terms.append("ใช้ได้ \(CardFormat.dayMonth(from)) – \(CardFormat.dayMonth(to))")
        case let (nil, to?): terms.append("ใช้ได้ถึง \(CardFormat.dayMonth(to))")
        default: break
        }
        return terms
    }
}
