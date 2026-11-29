//
//  ReimbursementReminder.swift
//  BROKE
//

import Foundation
import UserNotifications

/// Keeps one daily 20:00 local notification alive while any reimbursable / lent expense is still unpaid.
enum ReimbursementReminder {
    private static let id = "reimbursement-reminder"

    static func sync(with transactions: [Transaction]) {
        let pending = transactions.filter(\.isAwaitingRepayment)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard !pending.isEmpty else { return }

        let total = pending.reduce(0) { $0 + $1.amount }
        let content = UNMutableNotificationContent()
        content.title = "อย่าลืมตามเงินคืน 💸"
        content.body = "มี \(pending.count) รายการรอเบิก/รอคืน รวม ฿\(total.formattedCurrency)"
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 20), repeats: true)

        // Permission is only asked the first time a pending item exists.
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }
}
