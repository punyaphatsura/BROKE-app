//
//  AddTransactionView.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import Photos
import SwiftUI

struct AddTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var feedback: FeedbackCenter
    @EnvironmentObject var cardStore: CardStore

    let slipData: SlipData?
    let transactionToEdit: Transaction?

    @State private var amount: String = ""
    @State private var description: String = ""
    @State private var date: Date = .init()
    @State private var type: TransactionType = .expense
    @State private var selectedCategory: ExpenseCategory = .others
    /// Set once the user taps a category, so typing a receiver no longer overrides it.
    @State private var pickedCategory: Bool = false
    @State private var selectedIncomeCategory: IncomeCategory = .other
    @State private var selectedBank: Bank = .unknown
    @State private var sender: String = ""
    @State private var receiver: String = ""
    @State private var refId: String = ""
    @State private var loadedImage: UIImage? = nil

    @State private var showSubTextInput: Bool = false
    @State private var rawSubText: String = ""
    @State private var subTextParseError: String? = nil

    @State private var isShowSlip: Bool = false
    @State private var draftSubTransactions: [DraftSubTransaction] = [DraftSubTransaction()]

    // Draft struct to handle text input
    struct DraftSubTransaction: Identifiable {
        let id = UUID()
        var amount: String = ""
        var category: ExpenseCategory = .others
        var note: String = ""
        /// nil shows and saves as the parent's date.
        var date: Date? = nil
        var reimbursement: Transaction.ReimbursementKind? = nil
        var isReimbursed: Bool = false
        var payment: PaymentMethod = .transfer
        var spendCategory: SpendCategory? = nil

        /// What the amount works out to; it may hold a formula like "120+85×2".
        var value: Double? { AmountFormula.evaluate(amount) }
    }

    // For custom date picker
    @State private var showDatePicker: Bool = false

    // For collapsing details
    @State private var showMoreDetails: Bool = false

    @State private var subTransactionError: String? = nil
    @State private var unknownCardLabels: [String] = []
    @State private var isAnnual: Bool = false
    @State private var isOneOff: Bool = false
    @State private var reimbursement: Transaction.ReimbursementKind? = nil
    @State private var isReimbursed: Bool = false
    @State private var payment: PaymentMethod = .transfer
    @State private var spendCategory: SpendCategory? = nil

    @State private var isCategoryExpanded: Bool = false
    /// Which amount CalculatorPad is typing into. The keypad stands in for the system keyboard, so it sits
    /// outside `focusedField`.
    private enum CalculatorTarget: Hashable { case total, item(UUID) }
    @State private var calculatorTarget: CalculatorTarget? = nil
    @FocusState private var focusedField: Field?
    @Namespace private var ns
    @Namespace private var chips

    enum Field: Hashable {
        case description
        case sender
        case receiver
        case refId
        case subNote(UUID)
    }

    init(slipData: SlipData? = nil, transactionToEdit: Transaction? = nil) {
        self.slipData = slipData
        self.transactionToEdit = transactionToEdit
    }

    /// Amount type size: shrinks as the typed value grows so it always fits the card.
    static func amountFontSize(for text: String) -> CGFloat {
        switch text.count {
        case ..<7: return 56
        case 7..<10: return 44
        default: return 34
        }
    }

    private var title: String {
        if transactionToEdit != nil { return "Edit transaction" }
        return slipData != nil ? "Review slip" : "New transaction"
    }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()

            NavigationStack {
                ScrollView {
                    ScrollViewReader { proxy in
                        VStack(spacing: 14) {
                            header
                            PillSegmented(selection: $type, options: [(.expense, "Expense"), (.income, "Income"), (.transfer, "Transfer")])
                            amountCard
                            if type != .transfer {
                                categorySection.liftTransition()
                            }
                            noteSection
                            if type == .expense {
                                Group {
                                    paymentSection
                                    whoseMoneySection
                                    subTransactionsSection
                                    flagsSection
                                }
                                .liftTransition()
                            }
                            if loadedImage != nil || transactionToEdit?.imagePath != nil {
                                slipImageSection
                            }
                            moreDetailsSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 16)
                        // Annual (recurs yearly) and one-off (never recurs) contradict each other
                        .onChange(of: isAnnual) { _, on in if on { withMotion { isOneOff = false } } }
                        .onChange(of: isOneOff) { _, on in if on { withMotion { isAnnual = false } } }
                        // New expense: follow the category last used for this receiver until one is tapped.
                        .onChange(of: receiver) { _, name in
                            guard transactionToEdit == nil, !pickedCategory else { return }
                            let category = transactionStore.category(forReceiver: name) ?? .others
                            if category != selectedCategory { withMotion { selectedCategory = category } }
                        }
                        .onChange(of: type) { _, newType in
                            if newType != .expense {
                                isAnnual = false
                                isOneOff = false
                                reimbursement = nil
                                isReimbursed = false
                            }
                        }
                        // The keypad covers the lower half; bring the item being typed into view.
                        .onChange(of: calculatorTarget) { _, target in
                            if case .item(let id) = target { withMotion { proxy.scrollTo(id, anchor: .center) } }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .background(theme.bg)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // While typing, a slim bar on the keyboard carries Save; the floating button steps aside
                    // so it doesn't ride up on the keyboard and cover the field being edited.
                    if calculatorTarget != nil {
                        VStack(spacing: 0) {
                            KeyboardBar(title: "Save", systemImage: "checkmark", isDisabled: amountValue == nil,
                                        onDone: closeCalculator, action: saveTransaction)
                            CalculatorPad(text: calculatorText)
                        }
                        .reducibleTransition(.move(edge: .bottom).combined(with: .opacity))
                    } else if focusedField != nil {
                        KeyboardBar(title: "Save", systemImage: "checkmark", isDisabled: amountValue == nil,
                                    onDone: { focusedField = nil }, action: saveTransaction)
                            .transition(.opacity)
                    } else {
                        IslandButton(transactionToEdit == nil && slipData == nil ? "Save transaction" : "Save", systemImage: "checkmark") {
                            saveTransaction()
                        }
                        .disabled(amountValue == nil)
                        .opacity(amountValue == nil ? 0.5 : 1)
                        // Opaque backing so the dimmed button doesn't show the form scrolling under it.
                        .background(Capsule().fill(theme.bg))
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .reducibleTransition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .motion(Motion.snappy, value: focusedField == nil)
                .motion(Motion.snappy, value: calculatorTarget == nil)
                // Focusing another field brings up the system keyboard, so the keypad makes way.
                .onChange(of: focusedField) { _, field in if field != nil { closeCalculator() } }
                // The item being typed was removed (deleted, or cleared as a spare empty row).
                .onChange(of: draftSubTransactions.map(\.id)) { _, ids in
                    if case .item(let id) = calculatorTarget, !ids.contains(id) { withMotion { calculatorTarget = nil } }
                }
                .toolbar(.hidden, for: .navigationBar)
            }
            .geminiLowCreditAlert()
            .onAppear {
                if let transaction = transactionToEdit {
                    populateFromTransaction(transaction)
                    loadImage(from: transaction.imagePath)
                } else {
                    populateFromSlipData()
                }
            }
            .smoothSheet(isPresented: $showDatePicker, source: "date", in: ns, detents: [.height(520)]) {
                datePickerSheet
            }
            .smoothSheet(isPresented: $showSubTextInput, source: "paste", in: ns) {
                pasteSheet
            }
            .smoothFullScreenCover(isPresented: $isShowSlip, source: "slip", in: ns) {
                if let loadedImage { SlipViewer(image: loadedImage) }
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(theme.core))
                    .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Cancel")
            Spacer()
            Text(title).font(.jakarta(16, .bold)).foregroundStyle(theme.ink)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 4)
    }

    private func caret(height: CGFloat, width: CGFloat) -> some View {
        Capsule()
            .fill(theme.accent)
            .frame(width: width, height: height)
            .phaseAnimator([1.0, 0.0]) { caret, opacity in caret.opacity(opacity) }
                animation: { _ in .easeInOut(duration: 0.5) }
    }

    /// "= ฿290" under an amount holding a formula, or a warning when it doesn't work out.
    @ViewBuilder
    private func formulaResult(of text: String, size: CGFloat) -> some View {
        if AmountFormula.isFormula(text) {
            let value = AmountFormula.evaluate(text)
            Text(value.map { "= \($0.baht)" } ?? "Not a valid amount")
                .font(.jakarta(size, .semibold))
                .monospacedDigit()
                .foregroundStyle(value == nil ? theme.danger : theme.accentText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .liftTransition()
        }
    }

    private var amountCard: some View {
        BezelCard(padding: 20) {
            VStack(spacing: 10) {
                Eyebrow("Amount")
                Button { openCalculator(.total) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("฿").font(.jakarta(34, .bold)).foregroundStyle(theme.muted)
                        Text(amount.isEmpty ? "0" : amount)
                            .font(.jakarta(Self.amountFontSize(for: amount), .bold))
                            .monospacedDigit()
                            .foregroundStyle(amount.isEmpty ? theme.muted : type == .income ? theme.income : theme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        if calculatorTarget == .total { caret(height: Self.amountFontSize(for: amount) * 0.75, width: 3) }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Amount in baht")
                .accessibilityValue(amount.isEmpty ? "0" : amount)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .motion(Motion.snappy, value: Self.amountFontSize(for: amount))
                formulaResult(of: amount, size: 15)
                HStack(spacing: 6) {
                    Button { showDatePicker = true } label: {
                        Label(dateFormatted, systemImage: "calendar")
                            .font(.jakarta(13, .medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .foregroundStyle(theme.ink)
                            .background(Capsule().fill(theme.pillBg))
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .matchedTransitionSource(id: "date", in: ns)
                    Menu {
                        Picker("Bank", selection: $selectedBank) {
                            ForEach(Bank.allCases) { bank in Text(bank.rawValue).tag(bank) }
                        }
                    } label: {
                        Label(selectedBank == .unknown ? "Bank" : selectedBank.rawValue, systemImage: "building.columns")
                            .font(.jakarta(13, .medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .foregroundStyle(theme.ink)
                            .background(Capsule().fill(theme.pillBg))
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .motion(Motion.snappy, value: AmountFormula.isFormula(amount))
        }
    }

    // MARK: Category

    private struct CategoryTile: Identifiable {
        let id: String
        let name: String
        let icon: String
        let hex: String
        let selected: Bool
        let select: () -> Void
    }

    private var categoryTiles: [CategoryTile] {
        if type == .income {
            return IncomeCategory.allCases.map { c in
                CategoryTile(id: "i\(c.rawValue)", name: c.displayName, icon: c.icon, hex: c.hex,
                             selected: selectedIncomeCategory == c) { selectedIncomeCategory = c }
            }
        }
        var cats = ExpenseCategory.allCases
        if !isCategoryExpanded {
            var visible = Array(cats.prefix(7))
            if !visible.contains(selectedCategory) { visible[6] = selectedCategory }
            cats = visible
        }
        return cats.map { c in
            CategoryTile(id: "e\(c.rawValue)", name: c.displayName, icon: c.icon, hex: c.hex,
                         selected: selectedCategory == c) { selectedCategory = c; pickedCategory = true }
        }
    }

    private var categorySection: some View {
        BezelShell(title: "Category") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 10) {
                ForEach(Array(categoryTiles.enumerated()), id: \.element.id) { index, tile in
                    Button {
                        withMotion(Motion.snappy) { tile.select() }
                    } label: {
                        VStack(spacing: 6) {
                            CategoryIcon(systemImage: tile.icon, hex: tile.hex, size: 48, selected: tile.selected)
                                .padding(.top, 5)
                            Text(tile.name)
                                .font(.jakarta(11, .semibold))
                                .foregroundStyle(theme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(tile.name)
                    .accessibilityAddTraits(tile.selected ? .isSelected : [])
                    .liftTransition(delay: Double(index) * 0.02)
                }
                if type == .expense {
                    Button {
                        withMotion { isCategoryExpanded.toggle() }
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().fill(theme.pillBg)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(theme.ink)
                                    .rotationEffect(.degrees(isCategoryExpanded ? 180 : 0))
                            }
                            .frame(width: 48, height: 48)
                            .padding(.top, 5)
                            Text(isCategoryExpanded ? "Less" : "More")
                                .font(.jakarta(11, .semibold))
                                .foregroundStyle(theme.ink)
                                .contentTransition(.opacity)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(isCategoryExpanded ? "Show fewer categories" : "Show all categories")
                }
            }
            .padding(12)
            .bezelCore()
        }
    }

    private var noteSection: some View {
        BezelShell(title: "Note") {
            TextField("Add a description...", text: $description)
                .font(.jakarta(16))
                .foregroundStyle(theme.ink)
                .focused($focusedField, equals: .description)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .bezelCore()
        }
    }

    // MARK: Whose money

    private var whoseMoneySection: some View {
        let options: [(Transaction.ReimbursementKind?, String)] = [(nil, "จ่ายเอง")] + Transaction.ReimbursementKind.allCases.map { ($0, $0.label) }
        return BezelShell(title: "เงินของใคร") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(options.indices, id: \.self) { i in
                        let value = options[i].0
                        let selected = value == reimbursement
                        Button {
                            withMotion(Motion.snappy) { reimbursement = value }
                        } label: {
                            Text(options[i].1)
                                .font(.jakarta(13, .semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .foregroundStyle(selected ? theme.bg : theme.ink)
                                .background {
                                    if selected {
                                        Capsule().fill(theme.ink).matchedGeometryEffect(id: "whose", in: chips)
                                    } else {
                                        Capsule().fill(theme.pillBg)
                                    }
                                }
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                if let kind = reimbursement {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ไม่นับเป็นรายจ่ายของคุณ และจะเตือนทุกวัน 20:00 จนกว่าจะติ๊ก")
                            .font(.jakarta(13))
                            .foregroundStyle(theme.muted)
                            .padding(.top, 10)
                        Toggle(isOn: $isReimbursed) {
                            Text(kind == .claim ? "เบิกเงินแล้ว" : "ได้เงินคืนแล้ว")
                                .font(.jakarta(14, .medium))
                                .foregroundStyle(theme.ink)
                        }
                        .toggleStyle(PillSwitchStyle())
                        .frame(minHeight: 44)
                        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                    }
                    .liftTransition()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bezelCore()
        }
    }

    // MARK: Split items

    private var subTransactionsSection: some View {
        let total = amountValue ?? 0
        let used = draftSubTransactions.reduce(0.0) { $0 + ($1.value ?? 0) }
        return BezelShell {
            VStack(spacing: 0) {
                HStack {
                    Text("Split into items").font(.jakarta(13, .bold)).foregroundStyle(theme.ink)
                    Spacer()
                    Text("\(used.baht) of \(total.baht)")
                        .font(.jakarta(13))
                        .monospacedDigit()
                        .foregroundStyle(theme.muted)
                        .rollingNumber(used)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                VStack(spacing: 0) {
                    ForEach($draftSubTransactions) { $draft in
                        subRow($draft)
                            .id(draft.id)
                            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
                            .liftTransition()
                    }

                    if let error = subTransactionError {
                        Text(error)
                            .font(.jakarta(12, .medium))
                            .foregroundStyle(theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                            .liftTransition()
                    }

                    if !unknownCardLabels.isEmpty {
                        Text("ไม่รู้จักบัตร: " + unknownCardLabels.joined(separator: ", ") + " · ตั้งชื่อในชีตได้ที่ Settings")
                            .font(.jakarta(12, .medium))
                            .foregroundStyle(theme.warnFg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                            .liftTransition()
                    }

                    if remainingAmount > 0 {
                        Button(action: addRemainingAmount) {
                            Text("Add remaining (\(remainingAmount.baht))")
                                .font(.jakarta(13, .bold))
                                .foregroundStyle(theme.accentText)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .overlay(Capsule().strokeBorder(theme.accentText, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                        }
                        .buttonStyle(PressableStyle())
                        .padding(.top, 12)
                        .liftTransition()
                    }

                    HStack(spacing: 6) {
                        PillButton("Paste a list", systemImage: "doc.on.clipboard") { showSubTextInput = true }
                            .matchedTransitionSource(id: "paste", in: ns)
                        spreadMenu
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .bezelCore()
            }
        }
        .motion(Motion.spring, value: remainingAmount > 0)
    }

    /// Replaces the items with the total in equal monthly parts, one per month from the transaction date.
    private var spreadMenu: some View {
        Menu {
            Section("Replaces the items above") {
                ForEach(Array(2...12) + [18, 24], id: \.self) { months in
                    Button("\(months) months") { spreadOverMonths(months) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar").font(.system(size: 13, weight: .medium))
                Text("Spread monthly").font(.jakarta(13, .semibold))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(theme.ink)
            .background(Capsule().fill(theme.pillBg))
            .contentShape(Capsule())
        }
        .disabled((amountValue ?? 0) <= 0)
    }

    private func spreadOverMonths(_ months: Int) {
        guard let total = amountValue, total > 0 else { return }
        withMotion {
            draftSubTransactions = SubTransaction.spread(total, over: months, from: date, category: selectedCategory).map {
                DraftSubTransaction(amount: AmountFormula.format($0.amount), category: $0.categoryId, note: $0.note,
                                    date: $0.date, payment: payment)
            }
            unknownCardLabels = []
        }
        handleDraftChange()
    }

    private func subRow(_ draft: Binding<DraftSubTransaction>) -> some View {
        // Date and payment sit on their own line: the date picker can't shrink, and squeezed between the icon and the
        // buttons it pushed the whole form wider than the screen.
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Menu {
                    ForEach(ExpenseCategory.allCases) { category in
                        Button { withMotion(Motion.snappy) { draft.wrappedValue.category = category } } label: {
                            Label(category.displayName, systemImage: category.icon)
                        }
                    }
                } label: {
                    CategoryIcon(systemImage: draft.wrappedValue.category.icon, hex: draft.wrappedValue.category.hex, size: 32)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Item category: \(draft.wrappedValue.category.displayName)")

                TextField("Note...", text: draft.note)
                    .focused($focusedField, equals: .subNote(draft.wrappedValue.id))
                    .font(.jakarta(14, .medium))
                    .foregroundStyle(theme.ink)

                Button { openCalculator(.item(draft.wrappedValue.id)) } label: {
                    VStack(alignment: .trailing, spacing: 0) {
                        HStack(spacing: 1) {
                            Text(draft.wrappedValue.amount.isEmpty ? "0" : draft.wrappedValue.amount)
                                .font(.jakarta(14, .bold))
                                .monospacedDigit()
                                .foregroundStyle(draft.wrappedValue.amount.isEmpty ? theme.muted : theme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            if calculatorTarget == .item(draft.wrappedValue.id) { caret(height: 16, width: 2) }
                        }
                        formulaResult(of: draft.wrappedValue.amount, size: 11)
                    }
                    .frame(width: 80, alignment: .trailing)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Item amount in baht")
                .accessibilityValue(draft.wrappedValue.amount.isEmpty ? "0" : draft.wrappedValue.amount)
                .onChange(of: draft.wrappedValue.amount) { handleDraftChange() }

                // A whole-transaction flag already covers every item.
                if reimbursement == nil {
                    subWhoseMoneyMenu(draft)
                }

                Button { deleteDraft(id: draft.wrappedValue.id) } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(theme.danger)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(theme.pillBg))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Remove item")
            }
            VStack(alignment: .leading, spacing: 2) {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { draft.wrappedValue.date ?? date },
                        set: { draft.wrappedValue.date = $0 }
                    ),
                    displayedComponents: .date
                )
                .labelsHidden()
                .datePickerStyle(.compact)
                .scaleEffect(0.85, anchor: .leading)
                .opacity(draft.wrappedValue.date == nil ? 0.5 : 1)
                paymentMenus(draft.payment, spend: draft.spendCategory, category: draft.wrappedValue.category, size: 11)
            }
            .padding(.leading, 54) // under the note, past the 44 pt icon and the 10 pt gap
        }
        .padding(.vertical, 6)
    }

    /// Paid by transfer, cash or a card and, for a card, its reward category. Metadata only.
    private func paymentMenus(_ payment: Binding<PaymentMethod>, spend: Binding<SpendCategory?>,
                              category: ExpenseCategory, size: CGFloat) -> some View {
        let current = paymentLabel(payment.wrappedValue)
        let resolvedSpend = spend.wrappedValue ?? .defaultFor(category)
        return HStack(spacing: 6) {
            Menu {
                Button { withMotion(Motion.snappy) { payment.wrappedValue = .transfer } } label: {
                    Label(paymentLabel(.transfer).name, systemImage: paymentLabel(.transfer).icon)
                }
                Button { withMotion(Motion.snappy) { payment.wrappedValue = .cash } } label: {
                    Label(paymentLabel(.cash).name, systemImage: paymentLabel(.cash).icon)
                }
                ForEach(cardStore.cards.filter(\.isActive)) { card in
                    Button { withMotion(Motion.snappy) { payment.wrappedValue = .card(card.id) } } label: {
                        Label(card.shortName, systemImage: "creditcard")
                    }
                }
            } label: {
                Label(current.name, systemImage: current.icon)
                    .font(.jakarta(size, .medium))
                    .foregroundStyle(current.isCard ? theme.accentText : theme.muted)
                    .lineLimit(1)
            }
            .accessibilityLabel("จ่ายด้วย: \(current.name)")

            if current.isCard {
                Menu {
                    ForEach(SpendCategory.allCases) { option in
                        Button { withMotion(Motion.snappy) { spend.wrappedValue = option } } label: {
                            Label(option.thaiName, systemImage: option.icon)
                        }
                    }
                } label: {
                    Label(resolvedSpend.thaiName, systemImage: resolvedSpend.icon)
                        .font(.jakarta(size, .medium))
                        .foregroundStyle(theme.accentText)
                        .lineLimit(1)
                }
                .accessibilityLabel("หมวดสิทธิ์บัตร: \(resolvedSpend.thaiName)")
            }
        }
    }

    private func paymentLabel(_ payment: PaymentMethod) -> (name: String, icon: String, isCard: Bool) {
        switch payment {
        case .transfer: return ("เงินโอน", "arrow.left.arrow.right", false)
        case .cash: return ("เงินสด", "banknote", false)
        case .card(let id): return (cardStore.cards.first { $0.id == id }?.shortName ?? "บัตร", "creditcard", true)
        }
    }

    private var paymentSection: some View {
        BezelShell(title: "จ่ายด้วย") {
            paymentMenus($payment, spend: $spendCategory, category: selectedCategory, size: 14)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.vertical, 6)
                .bezelCore()
        }
    }

    /// A new row inherits the previous row's payment, or the transaction's for the first row.
    private func newDraft(amount: String = "") -> DraftSubTransaction {
        DraftSubTransaction(amount: amount, payment: draftSubTransactions.last?.payment ?? payment)
    }

    /// Per-item เบิกได้ / ให้ยืม, e.g. a group meal where friends owe their share.
    private func subWhoseMoneyMenu(_ draft: Binding<DraftSubTransaction>) -> some View {
        let kind = draft.wrappedValue.reimbursement
        return Menu {
            Picker("เงินของใคร", selection: draft.reimbursement) {
                Text("จ่ายเอง").tag(Transaction.ReimbursementKind?.none)
                ForEach(Transaction.ReimbursementKind.allCases, id: \.self) { option in
                    Label(option.label, systemImage: option.icon).tag(Optional(option))
                }
            }
            if let kind {
                Toggle(kind == .claim ? "เบิกเงินแล้ว" : "ได้เงินคืนแล้ว", isOn: draft.isReimbursed)
            }
        } label: {
            Image(systemName: kind?.icon ?? "person.crop.circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(kind == nil ? theme.muted : (draft.wrappedValue.isReimbursed ? theme.muted : theme.accentText))
                .frame(width: 28, height: 28)
                .background(Circle().fill(kind == nil ? Color.clear : theme.pillBg))
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("เงินของใคร: \(kind?.label ?? "จ่ายเอง")\(draft.wrappedValue.isReimbursed ? ", คืนแล้ว" : "")")
    }

    // MARK: Flags

    private var flagsSection: some View {
        BezelShell {
            VStack(spacing: 0) {
                Toggle(isOn: $isAnnual) {
                    flagLabel("Annual expense", "กระจายเป็น ÷12 ต่อเดือนใน Analytics")
                }
                .toggleStyle(PillSwitchStyle())
                .padding(.vertical, 12)

                if isAnnual, let amtValue = amountValue, amtValue > 0 {
                    Text("฿\(amtValue.formattedCurrency) จะแสดงเต็มจำนวนในเดือนที่จ่าย และนับเป็น ≈ ฿\(Int(amtValue / 12).formattedWithSeparator)/เดือน ใน Analytics")
                        .font(.jakarta(12))
                        .foregroundStyle(theme.accentText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 10)
                        .liftTransition()
                }

                Toggle(isOn: $isOneOff) {
                    flagLabel("One-off expense", "จ่ายครั้งเดียว ไม่ประจำ: ซ่อนได้ใน Analytics")
                }
                .toggleStyle(PillSwitchStyle())
                .padding(.vertical, 12)
                .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
            }
            .padding(.horizontal, 16)
            .bezelCore()
        }
    }

    private func flagLabel(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.jakarta(14, .semibold)).foregroundStyle(theme.ink)
            Text(caption).font(.jakarta(12)).foregroundStyle(theme.muted)
        }
    }

    // MARK: Slip

    private var slipImageSection: some View {
        BezelShell {
            HStack(spacing: 12) {
                if let loadedImage {
                    Image(uiImage: loadedImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.ring, lineWidth: 1))
                        .matchedTransitionSource(id: "slip", in: ns)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedBank == .unknown ? "Slip" : "\(selectedBank.rawValue) slip")
                            .font(.jakarta(14, .semibold))
                            .foregroundStyle(theme.ink)
                        if !refId.isEmpty {
                            Text("Ref \(refId)").font(.jakarta(12)).monospacedDigit().foregroundStyle(theme.muted)
                        }
                    }
                    Spacer()
                    PillButton("View") { openSlip() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .bezelCore()
        }
    }

    // MARK: More details

    private var moreDetailsSection: some View {
        BezelShell {
            VStack(spacing: 0) {
                Button {
                    withMotion { showMoreDetails.toggle() }
                } label: {
                    HStack {
                        Text("More details").font(.jakarta(13, .bold)).foregroundStyle(theme.ink)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.muted)
                            .rotationEffect(.degrees(showMoreDetails ? 90 : 0))
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(showMoreDetails ? "Expanded" : "Collapsed")

                if showMoreDetails {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Bank").font(.jakarta(14, .medium)).foregroundStyle(theme.ink)
                            Spacer()
                            Picker("Bank", selection: $selectedBank) {
                                ForEach(Bank.allCases) { bank in Text(bank.rawValue).tag(bank) }
                            }
                            .labelsHidden()
                            .tint(theme.accentText)
                        }
                        .frame(minHeight: 50)
                        detailField(title: "Sender", text: $sender, field: .sender)
                        detailField(title: "Receiver", text: $receiver, field: .receiver)
                        detailField(title: "Reference ID", text: $refId, field: .refId)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                    .bezelCore()
                    .liftTransition()
                }
            }
        }
    }

    private func detailField(title: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.jakarta(12)).foregroundStyle(theme.muted)
            TextField(title, text: text)
                .font(.jakarta(15))
                .foregroundStyle(theme.ink)
                .focused($focusedField, equals: field)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    // MARK: - Sheets

    private var datePickerSheet: some View {
        VStack(spacing: 12) {
            DatePicker("Select date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.graphical)
                .tint(theme.accent)
                .padding(12)
                .bezelCore()
            PillButton("Done") { showDatePicker = false }
        }
        .padding(16)
    }

    private var pasteSheet: some View {
        PasteListSheet(
            text: $rawSubText,
            error: subTextParseError,
            onCancel: {
                subTextParseError = nil
                showSubTextInput = false
            },
            onRead: parseSubText
        )
    }

    private func openSlip() {
        focusedField = nil
        isShowSlip = true
    }

    // MARK: - Logic

    /// What the amount field works out to; it may hold a formula like "120+85×2".
    private var amountValue: Double? { AmountFormula.evaluate(amount) }

    /// The text the keypad edits: the total, or one split item's amount.
    private var calculatorText: Binding<String> {
        Binding(
            get: {
                guard case .item(let id) = calculatorTarget else { return amount }
                return draftSubTransactions.first { $0.id == id }?.amount ?? ""
            },
            set: { text in
                guard case .item(let id) = calculatorTarget else { amount = text; return }
                if let index = draftSubTransactions.firstIndex(where: { $0.id == id }) {
                    draftSubTransactions[index].amount = text
                }
            }
        )
    }

    private func openCalculator(_ target: CalculatorTarget) {
        focusedField = nil
        settleFormula()
        withMotion { calculatorTarget = target }
    }

    private func closeCalculator() {
        settleFormula()
        withMotion { calculatorTarget = nil }
    }

    /// Turns a formula in the amount being typed into the number it works out to.
    private func settleFormula() {
        guard calculatorTarget != nil else { return }
        let text = calculatorText
        if AmountFormula.isFormula(text.wrappedValue), let value = AmountFormula.evaluate(text.wrappedValue) {
            text.wrappedValue = AmountFormula.format(value)
        }
    }

    private var remainingAmount: Double {
        let total = amountValue ?? 0.0
        let currentUsed = draftSubTransactions.reduce(0.0) { $0 + ($1.value ?? 0.0) }
        return max(0, total - currentUsed)
    }

    private func handleDraftChange() {
        withMotion {
            // Clear error
            subTransactionError = nil

            let mainTotal = amountValue ?? 0.0
            let currentUsed = draftSubTransactions.reduce(0.0) { $0 + ($1.value ?? 0.0) }

            // 1. Cleanup: If we meet or exceed total, remove trailing empty row
            if currentUsed >= mainTotal {
                if let last = draftSubTransactions.last, last.amount.isEmpty {
                    draftSubTransactions.removeLast()
                }
            }

            // 2. Append: If we have room, and the last row is Valid/Filled, append new
            if currentUsed < mainTotal {
                if let last = draftSubTransactions.last, let val = last.value, val > 0 {
                    draftSubTransactions.append(newDraft())
                }
            }

            if currentUsed > mainTotal {
                subTransactionError = "Exceeds total amount"
            }
        }
    }

    private func addRemainingAmount() {
        let remainder = remainingAmount
        if remainder <= 0 { return }

        withMotion {
            // If last row is empty, fill it. Else append.
            if let idx = draftSubTransactions.indices.last, draftSubTransactions[idx].amount.isEmpty {
                draftSubTransactions[idx].amount = AmountFormula.format(remainder)
            } else {
                draftSubTransactions.append(newDraft(amount: AmountFormula.format(remainder)))
            }
        }
    }

    private func deleteDraft(id: UUID) {
        withMotion {
            if let index = draftSubTransactions.firstIndex(where: { $0.id == id }) {
                draftSubTransactions.remove(at: index)
            }
            if draftSubTransactions.isEmpty {
                draftSubTransactions.append(DraftSubTransaction())
            }
        }
    }

    private func parseSubText() {
        let lines = SlipExtractionService.parseSubTransactionLines(rawSubText)
        guard !lines.isEmpty else {
            withMotion { subTextParseError = "No lines matched: [card] [d/M/yyyy] category place amount, separated by tabs." }
            return
        }
        let results = SlipExtractionService.classify(lines)
        let resolved = SlipExtractionService.resolveCards(results) { cardStore.card(forLabel: $0)?.id }
        let total = results.reduce(0.0) { $0 + $1.amount }
        if (amountValue ?? 0) == 0 {
            amount = total == total.rounded(.towardZero) ? String(Int(total)) : String(total)
        }
        withMotion {
            subTextParseError = nil
            draftSubTransactions = results.enumerated().map { index, item in
                let amtStr = item.amount == item.amount.rounded(.towardZero) ? String(Int(item.amount)) : String(item.amount)
                return DraftSubTransaction(amount: amtStr, category: item.category, note: item.note, date: item.date,
                                           reimbursement: item.reimbursement,
                                           payment: resolved.cardIds[index].map(PaymentMethod.card) ?? .transfer,
                                           spendCategory: item.spendCategory)
            }
            unknownCardLabels = resolved.unknownLabels
        }
        handleDraftChange()
        showSubTextInput = false
    }

    private func populateFromTransaction(_ transaction: Transaction) {
        amount = String(transaction.amount) // Need this first for total check
        description = transaction.description
        date = transaction.date
        type = transaction.type
        if let category = transaction.categoryId { selectedCategory = category }
        if let incomeCategory = transaction.incomeCategoryId { selectedIncomeCategory = incomeCategory }
        if let bank = transaction.bank { selectedBank = bank }
        sender = transaction.sender ?? ""
        receiver = transaction.receiver ?? ""
        refId = transaction.refId ?? ""
        isAnnual = transaction.isAnnual
        isOneOff = transaction.isOneOff
        reimbursement = transaction.reimbursement
        isReimbursed = transaction.isReimbursed
        payment = transaction.payment
        spendCategory = transaction.spendCategory

        // Handle SubTransactions
        if let subs = transaction.subTransactions {
            draftSubTransactions = subs.map {
                DraftSubTransaction(amount: String($0.amount), category: $0.categoryId, note: $0.note, date: $0.date,
                                    reimbursement: $0.reimbursement, isReimbursed: $0.isReimbursed,
                                    payment: $0.payment, spendCategory: $0.spendCategory)
            }
            // Only add empty row if there is remaining amount
            let subTotal = subs.reduce(0) { $0 + $1.amount }
            if subTotal < (amountValue ?? 0.0) {
                draftSubTransactions.append(DraftSubTransaction())
            }
        } else {
            draftSubTransactions = [DraftSubTransaction()]
        }
    }

    private func saveTransaction() {
        guard let amountValue else { return }

        // Convert drafts to SubTransactions
        let finalSubs: [SubTransaction]? = {
            let valid = draftSubTransactions.compactMap { draft -> SubTransaction? in
                guard let val = draft.value, val > 0 else { return nil }
                var sub = SubTransaction(amount: val, categoryId: draft.category, note: draft.note, date: draft.date,
                                         reimbursement: draft.reimbursement, isReimbursed: draft.reimbursement != nil && draft.isReimbursed)
                sub.payment = draft.payment
                sub.spendCategory = sub.cardId == nil ? nil : (draft.spendCategory ?? .defaultFor(draft.category))
                return sub
            }
            return valid.isEmpty ? nil : valid
        }()

        let isEdit = transactionToEdit != nil
        var transaction: Transaction
        if var edited = transactionToEdit {
            edited.amount = amountValue
            edited.description = description.isEmpty ? (type == .income ? "Income" : (type == .expense ? "Expense" : "Transfer")) : description
            edited.date = date
            edited.type = type
            edited.sender = sender.isEmpty ? nil : sender
            edited.receiver = receiver.isEmpty ? nil : receiver
            edited.categoryId = type == .expense ? selectedCategory : nil
            edited.incomeCategoryId = type == .income ? selectedIncomeCategory : nil
            edited.bank = selectedBank == .unknown ? nil : selectedBank
            edited.refId = refId.isEmpty ? nil : refId
            edited.subTransactions = finalSubs
            edited.isAnnual = type == .expense ? isAnnual : false
            edited.isOneOff = type == .expense ? isOneOff : false
            edited.reimbursement = type == .expense ? reimbursement : nil
            edited.isReimbursed = type == .expense && reimbursement != nil && isReimbursed
            transaction = edited
        } else {
            transaction = Transaction(
                refId: refId.isEmpty ? nil : refId,
                amount: amountValue,
                description: description.isEmpty ? (type == .income ? "Income" : (type == .expense ? "Expense" : "Transfer")) : description,
                date: date,
                sender: sender.isEmpty ? nil : sender,
                receiver: receiver.isEmpty ? nil : receiver,
                type: type,
                source: slipData != nil ? .scan : .manual,
                categoryId: type == .expense ? selectedCategory : nil,
                incomeCategoryId: type == .income ? selectedIncomeCategory : nil,
                bank: selectedBank == .unknown ? nil : selectedBank,
                imagePath: nil,
                subTransactions: finalSubs,
                isAnnual: type == .expense ? isAnnual : false,
                isOneOff: type == .expense ? isOneOff : false,
                reimbursement: type == .expense ? reimbursement : nil,
                isReimbursed: type == .expense && reimbursement != nil && isReimbursed
            )
        }
        transaction.payment = type == .expense ? payment : .transfer
        transaction.spendCategory = transaction.cardId == nil ? nil : (spendCategory ?? .defaultFor(selectedCategory))

        // Dismiss first so the sheet zooms back, then let the row animate into the list behind it.
        dismiss()
        let store = transactionStore
        let feedback = feedback
        let character = theme.character
        afterSheetDismiss {
            withMotion {
                if isEdit { store.updateTransaction(transaction) } else { store.addTransaction(transaction) }
            }
            let parts = Calendar.current.dateComponents([.month, .year], from: transaction.date)
            let month = store.getTransactions(byMonth: parts.month ?? 0, year: parts.year ?? 0)
            feedback.react(FeedbackCenter.savedEvent(for: transaction, monthExpenses: month), character: character)
        }
    }

    // MARK: - Helper Methods

    private var dateFormatted: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d MMM, HH:mm"
        return formatter.string(from: date)
    }

    private func populateFromSlipData() {
        guard let slipData = slipData else { return }

        if let parsedAmount = slipData.parsedAmount { amount = String(parsedAmount) }
        if let parsedDate = slipData.parsedDate { date = parsedDate }
        if let detectedBank = slipData.detectedBank { selectedBank = detectedBank }

        sender = slipData.sender
        receiver = slipData.receiver
        refId = slipData.refId
        description = "Transfer to \(slipData.receiver)"
        type = .expense
    }

    private func loadImage(from localIdentifier: String?) {
        guard let localIdentifier = localIdentifier else { return }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject else { return }

        let manager = PHCachingImageManager.default()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true

        manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 1000, height: 1000),
            contentMode: .aspectFit,
            options: options
        ) { image, _ in
            DispatchQueue.main.async {
                withMotion { self.loadedImage = image }
            }
        }
    }

    // MARK: - Zoomable ScrollView (UIKit)

    struct ZoomableScrollView<Content: View>: UIViewRepresentable {
        let content: Content

        init(@ViewBuilder content: () -> Content) {
            self.content = content()
        }

        func makeUIView(context: Context) -> UIScrollView {
            let scrollView = UIScrollView()
            scrollView.delegate = context.coordinator
            scrollView.maximumZoomScale = 5.0
            scrollView.minimumZoomScale = 1.0
            scrollView.bouncesZoom = true
            scrollView.backgroundColor = .clear

            let hostingController = UIHostingController(rootView: content)
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false
            hostingController.view.backgroundColor = .clear

            scrollView.addSubview(hostingController.view)

            NSLayoutConstraint.activate([
                hostingController.view.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
                hostingController.view.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
                hostingController.view.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
                hostingController.view.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            ])

            return scrollView
        }

        func updateUIView(_: UIScrollView, context _: Context) {}

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        class Coordinator: NSObject, UIScrollViewDelegate {
            var parent: ZoomableScrollView

            init(_ parent: ZoomableScrollView) {
                self.parent = parent
            }

            func viewForZooming(in scrollView: UIScrollView) -> UIView? {
                return scrollView.subviews.first
            }
        }
    }
}

/// Full-screen slip photo. Zooms out of the thumbnail (see smoothFullScreenCover); pinch to zoom, swipe down or tap
/// outside the photo to close.
private struct SlipViewer: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            AddTransactionView.ZoomableScrollView {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
            .padding()

            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(.ultraThinMaterial))
                            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Close slip")
                    .padding(16)
                }
                Spacer()
                Text("Pinch to zoom")
                    .font(.jakarta(13))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .padding(.bottom, 32)
            }
        }
    }
}

/// "Fill items from a list" sheet. Its own view so it owns its focus: @FocusState doesn't cross into a sheet.
private struct PasteListSheet: View {
    @EnvironmentObject var theme: ThemeManager
    @Binding var text: String
    let error: String?
    let onCancel: () -> Void
    let onRead: () -> Void
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        // Full height + scroll so the field and its button stay reachable above the keyboard.
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button(action: onCancel) {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(theme.ink)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(theme.core))
                                .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("Cancel")
                        Spacer()
                        Text("Fill items from a list").font(.jakarta(16, .bold)).foregroundStyle(theme.ink)
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }

                    BezelShell {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("One item per line: category, place, amount. Tabs from a spreadsheet work too.")
                                .font(.jakarta(13))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 12)
                                .padding(.top, 8)
                                .padding(.bottom, 10)
                            TextEditor(text: $text)
                                .font(.system(.body, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .focused($focused)
                                .frame(minHeight: 160)
                                .padding(12)
                                .bezelCore()
                                .accessibilityLabel("List of items")
                        }
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.jakarta(13, .semibold))
                            .foregroundStyle(theme.warnFg)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(theme.warnBg))
                            .liftTransition()
                    }

                    IslandButton("Fill items", systemImage: "list.bullet") {
                        focused = false
                        onRead()
                    }
                    .disabled(isEmpty)
                }
                .padding(16)
                .motion(Motion.spring, value: error)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if focused {
                    KeyboardBar(title: "Fill items", systemImage: "list.bullet", isDisabled: isEmpty,
                                onDone: { focused = false }) {
                        focused = false
                        onRead()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task {
                // Focus once the zoom-in has landed; focusing mid-transition is dropped.
                try? await Task.sleep(for: .milliseconds(500))
                focused = true
            }
        }
    }
}
