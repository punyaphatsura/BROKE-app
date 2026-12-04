//
//  AppTheme.swift
//  BROKE
//

import SwiftUI

enum ThemeCharacter: String, CaseIterable {
    case normal, penguin, dragon
}

enum AppearanceMode: String, CaseIterable {
    case light, dark, system
}

class ThemeManager: ObservableObject {
    @Published var character: ThemeCharacter {
        didSet { UserDefaults.standard.set(character.rawValue, forKey: "themeCharacter") }
    }
    @Published var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearanceMode") }
    }

    init() {
        character = UserDefaults.standard.string(forKey: "themeCharacter")
            .flatMap(ThemeCharacter.init(rawValue:)) ?? .normal
        appearance = UserDefaults.standard.string(forKey: "appearanceMode")
            .flatMap(AppearanceMode.init(rawValue:)) ?? .light
    }

    /// Normal is always dark, whatever the appearance setting says.
    var preferredColorScheme: ColorScheme? {
        if character == .normal { return .dark }
        switch appearance {
        case .light:  return .light
        case .dark:   return .dark
        case .system: return nil
        }
    }

    var hasMascot: Bool { character != .normal }

    // MARK: - C tokens

    var bg: Color         { resolve(\.bg) }
    var shell: Color      { resolve(\.shell) }
    var ring: Color       { resolve(\.ring) }
    var core: Color       { resolve(\.core) }
    var core2: Color      { resolve(\.core2) }
    var highlight: Color  { resolve(\.highlight) }
    var ink: Color        { resolve(\.ink) }
    var muted: Color      { resolve(\.muted) }
    var accent: Color     { resolve(\.accent) }
    var onAccent: Color   { resolve(\.onAccent) }
    var accentText: Color { resolve(\.accentText) }
    var income: Color     { resolve(\.income) }
    var line: Color       { resolve(\.line) }
    var glass: Color      { resolve(\.glass) }
    var pillBg: Color     { resolve(\.pillBg) }
    var bar: Color        { resolve(\.bar) }
    var okBg: Color       { resolve(\.okBg) }
    var okFg: Color       { resolve(\.okFg) }
    var warnBg: Color     { resolve(\.warnBg) }
    var warnFg: Color     { resolve(\.warnFg) }
    var danger: Color     { resolve(\.danger) }
    var chartOther: Color { resolve(\.chartOther) }

    // MARK: - Legacy tokens (removed in the cleanup task)

    @available(*, deprecated, renamed: "bg")
    var background: Color     { bg }
    @available(*, deprecated, renamed: "core")
    var cardBackground: Color { core }
    @available(*, deprecated, renamed: "accent")
    var primary: Color        { accent }
    @available(*, deprecated, renamed: "ink")
    var textPrimary: Color    { ink }
    @available(*, deprecated, renamed: "muted")
    var textSecondary: Color  { muted }
    @available(*, deprecated, renamed: "ink")
    var expense: Color        { ink }
    @available(*, deprecated, renamed: "line")
    var separator: Color      { line }

    // MARK: - Private

    private func resolve(_ key: KeyPath<Palette, String>) -> Color {
        let character = self.character
        if preferredColorScheme == nil {
            return Color(uiColor: UIColor { traits in
                UIColor(Color(hex: Palette.resolve(character, dark: traits.userInterfaceStyle == .dark)[keyPath: key]))
            })
        }
        return Color(hex: Palette.resolve(character, dark: preferredColorScheme == .dark)[keyPath: key])
    }
}
