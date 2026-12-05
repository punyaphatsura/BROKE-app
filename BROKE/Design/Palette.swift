// BROKE/Design/Palette.swift
// Direction C tokens. Hex is RRGGBB, or AARRGGBB when alpha matters (see Color(hex:)).

struct Palette: Equatable {
    let bg, shell, ring, core, core2, highlight, ink, muted, accent, onAccent, accentText,
        income, line, glass, pillBg, bar, okBg, okFg, warnBg, warnFg, danger, chartOther: String

    static func resolve(_ character: ThemeCharacter, dark: Bool) -> Palette {
        switch (character, dark) {
        case (.normal, _):
            return normal
        case (.penguin, false):
            return penguinLight
        case (.dragon, false):
            return dragonLight
        case (.penguin, true):
            return penguinDark
        case (.dragon, true):
            return dragonDark
        }
    }

    private static let normal = Palette(
        bg: "07080A", shell: "0AFFFFFF", ring: "14FFFFFF", core: "111317", core2: "171A1F",
        highlight: "14FFFFFF", ink: "F2F3F5", muted: "8E949D", accent: "6E8BFF", onAccent: "050822",
        accentText: "8FA5FF", income: "3DD9FF", line: "12FFFFFF", glass: "B814161B", pillBg: "0FFFFFFF",
        bar: "23272E", okBg: "243DD9FF", okFg: "3DD9FF", warnBg: "29FF8A4C", warnFg: "FF9A62",
        danger: "FF6B6B", chartOther: "4A505A")

    /// Ice-tinted near-black with an icy cyan accent. Income moves to mint so it never reads as the theme colour.
    private static let penguinDark = Palette(
        bg: "050A12", shell: "0FBFE6FF", ring: "1FBFE6FF", core: "0E1622", core2: "142030",
        highlight: "1ABFE6FF", ink: "EEF6FC", muted: "8597AB", accent: "5CE1FF", onAccent: "04121C",
        accentText: "8BEBFF", income: "4CE0A8", line: "14BFE6FF", glass: "B80D1520", pillBg: "12BFE6FF",
        bar: "1C2838", okBg: "244CE0A8", okFg: "4CE0A8", warnBg: "29FF8A4C", warnFg: "FF9A62",
        danger: "FF6B6B", chartOther: "4A5868")

    /// Ember-tinted near-black with the gold accent; ember orange lives in the texture and celebrations.
    private static let dragonDark = Palette(
        bg: "0C0805", shell: "0DFFD9A8", ring: "1AFFD9A8", core: "18110B", core2: "20170F",
        highlight: "17FFD9A8", ink: "F7F1E8", muted: "A1937F", accent: "FFB800", onAccent: "241C0C",
        accentText: "FFC940", income: "3DD9FF", line: "14FFD9A8", glass: "B81A120C", pillBg: "12FFD9A8",
        bar: "2E2318", okBg: "243DD9FF", okFg: "3DD9FF", warnBg: "29FF8A4C", warnFg: "FF9A62",
        danger: "FF6B6B", chartOther: "5A4E40")

    private static let penguinLight = Palette(
        bg: "EEF1F5", shell: "0A0F2346", ring: "140F2346", core: "FFFFFF", core2: "F6F8FB",
        highlight: "E6FFFFFF", ink: "0F1A2A", muted: "5A687B", accent: "1F5BFF", onAccent: "FFFFFF",
        accentText: "1A4FE0", income: "0A66E8", line: "140F2346", glass: "BFFFFFFF", pillBg: "0D0F2346",
        bar: "DCE3EC", okBg: "DCEBFF", okFg: "0B4FC4", warnBg: "FFE6D6", warnFg: "B23F00",
        danger: "D92D20", chartOther: "B3BCC8")

    private static let dragonLight = Palette(
        bg: "F4F0E6", shell: "0A3C2D0A", ring: "143C2D0A", core: "FFFFFF", core2: "FBF8F0",
        highlight: "E6FFFFFF", ink: "241C0C", muted: "6C6047", accent: "FFB800", onAccent: "241C0C",
        accentText: "9A6500", income: "0A66E8", line: "143C2D0A", glass: "C7FFFFFF", pillBg: "0D3C2D0A",
        bar: "ECE4D0", okBg: "DCEBFF", okFg: "0B4FC4", warnBg: "FFE1CC", warnFg: "A83C00",
        danger: "C2261B", chartOther: "C2B9A6")
}
