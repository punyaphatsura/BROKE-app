//
//  CardsTabView.swift
//  BROKE
//

import PhotosUI
import SwiftUI

/// The Cards tab: ask which card to pay with (by shop or category), then every card's promos.
struct CardsTabView: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var geminiCredit: GeminiCreditStore
    @EnvironmentObject var refresher: PromoRefresher
    @AppStorage("cardsTabCategory") private var category: SpendCategory = .dining
    @State private var shop = ShopQueryService()
    @State private var query = ""
    @State private var match: ShopMatch?
    @State private var isAsking = false
    @State private var askError: String?
    /// Bumped when a pill or an empty field takes over, so a late shop answer is dropped.
    @State private var askGeneration = 0
    @State private var isConfirmingRefresh = false
    @State private var isShowingCamera = false
    @State private var isShowingLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var isCorrecting = false
    @State private var isAddingCard = false

    var body: some View {
        let now = Date()
        let sheet = CardSheetData(cardStore: cardStore, transactions: transactionStore.getAllTransactions(), now: now)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                askBar
                pills
                if let match {
                    ShopResultLine(match: match) { isCorrecting = true }
                }
                answer(sheet, now: now)
                CardPromoListView()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 110)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(theme.bg.ignoresSafeArea())
        .confirmationDialog(
            "หาโปรใหม่ทุกบัตร ประมาณ \(CardFormat.baht(refresher.refreshCostTHB(costPerFetch: geminiCredit.costPerPromoFetchTHB)))",
            isPresented: $isConfirmingRefresh, titleVisibility: .visible
        ) {
            Button("หาโปรใหม่") { Task { await refresher.refreshAll() } }
        }
        .fullScreenCover(isPresented: $isShowingCamera) {
            CameraPicker { image in
                isShowingCamera = false
                if let image, !isAsking { askPhoto(image, generation: beginAsk()) }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $isShowingLibrary, selection: $libraryItem, matching: .images)
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            libraryItem = nil
            guard !isAsking else { return }
            let generation = beginAsk()
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                guard generation == askGeneration else { return }
                if let data, let image = UIImage(data: data) {
                    askPhoto(image, generation: generation)
                } else {
                    isAsking = false
                }
            }
        }
        .sheet(isPresented: $isCorrecting) { categoryPicker }
        .sheet(isPresented: $isAddingCard) { CardEditForm(card: CreditCard(name: "", searchName: ""), isNew: true) }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text("บัตร")
                    .font(.jakarta(30, .heavy))
                    .tracking(-0.6)
                    .foregroundStyle(theme.ink)
                Spacer()
                Button { isConfirmingRefresh = true } label: {
                    ZStack {
                        if refresher.isRunning {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundStyle(theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(theme.pillBg))
                    .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))
                    .contentShape(Circle())
                }
                .buttonStyle(PressableStyle())
                .disabled(refresher.isRunning)
                .accessibilityLabel("หาโปรใหม่")
            }
            if refresher.depleted {
                Text(SlipExtractionService.creditsDepletedMessage)
                    .font(.jakarta(12.5))
                    .foregroundStyle(theme.warnFg)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }

    // MARK: - Ask bar

    private var askBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // Clearing by typing returns to the pill's answer; askPhoto's own clear does not.
                TextField("จ่ายที่ร้านไหน", text: Binding(get: { query }, set: { text in
                    query = text
                    if text.isEmpty { resetShop() }
                }))
                    .font(.jakarta(15, .semibold))
                    .foregroundStyle(theme.ink)
                    .submitLabel(.search)
                    .onSubmit(askText)
                if isAsking { ProgressView() }
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("ถ่ายรูป", systemImage: "camera") { isShowingCamera = true }
                    }
                    Button("เลือกรูป", systemImage: "photo") { isShowingLibrary = true }
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.onAccent)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(theme.accent))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .disabled(isAsking)
                .accessibilityLabel("ถามด้วยรูป")
            }
            .padding(.leading, 16)
            .padding(.trailing, 3)
            .frame(height: 50)
            .background(Capsule().fill(theme.core2))
            .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
            if let askError {
                Text(askError)
                    .font(.jakarta(12.5))
                    .foregroundStyle(theme.warnFg)
                    .padding(.horizontal, 16)
            }
        }
    }

    private func askText() {
        guard !isAsking else { return }
        let text = query
        ask(generation: beginAsk()) { try await shop.ask(text: text, rules: cardStore.approvedRules) }
    }

    private func askPhoto(_ image: UIImage, generation: Int) {
        query = ""
        ask(generation: generation) { try await shop.ask(image: image, rules: cardStore.approvedRules) }
    }

    private func beginAsk() -> Int {
        isAsking = true
        askError = nil
        return askGeneration
    }

    /// One ask at a time; the result is kept only if no pill or field clear came in between.
    private func ask(generation: Int, _ work: @escaping () async throws -> ShopMatch?) {
        Task {
            do {
                let found = try await work()
                guard generation == askGeneration else { return }
                match = found
            } catch {
                guard generation == askGeneration else { return }
                let message = error.localizedDescription
                askError = message == SlipExtractionService.creditsDepletedMessage ? message : "ถามไม่สำเร็จ ลองใหม่"
            }
            isAsking = false
        }
    }

    /// Drops the shop result and any ask in flight, back to the pill's answer.
    private func resetShop() {
        askGeneration += 1
        isAsking = false
        match = nil
        askError = nil
    }

    // MARK: - Pills

    private var pills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CardAnswer.pillOrder) { cat in
                    let selected = match == nil && cat == category
                    Button {
                        category = cat
                        resetShop()
                    } label: {
                        Text(cat.thaiName)
                            .font(.jakarta(14, .semibold))
                            .foregroundStyle(selected ? theme.bg : theme.muted)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(selected ? theme.ink : theme.pillBg))
                            .overlay(Capsule().strokeBorder(selected ? .clear : theme.ring, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    // MARK: - Answer

    @ViewBuilder
    private func answer(_ sheet: CardSheetData, now: Date) -> some View {
        let rec = recommendation(sheet, now: now)
        if cardStore.cards.isEmpty {
            BezelCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("เพิ่มบัตรเพื่อเริ่ม").font(.jakarta(15, .semibold)).foregroundStyle(theme.ink)
                    PillButton("เพิ่มบัตร", systemImage: "plus") { isAddingCard = true }
                }
            }
        } else if let rec, let answer = CardAnswer.make(rec, usage: sheet.usage, capGroups: cardStore.capGroups) {
            VStack(alignment: .leading, spacing: 4) {
                CardAnswerView(answer: answer)
                if answer.capText != nil {
                    Text(sheet.asOfText).font(.jakarta(11.5)).foregroundStyle(theme.muted).padding(.horizontal, 12)
                }
                if answer.requiresRegistration {
                    Text("ต้องลงทะเบียน").font(.jakarta(12.5, .semibold)).foregroundStyle(theme.warnFg)
                        .padding(.horizontal, 12)
                }
            }
        } else {
            BezelCard {
                Text("ไม่มีบัตรที่ได้เงินคืนหมวดนี้").font(.jakarta(14)).foregroundStyle(theme.muted)
            }
        }
    }

    /// The shop result's (category, merchant) when there is one, else the selected pill's category.
    private func recommendation(_ sheet: CardSheetData, now: Date) -> CardRewards.CategoryRecommendation? {
        let id = match == nil ? category.rawValue : "query"
        return CardRewards.recommendation(id: id, category: match?.category ?? category,
                                          merchants: match.map { [$0.merchant] } ?? [], cards: sheet.cards,
                                          rules: cardStore.rules, capGroups: cardStore.capGroups,
                                          usage: sheet.usage, date: now)
    }

    private var categoryPicker: some View {
        NavigationStack {
            List(CardAnswer.pillOrder) { cat in
                Button {
                    if let match { self.match = shop.correct(match, to: cat) }
                    isCorrecting = false
                } label: {
                    Label(cat.thaiName, systemImage: cat.icon)
                        .font(.jakarta(15))
                        .foregroundStyle(theme.ink)
                }
            }
            .navigationTitle("หมวดของร้านนี้")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { isCorrecting = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

#Preview {
    let cardStore = CardStore()
    return CardsTabView()
        .environmentObject(TransactionStore())
        .environmentObject(cardStore)
        .environmentObject(PhotoService())
        .environmentObject(ThemeManager())
        .environmentObject(FeedbackCenter())
        .environmentObject(GeminiCreditStore())
        .environmentObject(PromoRefresher(cardStore: cardStore, autoFetchDisabled: true))
}
