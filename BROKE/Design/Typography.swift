// BROKE/Design/Typography.swift
import SwiftUI
import CoreText

/// Registers bundled fonts at runtime, so Info.plist doesn't need a UIAppFonts entry.
enum FontRegistrar {
    static func registerAll() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }
}

extension Font {
    /// Plus Jakarta Sans (variable). Scales with Dynamic Type; Thai falls back to the system font.
    static func jakarta(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Plus Jakarta Sans", size: size, relativeTo: .body).weight(weight)
    }
}
