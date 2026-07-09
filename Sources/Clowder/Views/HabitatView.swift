import SwiftUI
import UniformTypeIdentifiers

private extension UTType {
    /// The env-CARD reorder drag payload's type identifier — deliberately distinct from the tile-drag
    /// payload (a `sessionId` dragged as plain `.text`) so an env-reorder drag and a tile-reorder drag
    /// can never cross-trigger each other's drop target. This app declares no `UTExportedTypeDeclarations`
    /// in its Info.plist, so `UTType(exportedAs:)` would be the wrong tool here; `UTType(_:)`'s
    /// documented "dynamic type" fallback for an undeclared identifier is exactly what's wanted for a
    /// private, same-process-only drag type that never needs system-wide registration.
    static var envReorder: UTType { UTType("net.maherfamily.terrarium.env-path") ?? .item }
}

/// A communal environment: a translucent tinted-glass panel that occupies a rectangle on the board grid.
/// Header rides a frosted bar (bottle glyph · name · ×count · path · colour menu).
///
/// Phase 3b wires manual layout gestures on top of Phase 3a's data spine: tile drag-to-reorder
/// (within this env only), a trailing-edge resize handle, and reset-to-auto. This view never talks
/// to `AgentStore` directly — the effective column span (`cols`) arrives as a plain value and every
/// mutation/interaction hook arrives as a closure built by `BoardView`'s `EnvPanel` wrapper, so the
/// equatable-panel perf optimization (which keeps those closures out of `EnvPanel`'s `==`) survives.
struct HabitatView: View {
    let env: Habitat
    let now: Date
    var isCollapsed: Bool = false
    /// Effective grid-column span for this env, computed by the caller: `store.board.manualSpan(for:)`
    /// when a manual override is set, else `HabitatView.columns(env.count)`. Drives both the
    /// `envSpanCols` layout value (collapsed still forces 1) and the row-chunking width.
    var cols: Int
    var onRename: (Agent, String?) -> Void
    var onToggleCollapse: () -> Void = {}
    var onHoverChange: (Agent, Bool) -> Void
    var onPickTint: (EnvTint) -> Void
    /// Commits a full reordered `sessionId` list for this env's tiles (tile drag-and-drop).
    var onReorderTiles: ([String]) -> Void = { _ in }
    /// Commits (or, with `nil`, clears) a manual column-span override for this env (resize handle).
    var onSetSpan: (Int?) -> Void = { _ in }
    /// Clears this env's manual span + tile-order overrides, reverting it to automatic layout.
    var onResetEnv: () -> Void = {}
    /// Call when a drag/resize gesture begins, suspending the store's refresh timer.
    var onBeginInteraction: () -> Void = {}
    /// Call when the gesture ends, running exactly one suspended refresh if one was requested.
    var onEndInteraction: () -> Void = {}
    /// Commits an env-CARD reorder drop: called with the dragged env's `path` when an env-reorder
    /// payload is dropped on THIS env's header. The caller (`BoardView`'s `EnvPanel`) binds this to
    /// `store.reorderEnvs(_:toPositionOf:inSection:)` with this env already baked in as the target —
    /// see that call site for why it's safe to bake `env.path` (a stable id) into the closure but not
    /// a snapshot of sibling order. No-op default so contexts with no per-section env order (the
    /// asleep drawer) can simply leave it unwired.
    var onDropEnv: (String) -> Void = { _ in }
    /// Clears this env's SECTION's manual env-CARD order (every env in the section, not just this
    /// one) — wired to the "Reset environment order" context-menu item. No-op default, same reasoning.
    var onResetEnvOrder: () -> Void = {}
    /// Reports a transient resize-drag preview span up to `BoardView` (`nil` when not resizing), which
    /// holds it in `resizePreview` and feeds it back through `effectiveSpan(for:)` so the masonry
    /// re-packs live and truthfully during the drag — see `resizeDrag` below and `BoardView`'s
    /// `effectiveSpan(for:)`.
    var onResizePreview: (Int?) -> Void = { _ in }

    @Environment(\.palette) private var palette
    @Environment(\.glassOpacity) private var glassOpacity

    /// Live-drag insertion target, shown only while a same-env tile drop is being tracked.
    @State private var isDropTargeted = false
    /// Live-drag insertion target for an env-CARD reorder drop, tracked separately from the tile
    /// drop's `isDropTargeted` (distinct gestures, distinct payload types — see `UTType.envReorder`).
    @State private var isEnvDropTargeted = false
    /// True for the duration of a resize-grip drag; used only to fire `onBeginInteraction()` once per
    /// drag and to capture `dragStartSpan`, not to drive any view-local ghost (there is none anymore —
    /// see `resizeDrag`).
    @State private var isResizing = false
    /// The effective span at the moment a resize drag began, captured once so the live delta is always
    /// measured from a fixed baseline — NOT from `effectiveCols`, which itself changes mid-drag once
    /// `BoardView` feeds the preview span back down through `cols`. Reading the live (already-updated)
    /// `effectiveCols` as the baseline would make each drag event compound on top of the last preview
    /// instead of the drag's total translation, causing a runaway span.
    @State private var dragStartSpan: Int = 1

    /// Grid columns the environment spans (also the tiles-per-row): one column per agent, capped at
    /// 5 and floored at 1, so 1–5 agents are always a single row and larger environments grow in rows
    /// instead of getting artificially wider or squarer. This is the *fallback* BoardView uses when no
    /// manual span override is set; the effective value actually driving this view is `cols` above.
    static func columns(_ count: Int) -> Int { max(1, min(5, count)) }

    /// Defensive floor: `cols` ultimately traces back to a user-editable `manuallayout.json` value, so
    /// don't let a corrupt/zero override crash `stride(by:)` below.
    private var effectiveCols: Int { max(1, cols) }

    /// The board pitch (`colWidth` 208 + `spacing` 16 from `GridPackLayout`) — one column of resize
    /// drag translates to one column of span delta.
    private let colPitch: CGFloat = 224
    /// A sane ceiling on a manually-set span, independent of `GridPackLayout`'s own render-time clamp
    /// (to the board's *actual current* column count, which this view has no way to know) — so a
    /// stored override can never be absurd even on a very wide board. Never below 1 (enforced below).
    private let maxSpan = 8

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: TerraGeometry.envRadius, style: .continuous) }

    /// Agents chunked into rows of `effectiveCols`. A NON-lazy grid so the panel reports an exact
    /// height to the custom GridPackLayout (LazyVGrid misreports height inside a Layout and stretches
    /// panels).
    private var rows: [[Agent]] {
        stride(from: 0, to: env.agents.count, by: effectiveCols).map {
            Array(env.agents[$0..<min($0 + effectiveCols, env.agents.count)])
        }
    }

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(panel)
            .overlay(alignment: .trailing) { resizeGrip }
            // Collapsed envs tuck down to a compact single-column chip; expanded envs span by the
            // effective (manual-or-auto) column count.
            .envSpanCols(isCollapsed ? 1 : effectiveCols)
            .contextMenu {
                Button(isCollapsed ? "Expand" : "Collapse to name") { onToggleCollapse() }
                Menu("Environment colour") {
                    ForEach(EnvTint.allCases, id: \.self) { tint in
                        Button { onPickTint(tint) } label: {
                            Label(tint.displayName, systemImage: env.tint == tint ? "checkmark.circle.fill" : "circle.fill")
                        }
                    }
                }
                Divider()
                Button("Reset layout to auto") { onResetEnv() }
                Button("Reset environment order") { onResetEnvOrder() }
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
                rowsArea
            }
        }
    }

    /// The tile grid: rows of `AgentTileView`s, each draggable, dropped onto a container that
    /// computes the target cell from the drop location and commits a reordered `sessionId` list.
    /// Constrained to this env only — a dropped id absent from `env.agents` is a silent no-op (see
    /// `commitDrop`), so a cross-env move (which would imply relocating a session on disk) never
    /// happens and no foreign drop target is ever shown.
    private var rowsArea: some View {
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
                        .onDrag { NSItemProvider(object: agent.sessionId as NSString) }
                    }
                    ForEach(0..<(effectiveCols - row.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
        .background(
            // A GeometryReader read as a *background* (never as the primary content) so it's always
            // proposed the rows VStack's own resolved size and can never itself dictate — let alone
            // inflate — the panel's measured height; it exists purely to read `geo.size` for the
            // drop-cell math below. `onDrop`'s `(providers, location)` closure already hands back a
            // point local to the view it's attached to, so no named coordinate space is needed to
            // make the drop location local.
            GeometryReader { geo in
                Color.clear
                    .onDrop(of: [.text], isTargeted: $isDropTargeted) { providers, location in
                        handleDrop(providers: providers, location: location, areaSize: geo.size)
                    }
            }
        )
        // `isTargeted` is the self-balancing bracket: it's guaranteed to settle back to `false`
        // whenever the drag leaves this view or the session ends — whether the drop was accepted,
        // ignored (foreign id) or the user let go somewhere else entirely — so this can never leave
        // the store's `isInteracting` stuck `true` the way bracketing on `onDrag`'s fire-and-forget
        // closure (which has no matching "drag ended" callback) could.
        .onChange(of: isDropTargeted) { _, targeted in
            if targeted { onBeginInteraction() } else { onEndInteraction() }
        }
    }

    /// Computes the target cell from `location` (local to `rowsArea`) and, if `sessionId` belongs to
    /// this env, commits a reordered tile list. A dropped id this env doesn't recognize is ignored.
    private func handleDrop(providers: [NSItemProvider], location: CGPoint, areaSize: CGSize) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { reading, _ in
            guard let sessionId = reading as? String else { return }
            DispatchQueue.main.async {
                commitDrop(sessionId: sessionId, location: location, areaSize: areaSize)
            }
        }
        return true
    }

    private func commitDrop(sessionId: String, location: CGPoint, areaSize: CGSize) {
        var order = env.agents.map(\.sessionId)
        guard let currentIndex = order.firstIndex(of: sessionId) else { return }   // not this env: no-op

        let rowCount = max(1, rows.count)
        let colPitch = max(areaSize.width, 1) / CGFloat(effectiveCols)
        let rowPitch = max(areaSize.height, 1) / CGFloat(rowCount)
        let col = min(max(Int(location.x / colPitch), 0), effectiveCols - 1)
        let row = min(max(Int(location.y / rowPitch), 0), rowCount - 1)
        let cell = min(max(row * effectiveCols + col, 0), env.count)

        order.remove(at: currentIndex)
        let insertionIndex = min(cell, order.count)
        order.insert(sessionId, at: insertionIndex)
        onReorderTiles(order)
    }

    // MARK: - resize handle

    /// A slim trailing-edge grip, multi-agent panels only: dragging it reports a live preview span up
    /// to `BoardView` via `onResizePreview`, which feeds it back into this env's `cols` so the panel
    /// (and the whole masonry around it) resizes and re-packs LIVE — what you see during the drag is
    /// exactly the real result, not a free-floating, disproportionate ghost. Commits once, on release,
    /// via `onSetSpan`; the preview is cleared right after so the committed (persisted) span takes over
    /// as `cols` with no visible jump.
    @ViewBuilder
    private var resizeGrip: some View {
        if env.count > 1 && !isCollapsed {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(palette.line)
                .frame(width: 3, height: 28)
                .padding(.horizontal, 5)
                .contentShape(Rectangle().inset(by: -6))
                .gesture(resizeDrag)
                .help("Drag to resize · double-click to reset")
                .onTapGesture(count: 2) { onSetSpan(nil) }
        }
    }

    private var resizeDrag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if !isResizing {
                    isResizing = true
                    dragStartSpan = effectiveCols
                    onBeginInteraction()
                }
                let delta = Int((value.translation.width / colPitch).rounded())
                onResizePreview(min(maxSpan, max(1, dragStartSpan + delta)))
            }
            .onEnded { value in
                let delta = Int((value.translation.width / colPitch).rounded())
                onSetSpan(min(maxSpan, max(1, dragStartSpan + delta)))
                onResizePreview(nil)
                isResizing = false
                onEndInteraction()
            }
    }

    /// Header bar: the bottle glyph (its own `Button`, collapse-toggle only) plus the name/path label,
    /// which is otherwise inert — repurposed below as the env-CARD reorder drag source *and* drop
    /// target, kept deliberately separate from the bottle `Button` so dragging never steals its tap.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: onToggleCollapse) {
                BottleIcon(size: 13, color: env.tint.creatureInk)
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Expand environment" : "Collapse to name")
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            headerLabel
                .opacity(isEnvDropTargeted ? 0.55 : 1)
                .contentShape(Rectangle())
                .onDrag {
                    let provider = NSItemProvider()
                    provider.registerDataRepresentation(forTypeIdentifier: UTType.envReorder.identifier, visibility: .all) { completion in
                        completion(Data(env.path.utf8), nil)
                        return nil
                    }
                    return provider
                }
                .onDrop(of: [UTType.envReorder], isTargeted: $isEnvDropTargeted) { providers in
                    handleEnvDrop(providers: providers)
                }
                .help("Drag to reorder environments")
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .headerBarGlass(palette)
        // Mirrors `rowsArea`'s tile-drop bracket: `isTargeted` is guaranteed to settle back to `false`
        // whether the drop was accepted, ignored, or the user let go elsewhere, so this can never leave
        // `isInteracting` stuck the way an unmatched `onDrag` fire-and-forget closure could.
        .onChange(of: isEnvDropTargeted) { _, targeted in
            if targeted { onBeginInteraction() } else { onEndInteraction() }
        }
    }

    private var headerLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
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
    }

    /// Resolves a dropped env-CARD reorder payload and, unless it's this env being dropped on itself,
    /// hands the dragged `env.path` to `onDropEnv` — which the caller has bound to move it to sit at
    /// *this* env's current position within their shared section. A foreign/stale payload (no matching
    /// representation) is a silent no-op, mirroring `handleDrop`'s tile-drop shape.
    private func handleEnvDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.envReorder.identifier) { data, _ in
            guard let data, let draggedPath = String(data: data, encoding: .utf8), draggedPath != env.path else { return }
            DispatchQueue.main.async { onDropEnv(draggedPath) }
        }
        return true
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
    }
}
