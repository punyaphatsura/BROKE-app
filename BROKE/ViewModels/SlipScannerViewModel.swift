//
//  SlipScannerViewModel.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import Combine
import Foundation
import Photos
import SwiftUI

class SlipScannerViewModel: NSObject, ObservableObject {
    @Published var isProcessing = false
    /// Fires once per newly read slip. A subject, not @Published: Home re-subscribes each time it reappears,
    /// and a @Published value would replay the last slip and save it again.
    let slipScanned = PassthroughSubject<SlipData, Never>()
    @Published var errorMessage: String?
    @Published var selectedImage: UIImage?

    // OCR Settings
    @Published var enableSlipValidation = true
    @AppStorage("geminiEnabled") private var geminiEnabled: Bool = true

    private let slipExtractor = SlipExtractionService()

    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    /// Main-thread only. A second batch started while one runs would re-read slips not yet marked processed.
    private var batchRunning = false
    /// Main-thread only. Ensures the credits-depleted overlay fires once per batch, not once per failed slip.
    private var reportedDepleted = false

    /// True when a failed slip's `lastError` is the credits-depleted message and it has not been reported yet this batch.
    static func shouldReportDepleted(lastError: String?, alreadyReported: Bool) -> Bool {
        !alreadyReported && lastError == SlipExtractionService.creditsDepletedMessage
    }

    override init() {
        super.init()
    }

    // MARK: - Image Processing

    func processImage(_ image: UIImage, asset: PHAsset? = nil) {
        // Deduplication Check
        if let asset = asset, ImageHashManager.shared.isProcessed(asset: asset) {
            errorMessage = "Image already processed."
            return
        }

        if asset == nil, ImageHashManager.shared.isProcessed(image: image) {
            errorMessage = "Image already processed."
            return
        }

        selectedImage = image
        isProcessing = true
        errorMessage = nil
        slipExtractor.processSlip(image: image, geminiEnabled: geminiEnabled) { [weak self] slipData in
            DispatchQueue.main.async {
                self?.isProcessing = false

                if var slipData = slipData {
                    if let asset = asset {
                        slipData.imagePath = asset.localIdentifier
                    }

                    self?.slipScanned.send(slipData)

                    if let asset = asset {
                        ImageHashManager.shared.markAsProcessed(asset: asset)
                    }
                    ImageHashManager.shared.markAsProcessed(image: image)

                    if self?.enableSlipValidation == true {
                        self?.validateSlipData(slipData)
                    }
                } else {
                    self?.errorMessage = self?.slipExtractor.lastError ?? "Failed to process slip"
                }
            }
        }
    }

    // MARK: - Batch Processing

    func processBatch(assets: [PHAsset], completion: @escaping (Int) -> Void) {
        guard !batchRunning else { return }
        batchRunning = true

        // Request background execution time
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "BatchSlipProcessing") {
            // End the task if time expires
            UIApplication.shared.endBackgroundTask(self.backgroundTaskID)
            self.backgroundTaskID = .invalid
        }

        Task {
            var currentQuota = 0
            do {
                currentQuota = try await slipExtractor.checkSlipOKQuota()
            } catch {
            }

            let startingQuota = currentQuota

            await MainActor.run {
                self.executeBatchProcessing(assets: assets, currentQuota: startingQuota, retryCount: 0, totalProcessed: 0) { count in
                    self.batchRunning = false
                    completion(count)

                    // End background task when finished
                    if self.backgroundTaskID != .invalid {
                        UIApplication.shared.endBackgroundTask(self.backgroundTaskID)
                        self.backgroundTaskID = .invalid
                    }
                }
            }
        }
    }

    private func executeBatchProcessing(assets: [PHAsset], currentQuota: Int, retryCount: Int, totalProcessed: Int, completion: @escaping (Int) -> Void) {
        let unprocessedAssets = assets.filter { !ImageHashManager.shared.isProcessed(asset: $0) }

        guard !unprocessedAssets.isEmpty else {
            DispatchQueue.main.async {
                self.isProcessing = false
                completion(totalProcessed)
            }
            return
        }

        // Only show processing indicator on first attempt or if we are actively working
        DispatchQueue.main.async {
            if retryCount == 0 { self.reportedDepleted = false }
            self.isProcessing = true
        }

        let group = DispatchGroup()
        // Limit concurrent requests to 1 to stay within Free Tier limits (approx 15 RPM)
        let semaphore = DispatchSemaphore(value: 2)
        var currentBatchProcessed = 0
        var shouldStopProcessing = false

        // Track remaining quota across the batch
        // Since we are dispatching tasks, we need to be careful with concurrency.
        // However, the loop below runs sequentially in the global queue block.
        var remainingQuota = currentQuota

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            for asset in unprocessedAssets {
                // Check if we should stop early (due to serious error, e.g. manual stop)
                // Note: Quota exhaustion shouldn't stop processing, just switch strategy.
                if shouldStopProcessing { break }

                group.enter()
                semaphore.wait()

                // Determine strategy for this specific asset
                let useGeminiOnly = remainingQuota <= 0 && geminiEnabled
                if remainingQuota > 0 {
                    remainingQuota -= 1
                }

                // Add delay to pace requests (15 RPM = 1 request every 4s) ONLY if using Gemini
                if useGeminiOnly {
                    Thread.sleep(forTimeInterval: 4.0)
                }

                // Fetch image
                let manager = PHCachingImageManager.default()
                let options = PHImageRequestOptions()
                options.deliveryMode = .highQualityFormat
                options.isSynchronous = false
                options.isNetworkAccessAllowed = true

                manager.requestImage(for: asset, targetSize: CGSize(width: 1024, height: 1024), contentMode: .aspectFit, options: options) { [weak self] image, _ in
                    guard let self = self, let image = image else {
                        semaphore.signal()
                        group.leave()
                        return
                    }

                    self.slipExtractor.processSlip(image: image, useGeminiOnly: useGeminiOnly, geminiEnabled: geminiEnabled) { [weak self] slipData in
                        DispatchQueue.main.async {
                            guard let self = self else {
                                semaphore.signal()
                                group.leave()
                                return
                            }

                            if var slipData = slipData {
                                slipData.imagePath = asset.localIdentifier

                                // HomeView saves each slip it receives
                                self.slipScanned.send(slipData)

                                ImageHashManager.shared.markAsProcessed(asset: asset)
                                ImageHashManager.shared.markAsProcessed(image: image)
                                currentBatchProcessed += 1
                            } else {

                                // Check if the failure was due to Quota Limit
                                // If we thought we had quota but hit a limit, switch subsequent requests to Gemini?
                                // Our local `remainingQuota` logic handles proactive switching.
                                // If `showQuotaError` is true, it means we likely hit it unexpectedly.
                                if Self.shouldReportDepleted(lastError: self.slipExtractor.lastError, alreadyReported: self.reportedDepleted) {
                                    self.reportedDepleted = true
                                    self.errorMessage = SlipExtractionService.creditsDepletedMessage
                                }
                                if self.slipExtractor.showQuotaError {
                                    // In this specific flow, we don't strictly stop, we just failed this one.
                                    // Retries will handle it, and if we pass 0 quota to retries, they will use Gemini.
                                }
                            }

                            semaphore.signal()
                            group.leave()
                        }
                    }
                }
            }

            group.notify(queue: .main) {
                let newTotal = totalProcessed + currentBatchProcessed
                let remainingUnprocessed = assets.filter { !ImageHashManager.shared.isProcessed(asset: $0) }

                if !remainingUnprocessed.isEmpty, retryCount < 3 {

                    // On retry, we assume quota is exhausted or we just pass whatever was calculated.
                    // If we used up quota in the first pass, `remainingQuota` is likely 0 or low.
                    // This ensures retries use Gemini if quota was drained.

                    DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                        self.executeBatchProcessing(assets: assets, currentQuota: remainingQuota, retryCount: retryCount + 1, totalProcessed: newTotal, completion: completion)
                    }
                } else {
                    self.isProcessing = false
                    if !remainingUnprocessed.isEmpty {
                    }
                    completion(newTotal)
                }
            }
        }
    }

    private func validateSlipData(_ slipData: SlipData) {
        var errors: [String] = []

        if slipData.bank == "Unknown" {
            errors.append(NSLocalizedString("error.bank_not_detected", comment: "Bank not detected"))
        }

        if slipData.parsedAmount == nil {
            errors.append(NSLocalizedString("error.amount_not_detected", comment: "Amount not detected"))
        }

        if slipData.parsedDate == nil {
            errors.append(NSLocalizedString("error.date_not_detected", comment: "Date not detected"))
        }

        if slipData.sender == "-" {
            errors.append(NSLocalizedString("error.sender_not_detected", comment: "Sender not detected"))
        }

        if slipData.receiver == "-" {
            errors.append(NSLocalizedString("error.receiver_not_detected", comment: "Receiver not detected"))
        }

        if !errors.isEmpty {
            errorMessage = errors.joined(separator: "\n")
        }
    }

    // MARK: - Category Suggestion

    func suggestCategory(for slipData: SlipData) -> ExpenseCategory {
        return slipExtractor.suggestCategory(for: slipData)
    }

    // MARK: - Reset

    func resetProcessing() {
        isProcessing = false
        errorMessage = nil
        selectedImage = nil
    }
}
