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

/// One pasted item after `SlipExtractionService.classify` maps its category.
struct ParsedSubTransaction: Equatable {
    let category: ExpenseCategory
    let amount: Double
    let note: String
    let date: Date?
    let cardLabel: String?
    let spendCategory: SpendCategory?
    var reimbursement: Transaction.ReimbursementKind? = nil
}

/// One pasted line as typed. `index` is its 1-based line number.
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

    /// Subscription names in a slip receiver or a pasted place; checked before broader rules.
    static let subscriptionKeywords = ["netflix", "spotify", "youtube", "disney", "icloud", "apple.com", "google one",
                                       "openai", "chatgpt", "anthropic", "claude", "midjourney", "github"]

    /// Thai category words → category, checked against the pasted category first, then the place.
    private static let pasteCategoryKeywords: [(ExpenseCategory, [String])] = [
        (.subscription, ["subscription", "ค่าสมาชิก", "รายเดือน", "สตรีม"]),
        (.work, ["ทำงาน", "work"]),
        (.food, ["อาหาร", "กิน", "กาแฟ", "เครื่องดื่ม"]),
        (.transport, ["เดินทาง", "มอไซ", "วิน", "bts", "mrt", "grab", "bolt", "taxi", "แท็กซี่", "ทางด่วน", "รถ"]),
        (.accommodation, ["ที่พัก", "โรงแรม", "บ้าน"]),
        (.entertainment, ["บันเทิง", "ดูหนัง", "เกม", "fitness"]),
        (.shopping, ["ฟุ่มเฟือย", "ช้อปปิ้ง", "shopee", "shoppee", "lazada"]),
        (.health, ["สุขภาพ", "หมอ", "ยา"]),
        (.necessary, ["จำเป็น", "ของใช้"]),
        (.gift, ["ของขวัญ"]),
        (.investment, ["ลงทุน"]),
        (.tax, ["ภาษี"]),
        (.education, ["เรียน", "การศึกษา"]),
        (.travel, ["ท่องเที่ยว"]),
        (.insurance, ["ประกัน"]),
        (.bills, ["บิล", "ค่าน้ำ", "ค่าไฟ", "อินเทอร์เน็ต"]),
        (.family, ["ครอบครัว", "สัตว์เลี้ยง"]),
        (.merit, ["ทำบุญ", "บริจาค", "วัด"]),
    ]

    /// Place words that pin a card spend more precisely than `SpendCategory.defaultFor(category)`.
    private static let pasteSpendKeywords: [(SpendCategory, [String])] = [
        (.fuel, ["เติมแก๊ส", "น้ำมัน", "ปตท", "ptt", "shell", "bangchak", "บางจาก", "esso"]),
        (.grocery, ["เซเว่น", "7-11", "7-eleven", "lotus", "โลตัส", "big c", "บิ๊กซี", "makro", "แม็คโคร", "tops", "ข้าวสาร"]),
        (.online, ["shopee", "shoppee", "lazada", "amz", "amazon"]),
        (.transport, ["bts", "mrt", "taxi", "แท็กซี่", "grab", "bolt"]),
    ]

    /// Maps pasted lines to items locally, no Gemini. A category saying "เบิก" marks the item claimable and
    /// "ยืม" marks it lent (e.g. "ทำงาน เบิกได้" → Work, claimable). An unknown category word lets the place decide.
    static func classify(_ lines: [SubTransactionLine]) -> [ParsedSubTransaction] {
        func match<T>(_ text: String, _ table: [(T, [String])]) -> T? {
            let s = text.lowercased()
            return table.first { $0.1.contains(where: s.contains) }?.0
        }
        return lines.map { line in
            let place = line.place.lowercased()
            let category: ExpenseCategory = subscriptionKeywords.contains(where: place.contains) ? .subscription
                : match(line.thaiCategory, pasteCategoryKeywords) ?? match(line.place, pasteCategoryKeywords) ?? .others
            let reimbursement: Transaction.ReimbursementKind? = line.thaiCategory.contains("เบิก") ? .claim
                : line.thaiCategory.contains("ยืม") ? .loan : nil
            let spend = line.cardLabel == nil ? nil : match(line.place, pasteSpendKeywords)
            return ParsedSubTransaction(category: category, amount: line.amount, note: line.place, date: line.date,
                                        cardLabel: line.cardLabel, spendCategory: spend, reimbursement: reimbursement)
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

    // Helper for category suggestion
    func suggestCategory(for slipData: SlipData) -> ExpenseCategory {
        let receiver = slipData.receiver.lowercased()

        // Subscriptions (checked first: these names are specific and would otherwise hit broader rules)
        if Self.subscriptionKeywords.contains(where: receiver.contains) {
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
