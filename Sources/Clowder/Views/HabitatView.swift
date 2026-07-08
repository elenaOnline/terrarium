import SwiftUI

/// A communal environment: a translucent tinted-glass panel that occupies a rectangle on the board grid.
/// Header rides a frosted bar (bottle glyph · name · ×count · path · colour menu).
struct HabitatView: View {
    let env: Habitat
    let now: Date
    var isCollapsed: Bool = false
    var onRename: (Agent, String?) -> Void
    var onToggleCollapse: () -> Void = {}
    var onHoverChange: (Agent, Bool) -> Void
    var onPickTint: (EnvTint) -> Void

    @Environment(\.palette) private var palette
    @Environment(\.glassOpacity) private var glassOpacity

    /// Grid columns the environment spans (also the tiles-per-row): one column per agent, capped at
    /// 5 and floored at 1, so 1–5 agents are always a single row and larger environments grow in rows
    /// instead of getting artificially wider or squarer.
    static func columns(_ count: Int) -> Int { max(1, min(5, count)) }
    private var cols: Int { Self.columns(env.count) }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: TerraGeometry.envRadius, style: .continuous) }

    /// Agents chunked into rows of `cols`. A NON-lazy grid so the panel reports an exact height to
    /// the custom GridPackLayout (LazyVGrid misreports height inside a Layout and stretches panels).
    private var rows: [[Agent]] {
        stride(from: 0, to: env.agents.count, by: cols).map {
            Array(env.agents[$0..<min($0 + cols, env.agents.count)])
        }
    }

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(panel)
            // Collapsed envs tuck down to a compact single-column chip; expanded envs span by count.
            .envSpanCols(isCollapsed ? 1 : cols)
            .contextMenu {
                Button(isCollapsed ? "Expand" : "Collapse to name") { onToggleCollapse() }
                Menu("Environment colour") {
                    ForEach(EnvTint.allCases, id: \.self) { tint in
                        Button { onPickTint(tint) } label: {
                            Label(tint.displayName, systemImage: env.tint == tint ? "checkmark.circle.fill" : "circle.fill")
                        }
                    }
                }
                Button("Reveal in Finder") { AgentActions.revealFolder(env.path) }
                Button("Copy Folder Path") { AgentActions.copy(env.path) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if isCollapsed {
            header
        } else {
            VStack(alignment: .leading, spacing: 10) {
                header
                VStack(spacing: 12) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: TerraGeometry.agentGap) {
                            ForEach(row) { agent in
                                AgentTileView(
                                    agent: agent, tint: env.tint, now: now,
                                    onRename: { onRename(agent, $0) },
                                    onHoverChange: { onHoverChange(agent, $0) }
                                )
                                .frame(maxWidth: .infinity)
                            }
                            ForEach(0..<(cols - row.count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: onToggleCollapse) {
                BottleIcon(size: 13, color: env.tint.creatureInk)
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Expand environment" : "Collapse to name")
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(env.name)
                        .font(TerrariumFonts.redactionName(15))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1).truncationMode(.tail)
                        .layoutPriority(1)
                    if env.count > 1 {
                        Text("×\(env.count)")
                            .font(TerrariumFonts.mono(11))
                            .foregroundStyle(palette.faint)
                    }
                }
                Text(Pretty.shortPath(env.path, keep: 3))
                    .font(TerrariumFonts.mono(10))
                    .foregroundStyle(env.tint.creatureInk)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .headerBarGlass(palette)
    }

    /// Glass-first panel: a translucent material (the desk/wallpaper reads through) carrying a faint
    /// tint background with the dither composited at ~50% on top.
    private var panel: some View {
        let dark = palette.isDark
        // Primary is a single shape-fill (measures small, fills the backed content size). The tint and
        // dither hang as overlays masked to the shape, so the maxHeight:.infinity dither can never
        // inflate the panel's measured height (which was stretching small panels in the grid).
        // GeometryReader bounds the dither to the actual panel size (content-sized when used as a
        // background) so its fixed band + top-anchoring can never inflate the panel height.
        return GeometryReader { geo in
            ZStack(alignment: .top) {
                shape.fill(.ultraThinMaterial.opacity(glassOpacity))
                shape.fill(env.tint.ground.opacity(dark ? 0.22 : 0.30))
                DitherBand(tint: env.tint, width: geo.size.width)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipShape(shape)
        }
        .overlay(
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(dark ? 0.14 : 0.6), env.tint.glassPigment.opacity(0.30)],
                               startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .shadow(color: dark ? .black.opacity(0.5) : palette.shadow.opacity(0.18), radius: dark ? 24 : 18, y: dark ? 14 : 11)
        .shadow(color: palette.shadow.opacity(dark ? 0 : 0.08), radius: 3, y: 2)
    }
}
