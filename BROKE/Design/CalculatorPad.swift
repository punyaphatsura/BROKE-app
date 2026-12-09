// BROKE/Design/CalculatorPad.swift
// Calculator keys standing in for the system keyboard on the amount field. Edits go through
// AmountFormula, so the field can hold a formula like "120+85×2" until it's worked out.
import SwiftUI

struct CalculatorPad: View {
    @EnvironmentObject var theme: ThemeManager
    @Binding var text: String

    private typealias Key = AmountFormula.Key
    private enum Style { case digit, op, equals }

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                key(.clear, Text("AC").font(.jakarta(20, .bold)), style: .op, name: "Clear").gridCellColumns(2)
                symbol(.percent, "percent", "Percent")
                symbol(.op("÷"), "divide", "Divide")
            }
            GridRow { digit("7"); digit("8"); digit("9"); symbol(.op("×"), "multiply", "Multiply") }
            GridRow { digit("4"); digit("5"); digit("6"); symbol(.op("−"), "minus", "Minus") }
            GridRow { digit("1"); digit("2"); digit("3"); symbol(.op("+"), "plus", "Plus") }
            GridRow {
                key(.dot, Text(".").font(.jakarta(22, .bold)), style: .digit, name: "Decimal point")
                digit("0")
                symbol(.delete, "delete.left", "Delete", style: .digit)
                symbol(.equals, "equal", "Equals", style: .equals)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(theme.bg.ignoresSafeArea(edges: .bottom))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: text)
    }

    private func digit(_ digit: Character) -> some View {
        key(.digit(digit), Text(String(digit)).font(.jakarta(22, .semibold)), style: .digit, name: String(digit))
    }

    private func symbol(_ key: Key, _ systemName: String, _ name: String, style: Style = .op) -> some View {
        self.key(key, Image(systemName: systemName).font(.system(size: 19, weight: .semibold)), style: style, name: name)
    }

    private func key(_ key: Key, _ label: some View, style: Style, name: String) -> some View {
        Button { text = AmountFormula.applying(key, to: text) } label: {
            label
                .monospacedDigit()
                .foregroundStyle(style == .equals ? theme.onAccent : style == .op ? theme.accentText : theme.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().fill(style == .equals ? theme.accent : style == .op ? theme.accent.opacity(0.14) : theme.core))
                .overlay(Capsule().strokeBorder(theme.ring, lineWidth: style == .digit ? 1 : 0))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(name)
    }
}
