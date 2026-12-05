// BROKE/Design/Voice.swift
// Empty-state copy in each theme's voice. Normal stays plain; the mascots talk like themselves.

struct VoiceLine: Equatable {
    let title: String
    let body: String
}

enum Voice {
    static func emptyMonth(_ c: ThemeCharacter, month: String, isCurrent: Bool) -> VoiceLine {
        let yet = isCurrent ? " yet" : ""
        switch c {
        case .normal:
            return VoiceLine(title: "No transactions in \(month)\(yet)",
                             body: isCurrent ? "Add one with +, or pull down to look for new slips." : "Nothing was recorded this month.")
        case .penguin:
            return VoiceLine(title: isCurrent ? "All quiet on the ice in \(month)" : "Nothing on the ice in \(month)",
                             body: isCurrent ? "Add one with +, or pull down and I'll fish for new slips." : "This month stayed frozen. Nothing was recorded.")
        case .dragon:
            return VoiceLine(title: isCurrent ? "The hoard is untouched in \(month)" : "No gold moved in \(month)",
                             body: isCurrent ? "Add one with +, or pull down and I'll sniff out new slips." : "Nothing was recorded this month.")
        }
    }

    static func emptySpending(_ c: ThemeCharacter, month: String, isCurrent: Bool) -> VoiceLine {
        let yet = isCurrent ? " yet" : ""
        let body = "Categories show up here as you add expenses."
        switch c {
        case .normal: return VoiceLine(title: "No spending in \(month)\(yet)", body: body)
        case .penguin: return VoiceLine(title: "Not a fish spent in \(month)\(yet)", body: body)
        case .dragon: return VoiceLine(title: "Not a coin spent in \(month)\(yet)", body: body)
        }
    }

    static func emptyFilter(_ c: ThemeCharacter, filter: TransactionType?) -> VoiceLine {
        let body = "Try another filter."
        switch c {
        case .normal:
            let title = filter == .income ? "No income here" : filter == .expense ? "No expenses here" : "Nothing here yet"
            return VoiceLine(title: title, body: body)
        case .penguin:
            return VoiceLine(title: "Only snow here", body: body)
        case .dragon:
            return VoiceLine(title: "No gold in this pile", body: body)
        }
    }
}
