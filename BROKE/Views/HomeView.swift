//
//  HomeView.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import Photos
import PhotosUI
import SwiftUI

struct HomeView: View {
    var openCards: () -> Void = {}
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var photoService: PhotoService
    @EnvironmentObject var feedback: FeedbackCenter
    @StateObject private var scannerViewModel = SlipScannerViewModel()
    @StateObject private var viewModel = HomeViewModel()
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns

    @State private var newSlipsCount: Int = 0
    @State private var showingQuotaAlert = false
    @State private var quotaNotice: QuotaNotice = .dailyLimit
    @State private var showStickyHeader = false
    @State private var stickyDate: Date = Date()
    @State private var stickyExpense: Double = 0
    @State private var stickyIncome: Double = 0
    @State private var stickyPillHeight: CGFloat = 0
    /// Space kept above the list while the pill shows, and the pill's gap from the top of that space.
    private let stickySpace: CGFloat = 64
    private let stickyPillTop: CGFloat = 4
    @State private var transactionContentPositions: [UUID: CGFloat] = [:]
    @State private var scrollOffset: CGFloat = 0
    @State private var monthForward = true
    @State private var didGreet = false
    @EnvironmentObject var theme: ThemeManager
    @AppStorage("userName") private var userName: String = ""

    // Computed properties for counts
    var unprocessedCount: Int {
        photoService.assets.filter { !ImageHashManager.shared.isProcessed(asset: $0) }.count
    }

    var processedCount: Int {
        newSlipsCount - unprocessedCount
    }

    private var slipBannerBankSources: String {
        let banks = viewModel.recentScannedTransactions
            .compactMap { $0.bank }
            .filter { $0 != .unknown }
        let uniqueNames = NSOrderedSet(array: banks.map { $0.rawValue })
            .array as? [String] ?? []
        guard !uniqueNames.isEmpty else { return "Tap Scan to review" }
        return uniqueNames.prefix(4).joined(separator: " and ")
    }

    var groupedTransactions: [(key: Date, value: [Transaction])] {
        let grouped = Dictionary(grouping: transactionStore.transactions) { transaction in
            Calendar.current.startOfDay(for: transaction.date)
        }
        return grouped.sorted { $0.key > $1.key }
    }

    // Cached per-transaction cumulative totals and section dates.
    // Rebuilt when transactions change, NOT on every scroll frame.
    @State private var cumExpenseCache: [UUID: Double] = [:]
    @State private var cumIncomeCache: [UUID: Double] = [:]
    @State private var sectionDateCache: [UUID: Date] = [:]

    private func rebuildScrollCaches() {
        let ordered = groupedTransactions.flatMap { $0.value.sorted { $0.date > $1.date } }
        var cumE = 0.0, cumI = 0.0
        var expD = [UUID: Double](), incD = [UUID: Double]()
        for txn in ordered.reversed() {
            if txn.type == .expense { cumE += txn.ownExpenseAmount }
            else if txn.type == .income { cumI += txn.amount }
            expD[txn.id] = cumE
            incD[txn.id] = cumI
        }
        cumExpenseCache = expD
        cumIncomeCache = incD
        var dates = [UUID: Date]()
        for section in groupedTransactions {
            for txn in section.value { dates[txn.id] = section.key }
        }
        sectionDateCache = dates
    }

    private var annualMonthlyBurden: Double {
        let currentYear = Calendar.current.component(.year, from: Date())
        return annualExpenses(from: transactionStore.getAllTransactions().compactMap(\.ownShare), year: currentYear)
            .reduce(0.0) { $0 + $1.amount } / 12.0
    }

    /// Today's income minus own spending, for the mascot tap reaction.
    private var todayNet: Double {
        transactionStore.getAllTransactions()
            .filter { Calendar.current.isDateInToday($0.date) }
            .reduce(0) { sum, t in
                t.type == .income ? sum + t.amount : sum - t.ownExpenseAmount
            }
    }

    private var isViewingCurrentMonth: Bool {
        let now = Calendar.current.dateComponents([.year, .month], from: Date())
        return viewModel.currentYear == now.year && viewModel.currentMonth == now.month
    }

    private var monthKey: String { "\(viewModel.currentYear)-\(viewModel.currentMonth)" }

    var body: some View {
        ZStack(alignment: .top) {
            theme.bg.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 14) {
                    characterHeader
                    monthSwitcher
                    VStack(spacing: 14) {
                        heroBalanceCard
                        CardCheatSheetCard(isCurrentMonth: isViewingCurrentMonth, onOpen: openCards)
                        PendingReimbursementsCard()
                        if scannerViewModel.isProcessing && newSlipsCount > 0 {
                            scanProgressCard.liftTransition()
                        }
                        if !viewModel.recentScannedTransactions.isEmpty {
                            slipBanner.liftTransition()
                        }
                        lazyTransactionList
                    }
                    .id(monthKey)
                    .monthSlideTransition(forward: monthForward)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 110)
                .coordinateSpace(name: "homeContent")
                .motion(Motion.spring, value: scannerViewModel.isProcessing)
                .motion(Motion.spring, value: viewModel.recentScannedTransactions.isEmpty)
            }
            // Reserve space equal to the sticky header height so it never covers a row
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: showStickyHeader ? stickySpace : 0)
                    .motion(Motion.snappy, value: showStickyHeader)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                // Measured from the content top, so the sticky header's own inset can't move it: contentOffset
                // alone drops by the inset when the header shows, which re-hid it in an endless loop.
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                scrollOffset = newOffset
                updateStickyHeaderFromPositions()
            }
            .onPreferenceChange(TransactionContentPositionKey.self) { positions in
                // Replace, don't merge: merged rows outlived their month and kept stale positions.
                transactionContentPositions = positions
                updateStickyHeaderFromPositions()
            }
            .refreshable { await refreshData() }
            .smoothSheet(isPresented: $viewModel.showingAddTransaction, source: "add", in: ns) {
                AddTransactionView()
            }
            .smoothSheet(item: $viewModel.selectedTransactionForReview, source: { AnyHashable($0.id) }, in: ns) { transaction in
                AddTransactionView(transactionToEdit: transaction)
            }
            .onReceive(photoService.$isLoadingComplete) { isComplete in
                if isComplete { triggerBatchScan() }
            }
            .onReceive(scannerViewModel.$processedSlipData) { slipData in
                if let slipData { saveTransactionFromSlip(slipData) }
            }
            .onReceive(scannerViewModel.$errorMessage) { error in
                if let error, let notice = QuotaNotice.from(errorMessage: error) {
                    quotaNotice = notice
                    withMotion { showingQuotaAlert = true }
                    feedback.react(.quota, character: theme.character)
                }
            }
            .onChange(of: scannerViewModel.isProcessing) { _, processing in
                if processing, newSlipsCount > 0 {
                    feedback.react(.scanning(done: max(0, processedCount), total: newSlipsCount), character: theme.character)
                }
            }
            .onAppear {
                updateTransactionsList()
                rebuildScrollCaches()
                if newSlipsCount == 0 && unprocessedCount > 0 {
                    newSlipsCount = unprocessedCount
                }
                if !didGreet {
                    didGreet = true
                    feedback.react(.open(Date()), character: theme.character)
                }
            }
            .onChange(of: viewModel.currentMonth) { updateTransactionsList() }
            .onChange(of: viewModel.currentYear) { updateTransactionsList() }
            .onReceive(transactionStore.$transactions) { _ in rebuildScrollCaches() }

            // Sticky cumulative header overlay. State set from scroll callbacks ignores withAnimation (and insertion
            // transitions), so it always stays in the tree and animates its own properties.
            StickyScrollHeader(
                date: stickyDate,
                cumulativeExpense: stickyExpense,
                cumulativeIncome: stickyIncome
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stickyPillHeight = $0 }
            .padding(.horizontal, 12)
            .padding(.top, stickyPillTop)
            .opacity(showStickyHeader ? 1 : 0)
            .offset(y: showStickyHeader || reduceMotion ? 0 : -24)
            .motion(Motion.snappy, value: showStickyHeader)
            .allowsHitTesting(showStickyHeader)
            .accessibilityHidden(!showStickyHeader)

            if showingQuotaAlert {
                quotaAlert
            }
        }
    }

    // MARK: - Subviews

    private var characterHeader: some View {
        HStack(spacing: 12) {
            // Mascot themes: the mascot perches on the hero card instead (see heroBalanceCard).
            Button {
                feedback.react(.tap(todayNet: todayNet), character: theme.character)
            } label: {
                Text(String(userName.first ?? "B").uppercased())
                    .font(.jakarta(17, .bold))
                    .foregroundStyle(theme.ink)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(theme.core).overlay(Circle().strokeBorder(theme.ring, lineWidth: 1)))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Today so far")

            VStack(alignment: .leading, spacing: 2) {
                Text(userName.isEmpty ? "Hi there" : userName)
                    .font(.jakarta(20, .bold))
                    .tracking(-0.4)
                    .foregroundStyle(theme.ink)
                Text(feedback.line)
                    .font(.jakarta(13))
                    .foregroundStyle(theme.muted)
                    .lineLimit(2)
                    .id(feedback.line)
                    .reducibleTransition(.push(from: .bottom))
            }
            .clipped()
            .motion(Motion.snappy, value: feedback.line)

            Spacer(minLength: 8)

            Button { viewModel.showingAddTransaction = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.onAccent)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(theme.accent))
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
            }
            .buttonStyle(PressableStyle())
            .matchedTransitionSource(id: "add", in: ns)
            .accessibilityLabel("Add transaction")
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }

    private var monthSwitcher: some View {
        HStack {
            Button { changeMonth(forward: false) } label: { chevron("chevron.left") }
                .accessibilityLabel("Previous month")
            Spacer()
            Text(viewModel.monthYearString)
                .font(.jakarta(14, .semibold))
                .foregroundStyle(theme.ink)
                .contentTransition(.opacity)
            Spacer()
            Button { changeMonth(forward: true) } label: { chevron("chevron.right") }
                .disabled(viewModel.isCurrentMonthAndYear)
                .opacity(viewModel.isCurrentMonthAndYear ? 0.4 : 1)
                .accessibilityLabel("Next month")
        }
        .padding(2)
        .background(Capsule().fill(theme.shell))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
    }

    private func chevron(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.ink)
            .frame(width: 40, height: 40)
            .background(Circle().fill(theme.core))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var heroBalanceCard: some View {
        let income = transactionStore.totalIncome()
        let expense = transactionStore.totalExpense()
        let net = income - expense
        return BezelShell {
            VStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow("Net this month")
                    Text((net < 0 ? "−" : "") + net.baht)
                        .font(.jakarta(50, .bold))
                        .tracking(-2.2)
                        .monospacedDigit()
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .rollingNumber(net)
                        .padding(.top, 14)
                    if annualMonthlyBurden > 0 {
                        Text("After \(annualMonthlyBurden.baht) set aside for yearly bills")
                            .font(.jakarta(13))
                            .foregroundStyle(theme.muted)
                            .padding(.top, 8)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ThemeTexture())
                .bezelCore()

                HStack(spacing: 5) {
                    statTile("In", value: income, text: income.signedBaht, color: theme.income)
                    statTile("Out", value: expense, text: (-expense).signedBaht, color: theme.ink)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if theme.hasMascot {
                // Perched on the card's top edge; handles its own tap so it can hop before reacting.
                MascotView(size: 64, mood: feedback.mood) {
                    feedback.react(.tap(todayNet: todayNet), character: theme.character)
                }
                .accessibilityLabel("Tap the mascot")
                .offset(x: -16, y: -40)
                .reducibleTransition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
        }
        .padding(.top, theme.hasMascot ? 26 : 0)
    }

    private func statTile(_ label: String, value: Double, text: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.jakarta(12)).foregroundStyle(theme.muted)
            Text(text)
                .font(.jakarta(20, .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .rollingNumber(value)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bezelCore(fill: theme.core2)
    }

    private var scanProgressCard: some View {
        let total = max(newSlipsCount, 1)
        let done = min(max(processedCount, 0), total)
        return BezelCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Eyebrow("Reading slips")
                    Spacer()
                    Text("\(done) of \(newSlipsCount)")
                        .font(.jakarta(14, .bold))
                        .monospacedDigit()
                        .foregroundStyle(theme.ink)
                        .rollingNumber(Double(done))
                }
                GeometryReader { geo in
                    Capsule().fill(theme.bar)
                        .overlay(alignment: .leading) {
                            Capsule().fill(theme.accent)
                                .frame(width: geo.size.width * CGFloat(done) / CGFloat(total))
                        }
                }
                .frame(height: 8)
                .padding(.top, 12)
                .motion(Motion.spring, value: done)
                Text("Pull down any time to check for new slips")
                    .font(.jakarta(12))
                    .foregroundStyle(theme.muted)
                    .padding(.top, 8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var slipBanner: some View {
        let count = viewModel.recentScannedTransactions.count
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(theme.pillBg)
                if theme.hasMascot {
                    MascotView(size: 34, mood: .alert)
                } else {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(theme.accentText)
                }
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(theme.character == .normal ? "\(count) new slips added"
                     : theme.character == .penguin ? "I caught \(count) new slips" : "Found \(count) new slips")
                    .font(.jakarta(15, .semibold))
                    .foregroundStyle(theme.ink)
                    .rollingNumber(Double(count))
                Text(slipBannerBankSources)
                    .font(.jakarta(12))
                    .foregroundStyle(theme.muted)
            }
            Spacer()
        }
        .padding(.leading, 6)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
        .background(Capsule().fill(theme.core))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 10)
    }

    private var lazyTransactionList: some View {
        LazyVStack(spacing: 14) {
            if groupedTransactions.isEmpty {
                emptyMonth.liftTransition()
            }
            ForEach(groupedTransactions, id: \.key) { section in
                DaySection(date: section.key, transactions: section.value, namespace: ns, trackPositions: true)
                    .liftTransition()
            }
        }
    }

    private var emptyMonth: some View {
        let voice = Voice.emptyMonth(theme.character, month: viewModel.monthYearString, isCurrent: viewModel.isCurrentMonthAndYear)
        return BezelCard(padding: 24, textured: true) {
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(theme.pillBg)
                    if theme.hasMascot {
                        MascotView(size: 52, mood: .sleepy)
                    } else {
                        Image(systemName: "tray")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(theme.muted)
                    }
                }
                .frame(width: 64, height: 64)
                Text(voice.title)
                    .font(.jakarta(15, .bold))
                    .foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                Text(voice.body)
                    .font(.jakarta(13))
                    .foregroundStyle(theme.muted)
                    .multilineTextAlignment(.center)
                if viewModel.isCurrentMonthAndYear {
                    PillButton("Add transaction", systemImage: "plus") { viewModel.showingAddTransaction = true }
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var quotaAlert: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { withMotion { showingQuotaAlert = false } }
                .transition(.opacity)
                .accessibilityHidden(true)
            BezelCard(padding: 18) {
                VStack(spacing: 8) {
                    ZStack {
                        Circle().fill(theme.warnBg)
                        if theme.hasMascot {
                            MascotView(size: 52, mood: .sleepy)
                        } else {
                            Image(systemName: quotaNotice == .creditsDepleted ? "creditcard" : "clock")
                                .font(.system(size: 26, weight: .medium))
                                .foregroundStyle(theme.warnFg)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .padding(.bottom, 4)
                    Text(quotaNotice == .creditsDepleted ? "Gemini credits ran out" : "Daily limit reached")
                        .font(.jakarta(18, .bold))
                        .foregroundStyle(theme.ink)
                    Text(quotaNotice == .creditsDepleted
                         ? "Top up in AI Studio (ai.studio/projects). Slips with a QR code still work."
                         : "Gemini has read all the slips it can today. Slips with a QR code still work. Pull down tomorrow to read the rest.")
                        .font(.jakarta(14))
                        .foregroundStyle(theme.muted)
                        .multilineTextAlignment(.center)
                    Button { withMotion { showingQuotaAlert = false } } label: {
                        Text("OK")
                            .font(.jakarta(15, .bold))
                            .foregroundStyle(theme.bg)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Capsule().fill(theme.ink))
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(width: 300)
            .reducibleTransition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { withMotion { showingQuotaAlert = false } }
        .zIndex(2)
    }

    // MARK: - Actions

    private func changeMonth(forward: Bool) {
        // Commit the slide direction before the month swap, so the outgoing month leaves the right way too.
        monthForward = forward
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16)) // one frame: lets the direction render first
            withMotion(Motion.gentle) {
                if forward { viewModel.nextMonth() } else { viewModel.previousMonth() }
                updateTransactionsList()
            }
        }
    }

    private func updateTransactionsList() {
        transactionStore.showMonth(viewModel.currentMonth, year: viewModel.currentYear)
    }

    private func saveTransactionFromSlip(_ slipData: SlipData) {
        viewModel.saveTransactionFromSlip(slipData, into: transactionStore) { data in
            scannerViewModel.suggestCategory(for: data)
        }

        // Refresh list if added transaction belongs to current view
        let calendar = Calendar.current
        let transMonth = calendar.component(.month, from: slipData.parsedDate ?? Date())
        let transYear = calendar.component(.year, from: slipData.parsedDate ?? Date())

        if transMonth == viewModel.currentMonth, transYear == viewModel.currentYear {
            withMotion { updateTransactionsList() }
        }

        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }

    private func triggerBatchScan() {
        // Only reset if we are starting a fresh batch
        if unprocessedCount > 0 {
            // Set the fixed count for this batch
            newSlipsCount = viewModel.recentScannedTransactions.count + unprocessedCount
            feedback.react(.slipsFound(unprocessedCount), character: theme.character)
        }
        scannerViewModel.processBatch(assets: photoService.assets) { _ in }
    }

    private func refreshData() async {
        photoService.fetchPhotos()

        try? await Task.sleep(nanoseconds: 1 * 1_000_000_000)

        await MainActor.run {
            triggerBatchScan()
            withMotion { updateTransactionsList() }
        }
    }

    private func updateStickyHeaderFromPositions() {
        guard scrollOffset > 0 else {
            if showStickyHeader { showStickyHeader = false }
            return
        }
        guard !transactionContentPositions.isEmpty else { return }

        // scrollOffset is the content y at the bottom of the space kept for the pill; the pill ends a little above it.
        let barBottom = scrollOffset - (stickySpace - stickyPillTop - stickyPillHeight)
        guard let txnId = Self.stickyRow(positions: transactionContentPositions, barBottom: barBottom,
                                         inMonth: Set(cumExpenseCache.keys)) else { return }

        let date = sectionDateCache[txnId] ?? stickyDate
        let expense = cumExpenseCache[txnId] ?? 0
        let income = cumIncomeCache[txnId] ?? 0
        guard !showStickyHeader || date != stickyDate || expense != stickyExpense || income != stickyIncome else { return }

        // Plain assignment: the header animates itself (see the overlay); withMotion has no effect in scroll callbacks.
        showStickyHeader = true
        stickyDate = date
        stickyExpense = expense
        stickyIncome = income
    }

    /// The row whose running totals the sticky header shows: the first row whose top edge hasn't reached the
    /// bottom of the pill (`barBottom`, in the "homeContent" space).
    static func stickyRow(positions: [UUID: CGFloat], barBottom: CGFloat, inMonth: Set<UUID>) -> UUID? {
        // Only this month's rows: a row from the month you just left has no running totals and would show ฿0.
        let rows = positions.filter { inMonth.contains($0.key) }
        let candidate = rows
            .filter { $0.value >= barBottom }
            .min { $0.value < $1.value }
            ?? rows.max { $0.value < $1.value }
        return candidate?.key
    }
}

/// Floating glass pill with running totals for the day at the top of the screen.
private struct StickyScrollHeader: View {
    let date: Date
    let cumulativeExpense: Double
    let cumulativeIncome: Double
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(date, format: .dateTime.weekday(.abbreviated))
                    .font(.jakarta(11))
                    .foregroundStyle(theme.muted)
                Text(date, format: .dateTime.day().month(.abbreviated))
                    .font(.jakarta(15, .bold))
                    .foregroundStyle(theme.ink)
            }
            Spacer()
            total("In so far", cumulativeIncome, color: theme.income)
            total("Out so far", cumulativeExpense, color: theme.ink)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Capsule().fill(.ultraThinMaterial))
        .background(Capsule().fill(theme.glass))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 20, y: 12)
        .accessibilityElement(children: .combine)
        .motion(Motion.snappy, value: date)
    }

    private func total(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label).font(.jakarta(11)).foregroundStyle(theme.muted)
            Text(value.baht)
                .font(.jakarta(15, .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .rollingNumber(value)
                .motion(Motion.snappy, value: value)
        }
    }
}
