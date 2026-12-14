import CoreText
import SwiftUI
import Testing
@testable import HeyGendaUI

/// The lowercase two-tone wordmark (D-046, AL1-SPEC-0028 V01; supersedes D-040): one word "todelora", "tode" in the
/// primary text token and "lora" in the wordmark-accent token of every palette, Manrope 600 with -0.035 em tracking and
/// 1.1 line height, one accessible name "Todelora".
@MainActor
@Suite("Wordmark")
struct WordmarkTests {
    static let palettes: [(String, Palette)] = [
        ("desktop light", .desktopLight), ("desktop dark", .desktopDark), ("phone light", .phoneLight), ("phone dark", .phoneDark),
    ]

    @Test func readsLowercaseTodeloraAsOneWordWithOneAccessibleName() {
        #expect(Wordmark.name == "Todelora")
        #expect(Wordmark.text == "todelora")
        for (_, p) in Self.palettes {
            #expect(Wordmark.parts(p).map(\.text).joined() == Wordmark.text)
        }
    }

    @Test func todeUsesTheTextTokenAndLoraTheWordmarkAccentToken() {
        // design/tokens/colors.json 2.0.0: text #23374B / #E8EFF5, wordmark-accent #2468B5 / #69A9EE.
        for (name, p) in Self.palettes {
            let parts = Wordmark.parts(p)
            #expect(parts.count == 2, "\(name)")
            #expect(parts[0].color == p.text, "\(name): tode uses the primary text token")
            #expect(parts[1].color == p.wordmarkAccent, "\(name): lora uses the wordmark-accent token")
            #expect(parts[0].color.hexRGB == (p.isDark ? "#E8EFF5" : "#23374B"), "\(name)")
            #expect(parts[1].color.hexRGB == (p.isDark ? "#69A9EE" : "#2468B5"), "\(name)")
        }
    }

    @Test func typographyFollowsTheTokens() {
        #expect(Wordmark.weight == .semibold)
        #expect(Wordmark.tracking == -0.035)
        #expect(Wordmark.lineHeight == 1.1)
        #expect((22...26).contains(Wordmark.toolbarSize))
    }
}

@Suite("Typeface")
struct TypefaceTests {
    @Test func bundledManropeRegistersWithItsNamedWeights() throws {
        #expect(AppTypeface.register())
        #expect(AppTypeface.isAvailable)
        // The named instances give the exact weights of D-046: 400 body, 500 navigation, 600 headings and buttons, 700.
        let wght = 0x7767_6874 // 'wght'
        for (weight, value) in [(Font.Weight.regular, 400.0), (.medium, 500), (.semibold, 600), (.bold, 700)] {
            let name = AppTypeface.postScriptName(weight)
            let font = CTFontCreateWithName(name as CFString, 17, nil)
            #expect(CTFontCopyPostScriptName(font) as String == name, "\(name) resolves to the bundled font")
            #expect(CTFontCopyFamilyName(font) as String == AppTypeface.family)
            let axes = CTFontCopyVariation(font) as? [Int: Double]
            #expect(axes?[wght] == value, "\(name) is wght \(value)")
        }
    }

    @Test func hexOfPaletteColorsIsExact() {
        #expect(Color(hex: 0x2468B5).hexRGB == "#2468B5")
        #expect(Palette.desktopDark.onBrand.hexRGB == "#142536")
        #expect(Palette.desktopLight.editorVars["--a1-accent"] == "#2468B5")
    }
}
