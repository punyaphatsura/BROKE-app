// BROKE/Design/FeedbackCenter.swift
// Turns user actions into the mascot's mood and line, a toast, and a haptic (design canvas board F).
import SwiftUI

enum MascotEvent: Equatable {
    case open(Date)
    case slipsFound(Int)
    case scanning(done: Int, total: Int)
    case saved(amount: Double, note: String)
    case bigSpend(Double)
    case paidBack(Double)
    case underAverage(percent: Int)
    case deleted
    case quota
    case tap(todayNet: Double)
}

enum HapticKind: Equatable { case success, warning, light }

/// Equatable so it can drive `.sensoryFeedback(trigger:)`.
struct Haptic: Equatable {
    let kind: HapticKind
    let tick: Int
}

@MainActor
final class FeedbackCenter: ObservableObject {
    @Published private(set) var mood: MascotMood = .happy
    @Published private(set) var line: String = ""
    @Published private(set) var toast: String?
    @Published private(set) var haptic: Haptic?
    /// Bumps when a mascot theme should play its celebration burst (save, paid back, under average).
    @Published private(set) var celebration = 0

    private let toastDuration: Duration
    private let userName: () -> String
    private var toastTask: Task<Void, Never>?
    private var tick = 0

    init(toastDuration: Duration = .seconds(2),
         userName: @escaping () -> String = { UserDefaults.standard.string(forKey: "userName") ?? "" }) {
        self.toastDuration = toastDuration
        self.userName = userName
    }

    func react(_ event: MascotEvent, character: ThemeCharacter) {
        let r = Self.reaction(for: event, character: character, name: userName())
        withMotion(Motion.spring) {
            mood = r.mood
            line = r.line
            if let text = r.toast { toast = text }
        }
        if r.celebrates, character != .normal { celebration += 1 }
        if let kind = r.haptic {
            tick += 1
            haptic = Haptic(kind: kind, tick: tick)
        }
        if r.toast != nil { scheduleToastHide() }
    }

    /// `.bigSpend` when `t` has an own share, the month has at least 5 expenses with an own share,
    /// and `t`'s own share is the strict maximum. Claimed / lent sub-items don't count.
    static func savedEvent(for t: Transaction, monthExpenses: [Transaction]) -> MascotEvent {
        let mine = t.ownExpenseAmount
        let own = monthExpenses.filter { $0.ownExpenseAmount > 0 }
        let others = own.filter { $0.id != t.id }
        if mine > 0, own.count >= 5, others.allSatisfy({ $0.ownExpenseAmount < mine }) {
            return .bigSpend(mine)
        }
        return .saved(amount: t.amount, note: t.description)
    }

    // MARK: - Private

    private func scheduleToastHide() {
        toastTask?.cancel()
        let duration = toastDuration
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            withMotion(Motion.spring) { self?.toast = nil }
        }
    }

    private struct Reaction {
        let mood: MascotMood
        let line: String
        let toast: String?
        let haptic: HapticKind?
        var celebrates = false
    }

    private static func baht(_ amount: Double) -> String { "฿" + abs(amount).formattedCurrency }

    private static func reaction(for event: MascotEvent, character: ThemeCharacter, name: String) -> Reaction {
        let dragon = character == .dragon
        let normal = character == .normal
        func pick(_ penguin: String, _ dragonLine: String, _ normalLine: String) -> String {
            normal ? normalLine : (dragon ? dragonLine : penguin)
        }
        let hi = name.isEmpty ? "Hi" : "Hi, \(name)"

        switch event {
        case .open(let date):
            let hour = Calendar.current.component(.hour, from: date)
            if hour >= 22 || hour < 5 {
                return Reaction(mood: .sleepy, line: pick("Still up? I'll keep the igloo warm.", "Still up? I will keep watch.", "All caught up."), toast: nil, haptic: nil)
            }
            return Reaction(mood: .happy, line: pick("\(hi). All caught up.", "\(hi). Your baht is safe with me.", "All caught up."), toast: nil, haptic: nil)
        case .slipsFound(let n):
            let slips = n == 1 ? "1 new slip" : "\(n) new slips"
            return Reaction(mood: .alert,
                            line: pick("I caught \(slips). Want to check them?", "Found \(slips). Want to check them?", "\(slips.prefix(1).uppercased() + slips.dropFirst()) to review."),
                            toast: n == 1 ? "1 slip ready to review" : "\(n) slips ready to review", haptic: nil)
        case .scanning:
            return Reaction(mood: .alert, line: pick("Fishing for new slips...", "Sniffing out new slips...", "Looking for new slips."), toast: nil, haptic: nil)
        case .saved(let amount, let note):
            let target = note.isEmpty ? "" : " for \(note)"
            return Reaction(mood: .happy,
                            line: pick("Saved, nice and cool. \(baht(amount))\(target).", "Saved. Guarding \(baht(amount))\(target).", "Saved."),
                            toast: pick("Saved, nice and cool", "Added to the hoard", "Transaction saved"), haptic: .success, celebrates: true)
        case .bigSpend(let amount):
            let text = "\(baht(amount)) is your biggest spend this month."
            return Reaction(mood: .worried, line: text, toast: "Transaction saved", haptic: .success)
        case .paidBack(let amount):
            return Reaction(mood: .celebrate,
                            line: pick("\(baht(amount)) is back in your pocket.", "\(baht(amount)) is back in the hoard.", "\(baht(amount)) paid back."),
                            toast: "Marked as paid back", haptic: .success, celebrates: true)
        case .underAverage(let percent):
            return Reaction(mood: .celebrate,
                            line: pick("\(percent)% under your average. Cool month.", "\(percent)% under your average. The hoard grows.", "\(percent)% under your average."),
                            toast: nil, haptic: .success, celebrates: true)
        case .deleted:
            return Reaction(mood: .worried,
                            line: pick("Melted away. Add it again any time from +.", "Burned to ash. Add it again any time from +.", "Deleted."),
                            toast: "Transaction deleted", haptic: .warning)
        case .quota:
            return Reaction(mood: .sleepy,
                            line: pick("Gemini is hibernating until tomorrow. QR slips still work.", "Gemini is napping on its gold until tomorrow. QR slips still work.", "Gemini limit reached. QR slips still work."),
                            toast: "Daily limit reached", haptic: .warning)
        case .tap(let net):
            let signed = (net < 0 ? "−" : "+") + baht(net)
            return Reaction(mood: .celebrate, line: pick("Hi! Today so far: \(signed).", "Rawr! Today so far: \(signed).", "Today so far: \(signed)."), toast: nil, haptic: .light)
        }
    }
}
