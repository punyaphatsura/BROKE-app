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
            return normal.withAccent("6E8BFF", onAccent: "050822", accentText: "8FA5FF")
        case (.dragon, true):
            return normal.withAccent("FFB800", onAccent: "241C0C", accentText: "FFC940")
        }
    }

    private func withAccent(_ accent: String, onAccent: String, accentText: String) -> Palette {
        Palette(bg: bg, shell: shell, ring: ring, core: core, core2: core2, highlight: highlight, ink: ink,
                muted: muted, accent: accent, onAccent: onAccent, accentText: accentText, income: income,
                line: line, glass: glass, pillBg: pillBg, bar: bar, okBg: okBg, okFg: okFg, warnBg: warnBg,
                warnFg: warnFg, danger: danger, chartOther: chartOther)
    }

    private static let normal = Palette(
        bg: "07080A", shell: "0AFFFFFF", ring: "14FFFFFF", core: "111317", core2: "171A1F",
        highlight: "14FFFFFF", ink: "F2F3F5", muted: "8E949D", accent: "6E8BFF", onAccent: "050822",
        accentText: "8FA5FF", income: "3DD9FF", line: "12FFFFFF", glass: "B814161B", pillBg: "0FFFFFFF",
        bar: "23272E", okBg: "243DD9FF", okFg: "3DD9FF", warnBg: "29FF8A4C", warnFg: "FF9A62",
        danger: "FF6B6B", chartOther: "4A505A")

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
