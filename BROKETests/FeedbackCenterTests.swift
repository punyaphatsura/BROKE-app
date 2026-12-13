import Testing
import Foundation
@testable import BROKE

@MainActor
struct FeedbackCenterTests {

    private func date(hour: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date())!
    }

    private func expense(_ amount: Double) -> Transaction {
        Transaction(amount: amount, description: "x", date: Date(), type: .expense, source: .manual)
    }

    @Test func savedPenguin() {
        let f = FeedbackCenter()
        f.react(.saved(amount: 1140, note: "MK Suki"), character: .penguin)
        #expect(f.mood == .happy)
        #expect(f.line == "Saved, nice and cool. ฿1,140 for MK Suki.")
        #expect(f.toast == "Saved, nice and cool")
        #expect(f.haptic?.kind == .success)
    }

    @Test func savedDragonGuards() {
        let f = FeedbackCenter()
        f.react(.saved(amount: 1140, note: "MK Suki"), character: .dragon)
        #expect(f.line == "Saved. Guarding ฿1,140 for MK Suki.")
        #expect(f.toast == "Added to the hoard")
    }

    @Test func savedNormalStaysPlain() {
        let f = FeedbackCenter()
        f.react(.saved(amount: 1140, note: "MK Suki"), character: .normal)
        #expect(f.line == "Saved.")
        #expect(f.toast == "Transaction saved")
    }

    @Test func mascotThemesCelebrateSavesAndWins() {
        let f = FeedbackCenter()
        f.react(.saved(amount: 50, note: ""), character: .penguin)
        #expect(f.celebration == 1)
        f.react(.paidBack(855), character: .dragon)
        #expect(f.celebration == 2)
        f.react(.underAverage(percent: 12), character: .penguin)
        #expect(f.celebration == 3)
        f.react(.tap(todayNet: 0), character: .penguin)
        f.react(.deleted, character: .dragon)
        f.react(.saved(amount: 50, note: ""), character: .normal)
        #expect(f.celebration == 3)
    }

    @Test func penguinAndDragonSoundDifferent() {
        let p = FeedbackCenter(), d = FeedbackCenter()
        for event in [MascotEvent.open(date(hour: 23)), .scanning(done: 0, total: 2), .deleted, .quota, .tap(todayNet: 0), .underAverage(percent: 10)] {
            p.react(event, character: .penguin)
            d.react(event, character: .dragon)
            #expect(p.line != d.line)
        }
    }

    @Test func normalUsesShortLine() {
        let f = FeedbackCenter()
        f.react(.deleted, character: .normal)
        #expect(f.line == "Deleted.")
        #expect(f.haptic?.kind == .warning)
    }

    @Test func nightOpenIsSleepy() {
        let f = FeedbackCenter()
        f.react(.open(date(hour: 23)), character: .dragon)
        #expect(f.mood == .sleepy)
        #expect(f.line == "Still up? I will keep watch.")
    }

    @Test func dayOpenIsHappyWithoutToast() {
        let f = FeedbackCenter(userName: { "Ploy" })
        f.react(.open(date(hour: 10)), character: .penguin)
        #expect(f.mood == .happy)
        #expect(f.line == "Hi, Ploy. All caught up.")
        #expect(f.toast == nil)
    }

    @Test func tapShowsSignedTodayNet() {
        let f = FeedbackCenter()
        f.react(.tap(todayNet: -1717), character: .penguin)
        #expect(f.mood == .celebrate)
        #expect(f.line == "Hi! Today so far: −฿1,717.")
        #expect(f.haptic?.kind == .light)
    }

    @Test func hapticTickIncreases() {
        let f = FeedbackCenter()
        f.react(.deleted, character: .penguin)
        let first = f.haptic?.tick ?? -1
        f.react(.deleted, character: .penguin)
        #expect((f.haptic?.tick ?? -1) > first)
    }

    @Test func bigSpendNeedsFiveExpensesAndStrictMax() {
        let big = expense(8500)
        let four = [expense(100), expense(200), expense(300), expense(400)]
        #expect(FeedbackCenter.savedEvent(for: big, monthExpenses: four + [big]) == .bigSpend(8500))
        #expect(FeedbackCenter.savedEvent(for: big, monthExpenses: Array(four.prefix(3)) + [big]) == .saved(amount: 8500, note: "x"))
        let tie = expense(8500)
        #expect(FeedbackCenter.savedEvent(for: big, monthExpenses: four + [big, tie]) == .saved(amount: 8500, note: "x"))
    }

    @Test func bigSpendComparesOwnShareOnly() {
        // ฿1000 bill with ฿900 lent: my share is ฿100, so a ฿400 expense is still the biggest
        let split = Transaction(amount: 1000, description: "x", date: Date(), type: .expense, source: .manual,
                                subTransactions: [SubTransaction(amount: 900, categoryId: .food, reimbursement: .loan)])
        let four = [expense(100), expense(200), expense(300), expense(400)]
        #expect(FeedbackCenter.savedEvent(for: split, monthExpenses: four + [split]) == .saved(amount: 1000, note: "x"))

        let bigSplit = Transaction(amount: 9000, description: "x", date: Date(), type: .expense, source: .manual,
                                   subTransactions: [SubTransaction(amount: 500, categoryId: .food, reimbursement: .claim)])
        #expect(FeedbackCenter.savedEvent(for: bigSplit, monthExpenses: four + [bigSplit]) == .bigSpend(8500))

        let allLent = Transaction(amount: 9000, description: "x", date: Date(), type: .expense, source: .manual,
                                  subTransactions: [SubTransaction(amount: 9000, categoryId: .food, reimbursement: .loan)])
        #expect(FeedbackCenter.savedEvent(for: allLent, monthExpenses: four + [allLent]) == .saved(amount: 9000, note: "x"))
    }

    @Test func toastAutoHides() async {
        let f = FeedbackCenter(toastDuration: .milliseconds(50))
        f.react(.deleted, character: .penguin)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(f.toast == nil)
    }

    @Test func newToastReplacesOldAndRestartsTimer() async {
        let f = FeedbackCenter(toastDuration: .milliseconds(120))
        f.react(.deleted, character: .penguin)
        try? await Task.sleep(for: .milliseconds(80))
        f.react(.paidBack(855), character: .penguin)
        #expect(f.toast == "Marked as paid back")
        try? await Task.sleep(for: .milliseconds(80))
        #expect(f.toast == "Marked as paid back")
    }
}
