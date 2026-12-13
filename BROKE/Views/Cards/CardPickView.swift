//
//  CardPickView.swift
//  BROKE
//

import SwiftUI

/// The answer to "which card at this shop": the pick with its reward and reason, the other cards, and the two fixes.
struct CardPickView: View {
    let pick: CardPicker.Pick
    let top: CardPicker.Option
    /// The bill amount the user typed, if any.
    let amount: Double?
    let onPin: () -> Void
    let onWrongShop: () -> Void
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    @State private var detail: CardRule?

    var body: some View {
        let now = Date()
        let line = PromoLine.make(top.rule, capGroups: cardStore.capGroups, now: now)
        VStack(alignment: .leading, spacing: 14) {
            Button { detail = pick.detailRule(for: top) } label: {
            BezelCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        CardArtView(card: top.card, size: CGSize(width: 132, height: 83))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ใช้ใบนี้").font(.jakarta(13)).foregroundStyle(theme.muted)
                            Text(top.card.shortName)
                                .font(.jakarta(22, .heavy))
                                .foregroundStyle(theme.ink)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.muted)
                            .accessibilityHidden(true)
                    }
                    if let amount = line.amount {
                        Text("ได้ \(amount.value) \(amount.per)")
                            .font(.jakarta(16, .semibold))
                            .foregroundStyle(theme.ink)
                            .padding(.top, 14)
                    }
                    if line.needsRegistration || !line.condition.isEmpty {
                        conditionText(line).font(.jakarta(13)).padding(.top, 4)
                    }
                    if let perk = pick.perks[top.card.id], perk != top.rule {
                        Text(PromoLine.perk(perk, amount: amount))
                            .font(.jakarta(13, .semibold))
                            .foregroundStyle(theme.accentText)
                            .padding(.top, 6)
                    }
                    HStack(spacing: 8) {
                        Circle().fill(theme.income).frame(width: 8, height: 8)
                        Text(pick.isPinned ? "คุณเลือกใบนี้ไว้สำหรับร้านนี้" : reason(top))
                            .font(.jakarta(12.5))
                            .foregroundStyle(theme.muted)
                    }
                    .padding(.top, 12)
                }
                .multilineTextAlignment(.leading)
                .accessibilityElement(children: .combine)
            }
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("ดูรายละเอียดโปร")
            if !pick.others.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ใบอื่นที่ใช้ได้")
                        .font(.jakarta(13, .semibold))
                        .foregroundStyle(theme.muted)
                        .padding(.bottom, 6)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(pick.others.enumerated()), id: \.offset) { _, option in
                        Button { detail = pick.detailRule(for: option) } label: { otherRow(option, now: now) }
                            .buttonStyle(PressableStyle())
                            .accessibilityHint("ดูรายละเอียดโปร")
                    }
                }
                .padding(.horizontal, 4)
            }
            HStack(spacing: 8) {
                button("ใช้ใบอื่น แล้วจำไว้", filled: true, action: onPin)
                button("ไม่ใช่ร้านนี้", filled: false, action: onWrongShop)
            }
        }
        .sheet(item: $detail) { PromoDetailSheet(rule: $0) }
    }

    private func otherRow(_ option: CardPicker.Option, now: Date) -> some View {
        let amount = PromoLine.amount(option.rule)
        return HStack(spacing: 12) {
            CardArtView(card: option.card, size: CGSize(width: 50, height: 32))
            VStack(alignment: .leading, spacing: 1) {
                Text(option.card.shortName).font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                Text(option.isSure ? reason(option) : maybeText(option))
                    .font(.jakarta(12.5))
                    .foregroundStyle(option.isSure ? theme.muted : theme.warnFg)
                    .lineLimit(1)
                if let perk = pick.perks[option.card.id], perk != option.rule {
                    Text(PromoLine.perk(perk, amount: self.amount))
                        .font(.jakarta(12.5, .semibold))
                        .foregroundStyle(theme.accentText)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if let amount {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(amount.value).font(.jakarta(14.5, .bold)).foregroundStyle(theme.ink)
                    Text(amount.per).font(.jakarta(11.5)).foregroundStyle(theme.muted)
                }
                .lineLimit(1)
                .fixedSize()
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.muted)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    /// The option's reason; a card with a gift at this shop has a shop promo, so its everyday rate is just "อัตราปกติ".
    private func reason(_ option: CardPicker.Option) -> String {
        if option.group == .gift { return PromoLine.perk(option.rule, amount: amount) }
        let reason = option.tier == .everyday && pick.perks[option.card.id] != nil ? "อัตราปกติ" : option.reason
        return option.rule.redeemsPoints == true ? reason + " · ต้องแลกคะแนน" : reason
    }

    /// Why an option is only "อาจใช้ได้": the bill may not reach its minimum, or Jev was unsure.
    private func maybeText(_ option: CardPicker.Option) -> String {
        if amount == nil, let minimum = option.rule.minSpendPerTxn, minimum > 0 {
            return "ใช้ได้ถ้าจ่ายถึง \(CardFormat.baht(minimum))"
        }
        return "อาจใช้ได้ · เช็กเงื่อนไข"
    }

    private func conditionText(_ line: PromoLine) -> Text {
        let tag = line.needsRegistration ? Text("ต้องลงทะเบียน").foregroundStyle(theme.warnFg) : Text("")
        let gap = line.needsRegistration && !line.condition.isEmpty ? " · " : ""
        return Text("\(tag)\(gap)\(line.condition)").foregroundStyle(theme.muted)
    }

    private func button(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.jakarta(14, .semibold))
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Capsule().fill(filled ? theme.pillBg : .clear))
                .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

extension CardPicker.Option {
    /// Why this card fits the shop, in one line.
    var reason: String {
        switch tier {
        case .merchant: return "โปรระบุชื่อร้านนี้"
        case .category where rule.spendCategory == .other:
            return "โปรหมวดที่เลือกไว้" + (card.chosenCategory.map { " (\($0.thaiName))" } ?? "")
        case .category: return "โปรหมวด\(rule.spendCategory.thaiName)"
        case .everyday: return "อัตราปกติ ไม่มีโปรเฉพาะร้านนี้"
        }
    }
}

/// "น่าจะเป็น 7-Eleven (ซูเปอร์มาร์เก็ต)" over the answer, with "เปลี่ยนหมวด" when the shop was a guess.
struct ShopResultLine: View {
    let match: ShopMatch
    let onCorrect: () -> Void
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(match.label)
                .font(.jakarta(13.5, .medium))
                .foregroundStyle(theme.ink)
            if match.isGuess {
                Button("เปลี่ยนหมวด", action: onCorrect)
                    .font(.jakarta(13.5, .semibold))
                    .foregroundStyle(theme.accentText)
                    .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}
