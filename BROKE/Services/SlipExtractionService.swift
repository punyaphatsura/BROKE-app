//
//  SlipExtractionService.swift
//  BROKE
//
//  Created by Assistant on 30/11/2568 BE.
//

import FirebaseAILogic
import Foundation
import SwiftUI
import Vision

/// One pasted sub-transaction line before Gemini maps its category. `index` is 1-based and is echoed back by Gemini.
struct ParsedSubTransaction: Equatable {
    let category: ExpenseCategory
    let amount: Double
    let note: String
    let date: Date?
    let cardLabel: String?
    let spendCategory: SpendCategory?
}

struct SubTransactionLine: Equatable {
    let index: Int
    let date: Date?
    let thaiCategory: String
    let place: String
    let amount: Double
    let cardLabel: String?
}

/// Which copy the HomeView quota overlay shows for a slip-scan error message.
enum QuotaNotice: Equatable {
    case creditsDepleted
    case dailyLimit

    static func from(errorMessage: String) -> QuotaNotice? {
        if errorMessage == SlipExtractionService.creditsDepletedMessage { return .creditsDepleted }
        if errorMessage.contains("quota") || errorMessage.contains("429") || errorMessage.contains("RESOURCE_EXHAUSTED") { return .dailyLimit }
        return nil
    }
}

class SlipExtractionService: ObservableObject {
    @Published var isProcessing = false
    @Published var lastError: String?
    @Published var showQuotaError = false

    static let quotaUpdatedNotification = Notification.Name("SlipOKQuotaUpdated")
    static let quotaUsedNotification = Notification.Name("SlipOKQuotaUsed")

    private let model: GenerativeModel

    init() {
        // Initialize the Gemini Developer API backend service
        let ai = FirebaseAI.firebaseAI(backend: .googleAI())

        // Create a `GenerativeModel` instance with a model that supports your use case
        // Using gemini-2.5-flash as requested
        model = ai.generativeModel(modelName: "gemini-2.5-flash")
    }

    func processSlip(image: UIImage, useGeminiOnly: Bool = false, geminiEnabled: Bool = true, completion: @escaping (SlipData?) -> Void) {
        if useGeminiOnly {
            processSlipWithGemini(image: image, completion: completion)
            return
        }

        DispatchQueue.main.async {
            self.isProcessing = true
            self.lastError = nil
            self.showQuotaError = false
        }

        // Try to extract QR Code
        if let qrCode = extractQRCode(from: image) {
            processSlipWithSlipOK(qrCode: qrCode) { [weak self] slipData in
                if let slipData = slipData {
                    DispatchQueue.main.async {
                        self?.isProcessing = false
                        completion(slipData)
                    }
                } else {
                    // Fallback to Gemini if SlipOK fails
                    if geminiEnabled {
                        self?.processSlipWithGemini(image: image, completion: completion)
                    } else {
                        completion(nil)
                    }
                }
            }
        } else {
            // No QR Code, use Gemini
            if geminiEnabled {
                processSlipWithGemini(image: image, completion: completion)
            } else {
                completion(nil)
            }
        }
    }

    private func processSlipWithGemini(image: UIImage, completion: @escaping (SlipData?) -> Void) {
        guard let resizedImage = resizeImage(image, targetSize: CGSize(width: 1024, height: 1024)) else {
            DispatchQueue.main.async {
                self.lastError = "Failed to prepare image"
                completion(nil)
            }
            return
        }

        DispatchQueue.main.async {
            self.isProcessing = true
            self.lastError = nil
            self.showQuotaError = false
        }

        let prompt = """
        Analyze this bank transfer slip (Thai bank slip). Extract the following details and return ONLY a valid JSON object with no markdown formatting or other text.

        JSON Keys:
        - bank: The bank name. Return one of these exact strings: "KBank", "SCB", "Krungthai", "Bangkok Bank", "TTB", "GSB", "Krungsri", "CIMB", "UOB", "TISCO", "LHB", "Kiatnakin", "Thanachart", "MAKE by KBank".
        - date: The transaction date (preferably in DD/MM/YYYY format, convert Buddhist year to Gregorian if needed).
        - sender: The sender's name.
        - receiver: The receiver's name.
        - amount: The amount transferred (numbers only, no comma).
        - refId: The transaction reference ID.

        If a field is not found or unclear, set the value to "-".
        """

        Task {
            do {
                let response = try await model.generateContent(prompt, resizedImage)
                Task { @MainActor in GeminiCreditStore.shared.recordCall(.slipParse) }

                DispatchQueue.main.async {
                    self.isProcessing = false

                    guard let text = response.text else {
                        self.lastError = "No response text from Gemini"
                        completion(nil)
                        return
                    }

                    if let slipData = self.parseGeminiResponse(text) {
                        completion(slipData)
                    } else {
                        self.lastError = "Failed to parse Gemini response"
                        completion(nil)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    Self.noteGeminiFailure(error)
                    let errorMsg = Self.geminiErrorMessage(error)
                    let depleted = Self.isCreditsDepleted(Self.rawGeminiMessage(error))

                    // Check for quota exceeded error
                    if depleted {
                        self.lastError = errorMsg
                    } else if errorMsg.contains("429") || errorMsg.contains("RESOURCE_EXHAUSTED") || errorMsg.contains("quota") {
                        self.showQuotaError = true
                        self.lastError = "Gemini API quota exceeded. Please try again later."
                    } else {
                        self.lastError = errorMsg
                    }

                    completion(nil)
                }
            }
        }
    }

    func checkSlipOKQuota() async throws -> Int {
        let urlString = "https://api.slipok.com/api/line/apikey/\(Secrets.slipOKBranch)/quota"
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.setValue(Secrets.slipOKAuthorization, forHTTPHeaderField: "x-authorization")

        let (data, _) = try await URLSession.shared.data(for: request)

        let decoder = JSONDecoder()
        let result = try decoder.decode(SlipOKQuotaResponse.self, from: data)

        if result.success, let quotaData = result.data {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.quotaUpdatedNotification, object: nil, userInfo: ["quota": quotaData.quota])
            }
            return quotaData.quota
        }

        throw URLError(.cannotParseResponse)
    }

    private func processSlipWithSlipOK(qrCode: String, completion: @escaping (SlipData?) -> Void) {
        let urlString = "https://api.slipok.com/api/line/apikey/\(Secrets.slipOKBranch)"
        guard let url = URL(string: urlString) else {
            completion(nil)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Secrets.slipOKAuthorization, forHTTPHeaderField: "x-authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "data": qrCode,
            "log": false,
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            completion(nil)
            return
        }

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self = self else {
                completion(nil)
                return
            }

            if let error = error {
                completion(nil)
                return
            }

            guard let data = data else {
                completion(nil)
                return
            }

            do {
                let decoder = JSONDecoder()
                let result = try decoder.decode(SlipOKResponse.self, from: data)

                if result.success, let data = result.data {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: Self.quotaUsedNotification, object: nil)
                    }
                    let slipData = self.mapSlipOKToSlipData(data)
                    completion(slipData)
                } else {
                    completion(nil)
                }
            } catch {
                completion(nil)
            }
        }.resume()
    }

    private func extractQRCode(from image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return nil }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        do {
            try handler.perform([request])
            guard let result = request.results?.first as? VNBarcodeObservation else { return nil }
            return result.payloadStringValue
        } catch {
            return nil
        }
    }

    private func mapSlipOKToSlipData(_ data: SlipOKData) -> SlipData {
        // Map Bank Code to Bank Name (relying on Bank.from to handle codes)
        let bankName = data.sendingBank ?? "Unknown"

        // Format Date
        var dateString = "-"
        if let transDate = data.transDate, let transTime = data.transTime {
            // transDate: 20251207 -> 2025-12-07
            if transDate.count == 8 {
                let y = String(transDate.prefix(4))
                let m = String(transDate.dropFirst(4).prefix(2))
                let d = String(transDate.suffix(2))
                dateString = "\(y)-\(m)-\(d) \(transTime)"
            } else {
                dateString = "\(transDate) \(transTime)"
            }
        }

        let senderName = data.sender?.displayName ?? data.sender?.name ?? "-"
        let receiverName = data.receiver?.displayName ?? data.receiver?.name ?? "-"

        let amountString = String(format: "%.2f", data.amount ?? 0.0)
        let refId = data.transRef ?? "-"

        let dict: [String: String] = [
            "bank": bankName,
            "date": dateString,
            "sender": senderName,
            "receiver": receiverName,
            "amount": amountString,
            "refId": refId,
        ]

        return SlipData(dictionary: dict)
    }

    private func parseGeminiResponse(_ text: String) -> SlipData? {
        // Clean up markdown code blocks if present
        let cleanText = text
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleanText.data(using: .utf8) else { return nil }

        do {
            if let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: String] {
                return SlipData(dictionary: json)
            }
        } catch {
        }

        return nil
    }

    private func resizeImage(_ image: UIImage, targetSize: CGSize) -> UIImage? {
        let size = image.size

        let widthRatio = targetSize.width / size.width
        let heightRatio = targetSize.height / size.height

        // Figure out what our orientation is, and use that to form the rectangle
        var newSize: CGSize
        if widthRatio > heightRatio {
            newSize = CGSize(width: size.width * heightRatio, height: size.height * heightRatio)
        } else {
            newSize = CGSize(width: size.width * widthRatio, height: size.height * widthRatio)
        }

        // This is the rect that we've calculated out and this is what is actually used below
        let rect = CGRect(x: 0, y: 0, width: newSize.width, height: newSize.height)

        // Actually do the resizing to the rect using the ImageContext stuff
        UIGraphicsBeginImageContextWithOptions(newSize, false, 1.0)
        image.draw(in: rect)
        let newImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()

        return newImage
    }

    private static let pasteDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d/M/yyyy"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.isLenient = false
        return f
    }()

    /// Pasted dates written on a Thai Buddhist calendar carry years like 2569.
    private static let pasteBuddhistDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d/M/yyyy"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .buddhist)
        f.isLenient = false
        return f
    }()

    /// Splits pasted text into lines of `[d/M/yyyy\t]category\tplace…\tamount`.
    /// A first column shaped like a date that fails to parse skips the line rather than becoming the category.
    static func parseSubTransactionLines(_ text: String) -> [SubTransactionLine] {
        let rawLines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var result: [SubTransactionLine] = []
        for (i, line) in rawLines.enumerated() {
            var parts = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            var date: Date? = nil
            // Sheet rows end with a TRUE/FALSE `โอนยัง` column, which is not part of the data.
            if let last = parts.last, ["true", "false"].contains(last.lowercased()) { parts.removeLast() }
            func isDateShaped(_ s: String) -> Bool {
                s.range(of: #"^\d{1,2}/\d{1,2}/\d{4}$"#, options: .regularExpression) != nil
            }
            var cardLabel: String? = nil
            if parts.count >= 2, !parts[0].isEmpty, !isDateShaped(parts[0]), isDateShaped(parts[1]) {
                cardLabel = parts.removeFirst()
            }
            if let first = parts.first, isDateShaped(first) {
                guard var parsed = pasteDateFormatter.date(from: first) else { continue }
                if Calendar(identifier: .gregorian).component(.year, from: parsed) > 2400 {
                    guard let buddhist = pasteBuddhistDateFormatter.date(from: first) else { continue }
                    parsed = buddhist
                }
                date = parsed
                parts.removeFirst()
            }
            guard parts.count >= 3,
                  let amount = Double(parts.last!.replacingOccurrences(of: ",", with: "")) else { continue }
            result.append(SubTransactionLine(
                index: i + 1,
                date: date,
                thaiCategory: parts[0],
                place: parts.dropFirst().dropLast().joined(separator: " "),
                amount: amount,
                cardLabel: cardLabel
            ))
        }
        return result
    }

    /// Maps each item's card label to a card id. Unknown labels keep the item (nil id) and are reported once, in first-seen order.
    static func resolveCards(_ items: [ParsedSubTransaction], using lookup: (String) -> UUID?) -> (cardIds: [UUID?], unknownLabels: [String]) {
        var unknown: [String] = []
        let ids: [UUID?] = items.map { item in
            guard let label = item.cardLabel else { return nil }
            if let id = lookup(label) { return id }
            if !unknown.contains(label) { unknown.append(label) }
            return nil
        }
        return (ids, unknown)
    }

    /// Matches Gemini's JSON elements back to the pasted lines by their echoed `index`, so a dropped
    /// or reordered element can never move a date onto the wrong item. Output follows line order.
    /// If no element has a readable index, falls back to matching by position when the counts match.
    static func joinGeminiResults(_ json: [[String: Any]], lines: [SubTransactionLine]) -> [ParsedSubTransaction] {
        let categoryMap: [String: ExpenseCategory] = [
            "food": .food, "transport": .transport, "accommodation": .accommodation,
            "entertainment": .entertainment, "shopping": .shopping, "health": .health,
            "necessary": .necessary, "gift": .gift, "investment": .investment,
            "tax": .tax, "education": .education, "travel": .travel,
            "insurance": .insurance, "bills": .bills, "family": .family, "merit": .merit, "subscription": .subscription, "others": .others,
        ]

        func readIndex(_ item: [String: Any]) -> Int? {
            if let i = item["index"] as? Int { return i }
            if let d = item["index"] as? Double { return Int(d) }
            if let s = item["index"] as? String {
                return Int(s.trimmingCharacters(in: .whitespaces))
            }
            return nil
        }

        var byIndex: [Int: [String: Any]] = [:]
        var anyReadableIndex = false
        for item in json {
            if let index = readIndex(item) {
                anyReadableIndex = true
                byIndex[index] = item
            }
        }

        func build(_ line: SubTransactionLine, _ item: [String: Any]) -> ParsedSubTransaction? {
            guard let key = item["category"] as? String,
                  let category = categoryMap[key] else { return nil }
            let note = item["note"] as? String ?? line.place
            let spend = (item["spend_category"] as? String).flatMap { SpendCategory(rawValue: $0) }
            return ParsedSubTransaction(category: category, amount: line.amount, note: note, date: line.date,
                                        cardLabel: line.cardLabel, spendCategory: spend)
        }

        if !anyReadableIndex && json.count == lines.count {
            return zip(lines, json).compactMap { line, item in build(line, item) }
        }

        return lines.compactMap { line in
            guard let item = byIndex[line.index] else { return nil }
            return build(line, item)
        }
    }

    static let creditsDepletedMessage = "เครดิต Gemini หมดแล้ว · เติมเงินที่ AI Studio (ai.studio/projects)"

    static func isCreditsDepleted(_ message: String) -> Bool {
        message.localizedCaseInsensitiveContains("credits are depleted")
    }

    /// GenerateContentError.internalError hides the backend message (App Check 401, 429 quota, ...) behind "error 0".
    static func rawGeminiMessage(_ error: Error) -> String {
        if case GenerateContentError.internalError(let underlying) = error {
            return underlying.localizedDescription
        }
        return error.localizedDescription
    }

    /// Zeroes the credit estimate when Gemini reports depleted credits. `store` is a test seam (defaults to shared).
    static func noteGeminiFailure(_ error: Error, store: GeminiCreditStore? = nil) {
        guard isCreditsDepleted(rawGeminiMessage(error)) else { return }
        Task { @MainActor in (store ?? GeminiCreditStore.shared).markDepleted() }
    }

    static func geminiErrorMessage(_ error: Error) -> String {
        let message = rawGeminiMessage(error)
        return isCreditsDepleted(message) ? creditsDepletedMessage : message
    }

    func parseSubTransactionsText(_ text: String) async throws -> [ParsedSubTransaction] {
        // Pre-format: parse each line locally (dates included) before sending to Gemini
        let lines = Self.parseSubTransactionLines(text)

        guard !lines.isEmpty else {
            throw NSError(domain: "GeminiParse", code: 3, userInfo: [NSLocalizedDescriptionKey: "No lines matched expected format (tab-separated: [date\\t]category\\tplace\\tamount)"])
        }

        let structuredLines = lines.map {
            "[\($0.index)] thai_category=\"\($0.thaiCategory)\" place=\"\($0.place)\" amount=\($0.amount)"
                + ($0.cardLabel.map { " card=\"\($0)\"" } ?? "")
        }

        let prompt = """
        You are given a structured expense list. Each line has a Thai category, a place name, and an amount.
        Map each thai_category to exactly one of these English keys:
        food, transport, accommodation, entertainment, shopping, health, necessary, gift, investment, tax, education, travel, insurance, bills, family, merit, subscription, others

        Thai category mapping hints:
        - อาหาร/กิน/กาแฟ/เครื่องดื่ม → food
        - เดินทาง/รถ/มอไซ/bts/mrt → transport
        - ที่พัก/บ้าน/โรงแรม → accommodation
        - บันเทิง/ดูหนัง/เกม/fitness → entertainment
        - ฟุ่มเฟือย/ช้อปปิ้ง/shopee/lazada → shopping
        - สุขภาพ/ยา/หมอ → health
        - จำเป็น/ของใช้ → necessary
        - ของขวัญ → gift
        - ลงทุน → investment
        - ภาษี → tax
        - เรียน/การศึกษา → education
        - ท่องเที่ยว → travel
        - ประกัน → insurance
        - บิล/ค่าน้ำ/ค่าไฟ/อินเทอร์เน็ต → bills
        - ครอบครัว/สัตว์เลี้ยง → family
        - ทำบุญ/บริจาค/วัด → merit
        - subscription/ค่าสมาชิก/รายเดือน/สตรีม/AI/spotify/netflix/youtube premium/icloud/chatgpt/claude → subscription

        For items with a card, also give "spend_category": one of dining, grocery, online, fuel, travel, transport, entertainment, departmentStore, overseas, other (by place name: bts/mrt/taxi/grab→transport, เติมแก๊ส/น้ำมัน/ปตท→fuel, shopee/lazada/amz→online, เซเว่น/lotus/big c/makro/ข้าวสาร→grocery, restaurants and drinks→dining). Omit it for items without a card.

        Expense list (\(structuredLines.count) items):
        \(structuredLines.joined(separator: "\n"))

        Return ONLY a valid JSON array with exactly \(structuredLines.count) elements, no markdown.
        Each element: {"index": <the number in brackets>, "category": "<key>", "spend_category": "<key, only when the item has a card>", "amount": <number>, "note": "<place>"}
        """

        let response: GenerateContentResponse
        do {
            response = try await model.generateContent(prompt)
            Task { @MainActor in GeminiCreditStore.shared.recordCall(.slipParse) }
        } catch {
            Self.noteGeminiFailure(error)
            throw NSError(domain: "GeminiParse", code: 2, userInfo: [NSLocalizedDescriptionKey: Self.geminiErrorMessage(error)])
        }
        guard let responseText = response.text else {
            throw NSError(domain: "GeminiParse", code: 0, userInfo: [NSLocalizedDescriptionKey: "No response from Gemini"])
        }

        let cleanText = responseText
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleanText.data(using: .utf8),
              let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "GeminiParse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to parse Gemini response"])
        }

        return Self.joinGeminiResults(jsonArray, lines: lines)
    }

    // Helper for category suggestion
    func suggestCategory(for slipData: SlipData) -> ExpenseCategory {
        let receiver = slipData.receiver.lowercased()

        // Subscriptions (checked first: these names are specific and would otherwise hit broader rules)
        let subscriptionKeywords = ["netflix", "spotify", "youtube", "disney", "icloud", "apple.com", "google one",
                                    "openai", "chatgpt", "anthropic", "claude", "midjourney", "github"]
        if subscriptionKeywords.contains(where: receiver.contains) {
            return .subscription
        }

        // Food related
        if receiver.contains("ร้านอาหาร") || receiver.contains("food") || receiver.contains("restaurant") ||
            receiver.contains("เซเว่น") || receiver.contains("7-eleven") || receiver.contains("แม็คโดนัลด์") ||
            receiver.contains("kfc") || receiver.contains("pizza") || receiver.contains("starbucks") ||
            receiver.contains("true coffee") || receiver.contains("amazon") || receiver.contains("foodpanda") ||
            receiver.contains("grab") || receiver.contains("lineman")
        {
            return .food
        }

        // Shopping
        if receiver.contains("mall") || receiver.contains("ห้าง") || receiver.contains("โลตัส") ||
            receiver.contains("big c") || receiver.contains("tops") || receiver.contains("makro") ||
            receiver.contains("lazada") || receiver.contains("shopee") || receiver.contains("central") ||
            receiver.contains("siam") || receiver.contains("terminal")
        {
            return .shopping
        }

        // Transport
        if receiver.contains("grab") || receiver.contains("taxi") || receiver.contains("แท็กซี่") ||
            receiver.contains("bts") || receiver.contains("mrt") || receiver.contains("รถไฟ") ||
            receiver.contains("ขสมก") || receiver.contains("shell") || receiver.contains("ptt") ||
            receiver.contains("bangchak") || receiver.contains("esso")
        {
            return .transport
        }

        // Entertainment
        if receiver.contains("cinema") || receiver.contains("โรงหนัง") || receiver.contains("steam") ||
            receiver.contains("playstation") || receiver.contains("xbox") || receiver.contains("nintendo")
        {
            return .entertainment
        }

        // Health
        if receiver.contains("โรงพยาบาล") || receiver.contains("hospital") || receiver.contains("คลินิก") ||
            receiver.contains("clinic") || receiver.contains("pharmacy") || receiver.contains("ร้านยา") ||
            receiver.contains("boots") || receiver.contains("watson")
        {
            return .health
        }

        // Bills
        if receiver.contains("electricity") || receiver.contains("การไฟฟ้า") || receiver.contains("water") ||
            receiver.contains("ประปา") || receiver.contains("internet") || receiver.contains("true") ||
            receiver.contains("ais") || receiver.contains("dtac") || receiver.contains("nt") ||
            receiver.contains("กฟน") || receiver.contains("กฟภ")
        {
            return .bills
        }

        // Default
        return .others
    }
}

// MARK: - SlipOK Models

struct SlipOKResponse: Codable {
    let success: Bool
    let data: SlipOKData?
}

struct SlipOKData: Codable {
    let success: Bool?
    let message: String?
    let language: String?
    let transRef: String?
    let sendingBank: String?
    let receivingBank: String?
    let transDate: String?
    let transTime: String?
    let transTimestamp: String?
    let sender: SlipOKAccount?
    let receiver: SlipOKAccount?
    let amount: Double?
}

struct SlipOKAccount: Codable {
    let displayName: String?
    let name: String?
    let account: SlipOKAccountDetail?
}

struct SlipOKAccountDetail: Codable {
    let value: String?
}

struct SlipOKQuotaResponse: Codable {
    let success: Bool
    let data: SlipOKQuotaData?
}

struct SlipOKQuotaData: Codable {
    let quota: Int
}
