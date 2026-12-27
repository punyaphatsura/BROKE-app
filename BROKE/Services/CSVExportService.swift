//
//  CSVExportService.swift
//  BROKE
//
//  Created by Assistant on 29/12/2568 BE.
//

import Foundation
import SwiftUI

class CSVExportService {

    func generateCSV(transactions: [Transaction], cardName: (UUID) -> String? = { _ in nil }) -> String {
        var csvString = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID,Annual,SubTransactions,OneOff,Reimbursement,Reimbursed,Payment,SpendCategory,Repayment\n"

        // Fixed calendar/locale so the file re-imports correctly regardless of device settings
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"
        timeFormatter.calendar = Calendar(identifier: .gregorian)
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")

        for transaction in transactions {
            let date = dateFormatter.string(from: transaction.date)
            let time = timeFormatter.string(from: transaction.date)

            // Map Type
            var typeStr = "Expense"
            switch transaction.type {
            case .income: typeStr = "Income"
            case .expense: typeStr = "Expense"
            case .transfer: typeStr = "Transfer"
            }

            // Map Category
            var categoryStr = "-"
            if transaction.type == .income {
                categoryStr = transaction.incomeCategoryId?.displayName ?? "-"
            } else {
                categoryStr = transaction.categoryId?.displayName ?? "-"
            }

            // Amount
            let amount = String(format: "%.2f", transaction.amount)

            // Fields
            let note = cleanString(transaction.description)
            let sender = cleanString(transaction.sender ?? "-")
            let receiver = cleanString(transaction.receiver ?? "-")
            let bank = cleanString(transaction.bank?.rawValue ?? "-")
            let refId = cleanString(transaction.refId ?? "-")
            let annual = transaction.isAnnual ? "Yes" : "No"
            let subs = cleanString(encodeSubTransactions(transaction.subTransactions, dateFormatter: dateFormatter, cardName: cardName))
            let oneOff = transaction.isOneOff ? "Yes" : "No"
            let reimbursement = transaction.reimbursement?.rawValue ?? "-"
            let reimbursed = transaction.isReimbursed ? "Yes" : "No"
            // "Transfer", "Cash" or the card's name; a card no longer in the wallet exports as "Transfer".
            let cardLabel = transaction.cardId.flatMap(cardName)
            let payment = cleanString(transaction.paidInCash ? "Cash" : cardLabel ?? "Transfer")
            let spend = cardLabel == nil ? "-" : transaction.spendCategory?.rawValue ?? "-"

            let line = "\(date),\(time),\(typeStr),\(categoryStr),\(amount),\(note),\(sender),\(receiver),\(bank),\(refId),\(annual),\(subs),\(oneOff),\(reimbursement),\(reimbursed),\(payment),\(spend),\(cleanString(repaymentStatus(transaction)))\n"
            csvString.append(line)
        }

        return csvString
    }

    /// Encodes sub-transactions as `Category|Amount|Note[|yyyy-MM-dd[|claim|Yes]];...` so a transaction stays on one row.
    /// The date part is only written when the sub-transaction has its own date or a reimbursement flag
    /// (then it may be empty); the reimbursement parts only when the item is flagged.
    /// A sub-transaction paid by card or cash writes all 8 fields: `...|date|reimb|reimbFlag|cardName-or-Cash|spendCategory`,
    /// with empty strings for absent earlier fields. Transfer (the default) writes no payment field.
    /// `|` and `;` inside a note or card name are replaced with spaces since they act as delimiters.
    private func encodeSubTransactions(_ subs: [SubTransaction]?, dateFormatter: DateFormatter, cardName: (UUID) -> String?) -> String {
        guard let subs = subs, !subs.isEmpty else { return "" }
        func sanitize(_ s: String) -> String {
            s.replacingOccurrences(of: "|", with: " ")
                .replacingOccurrences(of: ";", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
        }
        return subs.map { sub in
            let note = sanitize(sub.note)
            let base = "\(sub.categoryId.displayName)|\(String(format: "%.2f", sub.amount))|\(note)"
            let date = sub.date.map(dateFormatter.string(from:)) ?? ""
            let cardLabel = sub.cardId.flatMap(cardName)
            if let payment = sub.paidInCash ? "Cash" : cardLabel.map(sanitize) {
                let kind = sub.reimbursement?.rawValue ?? ""
                let flag = sub.reimbursement == nil ? "" : (sub.isReimbursed ? "Yes" : "No")
                let spend = cardLabel == nil ? "" : sub.spendCategory?.rawValue ?? ""
                return "\(base)|\(date)|\(kind)|\(flag)|\(payment)|\(spend)"
            }
            if let kind = sub.reimbursement {
                return "\(base)|\(date)|\(kind.rawValue)|\(sub.isReimbursed ? "Yes" : "No")"
            }
            return date.isEmpty ? base : "\(base)|\(date)"
        }.joined(separator: ";")
    }

    /// Readable got-money-back status for people reading the file, covering split items too, e.g.
    /// `ให้ยืม: คืนแล้ว` or `Ton 350.00 ให้ยืม: รอคืน; taxi 250.00 เบิกได้: เบิกแล้ว`; "-" when nothing is flagged.
    /// Import ignores it: Reimbursement/Reimbursed and the SubTransactions cell carry the data.
    private func repaymentStatus(_ t: Transaction) -> String {
        func status(_ kind: Transaction.ReimbursementKind, _ done: Bool) -> String {
            let state = kind == .claim ? (done ? "เบิกแล้ว" : "รอเบิก") : (done ? "คืนแล้ว" : "รอคืน")
            return "\(kind.label): \(state)"
        }
        if let kind = t.reimbursement { return status(kind, t.isReimbursed) }
        let items = (t.subTransactions ?? []).compactMap { sub -> String? in
            guard let kind = sub.reimbursement else { return nil }
            let name = sub.note.isEmpty ? sub.categoryId.displayName : sub.note
            return "\(name) \(String(format: "%.2f", sub.amount)) \(status(kind, sub.isReimbursed))"
        }
        return items.isEmpty ? "-" : items.joined(separator: "; ")
    }

    private func cleanString(_ input: String) -> String {
        var output = input.replacingOccurrences(of: "\"", with: "\"\"") // Escape quotes
        output = output.replacingOccurrences(of: "\n", with: " ") // Remove newlines

        if output.contains(",") || output.contains("\"") {
            return "\"\(output)\""
        }

        return output
    }

    func exportCSV(transactions: [Transaction], cardName: (UUID) -> String? = { _ in nil }) -> URL? {
        let csvData = generateCSV(transactions: transactions, cardName: cardName)

        let fileName = "BROKE_Export_\(Date().timeIntervalSince1970).csv"
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        do {
            try csvData.write(to: path, atomically: true, encoding: .utf8)
            return path
        } catch {
            return nil
        }
    }
}
