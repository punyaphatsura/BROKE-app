import Testing
@testable import BROKE

struct MascotMotionTests {

    @Test func celebrateParams() {
        #expect(MascotMotion.params(.celebrate, reduceMotion: false)
                == MascotMotion(bobX: 0, bobY: -9, bobPeriod: 0.6, flapDegrees: 28, flapPeriod: 0.35))
    }

    @Test func worriedShakesSideways() {
        let p = MascotMotion.params(.worried, reduceMotion: false)
        #expect(p.bobX == -1.6)
        #expect(p.bobY == 0)
    }

    @Test func reduceMotionIsStill() {
        for m in MascotMood.allCases {
            let p = MascotMotion.params(m, reduceMotion: true)
            #expect(p.bobY == 0 && p.bobX == 0 && p.flapDegrees == 0)
        }
    }

    @Test func moodChangeMovesTheWholeBody() {
        let happy = MascotReaction.for(.happy, reduceMotion: false)
        let celebrate = MascotReaction.for(.celebrate, reduceMotion: false)
        let worried = MascotReaction.for(.worried, reduceMotion: false)
        let sleepy = MascotReaction.for(.sleepy, reduceMotion: false)
        #expect(happy.hop < 0)
        #expect(celebrate.hop < happy.hop)
        #expect(celebrate.spin > 0)
        #expect(worried.hop == 0 && worried.shake > 0)
        #expect(sleepy.hop > 0 && sleepy.stretch < 0)
    }

    @Test func reduceMotionSkipsTheReaction() {
        for m in MascotMood.allCases {
            #expect(MascotReaction.for(m, reduceMotion: true) == .none)
        }
    }
}
