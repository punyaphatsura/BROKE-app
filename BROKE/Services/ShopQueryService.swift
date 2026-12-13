//
//  ShopQueryService.swift
//  BROKE
//

import FirebaseAILogic
import Foundation
import UIKit

struct ShopMatch: Equatable, Codable {
    let merchant: String
    let category: SpendCategory
    let isGuess: Bool          // true when it came from Gemini, directly or through the memory
    let memoryKey: String      // normalized query; for a photo, the normalized merchant
    /// What kind of business the shop is, as Gemini knows it ("Japanese omakase restaurant"); nil without Gemini.
    var about: String? = nil

    var label: String {
        isGuess ? "น่าจะเป็น \(merchant) (\(category.thaiName))" : "\(merchant) (\(category.thaiName))"
    }
}

/// Resolves a typed shop name or a photo to (merchant, category): local promo match, then remembered answer, then Gemini.
@MainActor
final class ShopQueryService {
    typealias Generate = (_ prompt: String, _ image: UIImage?) async throws -> String

    static let memoryKey = "shopQueryMemory"

    private let defaults: UserDefaults
    private let creditStore: GeminiCreditStore
    private let generate: Generate

    init(defaults: UserDefaults = .standard, creditStore: GeminiCreditStore = .shared, generate: Generate? = nil) {
        self.defaults = defaults
        self.creditStore = creditStore
        self.generate = generate ?? Self.geminiGenerate
    }

    // MARK: - Local match

    static func localMatch(_ query: String, rules: [CardRule], on date: Date, calendar: Calendar = .current) -> ShopMatch? {
        let q = CreditCard.normalize(query)
        guard q.count >= 2 else { return nil }
        for rule in rules where rule.status == .approved && rule.kind == .promo && CardRewards.isValid(rule, on: date, calendar: calendar) {
            for merchant in rule.merchants {
                let m = CreditCard.normalize(merchant)
                guard m.count >= 2, q.contains(m) || m.contains(q) else { continue }
                return ShopMatch(merchant: merchant, category: rule.spendCategory, isGuess: false, memoryKey: q)
            }
        }
        return nil
    }

    // MARK: - Amount in the query

    private static let amountPattern = try! NSRegularExpression(
        pattern: #"(?:^|\s)(฿\s?)?(\d{1,3}(?:,\d{3})+|\d+)(\.\d+)?\s?(บาท|฿|thb|baht|bht)?(?=\s|$)"#,
        options: .caseInsensitive)

    /// Splits "MK 1,300 บาท" into the shop and the bill. A number counts as the bill when it stands alone and has a
    /// baht mark or at least 3 digits, so "7 11" and "Café 99" stay shop names; the last such number wins.
    /// With nothing left for the shop, the query is kept whole.
    static func splitAmount(_ query: String) -> (shop: String, amount: Double?) {
        let ns = query as NSString
        let found = amountPattern.matches(in: query, range: NSRange(location: 0, length: ns.length)).last { m in
            let marked = m.range(at: 1).location != NSNotFound || m.range(at: 4).location != NSNotFound
            return marked || ns.substring(with: m.range(at: 2)).filter(\.isNumber).count >= 3
        }
        guard let found else { return (query, nil) }
        let number = ns.substring(with: found.range(at: 2)).replacingOccurrences(of: ",", with: "")
            + (found.range(at: 3).location == NSNotFound ? "" : ns.substring(with: found.range(at: 3)))
        let shop = ns.replacingCharacters(in: found.range, with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !shop.isEmpty, let amount = Double(number), amount > 0 else { return (query, nil) }
        return (shop, amount)
    }

    // MARK: - Ask

    func ask(text: String, rules: [CardRule], now: Date = .now) async throws -> ShopMatch? {
        let key = CreditCard.normalize(text)
        guard !key.isEmpty else { return nil }
        if let local = Self.localMatch(text, rules: rules, on: now) { return local }
        if let hit = memory()[key] { return hit }
        return try await askGemini(prompt: Self.textPrompt(text), image: nil, queryKey: key, rules: rules, now: now)
    }

    func ask(image: UIImage, rules: [CardRule], now: Date = .now) async throws -> ShopMatch {
        let longest = max(image.size.width, image.size.height)
        var small = image
        if longest > 1024 {
            let scale = 1024 / longest
            let target = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
            small = image.preparingThumbnail(of: target) ?? image
        }
        return try await askGemini(prompt: Self.imagePrompt, image: small, queryKey: nil, rules: rules, now: now)
    }

    func correct(_ match: ShopMatch, to category: SpendCategory) -> ShopMatch {
        let fixed = ShopMatch(merchant: match.merchant, category: category, isGuess: false, memoryKey: match.memoryKey,
                              about: match.about)
        remember(fixed)
        return fixed
    }

    private func askGemini(prompt: String, image: UIImage?, queryKey: String?, rules: [CardRule], now: Date) async throws -> ShopMatch {
        let text: String
        do {
            text = try await generate(prompt, image)
        } catch {
            SlipExtractionService.noteGeminiFailure(error, store: creditStore)
            throw NSError(domain: "ShopQuery", code: 2, userInfo: [NSLocalizedDescriptionKey: SlipExtractionService.geminiErrorMessage(error)])
        }
        creditStore.recordCall(.slipParse, at: now)
        let parsed: (merchant: String, category: SpendCategory, about: String?)
        do {
            parsed = try Self.parse(text)
        } catch {
            throw NSError(domain: "ShopQuery", code: 1, userInfo: [NSLocalizedDescriptionKey: "ถามไม่สำเร็จ ลองใหม่"])
        }
        var merchant = parsed.merchant
        var category = parsed.category
        if let local = Self.localMatch(merchant, rules: rules, on: now) {
            merchant = local.merchant
            category = local.category
        }
        let match = ShopMatch(merchant: merchant, category: category, isGuess: true,
                              memoryKey: queryKey ?? CreditCard.normalize(merchant), about: parsed.about)
        remember(match)
        return match
    }

    /// Drops the remembered answer behind `match` ("ไม่ใช่ร้านนี้"), so the next ask goes to Gemini again.
    func forget(_ match: ShopMatch) {
        var dict = memory()
        dict[match.memoryKey] = nil
        if let data = try? JSONEncoder().encode(dict) { defaults.set(data, forKey: Self.memoryKey) }
    }

    // MARK: - Memory

    private func memory() -> [String: ShopMatch] {
        guard let data = defaults.data(forKey: Self.memoryKey),
              let dict = try? JSONDecoder().decode([String: ShopMatch].self, from: data) else { return [:] }
        return dict
    }

    private func remember(_ match: ShopMatch) {
        var dict = memory()
        dict[match.memoryKey] = match
        if let data = try? JSONEncoder().encode(dict) { defaults.set(data, forKey: Self.memoryKey) }
    }

    // MARK: - Parsing and prompts

    private struct Payload: Decodable { var merchant: String?; var category: String?; var about: String? }

    static func parse(_ text: String) throws -> (merchant: String, category: SpendCategory, about: String?) {
        let clean = text
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = clean.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw NSError(domain: "ShopQueryParse", code: 1)
        }
        let merchant = (payload.merchant ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !merchant.isEmpty else { throw NSError(domain: "ShopQueryParse", code: 2) }
        let about = payload.about?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (merchant, SpendCategory(rawValue: payload.category ?? "") ?? .other, about?.isEmpty == false ? about : nil)
    }

    private static let categoryList = SpendCategory.allCases.map(\.rawValue).joined(separator: "|")

    private static let answerFormat = """
        Return ONLY JSON, with no markdown and no other text, in exactly this shape: {"merchant": "...", "category": "\(categoryList)", "about": "..."}
        "merchant" is the shop's common name. "category" must be exactly one of the listed values.
        "about" is one short English line on what kind of business the shop is and what it sells, such as "Japanese omakase restaurant" or "supermarket chain"; not where it is. null if you do not know the shop.
        Write Thai characters directly, never \\u escapes.
        """

    static func textPrompt(_ query: String) -> String {
        """
        Which shop in Thailand is this query about: "\(query)"? What spending category is it?
        \(answerFormat)
        """
    }

    static let imagePrompt = """
        Which shop or brand is shown in this photo (storefront, sign, receipt, or product)? What spending category is it?
        \(answerFormat)
        """

    // MARK: - Default Gemini call

    private static let geminiGenerate: Generate = { prompt, image in
        let model = FirebaseAI.firebaseAI(backend: .googleAI()).generativeModel(
            modelName: "gemini-2.5-flash",
            generationConfig: GenerationConfig(responseMIMEType: "application/json"))
        let response: GenerateContentResponse
        if let image {
            response = try await model.generateContent(prompt, image)
        } else {
            response = try await model.generateContent(prompt)
        }
        return response.text ?? ""
    }
}
