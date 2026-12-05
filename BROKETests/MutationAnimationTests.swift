import Testing
import Foundation

struct MutationAnimationTests {

    /// Bulk CSV import must not animate row by row; the list appears through the welcome cross-fade instead.
    @Test func bulkImportStaysUnanimated() throws {
        let path = #filePath.replacingOccurrences(of: "BROKETests/MutationAnimationTests.swift",
                                                  with: "BROKE/Services/CSVImportService.swift")
        let src = try String(contentsOfFile: path, encoding: .utf8)
        #expect(src.contains("addTransactions"))
        #expect(!src.contains("withMotion"))
    }
}
