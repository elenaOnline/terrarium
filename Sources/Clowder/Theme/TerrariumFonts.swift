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

    /// A mono face that DOES contain ∅ (U+2205) and ∪ (U+222A) to render just those two glyphs inside the
    /// otherwise-Departure critter face (Departure Mono lacks them). Menlo ships on every macOS and passes the
    /// CTFontGetGlyphsForCharacters probe for both (verified); SF Mono / .monospacedSystemFont do not.
    static let faceGlyphPS = "Menlo-Regular"
    static func faceGlyphNSFont(_ size: CGFloat) -> NSFont? { NSFont(name: faceGlyphPS, size: size) }
    static func faceGlyphFont(_ size: CGFloat) -> Font? {
        NSFont(name: faceGlyphPS, size: size) != nil ? .custom(faceGlyphPS, fixedSize: size) : nil
    }
}

/// The ASCII faces, resolved once against the glyph-substitution font's coverage (see `faceGlyphPS`).
/// If that font lacks ∅ (U+2205) / ∪ (U+222A) fall back to ø / u (per the design brief); otherwise
/// use the real set-theory glyphs, drawn in the glyph font while the rest of the face stays Departure.
enum FaceGlyphs {
    static let empty: String = supportsMathGlyphs ? "∅" : "ø"
    static let union: String = supportsMathGlyphs ? "∪" : "u"

    /// Asleep face `{-.-}` (no math glyphs). The awake `{∅∪∅}` and child `{∅,∅}` faces are
    /// composed per-segment in CritterView (Menlo ∅/∪ over Departure braces), so only the
    /// sleeping face lives here as a plain string.
    static var asleep: String { "{-.-}" }

    static let supportsMathGlyphs: Bool = {
        guard let font = TerrariumFonts.faceGlyphNSFont(12) else { return false }
        let ct = font as CTFont
        for scalar: UnicodeScalar in ["\u{2205}", "\u{222A}"] {
            var chars = Array(String(scalar).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            if !CTFontGetGlyphsForCharacters(ct, &chars, &glyphs, chars.count) || glyphs.contains(0) { return false }
        }
        return true
    }()
}

/// The Codex faces, resolved once against the CRITTER (Departure Mono) font's *own* coverage — not a
/// substitution font. Verified: Departure Mono natively contains all five Codex scalars (angle
/// brackets, partial-derivative, approx, infinity) that it lacks for Claude's ∅/∪, so the Codex face
/// composes as a single base-font `Text` with no Menlo mixing. Falls back to pure ASCII (`<`, `>`,
/// `o`, `~`, `=`) if the bundled font is ever missing.
enum CodexGlyphs {
    static let lb: String = supportsCodexGlyphs ? "⟨" : "<"
    static let rb: String = supportsCodexGlyphs ? "⟩" : ">"
    static let eye: String = supportsCodexGlyphs ? "∂" : "o"
    static let mouth: String = supportsCodexGlyphs ? "≈" : "~"
    static let sleepMouth: String = supportsCodexGlyphs ? "∞" : "="

    static let supportsCodexGlyphs: Bool = {
        let font = TerrariumFonts.critterNSFont(12)
        let ct = font as CTFont
        for scalar: UnicodeScalar in ["\u{27E8}", "\u{27E9}", "\u{2202}", "\u{2248}", "\u{221E}"] {
            var chars = Array(String(scalar).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            if !CTFontGetGlyphsForCharacters(ct, &chars, &glyphs, chars.count) || glyphs.contains(0) { return false }
        }
        return true
    }()
}
