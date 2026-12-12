//
//  CardEditForm.swift
//  BROKE
//

import SwiftUI

struct CardEditForm: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var refresher: PromoRefresher
    @Environment(\.dismiss) private var dismiss
    let isNew: Bool
    private let original: CreditCard
    @State private var name: String
    @State private var aliases: String
    @State private var searchName: String
    @State private var statementDay: Int?
    @State private var pointValue: Double?
    @State private var bank: Bank?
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
        _isActive = State(initialValue: card.isActive)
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
                Toggle("ใช้งานบัตรนี้", isOn: $isActive)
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
        card.isActive = isActive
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
