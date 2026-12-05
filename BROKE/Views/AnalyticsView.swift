//
//  AnalyticsView.swift
//  BROKE
//
//  Created by AI Assistant on 20/4/2568 BE.
//

import SwiftUI
import Charts

struct AnalyticsView: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var feedback: FeedbackCenter

    // MARK: - State
    @State private var currentDate = Date()
    @State private var selectedTab: TransactionType = .expense
    @State private var didReact = false
    @AppStorage("analytics.includeOneOff") private var includeOneOff = true

    // MARK: - 1. Monthly Summary (& Data Prep)

    /// Reimbursable / lent money is never own spending; one-off outliers are optional.
    private var ownTransactions: [Transaction] {
        transactionStore.getAllTransactions().filter { $0.reimbursement == nil && (includeOneOff || !$0.isOneOff) }
    }

    private var hasOneOff: Bool {
        transactionStore.getAllTransactions().contains { $0.isOneOff }
    }

    private func getTransactions(for date: Date) -> [Transaction] {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        // Flatten first so a sub-transaction counts in the month of its own date
        return flattenTransactions(ownTransactions).filter {
            let tYear = calendar.component(.year, from: $0.date)
            let tMonth = calendar.component(.month, from: $0.date)
            return tYear == year && tMonth == month
        }
    }

    private var currentMonthTransactions: [Transaction] {
        getTransactions(for: currentDate)
    }

    // Filtered by selected Tab; annual expenses scaled to ÷12 so chart matches summary stats
    private var chartTransactions: [Transaction] {
        currentMonthTransactions.filter { $0.type == selectedTab }.map { tx in
            guard tx.isAnnual, selectedTab == .expense else { return tx }
            var scaled = tx
            scaled.amount = tx.amount / 12.0
            return scaled
        }
    }

    // Summary Stats: annual expenses spread evenly (÷12) instead of lump-sum in paid month
    private var monthStats: (income: Double, expense: Double, balance: Double) {
        let income = currentMonthTransactions.filter { $0.type == .income }.reduce(0.0) { $0 + $1.amount }
        let regularExpense = currentMonthTransactions.filter { $0.type == .expense && !$0.isAnnual }.reduce(0.0) { $0 + $1.amount }
        let annualBurden = annualTransactionsForYear.reduce(0.0) { $0 + $1.amount } / 12.0
        let expense = regularExpense + annualBurden
        return (income, expense, income - expense)
    }

    // MARK: - 3. Previous Months Data

    // Get last 3 months dates (excluding current)
    private var previous3Months: [Date] {
        let calendar = Calendar.current
        var dates: [Date] = []
        for i in 1...3 {
            if let date = calendar.date(byAdding: .month, value: -i, to: currentDate) {
                dates.append(date)
            }
        }
        return dates
    }

    private var annualTransactionsForYear: [Transaction] {
        let year = Calendar.current.component(.year, from: currentDate)
        return annualExpenses(from: ownTransactions, year: year)
    }

    private var monthTitle: String {
        currentDate.formatted(.dateTime.month(.wide).year())
    }

    // MARK: - Body
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Eyebrow(monthTitle)
                        .contentTransition(.opacity)
                    Text("Insights")
                        .font(.jakarta(34, .heavy))
                        .tracking(-1.3)
                        .foregroundStyle(theme.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)

                HStack(spacing: 8) {
                    MonthYearNavigator(currentDate: $currentDate)
                    TypeFilterTabs(selectedTab: $selectedTab)
                }

                SummaryStatsBoard(stats: monthStats)

                if hasOneOff {
                    Toggle(isOn: $includeOneOff) {
                        Text("Include one-off expenses")
                            .font(.jakarta(14, .medium))
                            .foregroundStyle(theme.ink)
                    }
                    .toggleStyle(PillSwitchStyle())
                    .padding(.horizontal, 6)
                    .frame(minHeight: 44)
                }

                if selectedTab == .expense {
                    CategoryBreakdownChart(
                        transactions: chartTransactions,
                        contextMonth: currentDate,
                        contextType: selectedTab,
                        totalAmount: monthStats.expense
                    )
                    .liftTransition()

                    // Am I spending more or less lately?
                    ExpenseTrendChart(
                        transactions: flattenTransactions(ownTransactions),
                        currentDate: currentDate
                    )
                    .liftTransition()

                    SpendingTimingCard(
                        transactions: currentMonthTransactions,
                        currentDate: currentDate
                    )
                    .liftTransition()

                    TopTransactionsList(transactions: chartTransactions)
                        .liftTransition()

                    CategoryPerformanceList(
                        currentTransactions: chartTransactions,
                        previous3Months: previous3Months,
                        ownTransactions: ownTransactions
                    )
                    .liftTransition()

                    if !annualTransactionsForYear.isEmpty {
                        AnnualExpensesSection(
                            transactions: annualTransactionsForYear,
                            year: Calendar.current.component(.year, from: currentDate)
                        )
                        .liftTransition()
                    }
                } else {
                    IncomeBreakdownChart(transactions: chartTransactions, total: monthStats.income)
                        .liftTransition()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
            .motion(Motion.spring, value: includeOneOff)
        }
        .background(theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: reactIfUnderAverage)
    }

    /// Celebrate once when this month's spending is below the mean of the previous 6 months.
    private func reactIfUnderAverage() {
        guard !didReact, Calendar.current.isDate(currentDate, equalTo: Date(), toGranularity: .month) else { return }
        let totals = expenseTotals(from: flattenTransactions(ownTransactions), months: 7, referenceDate: Date())
        guard totals.count == 7, let current = totals.last?.total else { return }
        let previous = totals.dropLast().map(\.total)
        let mean = previous.reduce(0, +) / Double(previous.count)
        guard mean > 0, current < mean else { return }
        didReact = true
        let percent = Int(((1 - current / mean) * 100).rounded())
        feedback.react(.underAverage(percent: percent), character: theme.character)
    }
}

// MARK: - Components

/// Previous/next month pill.
struct MonthYearNavigator: View {
    @Binding var currentDate: Date
    @EnvironmentObject var theme: ThemeManager

    private var isCurrentMonth: Bool {
        Calendar.current.isDate(currentDate, equalTo: Date(), toGranularity: .month)
    }

    func changeMonth(by value: Int) {
        if let newDate = Calendar.current.date(byAdding: .month, value: value, to: currentDate) {
            withMotion(Motion.gentle) { currentDate = newDate }
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            chevron("chevron.left", label: "Previous month") { changeMonth(by: -1) }
            Spacer(minLength: 0)
            Text(currentDate.formatted(.dateTime.month(.abbreviated)))
                .font(.jakarta(13, .semibold))
                .foregroundStyle(theme.ink)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            chevron("chevron.right", label: "Next month") { changeMonth(by: 1) }
                .disabled(isCurrentMonth)
                .opacity(isCurrentMonth ? 0.4 : 1)
        }
        .padding(2)
        .background(Capsule().fill(theme.shell))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
    }

    private func chevron(_ name: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.ink)
                .frame(width: 40, height: 40)
                .background(Circle().fill(theme.core))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }
}

/// Bento: left over (tall) beside in and out.
struct SummaryStatsBoard: View {
    let stats: (income: Double, expense: Double, balance: Double)
    @EnvironmentObject var theme: ThemeManager

    private var shareOfIncome: String {
        guard stats.income > 0 else { return "No income yet" }
        return "\(Int((stats.balance / stats.income * 100).rounded()))% of what came in"
    }

    var body: some View {
        BezelShell {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Left over").font(.jakarta(12)).foregroundStyle(theme.muted)
                    Spacer(minLength: 16)
                    Text((stats.balance < 0 ? "−" : "") + stats.balance.baht)
                        .font(.jakarta(30, .heavy))
                        .tracking(-1.2)
                        .monospacedDigit()
                        .foregroundStyle(stats.balance < 0 ? theme.danger : theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .rollingNumber(stats.balance)
                    Text(shareOfIncome).font(.jakarta(12)).foregroundStyle(theme.muted)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .bezelCore()

                VStack(spacing: 5) {
                    tile("In", stats.income, color: theme.income)
                    tile("Out", stats.expense, color: theme.ink)
                }
                .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tile(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.jakarta(12)).foregroundStyle(theme.muted)
            Text(value.baht)
                .font(.jakarta(17, .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .rollingNumber(value)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bezelCore(fill: theme.core2)
    }
}

/// Spending / Income switch.
struct TypeFilterTabs: View {
    @Binding var selectedTab: TransactionType

    var body: some View {
        PillSegmented(selection: $selectedTab, options: [(.expense, "Spending"), (.income, "Income")])
            .frame(width: 196)
    }
}

/// Expense donut in category colours, with a 2-column legend that opens each category.
struct CategoryBreakdownChart: View {
    let transactions: [Transaction]
    let contextMonth: Date
    let contextType: TransactionType
    let totalAmount: Double

    @State private var lastSelectedCategory: ExpenseCategory?
    @State private var navigateToCategory: ExpenseCategory?
    @EnvironmentObject var theme: ThemeManager
    @Namespace private var ns

    // Helper to find filtered transactions for navigation
    private func transactionsFor(_ category: ExpenseCategory) -> [Transaction] {
        transactions.filter { $0.categoryId == category }
    }

    private var chartData: [(category: ExpenseCategory, amount: Double)] {
        let grouped = Dictionary(grouping: transactions, by: { $0.categoryId ?? .others })
        return grouped.map { (key, value) in
            (key, value.reduce(0.0) { $0 + $1.amount })
        }.sorted { $0.amount > $1.amount }
    }

    private var chartTotal: Double { chartData.reduce(0.0) { $0 + $1.amount } }

    // Top 2 Logic
    private var top2Caption: String {
        let top2 = chartData.prefix(2)
        if top2.count < 2 || totalAmount == 0 { return "" }
        let sumTop2 = top2.reduce(0.0) { $0 + $1.amount }
        let pct = Int((sumTop2 / totalAmount) * 100)
        let names = top2.map { $0.category.displayName }.joined(separator: " and ")
        return "\(names) are \(pct)% of your spending"
    }

    var body: some View {
        BezelCard(padding: 18, textured: chartData.isEmpty) {
            if chartData.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.pie")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(theme.muted)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(theme.pillBg))
                    let voice = Voice.emptySpending(theme.character, month: contextMonth.formatted(.dateTime.month(.wide)),
                                                    isCurrent: Calendar.current.isDate(contextMonth, equalTo: Date(), toGranularity: .month))
                    Text(voice.title)
                        .font(.jakarta(15, .bold))
                        .foregroundStyle(theme.ink)
                    Text(voice.body)
                        .font(.jakarta(13))
                        .foregroundStyle(theme.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
                .transition(.opacity)
            } else {
            VStack(spacing: 16) {
                Chart(chartData, id: \.category) { item in
                    SectorMark(
                        angle: .value("Amount", item.amount),
                        innerRadius: .ratio(0.72),
                        angularInset: 1.5
                    )
                    .cornerRadius(4)
                    .foregroundStyle(item.category.color)
                    .opacity(lastSelectedCategory == nil || lastSelectedCategory == item.category ? 1.0 : 0.3)
                }
                .chartBackground { _ in
                    GeometryReader { geo in
                        VStack(spacing: 2) {
                            if let cat = lastSelectedCategory, let item = chartData.first(where: { $0.category == cat }) {
                                Text(cat.displayName).font(.jakarta(12)).foregroundStyle(theme.muted)
                                Text(item.amount.baht)
                                    .font(.jakarta(22, .heavy))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.ink)
                                    .rollingNumber(item.amount)
                                Text("\(Int((item.amount / max(totalAmount, 1)) * 100))%  ›")
                                    .font(.jakarta(12, .semibold))
                                    .foregroundStyle(theme.accentText)
                            } else {
                                Text(totalAmount.baht)
                                    .font(.jakarta(22, .heavy))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.ink)
                                    .rollingNumber(totalAmount)
                                Text("spent").font(.jakarta(12)).foregroundStyle(theme.muted)
                            }
                        }
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                }
                .chartOverlay { _ in
                    GeometryReader { geo in
                        Color.clear
                            .contentShape(Circle())
                            .gesture(SpatialTapGesture().onEnded { value in handleTap(at: value.location, in: geo.size) })
                            .gesture(DragGesture().onChanged { value in handleDrag(at: value.location, in: geo.size) })
                    }
                }
                .frame(height: 220)
                .matchedTransitionSource(id: "donut", in: ns)
                .motion(Motion.spring, value: chartData.map(\.amount))
                .motion(Motion.snappy, value: lastSelectedCategory)
                .accessibilityLabel("Spending by category")

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(chartData, id: \.category) { item in
                        NavigationLink {
                            CategoryDetailView(category: item.category, transactions: transactionsFor(item.category))
                                .zoomPush(from: item.category, in: ns)
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(item.category.color).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(item.category.displayName)
                                        .font(.jakarta(12))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                    Text(item.amount.baht)
                                        .font(.jakarta(13, .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(theme.ink)
                                }
                                Spacer(minLength: 0)
                                Text("\(Int((item.amount / max(chartTotal, 1)) * 100))%")
                                    .font(.jakarta(11))
                                    .foregroundStyle(theme.muted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.pillBg))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .matchedTransitionSource(id: item.category, in: ns)
                        .liftTransition()
                    }
                }

                if !top2Caption.isEmpty {
                    Text(top2Caption)
                        .font(.jakarta(12))
                        .foregroundStyle(theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .transition(.opacity)
            }
        }
        .navigationDestination(item: $navigateToCategory) { cat in
            CategoryDetailView(category: cat, transactions: transactionsFor(cat))
                .zoomPush(from: "donut", in: ns)
        }
    }

    // MARK: - Interaction Helpers
    private func handleTap(at location: CGPoint, in size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let distance = sqrt(pow(location.x - center.x, 2) + pow(location.y - center.y, 2))
        let radius = min(size.width, size.height) / 2
        let innerRadius = radius * 0.72

        if distance < innerRadius {
            // Center Tap -> Navigate
            if let cat = lastSelectedCategory {
                navigateToCategory = cat
            }
        } else {
            // Ring Tap -> Toggle Selection
            let angle = angleFor(point: location, in: size)
            if let cat = category(forAngle: angle) {
                lastSelectedCategory = lastSelectedCategory == cat ? nil : cat
            }
        }
    }

    private func handleDrag(at location: CGPoint, in size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let distance = sqrt(pow(location.x - center.x, 2) + pow(location.y - center.y, 2))
        let radius = min(size.width, size.height) / 2
        let innerRadius = radius * 0.72

        if distance >= innerRadius {
            let angle = angleFor(point: location, in: size)
            if let cat = category(forAngle: angle) {
                lastSelectedCategory = cat
            }
        }
    }

    private func angleFor(point: CGPoint, in size: CGSize) -> Double {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        // Swift Charts starts at 12 o'clock and goes clockwise; atan2 starts at 3 o'clock.
        var degrees = atan2(point.y - center.y, point.x - center.x) * 180 / .pi
        degrees += 90
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    private func category(forAngle angle: Double) -> ExpenseCategory? {
        var currentAngle: Double = 0
        let total = chartTotal
        if total == 0 { return nil }
        for item in chartData {
            let sliceDegrees = (item.amount / total) * 360
            if angle >= currentAngle && angle < (currentAngle + sliceDegrees) {
                return item.category
            }
            currentAngle += sliceDegrees
        }
        return nil
    }
}

/// Income donut grouped by income category, in category colours.
struct IncomeBreakdownChart: View {
    let transactions: [Transaction]
    let total: Double
    @EnvironmentObject var theme: ThemeManager

    private var data: [(category: IncomeCategory, amount: Double)] {
        Dictionary(grouping: transactions, by: { $0.incomeCategoryId ?? .other })
            .map { ($0.key, $0.value.reduce(0.0) { $0 + $1.amount }) }
            .sorted { $0.amount > $1.amount }
    }

    var body: some View {
        BezelCard {
            HStack(spacing: 16) {
                Chart(data, id: \.category) { item in
                    SectorMark(angle: .value("Amount", item.amount), innerRadius: .ratio(0.7), angularInset: 1.5)
                        .cornerRadius(4)
                        .foregroundStyle(item.category.color)
                }
                .frame(width: 108, height: 108)
                .motion(Motion.spring, value: data.map(\.amount))
                .accessibilityLabel("Income by category")

                VStack(spacing: 6) {
                    ForEach(data, id: \.category) { item in
                        HStack(spacing: 8) {
                            Circle().fill(item.category.color).frame(width: 10, height: 10)
                            Text(item.category.displayName).font(.jakarta(13)).foregroundStyle(theme.ink)
                            Spacer()
                            Text(item.amount.baht)
                                .font(.jakarta(13, .bold))
                                .monospacedDigit()
                                .foregroundStyle(theme.ink)
                                .rollingNumber(item.amount)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.pillBg))
                        .liftTransition()
                    }
                    if data.isEmpty {
                        Text("No income this month").font(.jakarta(13)).foregroundStyle(theme.muted)
                    }
                }
            }
        }
    }
}

/// When you spend: daily bars for this month, or average by weekday.
struct SpendingTimingCard: View {
    let transactions: [Transaction]
    let currentDate: Date
    @EnvironmentObject var theme: ThemeManager
    @State private var byWeekday = false

    private var daily: [Int: Double] {
        dailySpend(from: transactions, referenceDate: currentDate)
    }

    private var weekdayAvgs: [Int: Double] {
        weekdayAverages(from: transactions, referenceDate: currentDate)
    }

    private var daysInMonth: Int {
        Calendar.current.range(of: .day, in: .month, for: currentDate)?.count ?? 30
    }

    private let weekdayOrder: [(label: String, wd: Int, name: String)] = [
        ("M", 2, "Mondays"), ("T", 3, "Tuesdays"), ("W", 4, "Wednesdays"),
        ("T", 5, "Thursdays"), ("F", 6, "Fridays"), ("S", 7, "Saturdays"), ("S", 1, "Sundays")
    ]

    private var caption: String {
        guard let peak = weekdayOrder.max(by: { (weekdayAvgs[$0.wd] ?? 0) < (weekdayAvgs[$1.wd] ?? 0) }),
              let value = weekdayAvgs[peak.wd], value > 0 else { return "No spending yet this month" }
        return "\(peak.name), \(value.baht) a day"
    }

    var body: some View {
        BezelCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("When you spend").font(.jakarta(14, .bold)).foregroundStyle(theme.ink)
                    Spacer()
                    HStack(spacing: 0) {
                        modeButton("This month", selected: !byWeekday) { byWeekday = false }
                        modeButton("Avg by day", selected: byWeekday) { byWeekday = true }
                    }
                    .padding(.horizontal, 3)
                    .background(Capsule().fill(theme.pillBg).padding(.vertical, 4))
                }

                ZStack(alignment: .bottom) {
                    if byWeekday {
                        HStack(alignment: .bottom, spacing: 8) {
                            let maxAvg = max(weekdayAvgs.values.max() ?? 1, 1)
                            ForEach(weekdayOrder, id: \.wd) { item in
                                let avg = weekdayAvgs[item.wd] ?? 0
                                VStack(spacing: 6) {
                                    Capsule()
                                        .fill(avg == maxAvg ? theme.accent : theme.bar)
                                        .frame(height: max(6, 70 * avg / maxAvg))
                                    Text(item.label).font(.jakarta(11)).foregroundStyle(theme.muted)
                                }
                            }
                        }
                        .transition(.opacity)
                    } else {
                        let maxDay = max(daily.values.max() ?? 1, 1)
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(1...daysInMonth, id: \.self) { day in
                                let spend = daily[day] ?? 0
                                Capsule()
                                    .fill(spend >= maxDay * 0.8 && spend > 0 ? theme.accent : theme.bar)
                                    .frame(height: max(4, 70 * spend / maxDay))
                            }
                        }
                        .padding(.bottom, 20)
                        .transition(.opacity)
                    }
                }
                .frame(height: 92, alignment: .bottom)

                Text(caption).font(.jakarta(12)).foregroundStyle(theme.muted)
            }
        }
        .motion(Motion.spring, value: daily)
    }

    private func modeButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { withMotion(Motion.snappy, action) } label: {
            Text(title)
                .font(.jakarta(12, .semibold))
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .foregroundStyle(selected ? theme.bg : theme.muted)
                .background { if selected { Capsule().fill(theme.ink) } }
                .padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Biggest spends this month; each row opens the transaction.
struct TopTransactionsList: View {
    let transactions: [Transaction]
    @EnvironmentObject var theme: ThemeManager
    @Namespace private var ns

    private var top5: [Transaction] {
        Array(transactions.sorted { $0.amount > $1.amount }.prefix(5))
    }

    var body: some View {
        if transactions.count >= 3 {
            BezelShell(title: "Biggest spends") {
                VStack(spacing: 0) {
                    ForEach(top5) { tx in
                        let cat = tx.categoryId ?? .others
                        NavigationLink {
                            TransactionListView(customTransactions: [tx])
                                .zoomPush(from: tx.id, in: ns)
                        } label: {
                            HStack(spacing: 12) {
                                CategoryIcon(systemImage: cat.icon, hex: cat.hex, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tx.description.isEmpty ? cat.displayName : tx.description)
                                        .font(.jakarta(14, .semibold))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                    Text("\(cat.displayName), \(tx.date.formatted(.dateTime.day().month(.abbreviated)))")
                                        .font(.jakarta(12))
                                        .foregroundStyle(theme.muted)
                                }
                                Spacer()
                                Text(tx.amount.baht)
                                    .font(.jakarta(14, .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.ink)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .matchedTransitionSource(id: tx.id, in: ns)
                        .overlay(alignment: .bottom) {
                            if tx.id != top5.last?.id { Rectangle().fill(theme.line).frame(height: 1) }
                        }
                        .liftTransition()
                    }
                }
                .padding(.horizontal, 14)
                .bezelCore()
            }
        }
    }
}

/// This month against the average of the previous 3, per category.
struct CategoryPerformanceList: View {
    let currentTransactions: [Transaction]
    let previous3Months: [Date]
    let ownTransactions: [Transaction] // Full history to look back
    @EnvironmentObject var theme: ThemeManager
    @Namespace private var ns

    struct CategoryPerf: Identifiable {
        var id: ExpenseCategory { category }
        let category: ExpenseCategory
        let currentAmount: Double
        let avgPast: Double
        let monthlyTrend: [Double]  // [3mo ago, 2mo ago, 1mo ago, current] oldest→newest
        var delta: Double { currentAmount - avgPast }
        var isLower: Bool { delta < 0 }
    }

    private var rows: [CategoryPerf] {
        let calendar = Calendar.current
        let allExpense = flattenTransactions(ownTransactions.filter { $0.type == .expense })
        // Pre-compute year*100+month key for each transaction once (single Calendar pass)
        let keyedExpense: [(key: Int, tx: Transaction)] = allExpense.map { tx in
            let c = calendar.dateComponents([.year, .month], from: tx.date)
            return ((c.year ?? 0) * 100 + (c.month ?? 0), tx)
        }
        var monthBuckets: [Int: [Transaction]] = [:]
        for date in previous3Months {
            let c = calendar.dateComponents([.year, .month], from: date)
            let key = (c.year ?? 0) * 100 + (c.month ?? 0)
            monthBuckets[key] = keyedExpense.filter { $0.key == key }.map(\.tx)
        }

        let grouped = Dictionary(grouping: currentTransactions, by: { $0.categoryId ?? .others })
        var result: [CategoryPerf] = []

        for (cat, txs) in grouped {
            let currentSum = txs.reduce(0.0) { $0 + $1.amount }
            var perMonth: [Double] = []
            for date in previous3Months.reversed() { // reversed: oldest first
                let y = calendar.component(.year, from: date)
                let m = calendar.component(.month, from: date)
                let catSum = (monthBuckets[y * 100 + m] ?? [])
                    .filter { $0.categoryId == cat }
                    .reduce(0.0) { $0 + $1.amount }
                perMonth.append(catSum)
            }
            perMonth.append(currentSum) // current month last

            let pastSum = perMonth.dropLast().reduce(0.0, +)
            let avg = previous3Months.isEmpty ? 0 : pastSum / Double(previous3Months.count)

            result.append(CategoryPerf(
                category: cat,
                currentAmount: currentSum,
                avgPast: avg,
                monthlyTrend: perMonth
            ))
        }
        return result.sorted { $0.currentAmount > $1.currentAmount }
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty {
            BezelShell(title: "Compared with your average") {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        NavigationLink {
                            CategoryDetailView(
                                category: row.category,
                                transactions: currentTransactions.filter { $0.categoryId == row.category }
                            )
                            .zoomPush(from: row.category, in: ns)
                        } label: {
                            HStack(spacing: 10) {
                                CategoryIcon(systemImage: row.category.icon, hex: row.category.hex, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.category.displayName)
                                        .font(.jakarta(14, .semibold))
                                        .foregroundStyle(theme.ink)
                                    Text(row.avgPast > 0
                                         ? "\(abs(row.delta).baht) \(row.isLower ? "below" : "above") average"
                                         : "New spending")
                                        .font(.jakarta(12))
                                        .foregroundStyle(row.isLower ? theme.okFg : theme.warnFg)
                                }
                                Spacer(minLength: 4)
                                SparklineView(values: row.monthlyTrend, color: row.isLower ? theme.okFg : theme.warnFg)
                                    .frame(width: 56, height: 22)
                                Text(row.currentAmount.baht)
                                    .font(.jakarta(14, .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.ink)
                                    .rollingNumber(row.currentAmount)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .matchedTransitionSource(id: row.category, in: ns)
                        .overlay(alignment: .bottom) {
                            if row.id != rows.last?.id { Rectangle().fill(theme.line).frame(height: 1) }
                        }
                        .liftTransition()
                    }
                }
                .padding(.horizontal, 14)
                .bezelCore()
            }
        }
    }
}

private struct SparklineView: View {
    let values: [Double]
    let color: Color

    var body: some View {
        if values.count >= 2 {
            let maxVal = values.max() ?? 1
            let minVal = values.min() ?? 0
            let range = maxVal - minVal

            Chart(Array(values.enumerated()), id: \.offset) { index, value in
                LineMark(
                    x: .value("Month", index),
                    y: .value("Amount", value)
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                if index == values.count - 1 {
                    PointMark(
                        x: .value("Month", index),
                        y: .value("Amount", value)
                    )
                    .foregroundStyle(color)
                    .symbolSize(20)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: {
                let padding = range > 0 ? range * 0.1 : max(maxVal * 0.1, 1.0)
                return max(0, minVal - padding)...(maxVal + padding)
            }())
            .accessibilityHidden(true)
        }
    }
}

struct CategoryDetailView: View {
    let category: ExpenseCategory
    let transactions: [Transaction]

    var body: some View {
        TransactionListView(customTransactions: transactions)
            .navigationTitle(category.displayName)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Yearly bills, each spread over 12 months.
struct AnnualExpensesSection: View {
    let transactions: [Transaction]
    let year: Int
    @EnvironmentObject var theme: ThemeManager

    private var total: Double { transactions.reduce(0.0) { $0 + $1.amount } }
    private var monthlyAverage: Double { total / 12.0 }

    var body: some View {
        BezelShell(title: "Yearly bills, spread out") {
            VStack(spacing: 5) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ยอดรวมทั้งปี \(String(year))").font(.jakarta(12)).foregroundStyle(theme.onAccent.opacity(0.8))
                        Text(total.baht)
                            .font(.jakarta(22, .heavy))
                            .monospacedDigit()
                            .foregroundStyle(theme.onAccent)
                            .rollingNumber(total)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("เฉลี่ยต่อเดือน").font(.jakarta(12)).foregroundStyle(theme.onAccent.opacity(0.8))
                        Text(monthlyAverage.baht)
                            .font(.jakarta(17, .bold))
                            .monospacedDigit()
                            .foregroundStyle(theme.onAccent)
                    }
                }
                .padding(16)
                .bezelCore(fill: theme.accent)

                let sorted = transactions.sorted { $0.date < $1.date }
                VStack(spacing: 0) {
                    ForEach(sorted) { tx in
                        let cat = tx.categoryId ?? .others
                        HStack(spacing: 12) {
                            CategoryIcon(systemImage: cat.icon, hex: cat.hex, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tx.description.isEmpty ? cat.displayName : tx.description)
                                    .font(.jakarta(14, .semibold))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                Text("\(cat.displayName), \(tx.date.formatted(.dateTime.month(.wide))), \(tx.amount.baht)")
                                    .font(.jakarta(12))
                                    .foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Text("\((tx.amount / 12).baht)/เดือน")
                                .font(.jakarta(13, .bold))
                                .monospacedDigit()
                                .foregroundStyle(theme.accentText)
                        }
                        .padding(.vertical, 10)
                        .overlay(alignment: .bottom) {
                            if tx.id != sorted.last?.id { Rectangle().fill(theme.line).frame(height: 1) }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .bezelCore()
            }
        }
    }
}

/// Spending over the last 6 months as capsule bars; the shown month in accent.
struct ExpenseTrendChart: View {
    let transactions: [Transaction]
    let currentDate: Date
    @EnvironmentObject var theme: ThemeManager

    private var monthlyData: [(month: Date, total: Double)] {
        expenseTotals(from: transactions, months: 12, referenceDate: currentDate)
    }

    private var last6MonthsData: [(month: Date, total: Double)] {
        Array(monthlyData.suffix(6))
    }

    private var sixMonthAvg: Double {
        let sum = last6MonthsData.reduce(0.0) { $0 + $1.total }
        return last6MonthsData.isEmpty ? 0 : sum / Double(last6MonthsData.count)
    }

    private var currentTotal: Double {
        monthlyData.last?.total ?? 0
    }

    private var vsAvgPct: Double {
        guard sixMonthAvg > 0 else { return 0 }
        return ((currentTotal - sixMonthAvg) / sixMonthAvg) * 100
    }

    var body: some View {
        BezelCard(padding: 18) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text("Spending over time").font(.jakarta(15, .bold)).foregroundStyle(theme.ink)
                    Spacer()
                    if sixMonthAvg > 0 {
                        let isHigher = vsAvgPct >= 0
                        Eyebrow("\(Int(abs(vsAvgPct)))% \(isHigher ? "above" : "below") avg", tone: isHigher ? .warn : .ok)
                    }
                }

                Chart(last6MonthsData, id: \.month) { item in
                    BarMark(
                        x: .value("Month", item.month, unit: .month),
                        y: .value("Expense", item.total),
                        width: .ratio(0.62)
                    )
                    .clipShape(Capsule())
                    .foregroundStyle(item.month == last6MonthsData.last?.month ? theme.accent : theme.bar)
                    .annotation(position: .top, spacing: 4) {
                        Text(item.total >= 1000 ? String(format: "%.1fk", item.total / 1000) : item.total.formattedCurrency)
                            .font(.jakarta(10))
                            .monospacedDigit()
                            .foregroundStyle(theme.muted)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) {
                        AxisValueLabel(format: .dateTime.month(.abbreviated))
                            .font(.jakarta(11))
                            .foregroundStyle(theme.muted)
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 140)
                .motion(Motion.spring, value: last6MonthsData.map(\.total))
            }
        }
    }
}

// Helpers
extension Int {
    var formattedWithSeparator: String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: self)) ?? "\(self)"
    }
}

struct AnalyticsView_Previews: PreviewProvider {
    static var previews: some View {
        AnalyticsView()
            .environmentObject(TransactionStore())
            .environmentObject(ThemeManager())
            .environmentObject(FeedbackCenter())
    }
}

// MARK: - Helpers
func flattenTransactions(_ transactions: [Transaction]) -> [Transaction] {
    var result: [Transaction] = []
    for t in transactions {
        if let subs = t.subTransactions, !subs.isEmpty {
            for sub in subs {
                var newT = t
                newT.id = UUID() // Unique ID for analytics list
                newT.amount = sub.amount
                newT.categoryId = sub.categoryId
                newT.date = sub.date ?? t.date
                newT.subTransactions = nil // Avoid recursion
                result.append(newT)
            }
        } else {
            result.append(t)
        }
    }
    return result
}

/// Returns total expense per month for the last `months` months ending at `referenceDate`.
/// Result is sorted oldest → newest. Each tuple: (first-of-month Date, total expense Double).
func expenseTotals(
    from transactions: [Transaction],
    months: Int,
    referenceDate: Date
) -> [(month: Date, total: Double)] {
    let calendar = Calendar.current
    // Build target month keys in a single pre-pass (year*100+month → monthStart)
    var monthStarts: [Int: Date] = [:]
    for offset in 0..<months {
        guard let date = calendar.date(byAdding: .month, value: -offset, to: referenceDate),
              let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date))
        else { continue }
        let comps = calendar.dateComponents([.year, .month], from: date)
        let key = (comps.year ?? 0) * 100 + (comps.month ?? 0)
        monthStarts[key] = start
    }
    var totals: [Int: Double] = [:]
    for tx in transactions where tx.type == .expense {
        if tx.isAnnual {
            // Spread ÷12 across all 12 months of the transaction's year
            let txYear = calendar.component(.year, from: tx.date)
            let monthly = tx.amount / 12.0
            for month in 1...12 {
                let key = txYear * 100 + month
                if monthStarts[key] != nil {
                    totals[key, default: 0.0] += monthly
                }
            }
        } else {
            let comps = calendar.dateComponents([.year, .month], from: tx.date)
            let key = (comps.year ?? 0) * 100 + (comps.month ?? 0)
            if monthStarts[key] != nil {
                totals[key, default: 0.0] += tx.amount
            }
        }
    }
    return monthStarts.keys.sorted().map { (monthStarts[$0]!, totals[$0] ?? 0.0) }
}

/// Returns a dict of day-of-month → total expense for the given month.
func dailySpend(
    from transactions: [Transaction],
    referenceDate: Date
) -> [Int: Double] {
    let calendar = Calendar.current
    let y = calendar.component(.year, from: referenceDate)
    let m = calendar.component(.month, from: referenceDate)
    let monthTxns = transactions.filter {
        $0.type == .expense
        && calendar.component(.year, from: $0.date) == y
        && calendar.component(.month, from: $0.date) == m
    }
    var result: [Int: Double] = [:]
    for t in monthTxns {
        let day = calendar.component(.day, from: t.date)
        result[day, default: 0] += t.amount
    }
    return result
}

/// Returns a dict of weekday (1=Sun...7=Sat) → average spend across all occurrences of
/// that weekday in the given month.
func weekdayAverages(
    from transactions: [Transaction],
    referenceDate: Date
) -> [Int: Double] {
    let calendar = Calendar.current
    let y = calendar.component(.year, from: referenceDate)
    let m = calendar.component(.month, from: referenceDate)
    guard let range = calendar.range(of: .day, in: .month, for: referenceDate),
          let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: referenceDate))
    else { return [:] }
    var weekdayCounts: [Int: Int] = [:]
    for day in range {
        if let d = calendar.date(byAdding: .day, value: day - 1, to: monthStart) {
            let wd = calendar.component(.weekday, from: d)
            weekdayCounts[wd, default: 0] += 1
        }
    }
    let monthTxns = transactions.filter {
        $0.type == .expense
        && calendar.component(.year, from: $0.date) == y
        && calendar.component(.month, from: $0.date) == m
    }
    var sums: [Int: Double] = [:]
    for t in monthTxns {
        let wd = calendar.component(.weekday, from: t.date)
        sums[wd, default: 0] += t.amount
    }
    var result: [Int: Double] = [:]
    for (wd, count) in weekdayCounts {
        result[wd] = (sums[wd] ?? 0) / Double(count)
    }
    return result
}

