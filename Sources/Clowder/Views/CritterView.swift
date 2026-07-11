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
///
/// Pure function of an injected clock `time` (seconds, typically `.timeIntervalSinceReferenceDate`
/// from a shared per-tile `TimelineView`) plus the stable `seed`. `time == nil` — or reduce-motion —
/// means static/neutral: open eyes for awake statuses, the sleeping face for `.asleep`, zero offset,
/// unit scale. There is no owned `@State`; the caller (`AgentTileView`) decides whether a clock runs.
struct CritterView: View {
    let status: AgentStatus
    let color: Color
    var ink: Color? = nil   // accepted for call-site compatibility; the critter is drawn one colour
    var scale: CGFloat = 1
    var seed: Int = 0
    var time: Double? = nil
    var provider: AgentProvider = .claude

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Stable per-critter phase fraction in [0, 1) derived from the seed.
    private var phase01: Double { Double(seed % 1000) / 1000 }

    private struct Motion { var offsetY: CGFloat = 0; var scaleX: CGFloat = 1; var scaleY: CGFloat = 1 }

    /// Breathing bob + area-conserving squash/stretch, anchored bottom. Neutral when there is no
    /// clock, under reduce-motion, or while asleep.
    private var motion: Motion {
        guard let t = time, !reduceMotion else { return Motion() }
        switch status {
        case .running:
            let period = 2.0 + Double(seed % 5) * 0.1              // 2.0…2.4s
            let theta = 2 * Double.pi * (t / period + phase01)
            let amplitude = 2.75 * scale                             // ~2.5–3pt
            let k = 0.035                                            // ~3.5% squash/stretch
            let s = sin(theta)
            return Motion(offsetY: CGFloat(-amplitude * s), scaleX: 1 - k * s, scaleY: 1 + k * s)
        case .done:
            let period = 3.2                                         // slower, settled breath
            let theta = 2 * Double.pi * (t / period + phase01)
            let amplitude = 1.4 * scale                              // ~half amplitude
            let k = 0.0175
            let s = sin(theta)
            return Motion(offsetY: CGFloat(-amplitude * s), scaleX: 1 - k * s, scaleY: 1 + k * s)
        case .asleep:
            return Motion()
        }
    }

    /// Deterministic blink: a ~140ms window recurring on a seed-varied 3.5–7s period. False whenever
    /// there is no clock, under reduce-motion, or while asleep (the sleeping face never blinks).
    private var blinking: Bool {
        guard let t = time, !reduceMotion, status != .asleep else { return false }
        let period = 3.5 + Double(seed % 36) / 10.0                  // 3.5…7.0s
        let offset = phase01 * period
        let localPhase = (t + offset).truncatingRemainder(dividingBy: period)
        return localPhase < 0.14
    }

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

    /// Codex face: every glyph is native to the base critter font (Departure Mono verified via
    /// `CodexGlyphs`), so — unlike Claude's mixed-Menlo `faceText` — this is a single base-font
    /// `Text` with no glyph-font composition. Awake `⟨∂≈∂⟩`, blinking `⟨-≈-⟩`, asleep `⟨-∞-⟩`
    /// (infinity snore-loop; the sleeping face never blinks).
    private func codexFace(base: Font) -> Text {
        let lb = CodexGlyphs.lb, rb = CodexGlyphs.rb
        if status.usesSleepingFace { return Text("\(lb)-\(CodexGlyphs.sleepMouth)-\(rb)").font(base) }
        if blinking { return Text("\(lb)-\(CodexGlyphs.mouth)-\(rb)").font(base) }
        let eye = CodexGlyphs.eye
        return Text("\(lb)\(eye)\(CodexGlyphs.mouth)\(eye)\(rb)").font(base)
    }

    var body: some View {
        let base = TerrariumFonts.mono(15 * scale)
        let antenna: Text
        let face: Text
        let bodyLine: Text
        switch provider {
        case .claude:
            let glyph = FaceGlyphs.supportsMathGlyphs ? (TerrariumFonts.faceGlyphFont(15 * scale) ?? base) : base
            antenna = Text(" \\*/\n").font(base)                          // spark
            face = faceText(base: base, glyph: glyph)
            bodyLine = Text("\n |_|").font(base)                          // upright feet
        case .codex:
            antenna = Text("~*~\n").font(base)                            // wavy-armed spark
            face = codexFace(base: base)
            bodyLine = Text("\n/_\\").font(base)                          // splayed feet
        }
        let m = motion
        return Text("\(antenna)\(face)\(bodyLine)")
            .lineSpacing(1)
            .multilineTextAlignment(.center)
            .foregroundStyle(color.opacity(status.opacity))
            .fixedSize()
            .scaleEffect(x: m.scaleX, y: m.scaleY, anchor: .bottom)
            .offset(y: m.offsetY)
            .accessibilityHidden(true)
    }
}

/// A child (sub-agent): a whole little standing character at ~0.58 scale and ~0.75 opacity, drawn
/// the same critter colour — a single-prong cowlick antenna, a rounder wide-eyed parenthesis face
/// (no mouth, no blink), and a slim body line so it visibly stands. Pure function of an injected
/// clock `time`; `nil` (or reduce-motion) renders statically at rest.
struct ChildHead: View {
    let color: Color
    var scale: CGFloat = 1
    var seed: Int = 0
    var time: Double? = nil
    var provider: AgentProvider = .claude

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let childScale: CGFloat = 0.58

    private var phase01: Double { Double(seed % 1000) / 1000 }
    private var s: CGFloat { Self.childScale * scale }

    private struct Motion { var offsetX: CGFloat = 0; var offsetY: CGFloat = 0; var scaleX: CGFloat = 1; var scaleY: CGFloat = 1 }

    /// Childlike hop: a parabolic launch over the first half of a seed-varied 1.2–1.6s cycle, a rest
    /// for the remainder, a brief landing squash right at touchdown, and a small clamped horizontal
    /// wander. Neutral (grounded, no wander) when there is no clock or under reduce-motion.
    private var motion: Motion {
        guard let t = time, !reduceMotion else { return Motion() }
        let cycle = 1.2 + Double(seed % 5) * 0.1                     // 1.2…1.6s
        let localT = (t + phase01 * cycle).truncatingRemainder(dividingBy: cycle)
        let f = localT / cycle                                      // 0…1

        var offsetY: CGFloat = 0
        var scaleX: CGFloat = 1, scaleY: CGFloat = 1
        let hMax = (5 + CGFloat(seed % 3)) * s                       // 5–7pt * childScale
        if f < 0.5 {
            let p = f / 0.5
            offsetY = -hMax * 4 * CGFloat(p * (1 - p))                // parabola, peak at p = 0.5
        } else {
            let landWindow = 0.08
            let restFrac = f - 0.5
            if restFrac < landWindow {
                let decay = 1 - restFrac / landWindow                 // 1 at touchdown → 0
                scaleY = 1 - 0.1 * decay
                scaleX = 1 + 0.1 * decay
            }
        }

        let wMax = 2.5 * s                                            // ~2–3pt wander
        let cw = 3.0
        let rawX = wMax * CGFloat(sin(2 * Double.pi * (t / cw + phase01)))
        let offsetX = max(-wMax, min(wMax, rawX))                     // clamped, never crowds a neighbour

        return Motion(offsetX: offsetX, offsetY: offsetY, scaleX: scaleX, scaleY: scaleY)
    }

    private var childFace: Text {
        let base = TerrariumFonts.mono(15 * s)
        let glyph = FaceGlyphs.supportsMathGlyphs ? (TerrariumFonts.faceGlyphFont(15 * s) ?? base) : base
        let e = FaceGlyphs.empty
        func b(_ str: String) -> Text { Text(str).font(base) }
        func g(_ str: String) -> Text { Text(str).font(glyph) }
        let antennaLine = b("  *\n")                                  // single-prong cowlick, offset to one side
        let faceLine = Text("\(b("("))\(g(e))\(b(" "))\(g(e))\(b(")"))")   // ( ∅ ∅ ) — wide-eyed, no mouth
        let bodyLine = b("\n.-.")                                     // slim stance, narrower than |_|
        return Text("\(antennaLine)\(faceLine)\(bodyLine)")
    }

    /// Codex baby: no mixed-font composition needed (every glyph is native to the base critter
    /// font) — cowlick `"  ~"`, mouthless angle face `⟨∂ ∂⟩`, rounded cradle base `" \_/"`.
    private var codexChildFace: Text {
        let base = TerrariumFonts.mono(15 * s)
        let eye = CodexGlyphs.eye
        let antennaLine = Text("  ~\n").font(base)
        let faceLine = Text("\(CodexGlyphs.lb)\(eye) \(eye)\(CodexGlyphs.rb)").font(base)
        let bodyLine = Text("\n \\_/").font(base)
        return Text("\(antennaLine)\(faceLine)\(bodyLine)")
    }

    var body: some View {
        let m = motion
        let face = provider == .codex ? codexChildFace : childFace
        face
            .lineSpacing(1)
            .multilineTextAlignment(.center)
            .foregroundStyle(color.opacity(0.75))
            .fixedSize()
            .scaleEffect(x: m.scaleX, y: m.scaleY, anchor: .bottom)
            .offset(x: m.offsetX, y: m.offsetY)
            .accessibilityHidden(true)
    }
}

/// One-line compact face for menu-bar rows.
struct CritterRowGlyph: View {
    let color: Color
    var provider: AgentProvider = .claude
    var body: some View {
        let base = TerrariumFonts.mono(11)
        let face: Text
        switch provider {
        case .claude:
            let glyph = FaceGlyphs.supportsMathGlyphs ? (TerrariumFonts.faceGlyphFont(11) ?? base) : base
            let e = FaceGlyphs.empty, u = FaceGlyphs.union
            func b(_ s: String) -> Text { Text(s).font(base) }
            func g(_ s: String) -> Text { Text(s).font(glyph) }
            face = Text("\(b("{"))\(g(e))\(g(u))\(g(e))\(b("}"))")
        case .codex:
            let eye = CodexGlyphs.eye
            face = Text("\(CodexGlyphs.lb)\(eye)\(CodexGlyphs.mouth)\(eye)\(CodexGlyphs.rb)").font(base)
        }
        return face
            .foregroundStyle(color)
            .fixedSize()
            .accessibilityHidden(true)
    }
}
