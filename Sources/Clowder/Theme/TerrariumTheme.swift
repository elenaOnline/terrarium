import SwiftUI

/// One of the environment tints — a light ground + a deeper "dot" colour for the ordered dither.
/// Deliberately clear of the four status hues (indigo · green · amber · red) so a tint never reads
/// as a status. Assigned per environment and persisted; the user can re-roll it.
enum EnvTint: String, CaseIterable, Codable, Sendable {
    case sand, clay, rose, lilac, slate, stone

    var ground: Color {
        switch self {
        case .sand:  return Color(hex: "FAF4EC")
        case .clay:  return Color(hex: "F8F0EA")
        case .rose:  return Color(hex: "F8EEF2")
        case .lilac: return Color(hex: "F3EFF9")
        case .slate: return Color(hex: "EEF1F6")
        case .stone: return Color(hex: "F4F1EA")
        }
    }
    /// The deeper ink used for the bottle glyph + colour swatch.
    var dot: Color { glassPigment }

    /// High-chroma pigment (with a chroma floor for muted tints) — used as a low-alpha multiply
    /// wash so the glass reads as *tinted transmission*, not pale surface paint. Also the dither dot.
    var glassPigment: Color {
        switch self {
        case .sand:  return Color(hex: "B07C43")
        case .clay:  return Color(hex: "B0764F")
        case .rose:  return Color(hex: "B05E8A")
        case .lilac: return Color(hex: "7A61B1")
        case .slate: return Color(hex: "4F688D")
        case .stone: return Color(hex: "8B7E55")
        }
    }
    /// Critter body / sub-label ink — the pigment pushed 35% toward ink so every tint clears ~4.2:1.
    var creatureInk: Color {
        switch self {
        case .sand:  return Color(hex: "7B5A36")
        case .clay:  return Color(hex: "7B563E")
        case .rose:  return Color(hex: "7B4665")
        case .lilac: return Color(hex: "58487E")
        case .slate: return Color(hex: "3C4D67")
        case .stone: return Color(hex: "635B42")
        }
    }
    var displayName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// Deterministic tint from a stable key (used before the user picks one).
    static func seeded(_ key: String) -> EnvTint {
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return allCases[Int(h % UInt64(allCases.count))]
    }
    var next: EnvTint {
        let all = EnvTint.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// Fixed geometry from the spec.
enum TerraGeometry {
    static let windowRadius: CGFloat = 20
    static let envRadius: CGFloat = 18
    static let headerBarRadius: CGFloat = 11
    static let controlRadius: CGFloat = 9
    static let agentGap: CGFloat = 6
    static let envPadding: CGFloat = 16
    static let envSpacing: CGFloat = 16
}

/// The glassy-white palette. Light is the hero (per the mock); a calm dark counterpart keeps
/// the app from looking broken when the system is dark.
struct Palette {
    let scheme: ColorScheme
    var isDark: Bool { scheme == .dark }

    // Desk / ground — a faint cool gradient so the glass has something to refract.
    var ground: Color        { isDark ? Color(hex: "15161C") : Color(hex: "F4F5F9") }
    var deskTop: Color       { isDark ? Color(hex: "17181F") : Color(hex: "E7E9F0") }
    var deskMid: Color       { isDark ? Color(hex: "15161C") : Color(hex: "F4F5F9") }
    var deskBottom: Color    { isDark ? Color(hex: "131319") : Color(hex: "EDEFF5") }
    var deskDot: Color       { isDark ? Color.white.opacity(0.04) : Color(hex: "4A56D2").opacity(0.05) }
    var deskBloom: Color     { isDark ? Color(hex: "4A56D2").opacity(0.14) : Color(hex: "7884F0").opacity(0.14) }
    var groundWash: Color     { deskBloom }

    // Ink / text
    var ink: Color            { isDark ? Color(hex: "ECEDF3") : Color(hex: "181A1F") }
    var graphite: Color       { isDark ? Color(hex: "AEB2BF") : Color(hex: "5C606B") }
    var faint: Color          { isDark ? Color(hex: "7E8290") : Color(hex: "9599A5") }
    var line: Color           { isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.10) }

    // Accent (indigo family)
    var indigo: Color         { isDark ? Color(hex: "8B95F0") : Color(hex: "4A56D2") }
    var indigoBright: Color   { isDark ? Color(hex: "9AA4EF") : Color(hex: "5C6BF2") }
    var periwinkle: Color     { Color(hex: "9AA4EF") }
    var wash: Color           { isDark ? Color(hex: "2A2E4A") : Color(hex: "EAECFB") }

    // Status
    var running: Color        { indigo }
    var done: Color           { Color(hex: "3FAE6B") }
    var waiting: Color        { Color(hex: "C58A2A") }
    var blocked: Color        { Color(hex: "C0473C") }

    // Glass surfaces
    var glassStroke: Color    { isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.72) }
    var glassTopEdge: Color   { isDark ? Color.white.opacity(0.18) : Color.white.opacity(0.80) }
    var namePillFill: Color   { isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.86) }
    var namePillStroke: Color { isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.85) }

    /// The critter body colour for an environment (pushed toward ink so the Claudes stay legible
    /// on the translucent glass).
    func critter(for tint: EnvTint) -> Color {
        isDark ? tint.glassPigment.mix(with: Color(hex: "F2F3F7"), by: 0.62)
               : tint.creatureInk.mix(with: ink, by: 0.48)   // pushed dark so Claudes pop over the 50% dither
    }
    /// Navy shadow ink used everywhere instead of pure black.
    var shadow: Color { Color(hex: "1E2248") }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette(scheme: .light)
}
/// Global appearance dials the user drives from the header (persisted in `AgentStore`).
/// Injected once at the board root and read where glass/dither is drawn, so the sliders are live.
private struct DitherOpacityKey: EnvironmentKey { static let defaultValue: Double = 0.42 }
private struct GlassOpacityKey: EnvironmentKey { static let defaultValue: Double = 1.0 }
private struct DitherBlurKey: EnvironmentKey { static let defaultValue: Double = 0 }
private struct DitherGrainKey: EnvironmentKey { static let defaultValue: Double = 2 }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
    /// 0…1 — opacity of the ordered-dither band composited over each panel's tint.
    var ditherOpacity: Double {
        get { self[DitherOpacityKey.self] }
        set { self[DitherOpacityKey.self] = newValue }
    }
    /// 0…1 — opacity of every frosted-glass material (panels, header bar, name pills, popover).
    var glassOpacity: Double {
        get { self[GlassOpacityKey.self] }
        set { self[GlassOpacityKey.self] = newValue }
    }
    var ditherBlur: Double { get { self[DitherBlurKey.self] } set { self[DitherBlurKey.self] = newValue } }
    var ditherGrain: Double { get { self[DitherGrainKey.self] } set { self[DitherGrainKey.self] = newValue } }
}

extension Color {
    /// Hex → Color ("RRGGBB" or "RRGGBBAA", optional leading #).
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((v >> 24) & 0xff) / 255; g = Double((v >> 16) & 0xff) / 255
            b = Double((v >> 8) & 0xff) / 255;  a = Double(v & 0xff) / 255
        } else {
            r = Double((v >> 16) & 0xff) / 255; g = Double((v >> 8) & 0xff) / 255
            b = Double(v & 0xff) / 255;          a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}
