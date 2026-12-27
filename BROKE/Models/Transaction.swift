//
//  Transaction.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import Foundation
import SwiftUI

enum TransactionType: String, Codable {
    case income
    case expense
    case transfer
}

enum ExpenseCategory: String, CaseIterable, Codable, Identifiable {
    case food = "1"
    case transport = "2"
    case accommodation = "3"
    case entertainment = "4"
    case shopping = "5"
    case health = "6"
    case necessary = "7"
    case gift = "8"
    case investment = "9"
    case tax = "10"
    case education = "11"
    case travel = "12"
    case insurance = "13"
    case bills = "14"
    case family = "15"
    case merit = "16"
    case subscription = "17"
    case work = "18"
    case others = "-1"

    static func from(string: String) -> ExpenseCategory {
        if let category = ExpenseCategory(rawValue: string) {
            return category
        }
        return .others
    }

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .food: return NSLocalizedString("category.food", comment: "Food")
        case .transport: return NSLocalizedString("category.transport", comment: "Transport")
        case .shopping: return NSLocalizedString("category.shopping", comment: "Shopping")
        case .entertainment: return NSLocalizedString("category.entertainment", comment: "Entertainment")
        case .health: return NSLocalizedString("category.health", comment: "Health")
        case .education: return NSLocalizedString("category.education", comment: "Education")
        case .bills: return NSLocalizedString("category.bills", comment: "Bills")
        case .travel: return NSLocalizedString("category.travel", comment: "Travel")
        case .investment: return NSLocalizedString("category.investment", comment: "Investment")
        case .gift: return NSLocalizedString("category.gift", comment: "Gift")
        case .accommodation: return NSLocalizedString("category.accommodation", comment: "Accommodation")
        case .necessary: return NSLocalizedString("category.necessary", comment: "Necessary")
        case .tax: return NSLocalizedString("category.tax", comment: "Tax")
        case .insurance: return NSLocalizedString("category.insurance", comment: "Insurance")
        case .family: return NSLocalizedString("category.family", comment: "Family & Pets")
        case .merit: return NSLocalizedString("category.merit", comment: "Merit-making")
        case .subscription: return NSLocalizedString("category.subscription", comment: "Subscription")
        case .work: return NSLocalizedString("category.work", comment: "Work")
        case .others: return NSLocalizedString("category.others", comment: "Others")
        default: return NSLocalizedString("category.others", comment: "Others")
        }
    }

    var icon: String {
        switch self {
        case .food: return "fork.knife"
        case .transport: return "car.fill"
        case .shopping: return "bag.fill"
        case .entertainment: return "film.fill"
        case .health: return "heart.fill"
        case .education: return "book.fill"
        case .bills: return "doc.text.fill"
        case .travel: return "airplane"
        case .investment: return "chart.line.uptrend.xyaxis"
        case .gift: return "gift.fill"
        case .accommodation: return "house.fill"
        case .necessary: return "checklist"
        case .tax: return "banknote.fill"
        case .insurance: return "shield.fill"
        case .family: return "pawprint.fill"
        case .merit: return "hands.and.sparkles.fill"
        case .subscription: return "repeat.circle.fill"
        case .work: return "briefcase.fill"
        case .others: return "circle.grid.2x2.fill"
        default: return "circle.grid.2x2.fill"
        }
    }

    /// One colour per category: icon, tint, chart slice, legend dot, selected state.
    var hex: String {
        switch self {
        case .food: return "FF7A1A"
        case .transport: return "1F7BFF"
        case .accommodation: return "0FA37F"
        case .entertainment: return "A855F7"
        case .shopping: return "E8459C"
        case .health: return "F03E4F"
        case .necessary: return "84CC16"
        case .gift: return "5468FF"
        case .investment: return "0EA5E9"
        case .tax: return "B45309"
        case .education: return "CA8A04"
        case .travel: return "00A9C7"
        case .insurance: return "0E7490"
        case .bills: return "F5B700"
        case .family: return "2FB24A"
        case .merit: return "D4A017"
        case .subscription: return "7A5CFF"
        case .work: return "9F1239"
        case .others: return "6B7A99"
        }
    }

    var color: Color { Color(hex: hex) }
}

enum IncomeCategory: String, CaseIterable, Codable, Identifiable {
    case salary = "1"
    case freelance = "4"
    case investment = "2"
    case gift = "3"
    case other = "-1"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .salary: return "Salary"
        case .freelance: return "Freelance"
        case .investment: return "Investment"
        case .gift: return "Gift"
        case .other: return "Other"
        }
    }

    var icon: String {
        switch self {
        case .salary: return "dollarsign.circle.fill"
        case .freelance: return "laptopcomputer"
        case .investment: return "chart.bar.fill"
        case .gift: return "gift.fill"
        case .other: return "questionmark.circle.fill"
        }
    }

    var hex: String {
        switch self {
        case .salary: return "10B26C"
        case .freelance: return "14B8A6"
        case .investment: return "0EA5E9"
        case .gift: return "5468FF"
        case .other: return "6B7A99"
        }
    }

    var color: Color { Color(hex: hex) }
}

// Bank enum is now defined in Core/Models/Bank.swift

/// How an expense (or one item of it) was paid. Transfer is the default.
enum PaymentMethod: Hashable {
    case transfer
    case cash
    case card(UUID)
}

/// Stored as `cardId` (set only for card) plus `paidInCash`, so data saved before cash existed reads as-is.
protocol PaymentStoring {
    var cardId: UUID? { get set }
    var paidInCash: Bool { get set }
}

extension PaymentStoring {
    var payment: PaymentMethod {
        get { cardId.map(PaymentMethod.card) ?? (paidInCash ? .cash : .transfer) }
        set {
            cardId = nil
            paidInCash = false
            switch newValue {
            case .transfer: break
            case .cash: paidInCash = true
            case .card(let id): cardId = id
            }
        }
    }
}

struct SubTransaction: Identifiable, Codable, Equatable, PaymentStoring {
    var id = UUID()
    var amount: Double
    var categoryId: ExpenseCategory
    var note: String = ""
    /// nil means the sub-transaction shares the parent transaction's date.
    var date: Date? = nil
    /// This item alone was paid for someone else (the parent's own flag covers the whole transaction).
    var reimbursement: Transaction.ReimbursementKind? = nil
    var isReimbursed: Bool = false
    /// Card used and its reward category. Metadata only: never part of any total.
    var cardId: UUID? = nil
    var spendCategory: SpendCategory? = nil
    var paidInCash: Bool = false

    init(amount: Double, categoryId: ExpenseCategory, note: String = "", date: Date? = nil,
         reimbursement: Transaction.ReimbursementKind? = nil, isReimbursed: Bool = false,
         cardId: UUID? = nil, spendCategory: SpendCategory? = nil, paidInCash: Bool = false) {
        self.amount = amount
        self.categoryId = categoryId
        self.note = note
        self.date = date
        self.reimbursement = reimbursement
        self.isReimbursed = isReimbursed
        self.cardId = cardId
        self.spendCategory = spendCategory
        self.paidInCash = paidInCash
    }

    private enum CodingKeys: String, CodingKey {
        case id, amount, categoryId, note, date, reimbursement, isReimbursed, cardId, spendCategory, paidInCash
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        amount = try container.decode(Double.self, forKey: .amount)
        categoryId = try container.decode(ExpenseCategory.self, forKey: .categoryId)
        note = (try? container.decode(String.self, forKey: .note)) ?? ""
        date = try container.decodeIfPresent(Date.self, forKey: .date)
        reimbursement = try container.decodeIfPresent(Transaction.ReimbursementKind.self, forKey: .reimbursement)
        isReimbursed = (try container.decodeIfPresent(Bool.self, forKey: .isReimbursed)) ?? false
        cardId = try container.decodeIfPresent(UUID.self, forKey: .cardId)
        spendCategory = try? container.decodeIfPresent(SpendCategory.self, forKey: .spendCategory)
        paidInCash = (try container.decodeIfPresent(Bool.self, forKey: .paidInCash)) ?? false
    }

    /// `amount` in `months` equal items a month apart from `start`, so Analytics counts one part per month
    /// (e.g. an ฿800 setup fee the provider takes back ฿100 a bill). Split in satang; the first items take the leftover.
    static func spread(_ amount: Double, over months: Int, from start: Date, category: ExpenseCategory) -> [SubTransaction] {
        let satang = Int((amount * 100).rounded())
        return (0..<months).map { i in
            let part = satang / months + (i < satang % months ? 1 : 0)
            return SubTransaction(amount: Double(part) / 100, categoryId: category, note: "\(i + 1)/\(months)",
                                  date: Calendar.current.date(byAdding: .month, value: i, to: start))
        }
    }
}

struct Transaction:Identifiable, Codable, Equatable, PaymentStoring {
    var id = UUID()
    var refId: String?
    var amount: Double
    var description: String
    var date: Date
    var sender: String?
    var receiver: String?
    var type: TransactionType
    var source: TransactionSource
    var categoryId: ExpenseCategory?
    var incomeCategoryId: IncomeCategory?
    var bank: Bank?
    var imagePath: String?
    var subTransactions: [SubTransaction]? = nil
    var isAnnual: Bool = false
    /// Non-recurring outlier (e.g. a new iPad); Analytics can hide it from spending totals.
    var isOneOff: Bool = false
    /// Expense paid on someone else's behalf; excluded from own spending totals.
    var reimbursement: ReimbursementKind? = nil
    var isReimbursed: Bool = false
    /// How it was paid (see `payment`). With sub-items, this covers the part not split off.
    /// Card and reward category are metadata only: never part of any total.
    var cardId: UUID? = nil
    var spendCategory: SpendCategory? = nil
    var paidInCash: Bool = false

    enum ReimbursementKind: String, Codable, CaseIterable {
        case claim  // เบิกได้
        case loan   // ให้คนอื่นยืม

        var label: String { self == .claim ? "เบิกได้" : "ให้ยืม" }
        var icon: String { self == .claim ? "doc.text.magnifyingglass" : "person.2.fill" }
    }

    /// Counts toward the user's own spending (reimbursable/lent money is not theirs to spend).
    var isOwnExpense: Bool { type == .expense && reimbursement == nil }

    /// The part of this expense that is the user's own spending: 0 when the whole thing is
    /// reimbursable/lent, otherwise the amount minus sub-items paid for someone else.
    var ownExpenseAmount: Double {
        guard isOwnExpense else { return 0 }
        return amount - (subTransactions ?? []).filter { $0.reimbursement != nil }.reduce(0) { $0 + $1.amount }
    }

    /// This transaction with the parts paid for others removed; nil when none of it is own spending.
    /// Analytics works on this so charts, categories and trends all agree with `ownExpenseAmount`.
    var ownShare: Transaction? {
        guard reimbursement == nil else { return nil }
        guard let subs = subTransactions, subs.contains(where: { $0.reimbursement != nil }) else { return self }
        var share = self
        let own = subs.filter { $0.reimbursement == nil }
        share.amount = ownExpenseAmount
        share.subTransactions = own.isEmpty ? nil : own
        return share.amount > 0 ? share : nil
    }

    /// Money still owed back: the whole transaction when it is flagged, otherwise each flagged sub-item.
    var pendingRepayments: [PendingRepayment] {
        if let kind = reimbursement {
            return isReimbursed ? [] : [PendingRepayment(id: id, transaction: self, kind: kind, amount: amount, title: description, date: date)]
        }
        return (subTransactions ?? []).compactMap { sub in
            guard let kind = sub.reimbursement, !sub.isReimbursed else { return nil }
            return PendingRepayment(id: sub.id, transaction: self, kind: kind, amount: sub.amount,
                                    title: sub.note.isEmpty ? description : sub.note, date: sub.date ?? date)
        }
    }

    /// Marks the repayment `id` (this transaction's id, or one of its sub-items') as paid back.
    func settling(_ id: UUID) -> Transaction {
        var settled = self
        if id == self.id {
            settled.isReimbursed = true
        } else if let i = settled.subTransactions?.firstIndex(where: { $0.id == id }) {
            settled.subTransactions?[i].isReimbursed = true
        }
        return settled
    }

    struct PendingRepayment: Identifiable {
        let id: UUID
        let transaction: Transaction
        let kind: ReimbursementKind
        let amount: Double
        let title: String
        let date: Date
    }

    enum TransactionSource: String, Codable {
        case manual
        case scan
    }

}

extension Transaction {
    private enum CodingKeys: String, CodingKey {
        case id, refId, amount, description, date, sender, receiver
        case type, source, categoryId, incomeCategoryId, bank, imagePath, subTransactions, isAnnual, isOneOff
        case reimbursement, isReimbursed, cardId, spendCategory, paidInCash
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        refId = try c.decodeIfPresent(String.self, forKey: .refId)
        amount = try c.decode(Double.self, forKey: .amount)
        description = try c.decode(String.self, forKey: .description)
        date = try c.decode(Date.self, forKey: .date)
        sender = try c.decodeIfPresent(String.self, forKey: .sender)
        receiver = try c.decodeIfPresent(String.self, forKey: .receiver)
        type = try c.decode(TransactionType.self, forKey: .type)
        source = try c.decode(TransactionSource.self, forKey: .source)
        categoryId = try c.decodeIfPresent(ExpenseCategory.self, forKey: .categoryId)
        incomeCategoryId = try c.decodeIfPresent(IncomeCategory.self, forKey: .incomeCategoryId)
        bank = try c.decodeIfPresent(Bank.self, forKey: .bank)
        imagePath = try c.decodeIfPresent(String.self, forKey: .imagePath)
        subTransactions = try c.decodeIfPresent([SubTransaction].self, forKey: .subTransactions)
        isAnnual = (try c.decodeIfPresent(Bool.self, forKey: .isAnnual)) ?? false
        isOneOff = (try c.decodeIfPresent(Bool.self, forKey: .isOneOff)) ?? false
        reimbursement = try c.decodeIfPresent(ReimbursementKind.self, forKey: .reimbursement)
        isReimbursed = (try c.decodeIfPresent(Bool.self, forKey: .isReimbursed)) ?? false
        cardId = try c.decodeIfPresent(UUID.self, forKey: .cardId)
        spendCategory = try? c.decodeIfPresent(SpendCategory.self, forKey: .spendCategory)
        paidInCash = (try c.decodeIfPresent(Bool.self, forKey: .paidInCash)) ?? false
    }
}
