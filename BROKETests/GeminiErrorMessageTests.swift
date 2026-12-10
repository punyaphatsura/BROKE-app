//
//  GeminiErrorMessageTests.swift
//  BROKETests
//

import Foundation
import Testing
@testable import BROKE

struct GeminiErrorMessageTests {
    static let depleted = "Your prepayment credits are depleted. Please go to AI Studio at https://ai.studio/projects to manage your project and billing. Learn more at https://ai.google.dev/gemini-api/docs/billing"
    static let thai = "เครดิต Gemini หมดแล้ว · เติมเงินที่ AI Studio (ai.studio/projects)"

    @Test func detectsDepletedCredits() {
        #expect(SlipExtractionService.isCreditsDepleted(Self.depleted))
        #expect(!SlipExtractionService.isCreditsDepleted("429 RESOURCE_EXHAUSTED: Quota exceeded for metric generate_content_free_tier_requests"))
    }

    @Test func depletedErrorMapsToThaiMessage() {
        let error = NSError(domain: "x", code: 429, userInfo: [NSLocalizedDescriptionKey: "429 RESOURCE_EXHAUSTED: " + Self.depleted])
        #expect(SlipExtractionService.geminiErrorMessage(error) == Self.thai)
    }

    @Test func otherErrorsUnchanged() {
        let msg = "429 RESOURCE_EXHAUSTED: Quota exceeded"
        let error = NSError(domain: "x", code: 429, userInfo: [NSLocalizedDescriptionKey: msg])
        #expect(SlipExtractionService.geminiErrorMessage(error) == msg)
    }

    @Test func quotaNoticeSelection() {
        #expect(QuotaNotice.from(errorMessage: Self.thai) == .creditsDepleted)
        #expect(QuotaNotice.from(errorMessage: "429 quota exceeded") == .dailyLimit)
        #expect(QuotaNotice.from(errorMessage: "Failed to parse Gemini response") == nil)
    }

    @Test func depletedReportedOncePerBatch() {
        let d = SlipExtractionService.creditsDepletedMessage
        #expect(SlipScannerViewModel.shouldReportDepleted(lastError: d, alreadyReported: false))
        #expect(!SlipScannerViewModel.shouldReportDepleted(lastError: d, alreadyReported: true))
        #expect(!SlipScannerViewModel.shouldReportDepleted(lastError: "429 quota", alreadyReported: false))
        #expect(!SlipScannerViewModel.shouldReportDepleted(lastError: nil, alreadyReported: false))
    }

    @MainActor @Test func noteGeminiFailure_depletedMarksZero() async throws {
        let store = GeminiCreditStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        try store.recordTopUp(amountTHB: 100, date: .now)
        let error = NSError(domain: "x", code: 429, userInfo: [NSLocalizedDescriptionKey: "429 RESOURCE_EXHAUSTED: " + Self.depleted])
        SlipExtractionService.noteGeminiFailure(error, store: store)
        for _ in 0..<5 { await Task.yield() }
        #expect(store.remainingTHB == 0)
    }

    @MainActor @Test func noteGeminiFailure_otherErrorLeavesEstimate() async throws {
        let store = GeminiCreditStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        try store.recordTopUp(amountTHB: 100, date: .now)
        let error = NSError(domain: "x", code: 429, userInfo: [NSLocalizedDescriptionKey: "429 RESOURCE_EXHAUSTED: Quota exceeded"])
        SlipExtractionService.noteGeminiFailure(error, store: store)
        for _ in 0..<5 { await Task.yield() }
        #expect(store.remainingTHB == 100)
    }
}
