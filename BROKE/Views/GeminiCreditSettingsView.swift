//
//  GeminiCreditSettingsView.swift
//  BROKE
//

import SwiftUI

private func parseAmount(_ text: String) -> Double? {
    Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}

/// Records a Gemini prepaid top-up (amount and date).
struct GeminiTopUpSheet: View {
    @EnvironmentObject var credit: GeminiCreditStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var date = Date()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                BezelShell {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("จำนวนเงิน (฿)").font(.jakarta(13, .medium)).foregroundStyle(theme.muted)
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.jakarta(16, .medium))
                            .foregroundStyle(theme.ink)
                            .accessibilityLabel("จำนวนเงินเติม")
                        DatePicker("วันที่เติม", selection: $date, in: ...Date(), displayedComponents: .date)
                            .font(.jakarta(14, .medium))
                            .foregroundStyle(theme.ink)
                        if let error {
                            Text(error).font(.jakarta(12)).foregroundStyle(theme.danger)
                        }
                    }
                    .padding(16)
                }
                .padding(16)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("บันทึกการเติมเงิน")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ปิด") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("บันทึก") { save() }.accessibilityLabel("บันทึกเติมเงิน")
                }
            }
        }
    }

    private func save() {
        guard let amount = parseAmount(amountText), amount > 0 else {
            error = "กรอกจำนวนเงินมากกว่า 0"
            return
        }
        do {
            try credit.recordTopUp(amountTHB: amount, date: date)
            dismiss()
        } catch {
            self.error = "กรอกจำนวนเงินมากกว่า 0"
        }
    }
}

/// Edits the assumed cost of one promo fetch and one slip parse.
struct GeminiCostSheet: View {
    @EnvironmentObject var credit: GeminiCreditStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var promoText = ""
    @State private var slipText = ""
    @State private var promoError = false
    @State private var slipError = false

    var body: some View {
        NavigationStack {
            ScrollView {
                BezelShell {
                    VStack(alignment: .leading, spacing: 12) {
                        field("อัปเดตโปร (฿ ต่อครั้ง)", text: $promoText, invalid: promoError, label: "ค่าอัปเดตโปรต่อครั้ง")
                        field("อ่านสลิป (฿ ต่อครั้ง)", text: $slipText, invalid: slipError, label: "ค่าอ่านสลิปต่อครั้ง")
                    }
                    .padding(16)
                }
                .padding(16)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("ค่าใช้จ่ายต่อครั้ง")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ปิด") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("บันทึก") { save() }.accessibilityLabel("บันทึกค่าใช้จ่าย")
                }
            }
            .onAppear {
                promoText = Self.format(credit.costPerPromoFetchTHB)
                slipText = Self.format(credit.costPerSlipParseTHB)
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, invalid: Bool, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.jakarta(13, .medium)).foregroundStyle(theme.muted)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .font(.jakarta(16, .medium))
                .foregroundStyle(theme.ink)
                .accessibilityLabel(label)
            if invalid {
                Text("กรอกจำนวนมากกว่า 0").font(.jakarta(12)).foregroundStyle(theme.danger)
            }
        }
    }

    private static func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US")).grouping(.never))
    }

    private func save() {
        let promo = parseAmount(promoText)
        let slip = parseAmount(slipText)
        promoError = (promo ?? 0) <= 0
        slipError = (slip ?? 0) <= 0
        guard !promoError, !slipError, let promo, let slip else { return }
        do {
            try credit.setCost(.promoFetch, thb: promo)
            try credit.setCost(.slipParse, thb: slip)
            dismiss()
        } catch {
            promoError = true
        }
    }
}

private struct GeminiLowCreditAlert: ViewModifier {
    @EnvironmentObject var credit: GeminiCreditStore

    func body(content: Content) -> some View {
        content.alert("เครดิต Gemini ใกล้หมด", isPresented: .constant(credit.lowWarningPending)) {
            Button("OK") { credit.acknowledgeLowWarning() }
        } message: {
            Text("เครดิต Gemini เหลือประมาณ \(Int(max(0, credit.remainingTHB ?? 0).rounded()))฿ · เติมที่ AI Studio (ai.studio/projects)")
        }
    }
}

extension View {
    /// Shows the low-credit alert; attach at the root of any view (or sheet) that makes Gemini calls.
    func geminiLowCreditAlert() -> some View { modifier(GeminiLowCreditAlert()) }
}
