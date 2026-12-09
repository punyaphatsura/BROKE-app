// BROKE/Views/DaySection.swift
import SwiftUI

/// Minimum y of each Home row in the "homeContent" space; drives the sticky running-totals pill.
enum TransactionContentPositionKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// One day of transactions as a C bezel: header (day, net) on the shell, rows on the core.
struct DaySection: View {
    @EnvironmentObject var theme: ThemeManager
    let date: Date
    let transactions: [Transaction]
    let namespace: Namespace.ID
    var trackPositions = false

    private var net: Double {
        transactions.reduce(0) { sum, t in
            if t.type == .income { return sum + t.amount }
            if t.isOwnExpense { return sum - t.amount }
            return sum
        }
    }

    private var label: String {
        let day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if Calendar.current.isDateInToday(date) { return "Today, \(day)" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday, \(day)" }
        return day
    }

    var body: some View {
        let sorted = transactions.sorted { $0.date > $1.date }
        BezelShell {
            VStack(spacing: 0) {
                HStack {
                    Text(label).font(.jakarta(12, .semibold)).foregroundStyle(theme.ink)
                    Spacer()
                    Text(net.signedBaht)
                        .font(.jakarta(12))
                        .monospacedDigit()
                        .foregroundStyle(theme.muted)
                        .rollingNumber(net)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 8)

                VStack(spacing: 0) {
                    ForEach(sorted) { transaction in
                        TransactionRow(transaction: transaction, namespace: namespace)
                            .background(positionReader(for: transaction.id))
                            .overlay(alignment: .bottom) {
                                if transaction.id != sorted.last?.id {
                                    Rectangle().fill(theme.line).frame(height: 1)
                                }
                            }
                            .liftTransition()
                    }
                }
                .padding(.horizontal, 16)
                .bezelCore()
            }
        }
    }

    @ViewBuilder private func positionReader(for id: UUID) -> some View {
        if trackPositions {
            GeometryReader { geo in
                Color.clear.preference(key: TransactionContentPositionKey.self,
                                       value: [id: geo.frame(in: .named("homeContent")).minY])
            }
        }
    }
}
