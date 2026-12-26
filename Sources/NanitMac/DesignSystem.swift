import AppKit
import CoreText
import SwiftUI

/// Exact Miara Palette.swift dark tokens + hardware bezel black for the notch island.
enum MiaraPalette {
    static let bezelBlack = Color(hex: 0x000000)
    static let standGround = Color(hex: 0x121614)      // Palette.Stand.ground
    static let charcoalGreen = Color(hex: 0x171C19)    // Palette.background dark
    static let charcoalSurface = Color(hex: 0x242B26)  // Palette.surface dark
    static let charcoalMuted = Color(hex: 0x313A32)    // Palette.surfaceMuted dark
    static let charcoalInk = Color(hex: 0xF2F1E9)      // Palette.text dark
    static let charcoalInkMuted = Color(hex: 0xBCC5B8) // Palette.textMuted dark
    static let charcoalHairline = Color(hex: 0x455047) // Palette.border dark

    static let paleOlive = Color(hex: 0xC4D1B5)        // Palette.primary dark
    static let onPrimaryDark = Color(hex: 0x1C251E)    // Palette.onPrimary dark
    static let careDark = Color(hex: 0xB8C6A8)         // Palette.care dark
    static let healthDark = Color(hex: 0xA7C9CA)       // Palette.health dark (sleep tint)
    static let daylightDark = Color(hex: 0xE0B160)     // Palette.daylight dark (stirring/motion)
    static let clayDark = Color(hex: 0xD8A28E)         // Palette.clay dark (crying/caution)
    static let dangerDark = Color(hex: 0xF09A96)       // Palette.danger dark (error)
}

enum MiaraFonts {
    private static var registered = false

    static func registerBundledFonts() {
        guard !registered else { return }
        registered = true
        guard let fontsDir = Bundle.module.url(forResource: "Fonts", withExtension: nil) else {
            return
        }
        let files = ["Newsreader.ttf", "Newsreader-Italic.ttf", "Inter.ttf"]
        for file in files {
            let url = fontsDir.appendingPathComponent(file)
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func serif(_ size: CGFloat) -> Font {
        if NSFont(name: "Newsreader16pt-Regular", size: size) != nil {
            return .custom("Newsreader16pt-Regular", size: size)
        }
        if NSFont(name: "Newsreader", size: size) != nil {
            return .custom("Newsreader", size: size)
        }
        return .system(size: size, weight: .regular, design: .serif)
    }

    static func serifItalic(_ size: CGFloat) -> Font {
        if NSFont(name: "Newsreader16pt-Italic", size: size) != nil {
            return .custom("Newsreader16pt-Italic", size: size)
        }
        return .system(size: size, weight: .regular, design: .serif).italic()
    }

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .semibold, .bold: name = "Inter-SemiBold"
        case .medium: name = "Inter-Medium"
        default: name = "Inter-Regular"
        }
        if NSFont(name: name, size: size) != nil {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: weight, design: .default)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
