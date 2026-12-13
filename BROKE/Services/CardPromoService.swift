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
            guard let text = searchResponse.text, !text.isEmpty else {
                throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "ค้นหาโปรไม่สำเร็จ · ลองอีกครั้ง"])
            }

            // Mark each sentence with the pages behind it, so the conversion can give every promo its own page.
            let supports = (metadata?.groundingSupports ?? []).filter { $0.segment.partIndex == 0 }
                .map { (end: $0.segment.endIndex, chunks: $0.groundingChunkIndices) }
            let findings = Self.cite(text, supports: supports)

            // Step 2: convert findings to JSON, no tools.
            let converter = ai.generativeModel(
                modelName: "gemini-2.5-flash",
                generationConfig: GenerationConfig(responseMIMEType: "application/json"))
            let convResponse = try await converter.generateContent(
                Self.conversionPrompt(searchName: card.searchName, includeBase: includeBase, month: month, findings: findings))
            guard let json = convResponse.text else {
                throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "อ่านผลโปรไม่สำเร็จ · ลองอีกครั้ง"])
            }
            let chunkURIs = await Self.resolve((metadata?.groundingChunks ?? []).map { $0.web?.uri ?? "" })
            var fetch = try Self.parse(json, cardId: card.id, month: month, sourceURIs: chunkURIs)
            fetch.sources = zip(metadata?.groundingChunks ?? [], chunkURIs).compactMap { chunk, uri in
                guard let web = chunk.web, !uri.isEmpty else { return nil }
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

    /// Puts "[n]" (1-based source numbers) after each supported stretch of `text`; `end` is a UTF-8 offset.
    static func cite(_ text: String, supports: [(end: Int, chunks: [Int])]) -> String {
        var marks: [Int: [Int]] = [:]
        for s in supports where !s.chunks.isEmpty { marks[s.end, default: []] += s.chunks }
        var out = text
        for end in marks.keys.sorted(by: >) {
            let utf8 = out.utf8
            guard end >= 0, end <= utf8.count,
                  let at = String.Index(utf8.index(utf8.startIndex, offsetBy: end), within: out) else { continue }
            var seen = Set<Int>()
            let tag = marks[end]!.filter { seen.insert($0).inserted }.map { "[\($0 + 1)]" }.joined()
            out.insert(contentsOf: " \(tag)", at: at)
        }
        return out
    }

    /// Grounding gives Google redirect links; follow each once to keep the bank's own page. A link that fails stays as given.
    static func resolve(_ uris: [String]) async -> [String] {
        await withTaskGroup(of: (Int, String).self) { group in
            for (i, uri) in uris.enumerated() {
                group.addTask {
                    guard let url = URL(string: uri) else { return (i, uri) }
                    var request = URLRequest(url: url, timeoutInterval: 8)
                    request.httpMethod = "HEAD"
                    let final = try? await URLSession.shared.data(for: request).1.url
                    return (i, final?.absoluteString ?? uri)
                }
            }
            var out = uris
            for await (i, uri) in group { out[i] = uri }
            return out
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
        var q = "ทุกโปรโมชันของบัตรเครดิต \(searchName) ที่ใช้ได้ในเดือน \(thaiMonth(month)) รวมโปรที่เริ่มก่อนเดือนนี้แต่ยังไม่หมดเขต"
            + " ทั้งโปรร้านค้า โปรหมวดร้าน และโปรใช้จ่ายครบตามเงื่อนไขแล้วรับเงินคืนหรือคะแนน"
        if includeBase {
            q += " และอัตราเงินคืน/คะแนนสะสมปกติของบัตร มูลค่าคะแนนต่อบาท และเงื่อนไขเพดานเงินคืนหรือคะแนนต่อรอบสเตตเมนต์"
        }
        q += " บอกชื่อโปร ร้านที่ร่วมรายการ เงื่อนไข เพดาน ยอดใช้จ่ายขั้นต่ำ วิธีลงทะเบียน (เช่น รหัส SMS และเบอร์ที่ส่ง หรือแอป) และวันที่โปรเริ่มและสิ้นสุด"
        return q
    }

    static func conversionPrompt(searchName: String, includeBase: Bool, month: Date, findings: String) -> String {
        """
        Convert the following search findings into JSON.
        Use only facts present in the findings; omit anything not stated. Write Thai characters directly, never \\u escapes.
        Return one rule for every promotion in the findings. Markers like [3] after a sentence number the web pages it came from.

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

        A fixed baht amount (a 100 baht discount, 200 baht cashback per month) is not a rate: set reward_type and reward_value to null and state the amount in note_th.
        Units: for cashback_percent, reward_value is a percent number (5 means 5%, not 0.05). For points_per_thb, reward_value is points per 1 THB spent, and points_program is the short name of the points paid (for example "The 1", "UOB", "PointX"); points_program is null for cashback.

        For each rule: title_th is the promotion's own name as the bank titles it; registration_th is how to register exactly as stated (SMS keyword and number, app, website), null if none; note_th is one short summary line, then each key condition or exclusion on its own line starting with "• "; source is the marker number of the page the rule came from, null if unmarked.

        Return ONLY the JSON, with no markdown and no other text, in exactly this shape:
        {"statement_day": int|null, "point_value_thb": number|null, "rules": [{"kind":"base|promo|info","spend_category":"dining|grocery|online|fuel|travel|transport|entertainment|departmentStore|overseas|other","merchants":[string],"reward_type":"cashback_percent|points_per_thb|null","reward_value":number|null,"points_program":string|null,"stacks_on_base":bool,"min_spend_per_txn":number|null,"cap_group":string|null,"cap_thb":number|null,"valid_from":"yyyy-MM-dd"|null,"valid_to":"yyyy-MM-dd"|null,"requires_registration":bool,"title_th":string|null,"registration_th":string|null,"note_th":string,"source":int|null}]}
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
        var title_th: String?
        var registration_th: String?
        var source: Int?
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

    /// `sourceURIs` are the grounding pages in order; a rule's `source` marker number picks one.
    static func parse(_ text: String, cardId: UUID, month: Date, sourceURIs: [String] = []) throws -> PromoFetch {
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
            // A promo that states no rate (a fixed discount, a monthly spend target) is shown, not ranked.
            // One with a broken rate (0, or a type without a value) stays a promo and is dropped as before.
            if rule.kind == .promo && raw.reward_type == nil && raw.reward_value == nil { rule.kind = .info }
            rule.requiresRegistration = raw.requires_registration ?? false
            rule.note = raw.note_th ?? ""
            rule.title = Self.nonBlank(raw.title_th)
            rule.registrationHow = Self.nonBlank(raw.registration_th)
            if let n = raw.source, sourceURIs.indices.contains(n - 1), !sourceURIs[n - 1].isEmpty {
                rule.sourceURL = sourceURIs[n - 1]
            } else {
                rule.sourceURL = raw.source_url
            }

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

    private static func nonBlank(_ s: String?) -> String? {
        s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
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
