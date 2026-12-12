//
//  CardCatalogPicker.swift
//  BROKE
//

import SwiftUI

/// "เพิ่มบัตร": pick a card from the bundled catalog (or start blank), then fill in the card form.
struct CardCatalogPicker: View {
    /// Called with the prefilled card; the caller presents the form after this sheet closes.
    let onPick: (CreditCard) -> Void
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let added = Set(cardStore.cards.compactMap(\.catalogId))
        NavigationStack {
            List {
                Button {
                    pick(CreditCard(name: "", searchName: ""))
                } label: {
                    Label("เพิ่มเอง ไม่มีในรายการ", systemImage: "square.and.pencil")
                        .font(.jakarta(15, .semibold))
                        .foregroundStyle(theme.accentText)
                }
                ForEach(CatalogCard.search(CatalogCard.bundled, query)) { entry in
                    let isAdded = added.contains(entry.id)
                    Button { pick(entry.newCard()) } label: { row(entry, isAdded: isAdded) }
                        .disabled(isAdded)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "ชื่อบัตรหรือธนาคาร")
            .navigationTitle("เพิ่มบัตร")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { dismiss() } }
            }
        }
    }

    private func pick(_ card: CreditCard) {
        onPick(card)
        dismiss()
    }

    private func row(_ entry: CatalogCard, isAdded: Bool) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: entry.image) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                theme.pillBg
            }
            .frame(width: 50, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                Text([entry.bank, entry.network, isAdded ? "เพิ่มแล้ว" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.jakarta(12.5))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
            }
        }
        .opacity(isAdded ? 0.5 : 1)
    }
}

extension View {
    /// Presents the catalog picker, then the card form prefilled with the picked card.
    func addCardFlow(isPresented: Binding<Bool>) -> some View {
        modifier(AddCardFlow(isPresented: isPresented))
    }
}

private struct AddCardFlow: ViewModifier {
    @Binding var isPresented: Bool
    @State private var picked: CreditCard?
    @State private var form: CreditCard?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                form = picked
                picked = nil
            }) {
                CardCatalogPicker { picked = $0 }
            }
            .sheet(item: $form) { CardEditForm(card: $0, isNew: true) }
    }
}
