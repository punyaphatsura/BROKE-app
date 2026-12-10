import Testing
import Foundation
@testable import BROKE

@MainActor
struct UIStateTests {

    /// A failed import must not leave a progress message behind (it rendered as a green success pill).
    @Test func failedImportClearsProgressMessage() {
        let vm = SettingsViewModel()
        vm.importCSV(from: URL(fileURLWithPath: "/nonexistent/broke.csv"), into: TransactionStore(), cardStore: CardStore(defaults: UserDefaults(suiteName: "UIStateTests")!))
        #expect(vm.importMessage == nil)
        #expect(vm.errorMessage != nil)
        #expect(vm.isImporting == false)
    }

    /// The 56 pt amount shrinks for long values so it never runs off the card.
    @Test func amountFontShrinksForLongValues() {
        #expect(AddTransactionView.amountFontSize(for: "1140") == 56)
        #expect(AddTransactionView.amountFontSize(for: "1234567") == 44)
        #expect(AddTransactionView.amountFontSize(for: "123456789.50") == 34)
    }
}
