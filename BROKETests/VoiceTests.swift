import Testing
@testable import BROKE

struct VoiceTests {

    @Test func normalEmptyMonthIsPlain() {
        let now = Voice.emptyMonth(.normal, month: "December 2569", isCurrent: true)
        #expect(now.title == "No transactions in December 2569 yet")
        #expect(now.body == "Add one with +, or pull down to look for new slips.")
        let past = Voice.emptyMonth(.normal, month: "October 2569", isCurrent: false)
        #expect(past.title == "No transactions in October 2569")
        #expect(past.body == "Nothing was recorded this month.")
    }

    @Test func mascotsSpeakInTheirOwnVoice() {
        for isCurrent in [true, false] {
            let n = Voice.emptyMonth(.normal, month: "May", isCurrent: isCurrent)
            let p = Voice.emptyMonth(.penguin, month: "May", isCurrent: isCurrent)
            let d = Voice.emptyMonth(.dragon, month: "May", isCurrent: isCurrent)
            #expect(Set([n.title, p.title, d.title]).count == 3)
            #expect(p.title.contains("May") && d.title.contains("May"))
        }
        #expect(Voice.emptySpending(.penguin, month: "May", isCurrent: true).title
                != Voice.emptySpending(.dragon, month: "May", isCurrent: true).title)
        #expect(Voice.emptyFilter(.dragon, filter: .income).title
                != Voice.emptyFilter(.normal, filter: .income).title)
    }

    @Test func pastMonthsNeverSayYet() {
        for c in ThemeCharacter.allCases {
            #expect(!Voice.emptyMonth(c, month: "May", isCurrent: false).title.hasSuffix("yet"))
            #expect(!Voice.emptySpending(c, month: "May", isCurrent: false).title.hasSuffix("yet"))
        }
    }
}
