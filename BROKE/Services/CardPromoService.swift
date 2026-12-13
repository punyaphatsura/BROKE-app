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

            // Read the pages behind the markers: search snippets miss shop lists and caps the pages spell out.
            let pages = await Self.load((metadata?.groundingChunks ?? []).map { $0.web?.uri ?? "" })
            let chunkURIs = pages.map(\.uri)
            let section = Self.pagesSection(pages)

            // Step 2: convert findings to JSON, no tools.
            let converter = ai.generativeModel(
                modelName: "gemini-2.5-flash",
                generationConfig: GenerationConfig(responseMIMEType: "application/json"))
            let convResponse = try await converter.generateContent(
                Self.conversionPrompt(searchName: card.searchName, includeBase: includeBase, month: month,
                                      findings: findings, pages: section.text))
            guard let json = convResponse.text else {
                throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "อ่านผลโปรไม่สำเร็จ · ลองอีกครั้ง"])
            }
            var fetch = try Self.parse(json, cardId: card.id, month: month, sourceURIs: chunkURIs, readPages: section.numbers)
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

    private static let monthNames: [[String]] = [
        ["มกราคม", "ม.ค.", "january"], ["กุมภาพันธ์", "ก.พ.", "february"], ["มีนาคม", "มี.ค.", "march"],
        ["เมษายน", "เม.ย.", "april"], ["พฤษภาคม", "พ.ค.", "may"], ["มิถุนายน", "มิ.ย.", "june"],
        ["กรกฎาคม", "ก.ค.", "july"], ["สิงหาคม", "ส.ค.", "august"], ["กันยายน", "ก.ย.", "september"],
        ["ตุลาคม", "ต.ค.", "october"], ["พฤศจิกายน", "พ.ย.", "november"], ["ธันวาคม", "ธ.ค.", "december"],
    ]

    /// Whether `stated` (an end date as the bank wrote it) names the same month and year as `date`:
    /// a month name or "dd/mm/", and the year in CE or BE, 4 digits or 2 right after the month name.
    static func statedEnd(_ stated: String, matches date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = bangkok
        let c = cal.dateComponents([.year, .month], from: date)
        guard let ce = c.year, let m = c.month else { return false }
        let text = stated.lowercased()
        let names = monthNames[m - 1]
        let numeric = "(?<!\\d)\\d{1,2}[/.-]0?\(m)[/.-]"
        guard names.contains(where: text.contains) || text.range(of: numeric, options: .regularExpression) != nil else { return false }
        let years = [ce, ce + 543]
        if years.contains(where: { text.contains(String($0)) }) { return true }
        let short = years.map { String(format: "%02d", $0 % 100) }.joined(separator: "|")
        return names.contains { name in
            text.range(of: NSRegularExpression.escapedPattern(for: name) + "\\s*(\(short))(?!\\d)", options: .regularExpression) != nil
        }
    }

    /// Turns "[n]" or "[n, m]" source numbers into Markdown links to those pages; a number with no page is dropped.
    static func linkSources(_ markdown: String, _ sourceURIs: [String]) -> String {
        let pattern = try! NSRegularExpression(pattern: #"(\s*)\[(\d+(?:\s*,\s*\d+)*)\](?!\()"#)
        let ns = markdown as NSString
        var out = ""
        var last = 0
        for m in pattern.matches(in: markdown, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let links = ns.substring(with: m.range(at: 2)).split(separator: ",").compactMap { part -> String? in
                guard let n = Int(part.trimmingCharacters(in: .whitespaces)),
                      sourceURIs.indices.contains(n - 1), !sourceURIs[n - 1].isEmpty else { return nil }
                return "[\\[\(n)\\]](\(sourceURIs[n - 1]))"
            }
            if !links.isEmpty { out += ns.substring(with: m.range(at: 1)) + links.joined() }
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// Grounding gives Google redirect links; follow each to the bank's own page and keep its text.
    /// A link that fails keeps its given address and no text.
    static func load(_ uris: [String]) async -> [(uri: String, text: String?)] {
        await withTaskGroup(of: (Int, String, String?).self) { group in
            for (i, uri) in uris.enumerated() {
                group.addTask {
                    guard let url = URL(string: uri),
                          let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10))
                    else { return (i, uri, nil) }
                    let final = response.url?.absoluteString ?? uri
                    guard response.mimeType == "text/html", let html = String(data: data, encoding: .utf8) else { return (i, final, nil) }
                    return (i, final, pageText(html: html))
                }
            }
            var out: [(uri: String, text: String?)] = uris.map { ($0, nil) }
            for await (i, uri, text) in group { out[i] = (uri, text) }
            return out
        }
    }

    /// The readable text of a page: no scripts, styles, header, navigation or footer; one line per block; at most `limit` characters.
    static func pageText(html: String, limit: Int = 25_000) -> String? {
        var s = html.replacingOccurrences(of: "(?is)<(script|style|noscript|svg|head|header|nav|footer|template)\\b[^>]*>.*?</\\1>",
                                          with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</?(p|div|li|ul|ol|br|tr|table|section|article|h[1-6])\\b[^>]*>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        s = decodeEntities(s)
        let lines = s.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let text = String(lines.joined(separator: "\n").prefix(limit))
        return text.isEmpty ? nil : text
    }

    private static func decodeEntities(_ s: String) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        let regex = try! NSRegularExpression(pattern: "&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);")
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
            var value: String?
            if name.hasPrefix("#") {
                let hex = name.dropFirst().lowercased().hasPrefix("x")
                let digits = hex ? String(name.dropFirst(2)) : String(name.dropFirst())
                value = UInt32(digits, radix: hex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                value = named[name.lowercased()]
            }
            guard let value else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + value
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// The pages' text for the conversion, numbered like the [n] markers, until `budget` characters of text are used;
    /// and the numbers of the pages it holds.
    static func pagesSection(_ pages: [(uri: String, text: String?)], budget: Int = 50_000) -> (text: String, numbers: Set<Int>) {
        var used = 0
        var parts: [String] = []
        var numbers = Set<Int>()
        for (i, page) in pages.enumerated() {
            guard let text = page.text else { continue }
            if used + text.count > budget { break }
            used += text.count
            parts.append("[\(i + 1)] \(page.uri)\n\(text)")
            numbers.insert(i + 1)
        }
        return (parts.joined(separator: "\n\n"), numbers)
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
        q += " ไม่เอาโปรที่หมดเขตไปแล้ว แต่ละโปรบอกให้ครบ: ชื่อโปร สิ่งที่ได้ของแต่ละร้าน ร้านที่ร่วมรายการ ยอดใช้จ่ายขั้นต่ำ เพดานต่อเดือนและตลอดโปร (นับรวมทุกร้านหรือแยกต่อร้าน)"
            + " วิธีลงทะเบียน (เช่น รหัส SMS และเบอร์ที่ส่ง หรือแอป) ได้เงินคืนหรือคะแนนเมื่อไร ข้อยกเว้น และวันที่โปรเริ่มและสิ้นสุดพร้อมปี"
        return q
    }

    static func conversionPrompt(searchName: String, includeBase: Bool, month: Date, findings: String, pages: String = "") -> String {
        var p = """
        Convert the following search findings into JSON.
        Use only facts present in the findings; omit anything not stated. Write Thai characters directly, never \\u escapes.
        Return one rule for every promotion in the findings. Markers like [3] after a sentence number the web pages it came from.
        Skip any promotion whose period ended before \(gregorianMonth(month)). Copy dates only as the findings state them: never assume a year, and never move a promotion into this month.

        \(prompt(searchName: searchName, includeBase: includeBase, month: month))

        Findings:
        \(findings)
        """
        if !pages.isEmpty {
            p += """


            Pages: the text of the web pages behind the markers, numbered the same. Use them to complete the promotions in the findings: every named participating shop, caps, minimum spend, registration and exclusions. Also return current promotions the pages state that the findings missed. A promotion with no stated end date (a standing card benefit) may come only from the bank's own page, never from an article, news or comparison site, and its source is that page's number. Mark facts taken from a page with its number.

            \(pages)
            """
        }
        return p
    }

    /// "ธันวาคม 2026": the month with its Gregorian year.
    private static func gregorianMonth(_ month: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "th_TH")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = bangkok
        f.dateFormat = "MMMM yyyy"
        return f.string(from: month)
    }

    static func prompt(searchName: String, includeBase: Bool, month: Date) -> String {
        var p = """
        From the findings below, extract the credit card rules for the card "\(searchName)" valid during \(gregorianMonth(month)) in Thailand.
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

        Shops: merchants lists every participating shop the findings or pages name. When a promotion covers a whole category instead of named shops, leave merchants empty and say so plainly in details_md and note_th, for example "ทุกร้านในหมวดซูเปอร์มาร์เก็ต" with the stated exclusions; never write "ร้านที่ร่วมรายการ" without naming the shops.
        Caps: cap_thb is the most reward in baht the rule pays in one cap period. When the bank caps the spend counted for a cashback rule instead, cap_thb is that spend times the rate (spend counted up to 200 baht at 15% cashback: 200 × 15% = 30). Rules that share one cap share one cap_group name. When each shop has the cap on its own (per shop, per merchant), set cap_per_shop to true and cap_thb to one shop's cap. Never multiply for a points_per_thb rule: its cap_thb is null unless the bank states the cap in baht, because a cap in points or in spend is not baht. State the cap and its period in details_md.
        A fixed baht amount (a 100 baht discount, 200 baht cashback per month) is not a rate: set reward_type and reward_value to null and state the amount in note_th.
        Units: for cashback_percent, reward_value is a percent number (5 means 5%, not 0.05). For points_per_thb, reward_value is points per 1 THB spent, and points_program is the short name of the points paid (for example "The 1", "UOB", "PointX"); points_program is null for cashback.

        For each rule: valid_to_th is the end date exactly as written in the findings, including its year, null if not stated; title_th is the promotion's own name as the bank titles it; registration_th is how to register exactly as stated (SMS keyword and number, app, website), null if none; note_th is one short summary line, then each key condition or exclusion on its own line starting with "• "; source is the marker number of the page the rule came from, null if unmarked; details_md is a thorough Thai summary of everything the findings say about this promotion, as Markdown: bold section lines such as **ได้อะไร**, **ร้านที่ร่วม**, **เงื่อนไข**, **ลงทะเบียน**, **ได้รับเมื่อไร**, **ข้อยกเว้น**, each followed by lines starting with "• ", with amounts and dates in **bold**, only sections the findings support, and the [n] markers kept after the facts they support.

        Return ONLY the JSON, with no markdown and no other text, in exactly this shape:
        {"statement_day": int|null, "point_value_thb": number|null, "rules": [{"kind":"base|promo|info","spend_category":"dining|grocery|online|fuel|travel|transport|entertainment|departmentStore|overseas|other","merchants":[string],"reward_type":"cashback_percent|points_per_thb|null","reward_value":number|null,"points_program":string|null,"stacks_on_base":bool,"min_spend_per_txn":number|null,"cap_group":string|null,"cap_thb":number|null,"cap_per_shop":bool,"valid_from":"yyyy-MM-dd"|null,"valid_to":"yyyy-MM-dd"|null,"valid_to_th":string|null,"requires_registration":bool,"title_th":string|null,"registration_th":string|null,"note_th":string,"details_md":string|null,"source":int|null}]}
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
        var cap_per_shop: Bool?
        var valid_from: String?
        var valid_to: String?
        var requires_registration: Bool?
        var note_th: String?
        var title_th: String?
        var valid_to_th: String?
        var details_md: String?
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
    /// `readPages` are the marker numbers of the pages whose text the conversion was given.
    static func parse(_ text: String, cardId: UUID, month: Date, sourceURIs: [String] = [], readPages: Set<Int> = []) throws -> PromoFetch {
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
            // A promo is kept only when its end date is stated, year included, and the text matches the date:
            // the model has moved last year's campaign into this month before.
            // A promo with no end date at all is a standing benefit, kept only when it cites a page read in full this fetch.
            if rule.kind == .promo {
                if let to = rule.validTo {
                    guard let stated = raw.valid_to_th, Self.statedEnd(stated, matches: to) else { continue }
                } else {
                    guard let n = raw.source, readPages.contains(n) else { continue }
                }
            }
            // A promo that states no rate (a fixed discount, a monthly spend target) is shown, not ranked.
            // One with a broken rate (0, or a type without a value) stays a promo and is dropped as before.
            if rule.kind == .promo && raw.reward_type == nil && raw.reward_value == nil { rule.kind = .info }
            rule.requiresRegistration = raw.requires_registration ?? false
            rule.note = raw.note_th ?? ""
            rule.title = Self.nonBlank(raw.title_th)
            rule.registrationHow = Self.nonBlank(raw.registration_th)
            rule.details = Self.nonBlank(raw.details_md).map { Self.linkSources($0, sourceURIs) }
            if let n = raw.source, sourceURIs.indices.contains(n - 1), !sourceURIs[n - 1].isEmpty {
                rule.sourceURL = sourceURIs[n - 1]
            } else {
                rule.sourceURL = raw.source_url
            }

            // A cap that each shop has on its own: one rule per shop, each with its own cap group.
            var copies = [rule]
            if raw.cap_per_shop == true, rule.merchants.count > 1, (raw.cap_thb ?? 0) > 0 {
                copies = rule.merchants.enumerated().map { i, merchant in
                    var copy = rule
                    if i > 0 { copy.id = UUID() }
                    copy.merchants = [merchant]
                    return copy
                }
                if unknown.contains(rule.id) { unknown.formUnion(copies.map(\.id)) }
                if unknownKinds.contains(rule.id) { unknownKinds.formUnion(copies.map(\.id)) }
            }
            for var copy in copies {
                if let cap = raw.cap_thb, cap > 0 {
                    let named = copies.count > 1 ? nil : raw.cap_group.flatMap { $0.isEmpty ? nil : $0 }
                    let gid = "\(cardId.uuidString):\(token):\(named ?? copy.id.uuidString)"
                    copy.capGroupId = gid
                    if groups[gid] == nil { groupOrder.append(gid) }
                    groups[gid] = CapGroup(id: gid, cardId: cardId, rewardCapTHB: cap)
                } else if let name = raw.cap_group, !name.isEmpty {
                    nameOnly.append((rules.count, "\(cardId.uuidString):\(token):\(name)"))
                }
                rules.append(copy)
            }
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
