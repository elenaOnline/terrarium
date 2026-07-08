import SwiftUI
import AppKit
import CoreText

/// Registers the bundled fonts and vends the app's typefaces. Falls back to system fonts if a
/// bundled font is missing, and picks the ASCII face glyphs based on what the critter font supports.
enum TerrariumFonts {
    static let monoPS = "DepartureMono-Regular"
    static let serifPS = "Spectral-Regular"
    static let serifSemiboldPS = "Spectral-SemiBold"
    static let redaction35PS = "Redaction35-Regular"   // wordmark (pixel serif that rhymes with the dither)
    static let redaction20PS = "Redaction20-Regular"   // environment names

    private static var registered = false

    static func registerAll() {
        guard !registered else { return }
        registered = true
        for name in ["DepartureMono-Regular.otf", "Spectral-Regular.ttf", "Spectral-SemiBold.ttf",
                     "Redaction35-Regular.otf", "Redaction20-Regular.otf"] {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            if let url = fontURL(base: base, ext: ext) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    /// Locate a bundled font without ever touching `Bundle.module` (whose generated accessor
    /// fatal-errors off the build machine). Works for the shipped `.app` (fonts in
    /// Contents/Resources/Fonts) and for `swift run` / a bare binary (fonts in the SPM
    /// resource bundle sitting next to the executable), regardless of the product name.
    private static func fontURL(base: String, ext: String) -> URL? {
        let fm = FileManager.default
        // 1) The app bundle's own Resources/Fonts.
        if let u = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Fonts") { return u }
        // 2) Any `*.bundle` sitting next to the executable (SPM resource bundle).
        if let execDir = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent(),
           let entries = try? fm.contentsOfDirectory(at: execDir, includingPropertiesForKeys: nil) {
            for bundleURL in entries where bundleURL.pathExtension == "bundle" {
                for sub in ["Fonts", "Contents/Resources/Fonts"] {
                    let candidate = bundleURL.appendingPathComponent("\(sub)/\(base).\(ext)")
                    if fm.fileExists(atPath: candidate.path) { return candidate }
                }
            }
        }
        return nil
    }

    // MARK: typefaces

    /// The pixel monospace for critters, name pills, paths. Falls back to a monospaced system font.
    static func mono(_ size: CGFloat) -> Font {
        NSFont(name: monoPS, size: size) != nil ? .custom(monoPS, fixedSize: size)
                                                 : .system(size: size, design: .monospaced)
    }
    static func serif(_ size: CGFloat, semibold: Bool = false) -> Font {
        let name = semibold ? serifSemiboldPS : serifPS
        return NSFont(name: name, size: size) != nil ? .custom(name, fixedSize: size)
                                                      : .system(size: size, design: .serif)
    }
    /// Redaction (pixel serif) — wordmark grade 35, env-name grade 20. Falls back to Spectral/serif.
    static func redactionWordmark(_ size: CGFloat) -> Font {
        NSFont(name: redaction35PS, size: size) != nil ? .custom(redaction35PS, fixedSize: size) : serif(size, semibold: true)
    }
    static func redactionName(_ size: CGFloat) -> Font {
        NSFont(name: redaction20PS, size: size) != nil ? .custom(redaction20PS, fixedSize: size) : serif(size, semibold: true)
    }

    /// The resolved NSFont used for critters (for glyph probing + fixed metrics).
    static func critterNSFont(_ size: CGFloat) -> NSFont {
        NSFont(name: monoPS, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static var monoIsPixel: Bool { NSFont(name: monoPS, size: 12) != nil }
    static var serifAvailable: Bool { NSFont(name: serifPS, size: 12) != nil }
}

/// The ASCII faces, resolved once against the critter font's glyph coverage.
/// If the font lacks ∅ (U+2205) / ∪ (U+222A) — as Departure Mono does — fall back to ø / u
/// (per the design brief); otherwise use the real set-theory glyphs.
enum FaceGlyphs {
    static let empty: String = supportsMathGlyphs ? "∅" : "ø"
    static let union: String = supportsMathGlyphs ? "∪" : "u"

    /// Awake `{∅∪∅}`, asleep `{-.-}`, done keeps awake, child head `{∅,∅}`.
    static var awake: String { "{\(empty)\(union)\(empty)}" }
    static var asleep: String { "{-.-}" }
    static var child: String { "{\(empty),\(empty)}" }

    static let supportsMathGlyphs: Bool = {
        let font = TerrariumFonts.critterNSFont(12) as CTFont
        for scalar: UnicodeScalar in ["\u{2205}", "\u{222A}"] {
            var chars = Array(String(scalar).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            let ok = CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count)
            if !ok || glyphs.contains(0) { return false }
        }
        return true
    }()
}
