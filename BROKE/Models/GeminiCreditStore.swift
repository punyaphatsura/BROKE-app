//
//  GeminiCreditStore.swift
//  BROKE
//

import Foundation
import Combine

enum GeminiCallKind: String, Codable {
    case promoFetch, slipParse
}

enum GeminiCreditError: Error, Equatable {
    case nonPositiveCost
    case nonPositiveTopUp
}

/// Estimates remaining Gemini prepaid credit from the owner's top-ups and the app's own counted calls.
@MainActor
final class GeminiCreditStore: ObservableObject {
    static let shared = GeminiCreditStore()
    static let lowThresholdTHB = 20.0

    /// nil until the first top-up. Never negative: recordCall clamps at 0.
    @Published private(set) var remainingTHB: Double?
    @Published private(set) var costPerPromoFetchTHB: Double = 1.0
    @Published private(set) var costPerSlipParseTHB: Double = 0.2
    @Published private(set) var lowWarningPending = false

    private struct Spend: Codable { var date: Date; var amount: Double }
    private struct Costs: Codable { var promoFetch: Double; var slipParse: Double }

    private let defaults: UserDefaults
    private let remainingKey = "geminiCreditRemaining"
    private let lastTopUpKey = "geminiCreditLastTopUp"
    private let spendsKey = "geminiCreditSpends"
    private let costsKey = "geminiCreditCosts"
    private let warnArmedKey = "geminiCreditWarnArmed"
    private let warnPendingKey = "geminiCreditWarnPending"

    private var lastTopUp: Date?
    private var spends: [Spend] = []
    private var warnArmed = true

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        remainingTHB = Self.load(Double.self, defaults, remainingKey)
        lastTopUp = Self.load(Date.self, defaults, lastTopUpKey)
        spends = Self.load([Spend].self, defaults, spendsKey) ?? []
        if let costs = Self.load(Costs.self, defaults, costsKey) {
            costPerPromoFetchTHB = costs.promoFetch
            costPerSlipParseTHB = costs.slipParse
        }
        warnArmed = Self.load(Bool.self, defaults, warnArmedKey) ?? true
        lowWarningPending = Self.load(Bool.self, defaults, warnPendingKey) ?? false
    }

    private static func load<T: Decodable>(_ type: T.Type, _ defaults: UserDefaults, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private func saveAll() {
        save(remainingTHB, remainingKey)
        save(lastTopUp, lastTopUpKey)
        save(spends, spendsKey)
        save(Costs(promoFetch: costPerPromoFetchTHB, slipParse: costPerSlipParseTHB), costsKey)
        save(warnArmed, warnArmedKey)
        save(lowWarningPending, warnPendingKey)
    }

    func recordTopUp(amountTHB: Double, date: Date) throws {
        guard amountTHB > 0 else { throw GeminiCreditError.nonPositiveTopUp }
        remainingTHB = (remainingTHB ?? 0) + amountTHB
        lastTopUp = date
        spends = []
        warnArmed = true
        lowWarningPending = false
        saveAll()
    }

    func recordCall(_ kind: GeminiCallKind, at date: Date = .now) {
        guard let before = remainingTHB else { return }
        let cost = kind == .promoFetch ? costPerPromoFetchTHB : costPerSlipParseTHB
        let after = max(0, before - cost)
        remainingTHB = after
        spends.append(Spend(date: date, amount: cost))
        if after < Self.lowThresholdTHB, warnArmed {
            lowWarningPending = true
            warnArmed = false
        }
        saveAll()
    }

    func markDepleted() {
        remainingTHB = 0
        warnArmed = false
        saveAll()
    }

    func acknowledgeLowWarning() {
        lowWarningPending = false
        saveAll()
    }

    func setCost(_ kind: GeminiCallKind, thb: Double) throws {
        guard thb > 0 else { throw GeminiCreditError.nonPositiveCost }
        switch kind {
        case .promoFetch: costPerPromoFetchTHB = thb
        case .slipParse: costPerSlipParseTHB = thb
        }
        saveAll()
    }

    /// now + remaining / dailyAverage, where dailyAverage is spend since the latest top-up per day.
    /// nil with under 7 days of data or no spend.
    func projectedRunOutDate(now: Date = .now) -> Date? {
        guard let lastTopUp, let remaining = remainingTHB else { return nil }
        let days = now.timeIntervalSince(lastTopUp) / 86_400
        let spent = spends.reduce(0) { $0 + $1.amount }
        guard days >= 7, spent > 0 else { return nil }
        let dailyAverage = spent / days
        return now.addingTimeInterval(max(0, remaining) / dailyAverage * 86_400)
    }

    static func remainingText(_ remaining: Double?) -> String {
        guard let remaining else { return "ยังไม่ได้บันทึกการเติมเงิน" }
        return "เหลือ ~\(Int(max(0, remaining).rounded()))฿"
    }

    static func runOutText(_ date: Date?, timeZone: TimeZone = .current) -> String {
        guard let date else { return "ยังประเมินวันหมดไม่ได้" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "th_TH")
        f.calendar = Calendar(identifier: .buddhist)
        f.timeZone = timeZone
        f.dateFormat = "MMM yyyy"
        return "หมดราว " + f.string(from: date)
    }
}
