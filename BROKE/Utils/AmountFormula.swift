//
//  AmountFormula.swift
//  BROKE
//
//  The amount field's calculator: what each key does to the typed text, and what the text adds up to.
//

import Foundation

enum AmountFormula {
    static let operators: Set<Character> = ["+", "−", "×", "÷"]

    enum Key: Hashable {
        case digit(Character), dot, op(Character), percent, delete, clear, equals
    }

    /// True once the text is more than a plain number, so it's worth showing its result.
    static func isFormula(_ text: String) -> Bool {
        text.contains { operators.contains($0) || $0 == "%" }
    }

    /// The amount the text works out to, rounded to satang; nil when it isn't a usable amount
    /// (unparseable, divides by zero, or comes out negative). A trailing operator is ignored.
    static func evaluate(_ text: String) -> Double? {
        var text = Substring(text)
        while let last = text.last, operators.contains(last) { text.removeLast() }
        var total = 0.0
        for (op, term) in chunks(text, by: ["+", "−"]) {
            // "200−10%" takes 10% of what's been added up so far, as a phone calculator does.
            if op != nil, term.last == "%", let percent = Double(term.dropLast()) {
                total += (op == "−" ? -1 : 1) * total * percent / 100
                continue
            }
            guard let value = product(term) else { return nil }
            total += op == "−" ? -value : value
        }
        let rounded = (total * 100).rounded() / 100
        return rounded.isFinite && rounded >= 0 ? rounded : nil
    }

    /// Plain digits with at most two decimals and no grouping, so it reads back through `Double(_:)`.
    static func format(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func applying(_ key: Key, to text: String) -> String {
        let last = text.last
        // The number being typed: everything after the last operator.
        let number = text.split(omittingEmptySubsequences: false, whereSeparator: operators.contains).last ?? ""
        switch key {
        case .digit(let digit):
            if last == "%" { return text }
            return (number == "0" ? String(text.dropLast()) : text) + String(digit)
        case .dot:
            if last == "%" || number.contains(".") { return text }
            return text + (number.isEmpty ? "0." : ".")
        case .op(let op):
            guard let last else { return text }
            return (operators.contains(last) ? String(text.dropLast()) : text) + String(op)
        case .percent:
            guard let last, last.isNumber || last == "." else { return text }
            return text + "%"
        case .delete:
            return String(text.dropLast())
        case .clear:
            return ""
        case .equals:
            return evaluate(text).map(format) ?? text
        }
    }

    // MARK: - Parsing

    /// Multiplies out one "a×b÷c" term; a "%" factor counts as a fraction.
    private static func product(_ term: Substring) -> Double? {
        var result = 1.0
        for (op, factor) in chunks(term, by: ["×", "÷"]) {
            let isPercent = factor.last == "%"
            guard var value = Double(isPercent ? factor.dropLast() : factor) else { return nil }
            if isPercent { value /= 100 }
            if op == "÷" {
                guard value != 0 else { return nil }
                result /= value
            } else {
                result *= value
            }
        }
        return result
    }

    /// "a+b−c" → [(nil, "a"), ("+", "b"), ("−", "c")]
    private static func chunks(_ text: Substring, by ops: Set<Character>) -> [(op: Character?, part: Substring)] {
        var result: [(op: Character?, part: Substring)] = []
        var op: Character? = nil
        var start = text.startIndex
        for index in text.indices where ops.contains(text[index]) {
            result.append((op, text[start..<index]))
            op = text[index]
            start = text.index(after: index)
        }
        result.append((op, text[start...]))
        return result
    }
}
