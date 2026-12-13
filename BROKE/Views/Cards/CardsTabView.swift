//
//  CardsTabView.swift
//  BROKE
//

import PhotosUI
import SwiftUI

/// The Cards tab: ask which card to pay with (by shop, typed or photographed), then browse each card's promos.
struct CardsTabView: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var geminiCredit: GeminiCreditStore
    @EnvironmentObject var refresher: PromoRefresher
    @State private var shop = ShopQueryService()
    @State private var query = ""
    @State private var match: ShopMatch?
    /// Jev's answers for `match`; nil until they arrive.
    @State private var answers: [String: Double]?
    /// The last ask sent to Jev, for the debug view of it.
    @State private var jevAsk: JevAsk?
    @State private var isShowingJev = false
    @State private var isAsking = false
    @State private var askError: String?
    /// Bumped when the field is cleared, so a late shop answer is dropped.
    @State private var askGeneration = 0
    @State private var isConfirmingRefresh = false
    @State private var isShowingCamera = false
    @State private var isShowingLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var isCorrecting = false
    @State private var isAddingCard = false
    @State private var isPinning = false
    /// What the user will pay, optional: decides promos with a minimum spend.
    @State private var amountText = ""
    @FocusState private var isAmountFocused: Bool

    var body: some View {
        let now = Date()
        let sheet = CardSheetData(cardStore: cardStore, transactions: transactionStore.getAllTransactions(), now: now)
        let current = currentPick(sheet, now: now)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                askBar
                if let match {
                    ShopResultLine(match: match) { isCorrecting = true }
                    amountField(current)
                }
                answer(current)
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
        // No bill typed and a minimum-spend promo hangs on it: ask for the amount.
        .onChange(of: answers) { _, answers in
            guard answers != nil, amount == nil else { return }
            let sheet = CardSheetData(cardStore: cardStore, transactions: transactionStore.getAllTransactions(), now: .now)
            if currentPick(sheet, now: .now)?.waitingOnAmount != nil { isAmountFocused = true }
        }
        .sheet(isPresented: $isCorrecting) { categoryPicker }
        .sheet(isPresented: $isPinning) { pinPicker }
        #if DEBUG
        .sheet(isPresented: $isShowingJev) { if let jevAsk { JevLogSheet(ask: jevAsk) } }
        #endif
        .addCardFlow(isPresented: $isAddingCard)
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
                // Clearing by typing drops the shop answer; askPhoto's own clear does not.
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

    private var amount: Double? {
        Double(amountText.replacingOccurrences(of: ",", with: "")).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Optional bill amount: promos with a minimum spend count only when it reaches them.
    /// The ranking follows the amount as it is typed; "คำนวณ" closes the keyboard so the result shows.
    private func amountField(_ pick: CardPicker.Pick?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("ยอดที่จะจ่าย").font(.jakarta(13.5)).foregroundStyle(theme.muted)
                Spacer(minLength: 0)
                TextField("ไม่ใส่ก็ได้", text: $amountText)
                    .keyboardType(.decimalPad)
                    .focused($isAmountFocused)
                    .multilineTextAlignment(.trailing)
                    .font(.jakarta(15, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                    .frame(maxWidth: 140)
                    .accessibilityLabel("ยอดที่จะจ่าย บาท")
                Text("฿").font(.jakarta(15, .semibold)).foregroundStyle(theme.muted)
                if isAmountFocused {
                    Button { isAmountFocused = false } label: {
                        Text("คำนวณ")
                            .font(.jakarta(13.5, .semibold))
                            .foregroundStyle(theme.onAccent)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(Capsule().fill(theme.accent))
                            .frame(height: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, isAmountFocused ? 5 : 16)
            .frame(height: 44)
            .background(Capsule().fill(theme.core2))
            .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
            if amount == nil, let option = pick?.waitingOnAmount, let minimum = option.rule.minSpendPerTxn {
                let reward = PromoLine.amount(option.rule).map { "\($0.value) " } ?? ""
                Text("ใส่ยอดเพื่อเช็กโปร \(reward)ของ \(option.card.shortName) (ขั้นต่ำ \(CardFormat.baht(minimum)))")
                    .font(.jakarta(12.5))
                    .foregroundStyle(theme.warnFg)
                    .padding(.horizontal, 16)
            }
        }
    }

    /// A bill typed with the shop ("MK 1300") goes to the amount field; only the shop is looked up.
    private func askText() {
        guard !isAsking else { return }
        let (text, typed) = ShopQueryService.splitAmount(query)
        if let typed { amountText = CardFormat.num(typed) }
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

    /// One ask at a time: Gemini names the shop, then Jev judges which rules cover it.
    /// Results are kept only if no field clear came in between.
    private func ask(generation: Int, _ work: @escaping () async throws -> ShopMatch?) {
        Task {
            do {
                let found = try await work()
                guard generation == askGeneration else { return }
                match = found
                answers = nil
                jevAsk = nil
                if let found { try await judge(found, generation: generation) }
            } catch {
                guard generation == askGeneration else { return }
                let message = error.localizedDescription
                askError = message == SlipExtractionService.creditsDepletedMessage ? message : "ถามไม่สำเร็จ ลองใหม่"
            }
            isAsking = false
        }
    }

    /// Asks Jev about every merchant and category rule for `shop`. No rules to ask about: no call.
    private func judge(_ shop: ShopMatch, generation: Int) async throws {
        let questions = CardPicker.questions(shop: shop, cards: cardStore.cards, rules: cardStore.rules, date: .now)
        let state = CardPicker.state(shop)
        let result = questions.isEmpty ? [:] : try await JevClient().nouls(state: state, questions: questions)
        guard generation == askGeneration else { return }
        answers = result
        jevAsk = JevAsk(state: state, questions: questions, answers: result)
    }

    /// Drops the shop result and any ask in flight.
    private func resetShop() {
        askGeneration += 1
        isAsking = false
        amountText = ""
        match = nil
        answers = nil
        jevAsk = nil
        askError = nil
    }

    // MARK: - Answer

    /// The card pick for the current shop, once Jev's answers are in.
    private func currentPick(_ sheet: CardSheetData, now: Date) -> CardPicker.Pick? {
        guard let match, let answers else { return nil }
        return CardPicker.pick(shop: match, answers: answers, cards: cardStore.cards, rules: cardStore.rules,
                               capGroups: cardStore.capGroups, usage: sheet.usage,
                               pinnedCardId: cardStore.pinnedCard(for: match.merchant), amount: amount, date: now)
    }

    @ViewBuilder
    private func answer(_ pick: CardPicker.Pick?) -> some View {
        if cardStore.cards.isEmpty {
            BezelCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("เพิ่มบัตรเพื่อเริ่ม").font(.jakarta(15, .semibold)).foregroundStyle(theme.ink)
                    PillButton("เพิ่มบัตร", systemImage: "plus") { isAddingCard = true }
                }
            }
        } else if let match, let pick {
            if let top = pick.top {
                CardPickView(pick: pick, top: top, amount: amount, onPin: { isPinning = true }, onWrongShop: {
                    shop.forget(match)
                    query = ""
                    resetShop()
                })
            } else {
                BezelCard {
                    Text("ไม่มีบัตรที่ใช้ได้ที่ร้านนี้").font(.jakarta(14)).foregroundStyle(theme.muted)
                }
            }
            #if DEBUG
            if jevAsk != nil {
                Button("ดูสิ่งที่ส่งให้ Jev") { isShowingJev = true }
                    .font(.jakarta(13, .semibold)).foregroundStyle(theme.accentText)
            }
            #endif
        }
    }

    private var categoryPicker: some View {
        NavigationStack {
            List(SpendCategory.pickerOrder) { cat in
                Button {
                    isCorrecting = false
                    guard let match else { return }
                    let fixed = shop.correct(match, to: cat)
                    ask(generation: beginAsk()) { fixed }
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

    /// "ใช้ใบอื่น แล้วจำไว้": the chosen card becomes the pick for this shop from now on.
    private var pinPicker: some View {
        NavigationStack {
            List(cardStore.cards.filter(\.isActive)) { card in
                Button {
                    if let match { cardStore.pin(card.id, merchant: match.merchant) }
                    isPinning = false
                } label: {
                    HStack(spacing: 12) {
                        CardArtView(card: card, size: CGSize(width: 50, height: 32))
                        Text(card.shortName).font(.jakarta(15)).foregroundStyle(theme.ink)
                    }
                }
            }
            .navigationTitle(match.map { "ใช้บัตรไหนที่ \($0.merchant)" } ?? "ใช้บัตรไหน")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { isPinning = false } }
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
