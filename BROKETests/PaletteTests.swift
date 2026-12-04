import Testing
import Foundation
@testable import BROKE

struct PaletteTests {

    @Test func normalIsDarkPalette() {
        #expect(Palette.resolve(.normal, dark: false) == Palette.resolve(.normal, dark: true))
        #expect(Palette.resolve(.normal, dark: false).bg == "07080A")
    }

    @Test func penguinLight() {
        let p = Palette.resolve(.penguin, dark: false)
        #expect(p.accent == "1F5BFF")
        #expect(p.bg == "EEF1F5")
    }

    @Test func dragonDarkUsesNormalSurfaces() {
        let d = Palette.resolve(.dragon, dark: true)
        #expect(d.bg == "07080A")
        #expect(d.accent == "FFB800")
        #expect(d.accentText == "FFC940")
    }

    @Test func normalIgnoresLightAppearance() {
        let defaults = UserDefaults.standard
        let savedCharacter = defaults.object(forKey: "themeCharacter")
        let savedAppearance = defaults.object(forKey: "appearanceMode")
        defer {
            defaults.set(savedCharacter, forKey: "themeCharacter")
            defaults.set(savedAppearance, forKey: "appearanceMode")
        }
        let m = ThemeManager()
        m.character = .normal
        m.appearance = .light
        #expect(m.preferredColorScheme == .dark)
        m.character = .penguin
        #expect(m.preferredColorScheme == .light)
    }

    @Test func expenseCategoryHexesAreUniqueAndExact() {
        #expect(Set(ExpenseCategory.allCases.map(\.hex)).count == 18)
        #expect(ExpenseCategory.food.hex == "FF7A1A")
        #expect(ExpenseCategory.accommodation.hex == "0FA37F")
        #expect(ExpenseCategory.bills.hex == "F5B700")
    }

    @Test func incomeCategoryHexes() {
        #expect(IncomeCategory.salary.hex == "10B26C")
        #expect(IncomeCategory.investment.hex == "0EA5E9")
    }
}
