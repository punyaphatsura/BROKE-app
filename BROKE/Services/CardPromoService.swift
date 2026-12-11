//
//  CardPromoService.swift
//  BROKE
//

import FirebaseAILogic
import Foundation

/// Two Gemini calls per card: a Google Search grounded lookup, then a JSON conversion. Results are stored as approved via `CardStore.applyFetch`, and the owner can hide them.
final class CardPromoService {
    private static let bangkok = TimeZone(identifier: "Asia/Bangkok")!

    func fetch(card: CreditCard, includeBase: Bool, month: Date) async throws -> PromoFetch {
        let ai = FirebaseAI.firebaseAI(backend: .googleAI())
        do {
            // Step 1: grounded natural-language search (no format instructions, they suppress search).
            let searcher = ai.generativeModel(modelName: "gemini-2.5-flash", tools: [.googleSearch()])
            let searchResponse = try await searcher.generateContent(
                Self.searchPrompt(searchName: card.searchName, includeBase: includeBase, month: month))
            Task { @MainActor in GeminiCreditStore.shared.recordCall(.promoFetch) }
            let metadata = searchResponse.candidates.first?.groundingMetadata
            try Self.requireGrounding(chunkCount: metadata?.groundingChunks.count ?? 0)
            guard let findings = searchResponse.text, !findings.isEmpty else {
                throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "ค้นหาโปรไม่สำเร็จ · ลองอีกครั้ง"])
            }

            // Step 2: convert findings to JSON, no tools.
            let converter = ai.generativeModel(
                modelName: "gemini-2.5-flash",
                generationConfig: GenerationConfig(responseMIMEType: "application/json"))
            let convResponse = try await converter.generateContent(
                Self.conversionPrompt(searchName: card.searchName, includeBase: includeBase, month: month, findings: findings))
            guard let text = convResponse.text else {
                throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "อ่านผลโปรไม่สำเร็จ · ลองอีกครั้ง"])
            }
            var fetch = try Self.parse(text, cardId: card.id, month: month)
            fetch.sources = (metadata?.groundingChunks ?? []).compactMap { chunk in
                guard let web = chunk.web, let uri = web.uri else { return nil }
                return PromoSource(title: web.title ?? uri, uri: uri)
            }
            fetch.searchSuggestionsHTML = metadata?.searchEntryPoint?.renderedContent
            return fetch
        } catch let error as NSError where error.domain == "CardPromo" || error.domain == "CardPromoParse" {
            throw error
        } catch {
            SlipExtractionService.noteGeminiFailure(error)
            throw NSError(domain: "CardPromo", code: 2, userInfo: [NSLocalizedDescriptionKey: SlipExtractionService.geminiErrorMessage(error)])
        }
    }

    static func requireGrounding(chunkCount: Int) throws {
        if chunkCount == 0 {
            throw NSError(domain: "CardPromo", code: 3, userInfo: [NSLocalizedDescriptionKey: "ค้นหาโปรไม่สำเร็จ · ลองอีกครั้ง"])
        }
    }

    private static func thaiMonth(_ month: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "th_TH")
        f.calendar = Calendar(identifier: .buddhist)
        f.timeZone = bangkok
        f.dateFormat = "MMMM yyyy"
        return f.string(from: month)
    }

    static func searchPrompt(searchName: String, includeBase: Bool, month: Date) -> String {
        var q = "โปรโมชันบัตรเครดิต \(searchName) ประจำเดือน \(thaiMonth(month))"
        if includeBase {
            q += " และอัตราเงินคืน/คะแนนสะสมปกติของบัตร มูลค่าคะแนนต่อบาท และเงื่อนไขเพดานเงินคืนหรือคะแนนต่อรอบสเตตเมนต์"
        }
        q += " พร้อมเงื่อนไข เพดาน ยอดใช้จ่ายขั้นต่ำ การลงทะเบียน และวันที่โปรเริ่มและสิ้นสุด"
        return q
    }

    static func conversionPrompt(searchName: String, includeBase: Bool, month: Date, findings: String) -> String {
        """
        Convert the following search findings into JSON.
        Use only facts present in the findings; omit anything not stated. Write Thai characters directly, never \\u escapes.

        \(prompt(searchName: searchName, includeBase: includeBase, month: month))

        Findings:
        \(findings)
        """
    }

    static func prompt(searchName: String, includeBase: Bool, month: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "th_TH")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = bangkok
        f.dateFormat = "MMMM yyyy"
        var p = """
        From the findings below, extract the credit card rules for the card "\(searchName)" valid during \(f.string(from: month)) in Thailand.
        Kinds:
        - "promo": a time-limited per-transaction cashback % or points rate, often for a merchant or category, with valid_from/valid_to if stated.
        - "base": the card's standing everyday earn rate.
        - "info": anything not expressible as a per-transaction rate, such as monthly spend thresholds, fixed-amount rewards, or tiers on the monthly total (give a clear note_th).
        valid_from/valid_to must use Gregorian (CE) years; subtract 543 from Buddhist-era (พ.ศ.) years.
        """
        if includeBase {
            p += "\nAlso return the card's standing base earn rates as kind \"base\", its point value in THB (point_value_thb), and statement_day if rewards are capped per statement cycle."
        }
        p += """

        Units: for cashback_percent, reward_value is a percent number (5 means 5%, not 0.05). For points_per_thb, reward_value is points per 1 THB spent, and points_program is the short name of the points paid (for example "The 1", "UOB", "PointX"); points_program is null for cashback.

        Return ONLY the JSON, with no markdown and no other text, in exactly this shape:
        {"statement_day": int|null, "point_value_thb": number|null, "rules": [{"kind":"base|promo|info","spend_category":"dining|grocery|online|fuel|travel|transport|entertainment|departmentStore|overseas|other","merchants":[string],"reward_type":"cashback_percent|points_per_thb|null","reward_value":number|null,"points_program":string|null,"stacks_on_base":bool,"min_spend_per_txn":number|null,"cap_group":string|null,"cap_thb":number|null,"valid_from":"yyyy-MM-dd"|null,"valid_to":"yyyy-MM-dd"|null,"requires_registration":bool,"note_th":string,"source_url":string|null}]}
        """
        return p
    }

    // MARK: - Parsing

    private struct Payload: Decodable {
        var statement_day: Int?
        var point_value_thb: Double?
        var rules: [RawRule]?
    }

    private struct RawRule: Decodable {
        var kind: String?
        var spend_category: String?
        var merchants: [String]?
        var reward_type: String?
        var reward_value: Double?
        var points_program: String?
        var stacks_on_base: Bool?
        var min_spend_per_txn: Double?
        var cap_group: String?
        var cap_thb: Double?
        var valid_from: String?
        var valid_to: String?
        var requires_registration: Bool?
        var note_th: String?
        var source_url: String?
    }

    /// Removes a backslash-u that is not followed by exactly 4 hex digits (the model sometimes emits one before Thai text).
    private static func stripBadUnicodeEscapes(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<!\\)((?:\\\\)*)\\u[0-9a-fA-F]{0,3}(?![0-9a-fA-F])"#, with: "$1", options: .regularExpression)
    }

    /// Parses yyyy-MM-dd; a Buddhist-era year (> 2400) is converted to CE.
    private static func ceDate(_ s: String, _ df: DateFormatter) -> Date? {
        guard let d = df.date(from: s) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = bangkok
        guard cal.component(.year, from: d) > 2400 else { return d }
        return cal.date(byAdding: .year, value: -543, to: d)
    }

    static func parse(_ text: String, cardId: UUID, month: Date) throws -> PromoFetch {
        let clean = stripBadUnicodeEscapes(text)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = clean.data(using: .utf8) else {
            throw NSError(domain: "CardPromoParse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid response encoding"])
        }
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw NSError(domain: "CardPromoParse", code: 2, userInfo: [NSLocalizedDescriptionKey: "อ่านผลโปรไม่สำเร็จ · ลองอีกครั้ง"])
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = bangkok
        df.dateFormat = "yyyy-MM-dd"

        var rules: [CardRule] = []
        var groups: [String: CapGroup] = [:]
        var groupOrder: [String] = []
        var unknown: Set<UUID> = []
        var unknownKinds: Set<UUID> = []
        // Unique per fetch so a new fetch can never overwrite or revive an older fetch's cap group.
        let token = UUID().uuidString
        var nameOnly: [(index: Int, gid: String)] = []
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = bangkok
        let monthEnd: Date? = {
            guard let days = cal.range(of: .day, in: .month, for: month) else { return nil }
            var c = cal.dateComponents([.year, .month], from: month)
            c.day = days.upperBound - 1
            return cal.date(from: c)
        }()

        for raw in payload.rules ?? [] {
            var rule = CardRule(
                cardId: cardId,
                kind: RuleKind(rawValue: raw.kind ?? "") ?? .info,
                spendCategory: .other
            )
            if RuleKind(rawValue: raw.kind ?? "") == nil { unknownKinds.insert(rule.id) }
            if let cat = raw.spend_category, let known = SpendCategory(rawValue: cat) {
                rule.spendCategory = known
            } else {
                unknown.insert(rule.id)
            }
            rule.merchants = (raw.merchants ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if let value = raw.reward_value, value > 0 {
                switch raw.reward_type {
                case "cashback_percent": rule.reward = .cashbackPercent(value)
                case "points_per_thb": rule.reward = .pointsPerTHB(value)
                default: break
                }
            }
            rule.pointsProgram = raw.points_program
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            rule.stacksOnBase = raw.stacks_on_base ?? false
            rule.minSpendPerTxn = raw.min_spend_per_txn.flatMap { $0 > 0 ? $0 : nil }
            rule.validFrom = raw.valid_from.flatMap { Self.ceDate($0, df) }
            rule.validTo = raw.valid_to.flatMap { Self.ceDate($0, df) }
            // A promo with no stated end never lingers: it ends with the fetch month.
            if rule.kind == .promo && rule.validTo == nil { rule.validTo = monthEnd }
            rule.requiresRegistration = raw.requires_registration ?? false
            rule.note = raw.note_th ?? ""
            rule.sourceURL = raw.source_url

            if let cap = raw.cap_thb, cap > 0 {
                let name = raw.cap_group.flatMap { $0.isEmpty ? nil : $0 } ?? rule.id.uuidString
                let gid = "\(cardId.uuidString):\(token):\(name)"
                rule.capGroupId = gid
                if groups[gid] == nil { groupOrder.append(gid) }
                groups[gid] = CapGroup(id: gid, cardId: cardId, rewardCapTHB: cap)
            } else if let name = raw.cap_group, !name.isEmpty {
                nameOnly.append((rules.count, "\(cardId.uuidString):\(token):\(name)"))
            }
            rules.append(rule)
        }
        // A named group without a cap in this fetch stays uncapped.
        for ref in nameOnly where groups[ref.gid] != nil { rules[ref.index].capGroupId = ref.gid }

        return PromoFetch(
            cardId: cardId,
            rules: rules,
            capGroups: groupOrder.compactMap { groups[$0] },
            statementDay: payload.statement_day.flatMap { (1...31).contains($0) ? $0 : nil },
            pointValueTHB: payload.point_value_thb.flatMap { $0 > 0 ? $0 : nil },
            sources: [],
            searchSuggestionsHTML: nil,
            unknownCategoryRuleIds: unknown,
            unknownKindRuleIds: unknownKinds
        )
    }

    /// `unknownCategory`/`unknownKind` come from `PromoFetch.unknownCategoryRuleIds`/`unknownKindRuleIds`; the rule no longer carries the raw string.
    static func validationIssue(_ rule: CardRule, unknownCategory: Bool = false, unknownKind: Bool = false) -> String? {
        if unknownKind { return "ต้องแก้ไข: ประเภทไม่รู้จัก" }
        if rule.kind != .info {
            switch rule.reward {
            case nil: return "ต้องแก้ไข: ไม่มีอัตรารางวัล"
            case .cashbackPercent(let v)?, .pointsPerTHB(let v)?: if v <= 0 { return "ต้องแก้ไข: ไม่มีอัตรารางวัล" }
            }
        }
        if unknownCategory { return "ต้องแก้ไข: หมวดไม่รู้จัก" }
        return nil
    }
}
