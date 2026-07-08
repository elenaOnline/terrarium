import SwiftUI

/// Each environment publishes how many grid columns it spans (derived from its agent count).
struct EnvSpanColsKey: LayoutValueKey {
    static let defaultValue: Int = 1
}
extension View {
    func envSpanCols(_ n: Int) -> some View { layoutValue(key: EnvSpanColsKey.self, value: n) }
}

/// Places environments as rectangles on a fixed column grid, masonry-style: X snaps to `colWidth`
/// columns, and each panel drops into the leftmost span-wide window of columns whose current bottom
/// is lowest — so panels pack tight with no overlaps and no row-quantized dead gaps.
struct GridPackLayout: Layout {
    var colWidth: CGFloat = 208   // wide enough that a 1-column env header stays readable
    var spacing: CGFloat = 16

    private struct Placement { var x: CGFloat; var y: CGFloat; var w: CGFloat; var h: CGFloat }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let placements = pack(width: proposal.width ?? 900, subviews: subviews)
        let h = placements.map { $0.y + $0.h }.max() ?? 0
        return CGSize(width: proposal.width ?? 0, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let placements = pack(width: bounds.width, subviews: subviews)
        for (i, p) in placements.enumerated() where i < subviews.count {
            subviews[i].place(
                at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: p.w, height: p.h)
            )
        }
    }

    private func pack(width maxW: CGFloat, subviews: Subviews) -> [Placement] {
        guard maxW > 0 else { return [] }
        let pitchX = colWidth + spacing
        let boardCols = max(1, Int((maxW + spacing) / pitchX))
        var bottoms = [CGFloat](repeating: 0, count: boardCols)   // running bottom Y per column
        var placements: [Placement] = []

        for i in subviews.indices {
            let sc = min(boardCols, max(1, subviews[i][EnvSpanColsKey.self]))
            let w = CGFloat(sc) * colWidth + CGFloat(sc - 1) * spacing
            let h = subviews[i].sizeThatFits(ProposedViewSize(width: w, height: nil)).height

            // Leftmost window of `sc` consecutive columns whose max bottom is lowest.
            var bestCol = 0
            var bestY = CGFloat.greatestFiniteMagnitude
            for c in 0...(boardCols - sc) {
                var y: CGFloat = 0
                for cc in c..<(c + sc) { y = max(y, bottoms[cc]) }
                if y < bestY { bestY = y; bestCol = c }
            }
            placements.append(Placement(x: CGFloat(bestCol) * pitchX, y: bestY, w: w, h: h))
            let newBottom = bestY + h + spacing
            for cc in bestCol..<(bestCol + sc) { bottoms[cc] = newBottom }
        }
        return placements
    }
}
