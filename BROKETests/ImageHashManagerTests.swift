import Foundation
import Testing
@testable import BROKE

struct ImageHashManagerTests {
    /// Home counts unprocessed slips on every appear. Looking up one photo must not reload the whole
    /// processed list from storage, or the count grows quadratically and Home freezes (135 ms on a real phone).
    @Test func lookingUpManyPhotosStaysFast() {
        let key = "processed_asset_ids"
        let saved = UserDefaults.standard.array(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }

        let manager = ImageHashManager.shared
        let ids = (0..<2000).map { "test-\($0)/L0/001" }
        ids.forEach(manager.markAsProcessed(assetId:))
        _ = manager.isProcessed(assetId: "wait-for-saves") // queued behind the marks, so the timer starts after them

        let start = Date()
        let unprocessed = ids.filter { !manager.isProcessed(assetId: $0) }.count
        let elapsed = Date().timeIntervalSince(start)

        #expect(unprocessed == 0)
        #expect(elapsed < 0.05, "2000 lookups took \(Int(elapsed * 1000)) ms")
    }
}
