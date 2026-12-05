import Testing
import SwiftUI
import UIKit
@testable import BROKE

struct DesignKitTests {

    @Test func reduceMotionFallsBackToFade() {
        #expect(Motion.resolve(Motion.spring, reduceMotion: true) == Motion.fade)
        #expect(Motion.resolve(Motion.spring, reduceMotion: false) == Motion.spring)
    }

    @Test func jakartaRegisters() {
        FontRegistrar.registerAll()
        #expect(UIFont.familyNames.contains("Plus Jakarta Sans"))
    }
}

@MainActor
struct AfterDismissTests {

    /// Review fix: a saved row must be inserted after the sheet has started zooming back, not in the same update.
    @Test func runsAfterTheDismissUpdateNotImmediately() async {
        var ran = false
        afterSheetDismiss(delay: .milliseconds(60)) { ran = true }
        await Task.yield()
        #expect(!ran)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(ran)
    }
}
