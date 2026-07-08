import SwiftUI

/// A Claude — three monospace lines: spark antenna, math face, `|_|` body, all one colour.
/// Blinks awake; sleeps when idle.
struct CritterView: View {
    let status: AgentStatus
    let color: Color
    var ink: Color? = nil   // accepted for call-site compatibility; the critter is drawn one colour
    var scale: CGFloat = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blinking = false

    private var face: String {
        if status.usesSleepingFace { return FaceGlyphs.asleep }
        if blinking { return "{-\(FaceGlyphs.union)-}" }
        return FaceGlyphs.awake
    }

    var body: some View {
        Text(" \\*/\n\(face)\n |_|")
            .font(TerrariumFonts.mono(15 * scale))
            .lineSpacing(1)
            .multilineTextAlignment(.center)
            .foregroundStyle(color.opacity(status.opacity))
            .fixedSize()
            .accessibilityHidden(true)
            .task(id: blinkEnabled) { await blinkLoop() }
    }

    private var blinkEnabled: Bool { !reduceMotion && status != .asleep }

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
struct ChildHead: View {
    let color: Color
    var scale: CGFloat = 1
    var body: some View {
        Text(FaceGlyphs.child)
            .font(TerrariumFonts.mono(11 * scale))
            .foregroundStyle(color.opacity(0.75))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// One-line compact face for menu-bar rows.
struct CritterRowGlyph: View {
    let color: Color
    var body: some View {
        Text(FaceGlyphs.awake)
            .font(TerrariumFonts.mono(11))
            .foregroundStyle(color)
            .fixedSize()
            .accessibilityHidden(true)
    }
}
