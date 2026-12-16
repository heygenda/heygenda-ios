import SwiftUI
import CoreText
#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#else
import AppKit
public typealias PlatformImage = NSImage
#endif

public extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }

    /// "#RRGGBB" of this color in sRGB, for CSS (the notes editor's theme variables).
    var hexRGB: String {
        let c = resolve(in: EnvironmentValues())
        func byte(_ v: Float) -> Int { Int((Double(min(max(v, 0), 1)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.red), byte(c.green), byte(c.blue))
    }

    init?(hexString: String) {
        let s = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }
}

/// Brand and theme tokens of design system 2.0.0 (D-046 Todelora blue identity; heygenda-strategy design-system/tokens,
/// pinned in design/tokens).
/// design/token-map.json says which token each field is; tools/design_lint.py checks the values, the tag palette and
/// the contrast of the pairs drawn on each other, and refuses color literals elsewhere. The desktop palette follows
/// Windows and the phone palette follows Android; both apps now use the same design-system tokens.
public struct Palette: Sendable {
    public let chrome: Color      // application base
    public let panel: Color       // cards and panels
    public let raised: Color      // composer, raised blocks, inputs
    public let line: Color        // borders and dividers
    public let text: Color
    public let muted: Color
    public let accent: Color      // accent text and selected icons
    public let brand: Color       // primary buttons and focus
    public let brandHover: Color  // primary button pressed or hovered
    public let onBrand: Color     // text and icons on a brand fill (dark ink in the dark theme, D-046)
    public let wordmarkAccent: Color // "lora" of the wordmark, on page and header surfaces only
    public let selected: Color    // selection and active navigation
    public let hover: Color
    public let star: Color
    public let danger: Color
    public let overdue: Color
    public let event: Color
    public let task: Color
    public let progress: Color
    public let onAccent: Color    // text on an accent fill (selected calendar day)
    public let inverse: Color     // snackbar and undo bar
    public let onInverse: Color   // text on the inverse surface
    public let inverseLink: Color // action text on the inverse surface
    public let isDark: Bool

    public static let phoneDark = Palette(
        chrome: Color(hex: 0x141D28), panel: Color(hex: 0x1B2938), raised: Color(hex: 0x223346), line: Color(hex: 0x40576B),
        text: Color(hex: 0xE8EFF5), muted: Color(hex: 0xAEC0D0), accent: Color(hex: 0xA4C7E4), brand: Color(hex: 0x69A9EE),
        brandHover: Color(hex: 0x85BCF5), onBrand: Color(hex: 0x142536), wordmarkAccent: Color(hex: 0x69A9EE),
        selected: Color(hex: 0x304B63), hover: Color(hex: 0x293E52), star: Color(hex: 0xF2C14E), danger: Color(hex: 0xFF7A7A),
        overdue: Color(hex: 0xFF7A7A), event: Color(hex: 0x6E8BFF), task: Color(hex: 0x5FD08A), progress: Color(hex: 0x7589FF),
        onAccent: Color(hex: 0x142536), inverse: Color(hex: 0xE8EFF5), onInverse: Color(hex: 0x141D28), inverseLink: Color(hex: 0x2468B5), isDark: true)

    public static let phoneLight = Palette(
        chrome: Color(hex: 0xF5F8FB), panel: Color(hex: 0xFFFFFF), raised: Color(hex: 0xEDF3F7), line: Color(hex: 0xCCD9E4),
        text: Color(hex: 0x23374B), muted: Color(hex: 0x52687B), accent: Color(hex: 0x2468B5), brand: Color(hex: 0x2468B5),
        brandHover: Color(hex: 0x1C5596), onBrand: Color(hex: 0xFFFFFF), wordmarkAccent: Color(hex: 0x2468B5),
        selected: Color(hex: 0xDCE9F3), hover: Color(hex: 0xE7EFF5), star: Color(hex: 0xB26A00), danger: Color(hex: 0xC42B1C),
        overdue: Color(hex: 0xC42B1C), event: Color(hex: 0x3657D6), task: Color(hex: 0x16803C), progress: Color(hex: 0x3F55D6),
        onAccent: Color(hex: 0xFFFFFF), inverse: Color(hex: 0x23374B), onInverse: Color(hex: 0xFFFFFF), inverseLink: Color(hex: 0xA4C7E4), isDark: false)

    public static let desktopDark = Palette(
        chrome: Color(hex: 0x141D28), panel: Color(hex: 0x1B2938), raised: Color(hex: 0x223346), line: Color(hex: 0x40576B),
        text: Color(hex: 0xE8EFF5), muted: Color(hex: 0xAEC0D0), accent: Color(hex: 0xA4C7E4), brand: Color(hex: 0x69A9EE),
        brandHover: Color(hex: 0x85BCF5), onBrand: Color(hex: 0x142536), wordmarkAccent: Color(hex: 0x69A9EE),
        selected: Color(hex: 0x304B63), hover: Color(hex: 0x293E52), star: Color(hex: 0xF2C14E), danger: Color(hex: 0xFF7A7A),
        overdue: Color(hex: 0xFF7A7A), event: Color(hex: 0x6E8BFF), task: Color(hex: 0x5FD08A), progress: Color(hex: 0x7589FF),
        onAccent: Color(hex: 0x142536), inverse: Color(hex: 0xE8EFF5), onInverse: Color(hex: 0x141D28), inverseLink: Color(hex: 0x2468B5), isDark: true)

    public static let desktopLight = Palette(
        chrome: Color(hex: 0xF5F8FB), panel: Color(hex: 0xFFFFFF), raised: Color(hex: 0xEDF3F7), line: Color(hex: 0xCCD9E4),
        text: Color(hex: 0x23374B), muted: Color(hex: 0x52687B), accent: Color(hex: 0x2468B5), brand: Color(hex: 0x2468B5),
        brandHover: Color(hex: 0x1C5596), onBrand: Color(hex: 0xFFFFFF), wordmarkAccent: Color(hex: 0x2468B5),
        selected: Color(hex: 0xDCE9F3), hover: Color(hex: 0xE7EFF5), star: Color(hex: 0xB26A00), danger: Color(hex: 0xC42B1C),
        overdue: Color(hex: 0xC42B1C), event: Color(hex: 0x3657D6), task: Color(hex: 0x16803C), progress: Color(hex: 0x3F55D6),
        onAccent: Color(hex: 0xFFFFFF), inverse: Color(hex: 0x23374B), onInverse: Color(hex: 0xFFFFFF), inverseLink: Color(hex: 0xA4C7E4), isDark: false)

    /// The notes editor's CSS variables (editor.css --a1-*), so the web editor follows the same tokens as the app.
    public var editorVars: [String: String] {
        ["--a1-bg": panel.hexRGB, "--a1-subtle": raised.hexRGB, "--a1-code": raised.hexRGB, "--a1-text": text.hexRGB,
         "--a1-muted": muted.hexRGB, "--a1-line": line.hexRGB, "--a1-hover": hover.hexRGB, "--a1-selected": selected.hexRGB,
         "--a1-accent": accent.hexRGB, "--a1-brand": brand.hexRGB, "--a1-danger": danger.hexRGB]
    }

    public static func current(dark: Bool) -> Palette {
        #if os(macOS)
        return dark ? desktopDark : desktopLight
        #else
        return dark ? phoneDark : phoneLight
        #endif
    }

    /// Tag colors: the per-theme tag palette shared with Windows, Web and Android (3:1 on the panel); never meaning alone
    /// (the name is always shown). Cyan and black complete the color-tag palette (AL1-SPEC-0023 §6); black is light in
    /// the dark theme so it stays visible.
    public func tag(_ name: String?) -> Color {
        switch name {
        case "gray": return Color(hex: isDark ? 0xA0A7B3 : 0x6B7280)
        case "red": return Color(hex: isDark ? 0xEF6B6B : 0xC62828)
        case "orange": return Color(hex: isDark ? 0xF0A640 : 0xC25400)
        case "yellow": return Color(hex: isDark ? 0xE6C84F : 0x9A7400)
        case "green": return Color(hex: isDark ? 0x6FCF74 : 0x2E7D32)
        case "teal": return Color(hex: isDark ? 0x4FC3B5 : 0x00796B)
        case "blue": return Color(hex: isDark ? 0x6C9CF0 : 0x2F6FDE)
        case "purple": return Color(hex: isDark ? 0xB28CF0 : 0x7B3FC4)
        case "pink": return Color(hex: isDark ? 0xF06BA5 : 0xC2185B)
        case "cyan": return Color(hex: isDark ? 0x4DD0E1 : 0x00838F)
        case "black": return Color(hex: isDark ? 0xC9CDD6 : 0x23232B)
        default: return muted
        }
    }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.phoneDark }

public extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Spacing (4-pt grid) and radii shared by both apps.
public enum Space {
    public static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 20, xxl: CGFloat = 24
    public static let screen: CGFloat = 20 // horizontal phone screen padding
    public static let cardGap: CGFloat = 10
    public static let touch: CGFloat = 44  // smallest interactive target on iPhone (Android uses 48 dp)
}

public enum Radius {
    #if os(macOS)
    public static let card: CGFloat = 12, panel: CGFloat = 16, control: CGFloat = 10, chip: CGFloat = 8
    #else
    public static let card: CGFloat = 20, panel: CGFloat = 20, control: CGFloat = 14, chip: CGFloat = 10
    #endif
}

public enum ThemeMode: String, CaseIterable, Identifiable, Sendable {
    case dark = "Dark", light = "Light", system = "System"
    public var id: String { rawValue }
    public var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

public enum BrandImages {
    public static func image(_ name: String) -> PlatformImage? {
        guard let url = UIResources.bundle.url(forResource: "Images/" + name, withExtension: nil) else { return nil }
        #if canImport(UIKit)
        return UIImage(contentsOfFile: url.path)
        #else
        return NSImage(contentsOf: url)
        #endif
    }

    /// The Todelora leaves symbol (D-046), derived from the approved light master without redrawing (see
    /// docs/UI-DESIGN.md, Brand). Welcome and About; compact chrome shows the text wordmark only.
    public static var logo: Image {
        if let img = image("todelora_symbol.png") {
            #if canImport(UIKit)
            return Image(uiImage: img)
            #else
            return Image(nsImage: img)
            #endif
        }
        return Image(systemName: "leaf")
    }

    public static var mountains: Image? {
        guard let img = image("bg_mountains.jpg") else { return nil }
        #if canImport(UIKit)
        return Image(uiImage: img)
        #else
        return Image(nsImage: img)
        #endif
    }
}

/// The lowercase two-tone text wordmark (D-046, AL1-SPEC-0028 V01; supersedes the title-case D-040): one word,
/// "tode" in the primary text token and "lora" in the wordmark-accent token of the current theme, Manrope 600 with
/// -0.035 em tracking and 1.1 line height, live text and never an image. Compact chrome (the Mac header, the iPhone
/// toolbar) shows the wordmark alone at 22 pt; the leaves symbol is the app icon, the welcome and About. One
/// accessibility element named "Todelora" (the name in prose stays title case).
public struct Wordmark: View {
    public static let name = "Todelora"
    /// The visible text: lowercase, one word.
    public static let text = "todelora"
    /// Letter spacing in em (tokens typography.wordmark.letterSpacing) and line height (lineHeight 1.1).
    public static let tracking: CGFloat = -0.035
    public static let lineHeight: CGFloat = 1.1
    public static let weight: Font.Weight = .semibold
    /// Compact chrome size (native toolbar 22–26 logical units, D-046).
    public static let toolbarSize: CGFloat = 22
    /// The two parts and their palette colors, in reading order (the tests check them against the tokens).
    public static func parts(_ p: Palette) -> [(text: String, color: Color)] { [("tode", p.text), ("lora", p.wordmarkAccent)] }

    @Environment(\.palette) private var p
    let size: CGFloat
    public init(size: CGFloat = Wordmark.toolbarSize) { self.size = size }

    public var body: some View {
        let parts = Wordmark.parts(p)
        Text("\(Text(parts[0].text).foregroundStyle(parts[0].color))\(Text(parts[1].text).foregroundStyle(parts[1].color))")
            .appFont(size, Wordmark.weight, tracking: Wordmark.tracking, lineHeight: Wordmark.lineHeight)
            .lineLimit(1)
            .fixedSize()
            // One Text, so one static-text element: a container (.accessibilityElement) has no role the audit knows.
            .accessibilityLabel(Wordmark.name)
            .accessibilityIdentifier("wordmark")
    }
}

/// The workspace background: misty mountains behind the panels, darkened or lifted for legibility (Windows default).
public struct WorkspaceBackground: View {
    @Environment(\.palette) var p
    let enabled: Bool
    public init(enabled: Bool = true) { self.enabled = enabled }
    public var body: some View {
        ZStack {
            p.chrome
            if enabled, let m = BrandImages.mountains {
                m.resizable().aspectRatio(contentMode: .fill)
                    .saturation(0.9)
                    .opacity(p.isDark ? 0.22 : 0.30)
                    .blur(radius: 1.5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
    }
}

/// The bundled Manrope typeface (D-046, design tokens typography 2.0.0): the upstream variable font from google/fonts,
/// SIL OFL 1.1 (Resources/fonts/PROVENANCE.md). Registered once per process with Core Text (no runtime download);
/// its named instances give the exact weights 400/500/600/700. If registration fails the system font is used, and Core
/// Text falls back to system fonts for glyphs Manrope lacks. Native controls that draw their own text (menus, pickers,
/// alerts, navigation titles) keep the system font.
public enum AppTypeface {
    public static let family = "Manrope"
    static let file = "Manrope-VariableFont_wght"

    /// Registers the font for this process; safe to call more than once (the apps call it at launch).
    @discardableResult public static func register() -> Bool { registered }

    public static var isAvailable: Bool { registered }

    private static let registered: Bool = {
        guard let url = UIResources.bundle.url(forResource: "fonts/" + file, withExtension: "ttf") else { return false }
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
        // Already registered (for example by a second bundle copy): usable as long as Core Text knows the family.
        let probe = CTFontCreateWithName("Manrope-Regular" as CFString, 12, nil)
        return CTFontCopyFamilyName(probe) as String == family
    }()

    /// PostScript name of the named instance for a weight (Manrope's wght axis runs 200–800).
    public static func postScriptName(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin: return "Manrope-ExtraLight"
        case .light: return "Manrope-Light"
        case .medium: return "Manrope-Medium"
        case .semibold: return "Manrope-SemiBold"
        case .bold: return "Manrope-Bold"
        case .heavy, Font.Weight.black: return "Manrope-ExtraBold"
        default: return "Manrope-Regular"
        }
    }

    /// Default point size of a text style on this platform (Apple's type ramps at the default content size).
    public static func size(of style: Font.TextStyle) -> CGFloat {
        #if os(macOS)
        switch style {
        case .largeTitle: return 26
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline, .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        default: return 10 // footnote, caption, caption2
        }
        #else
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        default: return 11 // caption2
        }
        #endif
    }
}

public extension Font {
    /// Manrope for a text style, scaling with Dynamic Type on iPhone like the style it replaces. Headlines are 600.
    static func app(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        let w = weight ?? (style == .headline ? .semibold : .regular)
        guard AppTypeface.isAvailable else { return .system(style).weight(w) }
        return .custom(AppTypeface.postScriptName(w), size: AppTypeface.size(of: style), relativeTo: style)
    }

    /// Manrope at an already scaled size (no further Dynamic Type scaling).
    static func app(fixedSize size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard AppTypeface.isAvailable else { return .system(size: size, weight: weight) }
        return .custom(AppTypeface.postScriptName(weight), fixedSize: size)
    }
}

/// Fixed design sizes in Manrope that still follow Dynamic Type on iPhone (scaled relative to a text style); on the
/// Mac, which has no Dynamic Type, the size stays as designed. Tracking is in em. lineHeight (a multiple of the size)
/// sets the layout height of a single line of text, such as the wordmark (1.1); multi-line text leaves it nil.
public struct AppFont: ViewModifier {
    @ScaledMetric var size: CGFloat
    let base: CGFloat
    let style: Font.TextStyle
    let weight: Font.Weight
    let tracking: CGFloat
    let lineHeight: CGFloat?
    public init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle, tracking: CGFloat = 0, lineHeight: CGFloat? = nil) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.base = size
        self.style = style
        self.weight = weight
        self.tracking = tracking
        self.lineHeight = lineHeight
    }
    @ViewBuilder public func body(content: Content) -> some View {
        // A font that scales itself relative to the text style (not a pre-scaled fixed size), so Dynamic Type and the
        // accessibility audit see text that follows the user's size (SET-ACC-01); the same size at every setting.
        let font: Font = AppTypeface.isAvailable ? .custom(AppTypeface.postScriptName(weight), size: base, relativeTo: style)
                                                 : .app(fixedSize: size, weight: weight)
        let styled = content.font(font).tracking(tracking * size)
        if let lineHeight {
            styled.lineLimit(1).fixedSize().frame(height: (size * lineHeight).rounded(.up))
        } else {
            styled
        }
    }
}

public extension View {
    /// The smallest size of a sheet on the Mac, where sheets size to their content. iPhone sheets fill the screen, so
    /// nothing is set there (a 440-point minimum cut the left edge off on a 375-point iPhone SE).
    @ViewBuilder func macSheetFrame(minWidth: CGFloat, minHeight: CGFloat) -> some View {
        #if os(macOS)
        frame(minWidth: minWidth, minHeight: minHeight)
        #else
        self
        #endif
    }

    /// An icon button's label on iPhone: at least the 44-pt touch target (accessibility audit "hit region", SET-ACC-01).
    /// The Mac keeps the icon's own size (pointer targets).
    @ViewBuilder func touchTarget() -> some View {
        #if os(iOS)
        frame(minWidth: Space.touch, minHeight: Space.touch).contentShape(Rectangle())
        #else
        self
        #endif
    }

    func appFont(_ size: CGFloat, _ weight: Font.Weight = .regular, tracking: CGFloat = 0, lineHeight: CGFloat? = nil) -> some View {
        let style: Font.TextStyle = size >= 26 ? .largeTitle : size >= 20 ? .title2 : size >= 16 ? .body : size >= 13 ? .subheadline : .caption
        return modifier(AppFont(size: size, weight: weight, relativeTo: style, tracking: tracking, lineHeight: lineHeight))
    }
}
