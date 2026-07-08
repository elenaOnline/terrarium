import SwiftUI

/// A little terrarium bottle with a sprout inside — the environment "home" glyph (replaces the house).
struct BottleIcon: View {
    var size: CGFloat = 13
    var color: Color

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            let neckW = w * 0.34
            var bottle = Path()
            bottle.move(to: CGPoint(x: w/2 - neckW/2, y: h * 0.08))
            bottle.addLine(to: CGPoint(x: w/2 - neckW/2, y: h * 0.28))
            bottle.addQuadCurve(to: CGPoint(x: w * 0.13, y: h * 0.56), control: CGPoint(x: w * 0.15, y: h * 0.34))
            bottle.addQuadCurve(to: CGPoint(x: w/2, y: h * 0.96), control: CGPoint(x: w * 0.12, y: h * 0.95))
            bottle.addQuadCurve(to: CGPoint(x: w * 0.87, y: h * 0.56), control: CGPoint(x: w * 0.88, y: h * 0.95))
            bottle.addQuadCurve(to: CGPoint(x: w/2 + neckW/2, y: h * 0.28), control: CGPoint(x: w * 0.85, y: h * 0.34))
            bottle.addLine(to: CGPoint(x: w/2 + neckW/2, y: h * 0.08))
            bottle.closeSubpath()  // the lip across the neck opening
            ctx.stroke(bottle, with: .color(color), lineWidth: 1.2)

            // sprout: stem + two leaves
            var stem = Path()
            stem.move(to: CGPoint(x: w/2, y: h * 0.82))
            stem.addLine(to: CGPoint(x: w/2, y: h * 0.55))
            ctx.stroke(stem, with: .color(color.opacity(0.85)), lineWidth: 1)
            let leafL = Path(ellipseIn: CGRect(x: w * 0.30, y: h * 0.55, width: w * 0.20, height: w * 0.12))
            let leafR = Path(ellipseIn: CGRect(x: w * 0.50, y: h * 0.60, width: w * 0.20, height: w * 0.12))
            ctx.fill(leafL, with: .color(color.opacity(0.7)))
            ctx.fill(leafR, with: .color(color.opacity(0.7)))
        }
        .frame(width: size, height: size * 1.15)
        .accessibilityHidden(true)
    }
}
