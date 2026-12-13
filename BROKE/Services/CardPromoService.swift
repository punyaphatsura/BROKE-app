//
//  CardPromoService.swift
//  BROKE
//

import FirebaseAILogic
import Foundation

/// What one card's promo fetch needs: the stored everyday rate (for promos stated as a multiple of it, "x3", when the
/// fetch reads none), and the card's own pages on the bank's site, read on every fetch whatever the search finds.
struct PromoFetchRequest {
    let card: CreditCard
    let everyday: Reward?
    let cardPages: [String]
    let month: Date
}

/// Two Gemini calls per card: a Google Search grounded lookup, then a JSON conversion. Results are stored as approved via `CardStore.applyFetch`, and the owner can hide them.
final class CardPromoService {
    private static let bangkok = TimeZone(identifier: "Asia/Bangkok")!

    func fetch(_ request: PromoFetchRequest) async throws -> PromoFetch {
        let card = request.card, month = request.month
        let ai = FirebaseAI.firebaseAI(backend: .googleAI())
        do {
            // Step 1: grounded natural-language search (no format instructions, they suppress search).
            let searcher = ai.generativeModel(modelName: "gemini-3.8-flash", tools: [.googleSearch()])
            let searchResponse = try await searcher.generateContent(
                Self.searchPrompt(searchName: card.searchName, month: month))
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
            // The card's own pages follow, numbered after them: the search often misses the card's standing benefits.
            let chunkPages = await Self.load((metadata?.groundingChunks ?? []).map { $0.web?.uri ?? "" })
            let found = Set(chunkPages.map(\.uri))
            let ownPages = await Self.load(request.cardPages.filter { !found.contains($0) })
            let pages = chunkPages + ownPages
            let chunkURIs = pages.map(\.uri)
            let ownNumbers = ownPages.indices.map { chunkPages.count + $0 + 1 }
            let section = Self.pagesSection(pages, first: Set(ownNumbers))

            // Step 2: convert findings to JSON, no tools.
            let converter = ai.generativeModel(
                modelName: "gemini-3.8-flash",
                // No sampling: the same findings give the same rules, and Thai text is not garbled.
                generationConfig: GenerationConfig(temperature: 0, responseMIMEType: "application/json"))
            let convResponse = try await converter.generateContent(
                Self.conversionPrompt(searchName: card.searchName, month: month,
                                      findings: findings, pages: section.text,
                                      cardPages: ownNumbers.filter(section.numbers.contains)))
            guard let json = convResponse.text else {
                throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "อ่านผลโปรไม่สำเร็จ · ลองอีกครั้ง"])
            }
            var fetch: PromoFetch
            do {
                fetch = try Self.parse(json, cardId: card.id, month: month, sourceURIs: chunkURIs, readPages: section.numbers,
                                       everyday: request.everyday)
            } catch let error as NSError where error.domain == "CardPromoParse" {
                // Why the answer could not be read: cut off at the output limit, or malformed.
                var info = error.userInfo
                info["finishReason"] = convResponse.candidates.first?.finishReason?.rawValue
                info["outputTokens"] = convResponse.usageMetadata.map { "\($0.candidatesTokenCount) + \($0.thoughtsTokenCount) thinking" }
                info["raw"] = json
                throw NSError(domain: error.domain, code: error.code, userInfo: info)
            }
            fetch.sources = zip(metadata?.groundingChunks ?? [], chunkURIs).compactMap { chunk, uri in
                guard let web = chunk.web, !uri.isEmpty else { return nil }
                return PromoSource(title: web.title ?? uri, uri: uri)
            } + ownPages.filter { $0.text != nil }.map { PromoSource(title: $0.uri, uri: $0.uri) }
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
    /// Pages numbered from 1 in their order, the `first` numbers taken first, until `budget` characters are used.
    static func pagesSection(_ pages: [(uri: String, text: String?)], budget: Int = 50_000,
                             first: Set<Int> = []) -> (text: String, numbers: Set<Int>) {
        var used = 0
        var parts: [String] = []
        var numbers = Set<Int>()
        let numbered = Array(pages.enumerated())
        for (i, page) in numbered.filter({ first.contains($0.offset + 1) }) + numbered.filter({ !first.contains($0.offset + 1) }) {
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

    static func searchPrompt(searchName: String, month: Date) -> String {
        var q = "ทุกโปรโมชันของบัตรเครดิต \(searchName) ที่ใช้ได้ในเดือน \(thaiMonth(month)) รวมโปรที่เริ่มก่อนเดือนนี้แต่ยังไม่หมดเขต"
            + " ทั้งโปรร้านค้า โปรหมวดร้าน ส่วนลด ของแถม และโปรใช้จ่ายครบตามเงื่อนไขแล้วรับเงินคืนหรือคะแนน"
            + " รวมสิทธิประโยชน์ประจำบัตรที่ไม่มีวันหมด เช่น หมวดที่เลือกเองและโบนัสเดือนเกิด แต่ไม่เอาโปรสำหรับคนสมัครบัตรใหม่"
        q += " และอัตราเงินคืน/คะแนนสะสมปกติของบัตร มูลค่าคะแนนต่อบาท และเงื่อนไขเพดานเงินคืนหรือคะแนนต่อรอบสเตตเมนต์"
        q += " ไม่เอาโปรที่หมดเขตไปแล้ว แต่ละโปรบอกให้ครบ: ชื่อโปร สิ่งที่ได้ของแต่ละร้านตามที่ธนาคารเขียน (ส่วนลดทันที เงินคืน คะแนน หรือของแถม"
            + " เช่น ลด 10% เงินคืน 15% 3 คะแนนทุก 25 บาท หรือ 3 เท่าของปกติ) ต้องแลกคะแนนก่อนไหม ใช้ได้ทุกวันหรือเฉพาะบางวัน รายชื่อร้านที่ร่วมรายการ ยอดใช้จ่ายขั้นต่ำ"
            + " เพดานต่อเดือนและตลอดโปร (เป็นยอดใช้จ่ายหรือเป็นเงินคืน นับรวมทุกร้านหรือแยกต่อร้าน)"
            + " วิธีลงทะเบียน (เช่น รหัส SMS และเบอร์ที่ส่ง หรือแอป) ได้เงินคืนหรือคะแนนเมื่อไร ข้อยกเว้น และวันที่โปรเริ่มและสิ้นสุดพร้อมปี"
        return q
    }

    /// `cardPages` are the numbers of the bank's own pages for the card among `pages` (its page, the promotions page).
    static func conversionPrompt(searchName: String, month: Date, findings: String, pages: String = "",
                                 cardPages: [Int] = []) -> String {
        var p = """
        Convert the following search findings into JSON.
        Use only facts present in the findings; omit anything not stated. Write Thai characters directly, never \\u escapes.
        Return one rule for every promotion in the findings. Markers like [3] after a sentence number the web pages it came from.
        Skip any promotion whose period ended before \(gregorianMonth(month)). Copy dates only as the findings state them: never assume a year, and never move a promotion into this month.

        \(prompt(searchName: searchName, month: month))

        Findings:
        \(findings)
        """
        if !pages.isEmpty {
            p += """


            Pages: the text of the web pages behind the markers, numbered the same. Use them to complete the promotions in the findings: every named participating shop, caps, minimum spend, registration and exclusions. Also return current promotions the pages state that the findings missed. A promotion with no stated end date (a standing card benefit) may come only from the bank's own page, never from an article, news or comparison site, and its source is that page's number. Mark facts taken from a page with its number.
            """
            if !cardPages.isEmpty {
                p += "\nThe bank's own pages for this card, read on every fetch: \(cardPages.map { "[\($0)]" }.joined(separator: ", "))."
                    + " Return the standing benefits they state (bonus rates on a category the cardholder picks, birthday bonuses,"
                    + " standing cashback at named shops) and the current promotions this card can use that they list, even when the findings miss them."
            }
            p += """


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

    static func prompt(searchName: String, month: Date) -> String {
        var p = """
        From the findings below, extract the credit card rules for the card "\(searchName)" valid during \(gregorianMonth(month)) in Thailand.
        Kinds:
        - "promo": a time-limited per-transaction cashback % or points rate, often for a merchant or category, with valid_from/valid_to if stated.
        - "base": the card's standing everyday earn rate. Never return it again as a promo on top of itself.
        - "info": anything not expressible as a per-transaction rate, such as monthly spend thresholds, fixed-amount rewards, or tiers on the monthly total (give a clear note_th).
        valid_from/valid_to must use Gregorian (CE) years; subtract 543 from Buddhist-era (พ.ศ.) years.
        """
        p += "\nAlso return the card's standing base earn rates as kind \"base\", its point value in THB (point_value_thb), and statement_day if rewards are capped per statement cycle."
        p += """

        Shops: merchants lists every participating shop the findings or pages name. merchants holds shop or brand names only, one per entry, never a description of which shops take part; a promotion at every shop of a kind ("ทุกปั๊มทั่วไทย", by MCC code) has merchants empty and whole_category true. When a promotion covers a whole category instead of named shops, leave merchants empty and say so plainly in details_md and note_th, for example "ทุกร้านในหมวดซูเปอร์มาร์เก็ต" with the stated exclusions; never write "ร้านที่ร่วมรายการ" without naming the shops.
        Rewards: copy each reward the way the bank states it and leave the arithmetic to the app. Fill only the field that matches and leave the others null:
        - discount_percent: an instant discount off the bill at the till, in percent (10 for 10%).
        - cashback_percent: a cashback rate in percent (15 for 15%), paid back after the purchase.
        - points and per_thb: the points earned for an amount spent, as stated ("3 คะแนน ทุก 25 บาท" is points 3, per_thb 25).
        - times_base: a multiple of the card's everyday rate, when that is all the bank states (x3, 3 เท่า, "สูงสุด X5" is times_base 5, never points); the total multiple, everyday rate included ("1 เท่าปกติ + 2 เท่าพิเศษ" is 3). When the bank also states the points per amount, fill points and per_thb instead.
        - fixed_thb: a fixed amount in baht (a 100 baht discount, a 2,000 baht credit). It is not a rate.
        A gift (a free dish, a coupon) has none of these: leave them all null and say what it is in title_th and note_th.
        points_program is the short name of the points paid (for example "The 1", "UOB", "PointX"); null for cashback.
        redeems_points is true when the cardholder gets the reward by redeeming points (แลกคะแนน for cashback credit or a discount), false when the spend itself earns it.
        new_cardholder_offer is true for an offer to people who apply for a new card (a sign-up or welcome gift or credit).
        days lists the days of the week the reward is limited to, as three-letter English names ("ทุกวันศุกร์" is ["fri"], "เสาร์-อาทิตย์" is ["sat","sun"]); null when it applies every day. Rates that differ by day are separate rules.
        whole_category, for a rule with no named shops, is true when it applies at every shop in its category, to all spending, or in a category the cardholder picks; false when it applies only at participating shops or platforms the sources do not list.
        Caps: copy each cap as stated. cap_reward_thb is the most reward in baht in one cap period; cap_spend_thb is the most spend counted, in baht. Leave a cap stated in points null. Rules that share one cap share one cap_group name. When each shop has the cap on its own (per shop, per merchant), set cap_per_shop to true and give one shop's cap. State the cap and its period in details_md.
        card_page is the marker number of the card's own page on the issuing bank's site (its product or benefits page), from the pages given in full; null when none of them is. A review or comparison site is never the card's own page.
        promotions_page is the marker number of the bank's page listing its current credit card promotions, on the bank's site, from the pages given in full; null when none of them is.
        One benefit is one rule: when several pages state the same benefit (the card's benefits page and a campaign page), return it once, with the campaign's dates when they are stated. A bonus with its own condition, such as a birthday-month rate, is a rule of its own.

        For each rule: valid_to_th is the end date exactly as written in the findings, including its year, null if not stated; title_th is the promotion's own name as the bank titles it; registration_th is how to register exactly as stated (SMS keyword and number, app, website), null if none; note_th is one short summary line, then each key condition or exclusion on its own line starting with "• "; source is the marker number of the page the rule came from, null if unmarked; details_md is a thorough Thai summary of everything the findings say about this promotion, as Markdown: bold section lines such as **ได้อะไร**, **ร้านที่ร่วม**, **เงื่อนไข**, **ลงทะเบียน**, **ได้รับเมื่อไร**, **ข้อยกเว้น**, each followed by lines starting with "• ", with amounts and dates in **bold**, only sections the findings support, and the [n] markers kept after the facts they support.

        Return ONLY the JSON, with no markdown and no other text, in exactly this shape:
        {"statement_day": int|null, "point_value_thb": number|null, "card_page": int|null, "promotions_page": int|null, "rules": [{"kind":"base|promo|info","spend_category":"dining|grocery|online|fuel|travel|transport|entertainment|departmentStore|overseas|other","merchants":[string],"discount_percent":number|null,"cashback_percent":number|null,"points":number|null,"per_thb":number|null,"times_base":number|null,"fixed_thb":number|null,"points_program":string|null,"redeems_points":bool,"new_cardholder_offer":bool,"days":[string]|null,"whole_category":bool,"stacks_on_base":bool,"min_spend_per_txn":number|null,"cap_group":string|null,"cap_reward_thb":number|null,"cap_spend_thb":number|null,"cap_per_shop":bool,"valid_from":"yyyy-MM-dd"|null,"valid_to":"yyyy-MM-dd"|null,"valid_to_th":string|null,"requires_registration":bool,"title_th":string|null,"registration_th":string|null,"note_th":string,"details_md":string|null,"source":int|null}]}
        """
        return p
    }

    // MARK: - Parsing

    private struct Payload: Decodable {
        var statement_day: Int?
        var point_value_thb: Double?
        var card_page: Int?
        var promotions_page: Int?
        var rules: [RawRule]?
    }

    private struct RawRule: Decodable {
        var kind: String?
        var spend_category: String?
        var merchants: [String]?
        var discount_percent: Double?
        var cashback_percent: Double?
        var points: Double?
        var per_thb: Double?
        var times_base: Double?
        var fixed_thb: Double?
        var points_program: String?
        var redeems_points: Bool?
        var whole_category: Bool?
        var days: [String]?
        var new_cardholder_offer: Bool?
        var stacks_on_base: Bool?
        var min_spend_per_txn: Double?
        var cap_group: String?
        var cap_reward_thb: Double?
        var cap_spend_thb: Double?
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

    /// Sites of Thai card issuers: a card's own page is on one of them, never on a review or comparison site.
    private static let issuerSites = [
        "kasikornbank.com", "scb.co.th", "krungthai.com", "ktc.co.th", "bangkokbank.com", "ttbbank.com", "gsb.or.th",
        "krungsri.com", "krungsricard.com", "cimbthai.com", "uob.co.th", "tisco.co.th", "lhbank.co.th", "kkpfg.com",
        "thanachartbank.co.th", "cardx.co.th", "aeon.co.th", "citibank.co.th", "icbcthai.com", "baac.or.th",
    ]

    /// The page marker `n` names, when that page was read in full and is on a card issuer's site.
    private static func issuerPage(_ n: Int?, sourceURIs: [String], readPages: Set<Int>) -> String? {
        guard let n, readPages.contains(n), sourceURIs.indices.contains(n - 1), isIssuerPage(sourceURIs[n - 1]) else { return nil }
        return sourceURIs[n - 1]
    }

    static func isIssuerPage(_ uri: String) -> Bool {
        guard let host = URL(string: uri)?.host?.lowercased() else { return false }
        return issuerSites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static let weekdayNumbers = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]

    /// The rate a rule pays, from the reward as the bank states it; `broken` when a stated number is not positive.
    /// A percent over 100 is an amount put in the rate field (a 2,000 baht credit read as 2000%): no rate.
    /// `times_base` scales `everyday`, the card's everyday rate, up to 100%. Points with no amount spent ("สูงสุด X5"
    /// read as points 5) scale a points everyday rate; on a cashback card or for a redemption (the points it costs) they are no rate.
    private static func reward(_ raw: RawRule, everyday: Reward?) -> (reward: Reward?, broken: Bool) {
        if let percent = raw.discount_percent {
            return (percent > 0 && percent <= 100 ? .discountPercent(percent) : nil, percent <= 0)
        }
        if let percent = raw.cashback_percent {
            return (percent > 0 && percent <= 100 ? .cashbackPercent(percent) : nil, percent <= 0)
        }
        if let points = raw.points, let per = raw.per_thb {
            return (points > 0 && per > 0 ? .pointsPerTHB(points / per) : nil, points <= 0 || per <= 0)
        }
        if let points = raw.points {
            guard points > 0 else { return (nil, true) }
            guard case .pointsPerTHB(let v)? = everyday, raw.redeems_points != true else { return (nil, false) }
            return (.pointsPerTHB(v * points), false)
        }
        if let times = raw.times_base {
            guard times > 0 else { return (nil, true) }
            switch everyday {
            case .cashbackPercent(let v)?: return (v * times <= 100 ? .cashbackPercent(v * times) : nil, false)
            case .pointsPerTHB(let v)?: return (.pointsPerTHB(v * times), false)
            case .discountPercent(let v)?: return (v * times <= 100 ? .discountPercent(v * times) : nil, false)
            case nil: return (nil, false)
            }
        }
        return (nil, false)
    }

    /// `sourceURIs` are the grounding pages in order; a rule's `source` marker number picks one.
    /// `readPages` are the marker numbers of the pages whose text the conversion was given.
    /// A reward stated as a multiple of the everyday rate scales the one read in this fetch, else `everyday`, the stored one.
    static func parse(_ text: String, cardId: UUID, month: Date, sourceURIs: [String] = [], readPages: Set<Int> = [],
                      everyday: Reward? = nil) throws -> PromoFetch {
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

        let fetchedEveryday = (payload.rules ?? []).first {
            $0.kind == "base" && ($0.spend_category ?? "other") == "other" && ($0.merchants ?? []).isEmpty && $0.times_base == nil
        }.flatMap { reward($0, everyday: nil).reward }

        for raw in payload.rules ?? [] where raw.new_cardholder_offer != true {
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
            let (reward, broken) = Self.reward(raw, everyday: fetchedEveryday ?? everyday)
            rule.reward = reward
            rule.redeemsPoints = raw.redeems_points
            let weekdays = Set((raw.days ?? []).compactMap { Self.weekdayNumbers[$0.lowercased()] })
            rule.weekdays = weekdays.isEmpty || weekdays.count == 7 ? nil : weekdays.sorted()
            rule.pointsProgram = raw.points_program
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            // A multiple of the everyday rate already counts it.
            rule.stacksOnBase = raw.times_base == nil && raw.stacks_on_base == true
            if reward == nil, let fixed = raw.fixed_thb, fixed > 0 { rule.fixedTHB = fixed }
            // The everyday rate returned as a promo on all spending ("หมวดทั่วไป") is the everyday rate, not a bonus on it.
            if rule.kind == .promo, rule.spendCategory == .other, rule.merchants.isEmpty, rule.weekdays == nil,
               let reward, reward == (fetchedEveryday ?? everyday) {
                rule.kind = .base
                rule.stacksOnBase = false
            }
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
            // A promo with no rate to rank (a fixed amount, a monthly spend target, a multiple of an unknown
            // everyday rate) is shown, not ranked. One with a broken rate stays a promo and is dropped as before.
            if rule.kind == .promo && reward == nil && !broken { rule.kind = .info }
            // A promo at participating shops the sources do not list cannot be matched to a shop: shown, not ranked.
            // A promo with no category of its own (category "other": a category the cardholder picks, a birthday
            // bonus, all spending) is matched by its wording, not by shops.
            if rule.kind == .promo && rule.merchants.isEmpty && rule.spendCategory != .other && raw.whole_category == false {
                rule.kind = .info
            }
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
            // A cap on the spend counted is a cashback or discount cap of that spend at the rate; a points rule has none from it.
            var spendCap: Double?
            switch reward {
            case .cashbackPercent(let percent)?, .discountPercent(let percent)?: spendCap = raw.cap_spend_thb.map { $0 * percent / 100 }
            default: break
            }
            let cap = raw.cap_reward_thb ?? spendCap
            if raw.cap_per_shop == true, rule.merchants.count > 1, (cap ?? 0) > 0 {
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
                if let cap, cap > 0 {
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
            cardPage: issuerPage(payload.card_page, sourceURIs: sourceURIs, readPages: readPages),
            promotionsPage: issuerPage(payload.promotions_page, sourceURIs: sourceURIs, readPages: readPages),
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
            case .cashbackPercent(let v)?, .pointsPerTHB(let v)?, .discountPercent(let v)?:
                if v <= 0 { return "ต้องแก้ไข: ไม่มีอัตรารางวัล" }
            }
        }
        if unknownCategory { return "ต้องแก้ไข: หมวดไม่รู้จัก" }
        return nil
    }
}
