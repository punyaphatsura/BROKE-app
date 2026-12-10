//
//  CardPromoListView.swift
//  BROKE
//

import SwiftUI

/// "โปรเดือนนี้": one section per active card, then the inactive cards and "+ เพิ่มบัตร".
struct CardPromoListView: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var refresher: PromoRefresher
    @EnvironmentObject var theme: ThemeManager
    @State private var editing: CreditCard?
    @State private var isAdding = false

    var body: some View {
        let now = Date()
        let inactive = cardStore.cards.filter { !$0.isActive }
        VStack(alignment: .leading, spacing: 14) {
            Text("โปรเดือนนี้")
                .font(.jakarta(17, .bold))
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 4)
                .padding(.top, 8)
            ForEach(cardStore.cards.filter(\.isActive)) { card in
                section(card, now: now)
            }
            if !inactive.isEmpty {
                BezelCard {
                    DisclosureGroup {
                        ForEach(inactive) { card in
                            Button { editing = card } label: {
                                HStack(spacing: 12) {
                                    thumb(card)
                                    Text(card.name).font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink)
                                    Spacer(minLength: 0)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } label: {
                        Text("ปิดใช้งาน \(inactive.count) ใบ").font(.jakarta(14, .semibold)).foregroundStyle(theme.muted)
                    }
                    .tint(theme.muted)
                }
            }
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
        .sheet(isPresented: $isAdding) { CardEditForm(card: CreditCard(name: "", searchName: ""), isNew: true) }
    }

    // MARK: - Card section

    private func section(_ card: CreditCard, now: Date) -> some View {
        let info = cardStore.fetchInfo[card.id]
        let isThisMonth = info?.month == CardStore.monthKey(now)
        let listed = cardStore.listedRules(for: card.id, on: now)
        let hidden = cardStore.hiddenRules(for: card.id, on: now)
        return BezelCard {
            VStack(alignment: .leading, spacing: 0) {
                header(card)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(listed) { rule in
                        row(rule, action: "ซ่อน") { cardStore.hideRule(id: rule.id) }
                    }
                }
                .opacity(isThisMonth ? 1 : 0.55)
                if isThisMonth && listed.isEmpty {
                    Text("ไม่พบโปรเดือนนี้").font(.jakarta(13)).foregroundStyle(theme.muted).padding(.top, 10)
                }
                if !hidden.isEmpty {
                    DisclosureGroup {
                        ForEach(hidden) { rule in
                            row(rule, action: "แสดง") { cardStore.unhideRule(id: rule.id) }
                        }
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

    private func header(_ card: CreditCard) -> some View {
        HStack(spacing: 12) {
            Button { editing = card } label: {
                HStack(spacing: 12) {
                    thumb(card)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.name).font(.jakarta(15, .bold)).foregroundStyle(theme.ink).lineLimit(1)
                        if let sub = subline(card) {
                            Text(sub).font(.jakarta(12.5)).foregroundStyle(theme.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
    }

    /// "ปกติคืน 1% · ตัดรอบวันที่ 25": the card's everything-else base rate and statement day, when known.
    private func subline(_ card: CreditCard) -> String? {
        let base = cardStore.approvedRules.first {
            $0.cardId == card.id && $0.kind == .base && $0.spendCategory == .other && $0.merchants.isEmpty
        }
        let rate = base.flatMap { CardRewards.ratePercent($0, card: card) }
        let parts = [rate.map { "ปกติคืน \(CardFormat.rate($0))" }, card.statementDay.map { "ตัดรอบวันที่ \($0)" }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func thumb(_ card: CreditCard) -> some View {
        if let asset = card.artAssetName {
            Image(decorative: asset).resizable().scaledToFill()
                .frame(width: 42, height: 27)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "1D2A55"), Color(hex: "0D1328")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 42, height: 27)
        }
    }

    // MARK: - Rule row

    private func row(_ rule: CardRule, action: String, perform: @escaping () -> Void) -> some View {
        let name = rule.merchants.isEmpty ? rule.spendCategory.thaiName : rule.merchants.joined(separator: ", ")
        var pieces: [String] = []
        if rule.kind == .info, !rule.note.isEmpty { pieces.append(rule.note) }
        if let to = rule.validTo { pieces.append("ถึง \(CardFormat.dayMonth(to))") }
        if let id = rule.capGroupId, let cap = cardStore.capGroups.first(where: { $0.id == id }) {
            pieces.append("สูงสุด \(CardFormat.num(cap.rewardCapTHB))฿/รอบ")
        }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let reward = rewardText(rule) {
                    Text("\(name) \(Text(reward).foregroundStyle(theme.accentText))")
                        .font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink)
                } else {
                    Text(name).font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink)
                }
                if rule.requiresRegistration || !pieces.isEmpty {
                    HStack(spacing: 0) {
                        if rule.requiresRegistration {
                            Text("ต้องลงทะเบียน").foregroundStyle(theme.warnFg)
                            if !pieces.isEmpty { Text(" · ") }
                        }
                        Text(pieces.joined(separator: " · "))
                    }
                    .font(.jakarta(12.5))
                    .foregroundStyle(theme.muted)
                }
            }
            Spacer(minLength: 0)
            Button(action, action: perform)
                .font(.jakarta(13))
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
                .contentShape(Capsule())
                .frame(minHeight: 44)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func rewardText(_ rule: CardRule) -> String? {
        switch rule.reward {
        case .cashbackPercent(let v)?: return "คืน \(CardFormat.num(v))%"
        case .pointsPerTHB(let v)?: return "x\(CardFormat.num(v)) แต้ม/บาท"
        case nil: return nil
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
