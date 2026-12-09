//
//  CSVExportService.swift
//  BROKE
//
//  Created by Assistant on 29/12/2568 BE.
//

import Foundation
import SwiftUI

class CSVExportService {

    func generateCSV(transactions: [Transaction]) -> String {
        var csvString = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID,Annual,SubTransactions,OneOff,Reimbursement,Reimbursed\n"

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
            let subs = cleanString(encodeSubTransactions(transaction.subTransactions, dateFormatter: dateFormatter))
            let oneOff = transaction.isOneOff ? "Yes" : "No"
            let reimbursement = transaction.reimbursement?.rawValue ?? "-"
            let reimbursed = transaction.isReimbursed ? "Yes" : "No"

            let line = "\(date),\(time),\(typeStr),\(categoryStr),\(amount),\(note),\(sender),\(receiver),\(bank),\(refId),\(annual),\(subs),\(oneOff),\(reimbursement),\(reimbursed)\n"
            csvString.append(line)
        }

        return csvString
    }

    /// Encodes sub-transactions as `Category|Amount|Note[|yyyy-MM-dd[|claim|Yes]];...` so a transaction stays on one row.
    /// The date part is only written when the sub-transaction has its own date or a reimbursement flag
    /// (then it may be empty); the reimbursement parts only when the item is flagged.
    /// `|` and `;` inside a note are replaced with spaces since they act as delimiters.
    private func encodeSubTransactions(_ subs: [SubTransaction]?, dateFormatter: DateFormatter) -> String {
        guard let subs = subs, !subs.isEmpty else { return "" }
        return subs.map { sub in
            let note = sub.note
                .replacingOccurrences(of: "|", with: " ")
                .replacingOccurrences(of: ";", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            let base = "\(sub.categoryId.displayName)|\(String(format: "%.2f", sub.amount))|\(note)"
            let date = sub.date.map(dateFormatter.string(from:)) ?? ""
            if let kind = sub.reimbursement {
                return "\(base)|\(date)|\(kind.rawValue)|\(sub.isReimbursed ? "Yes" : "No")"
            }
            return date.isEmpty ? base : "\(base)|\(date)"
        }.joined(separator: ";")
    }

    private func cleanString(_ input: String) -> String {
        var output = input.replacingOccurrences(of: "\"", with: "\"\"") // Escape quotes
        output = output.replacingOccurrences(of: "\n", with: " ") // Remove newlines

        if output.contains(",") || output.contains("\"") {
            return "\"\(output)\""
        }

        return output
    }

    func exportCSV(transactions: [Transaction]) -> URL? {
        let csvData = generateCSV(transactions: transactions)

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
