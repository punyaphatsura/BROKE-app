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
        let groups = Self.byBank(CatalogCard.search(CatalogCard.bundled, query))
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    BezelShell {
                        Button { pick(CreditCard(name: "", searchName: "")) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "square.and.pencil")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 56, height: 36)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.pillBg))
                                Text("เพิ่มเอง ไม่มีในรายการ").font(.jakarta(15, .semibold))
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(theme.accentText)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .bezelCore()
                    }

                    if groups.isEmpty {
                        Text("ไม่พบบัตรชื่อนี้ ลองพิมพ์ชื่อธนาคาร หรือเพิ่มเองด้านบน")
                            .font(.jakarta(13))
                            .foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                    }

                    ForEach(groups, id: \.bank) { group in
                        BezelShell(title: group.bank) {
                            VStack(spacing: 0) {
                                ForEach(Array(group.cards.enumerated()), id: \.element.id) { index, entry in
                                    let isAdded = added.contains(entry.id)
                                    Button { pick(entry.newCard()) } label: { row(entry, isAdded: isAdded) }
                                        .buttonStyle(PressableStyle())
                                        .disabled(isAdded)
                                        .overlay(alignment: .top) {
                                            if index > 0 { Rectangle().fill(theme.line).frame(height: 1) }
                                        }
                                }
                            }
                            .padding(.horizontal, 16)
                            .bezelCore()
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .top, spacing: 0) { searchField }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("เพิ่มบัตร")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { dismiss() } }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.muted)
            TextField("ค้นหา", text: $query, prompt: Text("ชื่อบัตรหรือธนาคาร").foregroundStyle(theme.muted))
                .font(.jakarta(15, .medium))
                .foregroundStyle(theme.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(theme.muted)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("ล้างคำค้น")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Capsule().fill(theme.core))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(theme.bg)
    }

    /// Catalog entries grouped by bank, banks in the order they first appear.
    private static func byBank(_ entries: [CatalogCard]) -> [(bank: String, cards: [CatalogCard])] {
        var order: [String] = []
        var cards: [String: [CatalogCard]] = [:]
        for entry in entries {
            if cards[entry.bank] == nil { order.append(entry.bank) }
            cards[entry.bank, default: []].append(entry)
        }
        return order.map { ($0, cards[$0]!) }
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
            .frame(width: 56, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.jakarta(14.5, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                Text(entry.network).font(.jakarta(12.5)).foregroundStyle(theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if isAdded { Eyebrow("เพิ่มแล้ว", tone: .ok) }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .opacity(isAdded ? 0.6 : 1)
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
