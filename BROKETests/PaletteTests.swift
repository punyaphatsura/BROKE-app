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

    @Test func mascotDarkPalettesAreTintedNotNormal() {
        let normal = Palette.resolve(.normal, dark: true)
        let p = Palette.resolve(.penguin, dark: true)
        let d = Palette.resolve(.dragon, dark: true)
        #expect(p.bg == "050A12")
        #expect(p.core == "0E1622")
        #expect(p.accent == "5CE1FF")
        #expect(d.bg == "0C0805")
        #expect(d.core == "18110B")
        #expect(d.accent == "FFB800")
        #expect(d.accentText == "FFC940")
        for palette in [p, d] {
            #expect(palette.bg != normal.bg)
            #expect(palette.core != normal.core)
            #expect(palette.accent != palette.income) // money in must not read as the theme colour
        }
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
        #expect(Set(ExpenseCategory.allCases.map(\.hex)).count == ExpenseCategory.allCases.count)
        #expect(ExpenseCategory.food.hex == "FF7A1A")
        #expect(ExpenseCategory.accommodation.hex == "0FA37F")
        #expect(ExpenseCategory.bills.hex == "F5B700")
    }

    @Test func incomeCategoryHexes() {
        #expect(IncomeCategory.salary.hex == "10B26C")
        #expect(IncomeCategory.investment.hex == "0EA5E9")
    }

    /// Raw values are persisted: a new case must not reuse an existing one.
    @Test func incomeCategoryRawValuesAreStable() {
        #expect(IncomeCategory.salary.rawValue == "1")
        #expect(IncomeCategory.investment.rawValue == "2")
        #expect(IncomeCategory.gift.rawValue == "3")
        #expect(IncomeCategory.freelance.rawValue == "4")
        #expect(IncomeCategory.other.rawValue == "-1")
    }
}
