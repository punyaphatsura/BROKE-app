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
