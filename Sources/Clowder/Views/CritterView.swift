import SwiftUI

/// Deterministic per-critter stagger seed, derived from a stable identity (sessionId / subagent id)
/// so bounce/hop phases stay put across refreshes instead of flickering into sync.
enum Bounce {
    static func seed(_ id: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in id.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return Int(h & 0x7fffffff)
    }
}

/// A Claude — three monospace lines: spark antenna, math face, `|_|` body, all one colour.
/// Blinks awake; sleeps when idle; running critters bob gently (reduce-motion gated).
struct CritterView: View {
    let status: AgentStatus
    let color: Color
    var ink: Color? = nil   // accepted for call-site compatibility; the critter is drawn one colour
    var scale: CGFloat = 1
    var seed: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blinking = false
    @State private var bob = false

    private var blinkEnabled: Bool { !reduceMotion && status != .asleep }
    private var bobEnabled: Bool { !reduceMotion && status == .running }
    private var bobPhase: Double { Double(seed % 7) * 0.18 }   // 0…~1.1s stagger

    /// Compose the face line from mixed fonts: ∅/∪ drawn in the glyph font (Menlo), everything
    /// else in the base critter font (Departure Mono). When `supportsMathGlyphs` is false, glyph
    /// == base and this renders exactly as the ø/u fallback always has.
    private func faceText(base: Font, glyph: Font) -> Text {
        if status.usesSleepingFace { return Text(FaceGlyphs.asleep).font(base) }   // {-.-} has no math glyphs
        let e = FaceGlyphs.empty, u = FaceGlyphs.union
        func g(_ s: String) -> Text { Text(s).font(glyph) }
        func b(_ s: String) -> Text { Text(s).font(base) }
        if blinking { return Text("\(b("{-"))\(g(u))\(b("-}"))") }        // {-∪-}
        return Text("\(b("{"))\(g(e))\(g(u))\(g(e))\(b("}"))")            // {∅∪∅}
    }

    var body: some View {
        let base = TerrariumFonts.mono(15 * scale)
        let glyph = FaceGlyphs.supportsMathGlyphs ? (TerrariumFonts.faceGlyphFont(15 * scale) ?? base) : base
        let antenna = Text(" \\*/\n").font(base)
        let face = faceText(base: base, glyph: glyph)
        let bodyLine = Text("\n |_|").font(base)
        return Text("\(antenna)\(face)\(bodyLine)")
            .lineSpacing(1)
            .multilineTextAlignment(.center)
            .foregroundStyle(color.opacity(status.opacity))
            .fixedSize()
            .offset(y: bob && bobEnabled ? -2.5 * scale : 0)
            .accessibilityHidden(true)
            .task(id: blinkEnabled) { await blinkLoop() }
            .onChange(of: bobEnabled, initial: true) { _, on in
                if on {
                    withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true).delay(bobPhase)) { bob = true }
                } else {
                    withAnimation(.easeOut(duration: 0.3)) { bob = false }
                }
            }
    }

    private func blinkLoop() async {
        guard blinkEnabled else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 3.5...7)))
            guard !Task.isCancelled else { return }
            blinking = true
            try? await Task.sleep(for: .milliseconds(140))
            blinking = false
        }
    }
}

/// A child (sub-agent): head only, ~⅔ scale, reduced opacity — clustered beneath a parent.
/// Hops gently, staggered per-child by seed (reduce-motion gated).
struct ChildHead: View {
    let color: Color
    var scale: CGFloat = 1
    var seed: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hop = false

    private var hopHeight: CGFloat { (5 + CGFloat(seed % 3)) * scale }   // 5–7pt, varied
    private var hopPeriod: Double  { 0.9 + Double(seed % 5) * 0.12 }     // 0.9–1.4s, varied
    private var hopPhase: Double   { Double(seed % 7) * 0.13 }          // stagger

    private var childFace: Text {
        let base = TerrariumFonts.mono(11 * scale)
        let glyph = FaceGlyphs.supportsMathGlyphs ? (TerrariumFonts.faceGlyphFont(11 * scale) ?? base) : base
        let e = FaceGlyphs.empty
        func b(_ s: String) -> Text { Text(s).font(base) }
        func g(_ s: String) -> Text { Text(s).font(glyph) }
        return Text("\(b("{"))\(g(e))\(b(","))\(g(e))\(b("}"))")
    }

    var body: some View {
        childFace
            .foregroundStyle(color.opacity(0.75))
            .offset(y: reduceMotion ? 0 : (hop ? -hopHeight : 0))
            .fixedSize()
            .accessibilityHidden(true)
            .onChange(of: reduceMotion, initial: true) { _, reduced in
                if reduced {
                    withAnimation(.easeOut(duration: 0.3)) { hop = false }
                } else {
                    withAnimation(.easeInOut(duration: hopPeriod).repeatForever(autoreverses: true).delay(hopPhase)) { hop = true }
                }
            }
    }
}

/// One-line compact face for menu-bar rows.
struct CritterRowGlyph: View {
    let color: Color
    var body: some View {
        let base = TerrariumFonts.mono(11)
        let glyph = FaceGlyphs.supportsMathGlyphs ? (TerrariumFonts.faceGlyphFont(11) ?? base) : base
        let e = FaceGlyphs.empty, u = FaceGlyphs.union
        func b(_ s: String) -> Text { Text(s).font(base) }
        func g(_ s: String) -> Text { Text(s).font(glyph) }
        return Text("\(b("{"))\(g(e))\(g(u))\(g(e))\(b("}"))")
            .foregroundStyle(color)
            .fixedSize()
            .accessibilityHidden(true)
    }
}
