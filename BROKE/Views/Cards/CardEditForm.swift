//
//  CardEditForm.swift
//  BROKE
//

import SwiftUI

struct CardEditForm: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var refresher: PromoRefresher
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    let isNew: Bool
    private let original: CreditCard
    @State private var name: String
    @State private var aliases: String
    @State private var searchName: String
    @State private var statementDay: Int?
    @State private var pointValue: Double?
    @State private var bank: Bank?
    @State private var chosenCategory: SpendCategory?
    @State private var isActive: Bool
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
        _chosenCategory = State(initialValue: card.chosenCategory)
        _isActive = State(initialValue: card.isActive)
    }

    private var banks: [Bank] {
        Bank.allCases.filter { !($0 == .ktb && name.localizedCaseInsensitiveContains("KTC")) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    BezelShell(title: "บัตร") {
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                CardArtView(card: original, size: CGSize(width: 56, height: 36))
                                field("ชื่อบัตร", text: $name, prompt: "เช่น KTC ROYAL ORCHID PLUS")
                            }
                            .padding(.vertical, 12)
                            field("ชื่อสำหรับค้นหาโปร", text: $searchName, prompt: "ใช้ชื่อบัตรถ้าเว้นว่าง")
                                .padding(.vertical, 12)
                                .overlay(alignment: .top) { divider }
                            field("ชื่อในชีต (คั่นด้วยจุลภาค)", text: $aliases, prompt: "ไม่ระบุ")
                                .padding(.vertical, 12)
                                .overlay(alignment: .top) { divider }
                        }
                        .padding(.horizontal, 16)
                        .bezelCore()
                    }

                    BezelShell(title: "รอบบิลและแต้ม") {
                        VStack(spacing: 0) {
                            row("วันตัดรอบ") {
                                menu(statementDay.map { "วันที่ \($0)" } ?? "ไม่ระบุ") {
                                    Picker("วันตัดรอบ", selection: $statementDay) {
                                        Text("ไม่ระบุ").tag(Int?.none)
                                        ForEach(1...28, id: \.self) { Text("วันที่ \($0)").tag(Int?.some($0)) }
                                    }
                                }
                            }
                            row("ธนาคาร") {
                                menu(bank?.rawValue ?? "ไม่ระบุ") {
                                    Picker("ธนาคาร", selection: $bank) {
                                        Text("ไม่ระบุ").tag(Bank?.none)
                                        ForEach(banks) { Text($0.rawValue).tag(Bank?.some($0)) }
                                    }
                                }
                            }
                            .overlay(alignment: .top) { divider }
                            row("มูลค่าแต้ม (฿/แต้ม)") {
                                TextField("ไม่ระบุ", value: $pointValue, format: .number)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .font(.jakarta(15, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.ink)
                                    .frame(maxWidth: 120)
                                    .accessibilityLabel("มูลค่าแต้ม บาทต่อแต้ม")
                            }
                            .overlay(alignment: .top) { divider }
                            row("หมวดที่เลือกกับธนาคาร") {
                                menu(chosenCategory?.thaiName ?? "ไม่ระบุ") {
                                    Picker("หมวดที่เลือกกับธนาคาร", selection: $chosenCategory) {
                                        Text("ไม่ระบุ").tag(SpendCategory?.none)
                                        ForEach(SpendCategory.pickerOrder.filter { $0 != .other }) {
                                            Label($0.thaiName, systemImage: $0.icon).tag(SpendCategory?.some($0))
                                        }
                                    }
                                }
                            }
                            .overlay(alignment: .top) { divider }
                        }
                        .padding(.horizontal, 16)
                        .bezelCore()
                    }
                    Text("สำหรับบัตรที่ให้เลือกหมวดรับแต้มพิเศษเอง เช่น CardX Up2Me")
                        .font(.jakarta(12))
                        .foregroundStyle(theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.top, -8)

                    BezelShell {
                        Toggle(isOn: $isActive) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ใช้งานบัตรนี้").font(.jakarta(14, .semibold)).foregroundStyle(theme.ink)
                                Text("ปิดไว้แล้วจะไม่ถูกแนะนำตอนจ่าย").font(.jakarta(12)).foregroundStyle(theme.muted)
                            }
                        }
                        .toggleStyle(PillSwitchStyle())
                        .accessibilityLabel("ใช้งานบัตรนี้")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .bezelCore()
                    }

                    if let error {
                        Text(error)
                            .font(.jakarta(13, .medium))
                            .foregroundStyle(theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.bg.ignoresSafeArea())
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

    private var divider: some View {
        Rectangle().fill(theme.line).frame(height: 1)
    }

    /// A muted label above an ink text field, as in the app's other sheets.
    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.jakarta(12, .medium)).foregroundStyle(theme.muted)
            TextField(label, text: text, prompt: Text(prompt).foregroundStyle(theme.muted.opacity(0.6)))
                .font(.jakarta(16, .medium))
                .foregroundStyle(theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<Trailing: View>(_ label: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.jakarta(14, .semibold)).foregroundStyle(theme.ink)
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 44)
        .padding(.vertical, 6)
    }

    /// The current value as a pill; tapping opens the choices.
    private func menu<Choices: View>(_ value: String, @ViewBuilder choices: () -> Choices) -> some View {
        Menu { choices() } label: {
            HStack(spacing: 6) {
                Text(value).font(.jakarta(14, .semibold))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(value == "ไม่ระบุ" ? theme.muted : theme.accentText)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(theme.pillBg))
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
        card.isActive = isActive
        card.chosenCategory = chosenCategory
        do {
            if isNew {
                try cardStore.addCard(card)
                fetchArtAndPromos(for: card)
            } else {
                try cardStore.updateCard(card)
            }
            dismiss()
        } catch CardStoreError.duplicateAlias(let alias) {
            error = "ชื่อ \"\(alias)\" ใช้กับบัตรอื่นแล้ว"
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A new card gets its catalog art and this month's promos right away; nothing is fetched before it is added.
    private func fetchArtAndPromos(for card: CreditCard) {
        let store = cardStore
        let refresher = refresher
        Task {
            if let id = card.catalogId, let entry = CatalogCard.bundled.first(where: { $0.id == id }) {
                try? await CardArtStore.shared.download(entry.image, for: card.id)
                store.objectWillChange.send()  // CardArtView reads the art store; redraw the cards.
            }
            if card.isActive { await refresher.retry(card.id) }
        }
    }
}
