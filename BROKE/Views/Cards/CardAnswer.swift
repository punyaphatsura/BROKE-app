//
//  CardAnswer.swift
//  BROKE
//

import Foundation

/// The strings the Cards tab answer card shows for one recommendation.
struct CardAnswer: Equatable {
    let cardName: String
    let artAsset: String?
    let rateText: String
    let rewardKind: String
    let detail: String?
    let capText: String?
    let capFraction: Double?
    let backupText: String?
    let minSpendText: String?
    let requiresRegistration: Bool

    static let pillOrder: [SpendCategory] = [
        .dining, .transport, .fuel, .online, .grocery, .departmentStore, .entertainment, .travel, .overseas, .other,
    ]

    static func make(_ rec: CardRewards.CategoryRecommendation, usage: CardRewards.CapUsage,
                     capGroups: [CapGroup]) -> CardAnswer? {
        guard let top = rec.options.first else { return nil }

        var detailParts: [String] = []
        if !top.rule.merchants.isEmpty { detailParts.append(top.rule.merchants.joined(separator: ", ")) }
        if let to = top.rule.validTo { detailParts.append("ถึง \(CardFormat.dayMonth(to))") }

        var capText: String?
        var capFraction: Double?
        if let left = top.capLeftTHB {
            let earned = usage.earned[top.rule.capGroupId ?? ""] ?? 0
            capText = "ได้คืนแล้ว \(CardFormat.baht(earned)) / เหลืออีก \(CardFormat.baht(left)) ในรอบนี้"
            capFraction = earned + left > 0 ? min(max(earned / (earned + left), 0), 1) : 0
        }

        var backupText: String?
        if top.capLeftTHB != nil, rec.options.count >= 2 {
            let b = rec.options[1]
            backupText = "ถ้าเต็มแล้ว ใช้ \(b.card.shortName) \(CardFormat.rate(b.ratePercent))"
        }

        var minSpendText: String?
        if let min = rec.minSpendForTop, let lower = rec.lowerTier {
            minSpendText = "ขั้นต่ำ \(CardFormat.baht(min)) ต่อครั้ง · ต่ำกว่านั้นใช้ \(lower.card.shortName) \(CardFormat.rate(lower.ratePercent))"
        }

        let kind: String
        if case .pointsPerTHB? = top.rule.reward { kind = "แต้ม" } else { kind = "เงินคืน" }

        return CardAnswer(cardName: top.card.shortName, artAsset: top.card.artAssetName, rateText: CardFormat.rate(top.ratePercent), rewardKind: kind,
                          detail: detailParts.isEmpty ? nil : detailParts.joined(separator: " · "),
                          capText: capText, capFraction: capFraction, backupText: backupText, minSpendText: minSpendText,
                          requiresRegistration: top.rule.requiresRegistration)
    }
}
