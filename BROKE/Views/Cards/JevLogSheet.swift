//
//  JevLogSheet.swift
//  BROKE
//

import SwiftUI
import UIKit

/// One card-pick ask: the state and questions sent to Jev, and Jev's answers.
struct JevAsk {
    let state: JSONValue
    let questions: [String: JevNoul]
    let answers: [String: Double]

    /// The request body as sent (model, state, questions), pretty-printed.
    var requestJSON: String {
        struct Body: Encodable {
            let model = "jev-latest"
            let state: JSONValue
            let questions: [String: JevNoul]
        }
        return Self.pretty(Body(state: state, questions: questions))
    }

    static func pretty<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

#if DEBUG
/// Debug view of the last ask: each question with what it is about and Jev's answer, then the request as sent.
struct JevLogSheet: View {
    let ask: JevAsk
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = ask.questions.keys.sorted { (ask.answers[$0] ?? -1) > (ask.answers[$1] ?? -1) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    block("state", JevAsk.pretty(ask.state))
                    if ids.isEmpty {
                        Text("ไม่ได้ถาม Jev: ไม่มีโปรที่ต้องถาม").font(.jakarta(14)).foregroundStyle(theme.muted)
                    }
                    ForEach(ids, id: \.self) { id in row(id) }
                    block("คำขอทั้งหมด", ask.requestJSON)
                    Button("คัดลอกคำขอ") { UIPasteboard.general.string = ask.requestJSON }
                        .font(.jakarta(14, .semibold)).foregroundStyle(theme.accentText)
                }
                .padding(20)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("สิ่งที่ส่งให้ Jev")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("ปิด") { dismiss() } }
            }
        }
    }

    private func row(_ id: String) -> some View {
        let answer = ask.answers[id]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label(id)).font(.jakarta(14, .semibold)).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Text(answer.map { "\(Int(($0 * 100).rounded()))%" } ?? "ไม่มีคำตอบ")
                    .font(.jakarta(14, .heavy))
                    .foregroundStyle(color(answer))
            }
            if let question = ask.questions[id] {
                Text(JevAsk.pretty(question))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.muted)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.core2))
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.jakarta(12.5, .semibold)).foregroundStyle(theme.muted)
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.ink)
                .textSelection(.enabled)
        }
    }

    /// Yes at or above `CardPicker.yes`, no below `CardPicker.no`, unsure between.
    private func color(_ answer: Double?) -> Color {
        guard let answer else { return theme.muted }
        if answer >= CardPicker.yes { return theme.income }
        return answer < CardPicker.no ? theme.muted : theme.warnFg
    }

    /// What a question id is about: the card and promo for a rule's questions, the category for a category's.
    private func label(_ id: String) -> String {
        let key = String(id.dropFirst(2))
        if id.hasPrefix("c-") { return "หมวด " + (SpendCategory(rawValue: key)?.thaiName ?? key) }
        guard let rule = cardStore.rules.first(where: { $0.id.uuidString == key }) else { return id }
        let card = cardStore.cards.first { $0.id == rule.cardId }?.shortName ?? ""
        let promo = rule.title ?? (rule.merchants.isEmpty ? rule.note : rule.merchants.joined(separator: ", "))
        switch id.prefix(2) {
        case "k-": return "\(card) · เป็นหมวดที่เลือกเองไหม: \(promo)"
        case "b-": return "\(card) · ต้องเป็นเดือนเกิดไหม: \(promo)"
        default: return "\(card) · ร้านนี้อยู่ในรายชื่อไหม: \(promo)"
        }
    }
}
#endif
