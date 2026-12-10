import Foundation
import CryptoKit
import UIKit
import Photos

class ImageHashManager {
    static let shared = ImageHashManager()
    private let processedHashesKey = "processed_slip_hashes"
    private let processedAssetIdsKey = "processed_asset_ids"
    
    // Queue for thread-safe access
    private let queue = DispatchQueue(label: "com.meowjod.imagehashmanager", attributes: .concurrent)
    
    /// In-memory copy of the stored asset IDs. Home checks every slip photo on each appear, and reloading
    /// the stored list per photo made that quadratic (a visible freeze with hundreds of slips).
    private var processedAssetIds: Set<String>

    private init() {
        processedAssetIds = Set(UserDefaults.standard.array(forKey: processedAssetIdsKey) as? [String] ?? [])
    }
    
    // MARK: - Image Hashing (Legacy / Non-Asset)
    func computeHash(for image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    func isProcessed(image: UIImage) -> Bool {
        guard let hash = computeHash(for: image) else { return false }
        return queue.sync {
            let processedHashes = getProcessedHashes()
            return processedHashes.contains(hash)
        }
    }
    
    func markAsProcessed(image: UIImage) {
        guard let hash = computeHash(for: image) else { return }
        queue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            var processedHashes = self.getProcessedHashes()
            processedHashes.insert(hash)
            self.saveProcessedHashes(processedHashes)
        }
    }
    
    // MARK: - PHAsset ID Tracking
    func isProcessed(asset: PHAsset) -> Bool { isProcessed(assetId: asset.localIdentifier) }

    func isProcessed(assetId: String) -> Bool {
        return queue.sync { processedAssetIds.contains(assetId) }
    }
    
    func markAsProcessed(asset: PHAsset) { markAsProcessed(assetId: asset.localIdentifier) }

    func markAsProcessed(assetId: String) {
        queue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            self.processedAssetIds.insert(assetId)
            self.saveProcessedAssetIds(self.processedAssetIds)
        }
    }
    
    // MARK: - Storage Helpers
    // These helpers are now called from within the queue blocks, so they don't need their own locking if private
    private func getProcessedHashes() -> Set<String> {
        guard let array = UserDefaults.standard.array(forKey: processedHashesKey) as? [String] else {
            return []
        }
        return Set(array)
    }
    
    private func saveProcessedHashes(_ hashes: Set<String>) {
        UserDefaults.standard.set(Array(hashes), forKey: processedHashesKey)
    }
    
    private func saveProcessedAssetIds(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: processedAssetIdsKey)
    }
    
    // For debugging/dev: clear history
    func clearHistory() {
        queue.async(flags: .barrier) { [weak self] in
            UserDefaults.standard.removeObject(forKey: self?.processedHashesKey ?? "")
            UserDefaults.standard.removeObject(forKey: self?.processedAssetIdsKey ?? "")
            self?.processedAssetIds = []
        }
    }
}
