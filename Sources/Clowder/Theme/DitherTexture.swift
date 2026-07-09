import SwiftUI
import AppKit

/// A fine ordered-dither band per environment tint — dense at the top, exhaling into isolated dots
/// with a zero-slope landing (no mid-panel seam). Rendered at @2x for Retina crispness and cached;
/// composited as plain source-over alpha (~50%) on top of the panel's tint.
enum DitherTexture {
    static let bandWidthPt: CGFloat = 256
    static let bandHeightPt: CGFloat = 460   // taller so multi-row panels stay textured, not half-empty

    private static var cache: [String: Image] = [:]
    private static var order: [String] = []          // insertion order, for eviction
    private static let cacheCap = 24                  // ~6 tints × 2 schemes × ~2 grains; ~1.8MB/entry → ≤~43MB transient, settles ~11MB
    private static let lock = NSLock()

    static func band(for tint: EnvTint, dark: Bool, cell: Int) -> Image {
        let key = "\(tint.rawValue)-\(dark)-\(cell)"
        lock.lock(); if let c = cache[key] { lock.unlock(); return c }; lock.unlock()
        let img = Image(nsImage: render(tint: tint, dark: dark, cell: cell))
        lock.lock()
        if cache[key] == nil {                          // re-check: another thread may have raced
            cache[key] = img; order.append(key)
            while order.count > cacheCap { cache.removeValue(forKey: order.removeFirst()) }
        }
        lock.unlock()
        return img
    }

    // 8×8 Bayer (0…63) → 64 threshold levels.
    private static let bayer: [[Int]] = [
        [0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26],
        [12, 44, 4, 36, 14, 46, 6, 38], [60, 28, 52, 20, 62, 30, 54, 22],
        [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
        [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21]
    ]

    private static func render(tint: EnvTint, dark: Bool, cell: Int) -> NSImage {
        let scale = 2                              // @2x device pixels
        let w = Int(bandWidthPt) * scale, h = Int(bandHeightPt) * scale
        let cols = w / cell, rows = h / cell
        let fadeEndPt = 430.0                      // fade to ~0 near the bottom of the taller band

        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return NSImage(size: NSSize(width: bandWidthPt, height: bandHeightPt)) }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))

        let pigment = NSColor(tint.glassPigment).usingColorSpace(.sRGB) ?? .gray
        let dot: NSColor = dark ? (pigment.blended(withFraction: 0.45, of: .white) ?? pigment) : pigment
        // Baked opaque; the user's live dither-opacity dial is applied at the view layer (DitherBand),
        // so the slider is instant and the cached texture never re-renders.
        let alpha: CGFloat = 1.0

        for cy in 0..<rows {
            let yPt = Double(cy * cell) / Double(scale)
            let density = 0.66 * pow(max(0.0, 1.0 - yPt / fadeEndPt), 1.7)
            if density <= 0 { continue }
            for cx in 0..<cols {
                let threshold = (Double(bayer[cx % 8][cy % 8]) + 0.5) / 64.0
                guard density > threshold else { continue }
                ctx.setFillColor(red: dot.redComponent, green: dot.greenComponent,
                                 blue: dot.blueComponent, alpha: alpha)
                ctx.fill(CGRect(x: cx * cell, y: h - (cy + 1) * cell, width: cell, height: cell))
            }
        }
        guard let cg = ctx.makeImage() else { return NSImage(size: NSSize(width: bandWidthPt, height: bandHeightPt)) }
        return NSImage(cgImage: cg, size: NSSize(width: bandWidthPt, height: bandHeightPt))
    }
}

/// The dither band: a fixed-height strip tiled horizontally to a given width, top-anchored.
/// The caller sizes it inside a GeometryReader-bounded panel so it can never inflate panel height.
struct DitherBand: View {
    let tint: EnvTint
    let width: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ditherOpacity) private var ditherOpacity
    @Environment(\.ditherBlur) private var ditherBlur
    @Environment(\.ditherGrain) private var ditherGrain

    var body: some View {
        let cell = min(6, max(2, Int(ditherGrain.rounded()) + 1))   // grain 1…5 → cell 2…6; grain 2 → 3 (today)
        band(cell: cell)
            .opacity(ditherOpacity)   // live 0…100% dial
            .allowsHitTesting(false)
    }

    // Branches so a blur modifier is only ever in the tree when ditherBlur > 0 — at the default of 0,
    // `.blur(radius: 0)` still allocates a live offscreen pass, so this avoids it entirely rather than
    // relying on the compositor to no-op a zero-radius blur.
    @ViewBuilder
    private func band(cell: Int) -> some View {
        let tiled = DitherTexture.band(for: tint, dark: scheme == .dark, cell: cell)
            .resizable(resizingMode: .tile)
            .interpolation(.none)
            .frame(width: max(1, width), height: DitherTexture.bandHeightPt, alignment: .top)
        if ditherBlur > 0 {
            tiled.blur(radius: ditherBlur * 4)   // 1 → 4pt radius, exactly as before
        } else {
            tiled
        }
    }
}
