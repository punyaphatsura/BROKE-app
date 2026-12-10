//
//  CreditCardSettingsView.swift
//  BROKE
//

import SwiftUI

/// Owner's card list: add, edit, deactivate, and manage each card's approved rules.
struct CreditCardSettingsView: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var editingCard: CardEditTarget?
    @State private var editingRule: RuleEditTarget?
    @State private var activeError: String?

    private struct CardEditTarget: Identifiable {
        let card: CreditCard
        let isNew: Bool
        var id: UUID { card.id }
    }

    private struct RuleEditTarget: Identifiable {
        let rule: CardRule
        let cap: Double?
        var id: UUID { rule.id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(cardStore.cards) { card in cardSection(card) }
                }
                .padding(16)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("บัตรเครดิต")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ปิด") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editingCard = CardEditTarget(card: CreditCard(name: "", searchName: ""), isNew: true)
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("เพิ่มบัตร")
                }
            }
        }
        .sheet(item: $editingCard) { target in
            CardEditForm(card: target.card, isNew: target.isNew)
        }
        .alert("ไม่สามารถบันทึกได้", isPresented: Binding(get: { activeError != nil }, set: { if !$0 { activeError = nil } })) {
            Button("ตกลง", role: .cancel) {}
        } message: { Text(activeError ?? "") }
        .sheet(item: $editingRule) { target in
            CardRuleEditor(rule: target.rule, capTHB: target.cap) { rule, cap in
                cardStore.updateRule(rule, capTHB: cap)
            }
        }
    }

    private func cardSection(_ card: CreditCard) -> some View {
        let rules = cardStore.approvedRules.filter { $0.cardId == card.id }
        let pending = cardStore.rules.filter { $0.cardId == card.id && $0.status == .pendingReview }
        return BezelShell {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(card.name).font(.jakarta(15, .semibold)).foregroundStyle(theme.ink)
                    Spacer()
                    if !card.isActive { Eyebrow("ปิดใช้งาน", tone: .warn) }
                    Button { editingCard = CardEditTarget(card: card, isNew: false) } label: {
                        Image(systemName: "pencil").frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("แก้ไขบัตร")
                    Button { setActive(card, !card.isActive) } label: {
                        Image(systemName: card.isActive ? "pause.circle" : "play.circle").frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(card.isActive ? "ปิดใช้งานบัตร" : "เปิดใช้งานบัตร")
                }
                .buttonStyle(.borderless)
                if rules.isEmpty {
                    Text("ยังไม่มีโปรที่อนุมัติ").font(.jakarta(12)).foregroundStyle(theme.muted)
                }
                ForEach(rules) { rule in ruleRow(rule, card: card) }
                if !pending.isEmpty {
                    Eyebrow("รอตรวจ", tone: .warn)
                    ForEach(pending) { rule in ruleRow(rule, card: card, pending: true) }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bezelCore()
            .opacity(card.isActive ? 1 : 0.55)
        }
    }

    private func ruleRow(_ rule: CardRule, card: CreditCard, pending: Bool = false) -> some View {
        let issue = pending ? CardPromoService.validationIssue(rule) : nil
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(PromoReviewViewModel.describe(rule, card: card, capGroups: cardStore.capGroups))
                    .font(.jakarta(13)).foregroundStyle(theme.ink)
                if let issue { Text(issue).font(.jakarta(12)).foregroundStyle(theme.danger) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if pending {
                Button { approve(rule) } label: {
                    Image(systemName: "checkmark.circle").frame(width: 32, height: 32)
                }
                .disabled(issue != nil)
                .accessibilityLabel("อนุมัติ")
            }
            Button { editingRule = RuleEditTarget(rule: rule, cap: capValue(rule)) } label: {
                Image(systemName: "pencil").frame(width: 32, height: 32)
            }
            .accessibilityLabel("แก้ไข")
            Button(role: .destructive) { cardStore.deleteRule(id: rule.id) } label: {
                Image(systemName: "trash").frame(width: 32, height: 32)
            }
            .accessibilityLabel("ลบ")
        }
        .buttonStyle(.borderless)
        .padding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func approve(_ rule: CardRule) {
        do {
            try cardStore.approveRule(id: rule.id)
        } catch CardStoreError.ruleNotApprovable(let issue) {
            activeError = issue
        } catch {
            activeError = error.localizedDescription
        }
    }

    private func capValue(_ rule: CardRule) -> Double? {
        guard let id = rule.capGroupId else { return nil }
        return cardStore.capGroups.first { $0.id == id }?.rewardCapTHB
    }

    private func setActive(_ card: CreditCard, _ active: Bool) {
        var c = card
        c.isActive = active
        do {
            try cardStore.updateCard(c)
        } catch CardStoreError.duplicateAlias(let alias) {
            activeError = "ชื่อ \"\(alias)\" ใช้กับบัตรอื่นแล้ว"
        } catch {
            activeError = error.localizedDescription
        }
    }
}

private struct CardEditForm: View {
    @EnvironmentObject var cardStore: CardStore
    @Environment(\.dismiss) private var dismiss
    let isNew: Bool
    private let original: CreditCard
    @State private var name: String
    @State private var aliases: String
    @State private var searchName: String
    @State private var statementDay: Int?
    @State private var pointValue: Double?
    @State private var bank: Bank?
    @State private var error: String?

    init(card: CreditCard, isNew: Bool) {
        self.isNew = isNew
        original = card
        _name = State(initialValue: card.name)
        _aliases = State(initialValue: card.sheetAliases.joined(separator: ", "))
        _searchName = State(initialValue: card.searchName)
        _statementDay = State(initialValue: card.statementDay)
        _pointValue = State(initialValue: card.pointValueTHB)
        _bank = State(initialValue: card.bank)
    }

    private var banks: [Bank] {
        Bank.allCases.filter { !($0 == .ktb && name.localizedCaseInsensitiveContains("KTC")) }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("ชื่อบัตร", text: $name)
                TextField("ชื่อในชีต (คั่นด้วยจุลภาค)", text: $aliases)
                TextField("ชื่อสำหรับค้นหาโปร", text: $searchName)
                Picker("วันตัดรอบ", selection: $statementDay) {
                    Text("ไม่ระบุ").tag(Int?.none)
                    ForEach(1...28, id: \.self) { Text("วันที่ \($0)").tag(Int?.some($0)) }
                }
                HStack {
                    Text("มูลค่าแต้ม (฿/แต้ม)")
                    Spacer()
                    TextField("ไม่ระบุ", value: $pointValue, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Picker("ธนาคาร", selection: $bank) {
                    Text("ไม่ระบุ").tag(Bank?.none)
                    ForEach(banks) { Text($0.rawValue).tag(Bank?.some($0)) }
                }
                if let error { Text(error).foregroundStyle(.red).font(.jakarta(13)) }
            }
            .navigationTitle(isNew ? "เพิ่มบัตร" : "แก้ไขบัตร")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("บันทึก") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        var card = original
        card.name = name.trimmingCharacters(in: .whitespaces)
        card.sheetAliases = aliases.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let search = searchName.trimmingCharacters(in: .whitespaces)
        card.searchName = search.isEmpty ? card.name : search
        card.statementDay = statementDay
        card.pointValueTHB = pointValue
        card.bank = banks.contains(where: { $0 == bank }) ? bank : nil
        do {
            if isNew { try cardStore.addCard(card) } else { try cardStore.updateCard(card) }
            dismiss()
        } catch CardStoreError.duplicateAlias(let alias) {
            error = "ชื่อ \"\(alias)\" ใช้กับบัตรอื่นแล้ว"
        } catch {
            self.error = error.localizedDescription
        }
    }
}
