import SwiftUI

/// Toggles selection for a tapped tile's agent id: selects it if not already selected, clears it if
/// it already is. A closure wrapper (not `AgentStore` itself) captures the store, so threading this
/// through `EnvironmentValues` never gives a tile an `@EnvironmentObject` on the whole store — which
/// would resubscribe every tile to every scan publish and undo the perf pass.
struct SelectAgentAction {
    let toggle: (String) -> Void
    func callAsFunction(_ id: String) { toggle(id) }
}

private struct SelectedAgentIDKey: EnvironmentKey {
    static let defaultValue: String? = nil
}
private struct SelectAgentActionKey: EnvironmentKey {
    static let defaultValue = SelectAgentAction { _ in }
}
extension EnvironmentValues {
    /// The currently-selected agent's `sessionId` (ephemeral; drives the detail drawer + a tile's
    /// selection ring). Injected once at `BoardView`'s content root from `AgentStore.selectedAgentID`.
    var selectedAgentID: String? {
        get { self[SelectedAgentIDKey.self] }
        set { self[SelectedAgentIDKey.self] = newValue }
    }
    /// Toggle-select a given agent id. Injected once at `BoardView`'s content root.
    var selectAgentAction: SelectAgentAction {
        get { self[SelectAgentActionKey.self] }
        set { self[SelectAgentActionKey.self] = newValue }
    }
}

/// The full board: a glassy-white desk holding a bento of environments, with a fixed wordmark
/// header, a floating hover popover, a leading detail drawer, and the sleeping environments tucked
/// into a disclosure.
struct BoardView: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredID: String?
    @State private var showAsleep = false
    @State private var showDisplay = false
    /// Each section's last-measured height (caption + grid), keyed by `parentDir` — the "pitch" used
    /// to convert a section-reorder drag's vertical translation into a slot delta. Phase 3b, view-local.
    @State private var sectionHeights: [String: CGFloat] = [:]
    /// Transient live-resize preview: the one env currently being resized (by `path`) and its
    /// in-progress span. `nil` whenever no resize grip is being dragged. `effectiveSpan(for:)` returns
    /// this in place of the stored/auto span for the matching env, so the masonry re-packs LIVE and
    /// truthfully during the drag; never persisted itself (only the final span is, via `onSetSpan`).
    @State private var resizePreview: (path: String, span: Int)?

    private var palette: Palette { Palette(scheme: colorScheme) }

    var body: some View {
        ZStack {
            desk
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
                // `now` is the last accepted snapshot's scannedAt (via BoardModel) — it advances
                // exactly when a real publish happens, with no board-wide standing clock forcing a
                // full re-evaluation between scans.
                content(now: store.board.now)
            }
            // A floating overlay layer, never a split view: it claims no board width, so the
            // masonry underneath never reflows and GridPackLayout never re-packs when it opens or
            // closes.
            drawerLayer
        }
        .environment(\.palette, palette)
        .environment(\.ditherOpacity, store.ditherOpacity)
        .environment(\.glassOpacity, store.glassOpacity)
        .environment(\.ditherBlur, store.ditherBlur)
        .environment(\.ditherGrain, store.ditherGrain)
        .environment(\.selectedAgentID, store.selectedAgentID)
        .environment(\.selectAgentAction, SelectAgentAction { id in
            if store.selectedAgentID == id { store.clearSelection() } else { store.select(id) }
        })
        .animation(drawerAnimation, value: store.selectedAgentID != nil)
        .frame(minWidth: 520, minHeight: 460)
        .preferredColorScheme(forcedScheme)
        .onExitCommand { clearSelectionIfNeeded() }   // Escape cancels the selection/drawer.
        .background(
            // Backup cancel path (some window/focus states don't route onExitCommand).
            Button("Close Drawer") { clearSelectionIfNeeded() }
                .keyboardShortcut(.cancelAction)
                .hidden()
                .accessibilityHidden(true)
        )
    }

    // MARK: detail drawer

    @ViewBuilder
    private var drawerLayer: some View {
        if store.selectedAgentID != nil {
            scrim
            AgentDetailDrawer(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .transition(drawerTransition)
                .zIndex(5)
        }
    }

    /// A very faint wash between the board and the drawer — decorative only (`allowsHitTesting(false)`)
    /// so it never blocks a tap on a tile elsewhere on the board.
    private var scrim: some View {
        Rectangle()
            .fill(palette.shadow.opacity(colorScheme == .dark ? 0.24 : 0.08))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .transition(.opacity)
            .zIndex(4)
    }

    private var drawerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
    }
    private var drawerAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.3, dampingFraction: 0.86)
    }

    private func clearSelectionIfNeeded() {
        if store.selectedAgentID != nil { store.clearSelection() }
    }

    /// Test hook: `CLOWDER_FORCE_SCHEME=dark|light` pins the appearance for screenshots.
    private var forcedScheme: ColorScheme? {
        switch ProcessInfo.processInfo.environment["CLOWDER_FORCE_SCHEME"] {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    private var desk: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: palette.deskTop, location: 0),
                .init(color: palette.deskMid, location: 0.40),
                .init(color: palette.deskBottom, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            DeskDots(color: palette.deskDot)
            RadialGradient(colors: [palette.deskBloom, .clear],
                           center: UnitPoint(x: 0.86, y: 0.12), startRadius: 0, endRadius: 640)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        // Bottommost layer in the ZStack, so any tile/scroll-content tap consumes the click first —
        // only a click on genuinely empty desk clears the selection.
        .onTapGesture { clearSelectionIfNeeded() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text("Terrarium")
                    .font(TerrariumFonts.redactionWordmark(46))
                    .foregroundStyle(palette.ink)
                Text("\(store.board.agentCount) agents · \(store.board.environmentCount) environments")
                    .font(TerrariumFonts.mono(11))
                    .foregroundStyle(palette.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            sleepControls
            appearanceButton
            runningPill
            refreshButton
        }
    }

    /// How far back sleeping Claudes are shown (1–7 days), with the "hide sleeping" toggle underneath.
    private var sleepControls: some View {
        let days = Int(store.sleepLookbackDays)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "moon.zzz.fill").font(.system(size: 12)).foregroundStyle(palette.graphite)
                Slider(value: $store.sleepLookbackDays, in: 1...7, step: 1)
                    .frame(width: 104)
                    .tint(palette.indigo)
                Text("\(days)d")
                    .font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                    .frame(width: 20, alignment: .leading)
            }
            .help("How far back to show sleeping agents")
            Toggle(isOn: $store.hideStaleSleepers) {
                Text("hide sleeping").font(TerrariumFonts.mono(10)).foregroundStyle(palette.faint)
            }
            .toggleStyle(.switch).controlSize(.mini).tint(palette.indigo)
            .help("Hide agents idle longer than \(days) day\(days == 1 ? "" : "s") — even inside a live environment")
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.line).frame(width: 1, height: 34).offset(x: 9)
        }
        .padding(.trailing, 5)
    }

    /// Appearance dials: dither opacity and global glass opacity, in a small popover.
    private var appearanceButton: some View {
        Button { showDisplay.toggle() } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.plain).foregroundStyle(palette.graphite).help("Glass & dither")
        .popover(isPresented: $showDisplay, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Appearance").font(TerrariumFonts.redactionName(15)).foregroundStyle(palette.ink)
                opacityRow("Dither", value: $store.ditherOpacity)
                opacityRow("Dither blur", value: $store.ditherBlur)
                sizeRow("Dither size", value: $store.ditherGrain)
                opacityRow("Glass", value: $store.glassOpacity)
            }
            .padding(18).frame(width: 250)
        }
    }

    private func opacityRow(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%")
                    .font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint)
            }
            Slider(value: value, in: 0...1).tint(palette.indigo)
        }
    }

    private func sizeRow(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded()))").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint)
            }
            Slider(value: value, in: 1...5, step: 1).tint(palette.indigo)
        }
    }

    private var runningPill: some View {
        HStack(spacing: 6) {
            Circle().fill(palette.running).frame(width: 7, height: 7)
            Text("\(store.board.runningCount) running")
                .font(TerrariumFonts.mono(11)).foregroundStyle(palette.graphite)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(palette.wash, in: Capsule())
    }

    private var refreshButton: some View {
        Button { Task { await store.refresh() } } label: {
            Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.plain).foregroundStyle(palette.graphite).help("Refresh")
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                if !store.hasLoaded {
                    centered { ProgressView().controlSize(.small); Text("gathering your agents…").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint) }
                } else if store.board.parentGroups.isEmpty && store.board.asleepEnvs.isEmpty {
                    centered { CritterView(status: .asleep, color: palette.faint, scale: 1.4); Text("No agents have moved in yet.").font(TerrariumFonts.serif(15)).foregroundStyle(palette.ink); Text("Start a Claude Code or Codex session and they'll appear here.").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint) }
                } else if store.board.parentGroups.isEmpty {
                    centered { Text("The terrarium is quiet.").font(TerrariumFonts.serif(15)).foregroundStyle(palette.ink); Text("No agents are out right now.").font(TerrariumFonts.mono(11)).foregroundStyle(palette.faint) }
                } else {
                    // One grid per parent directory, each under a caption — so the grouping is visible.
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(store.board.parentGroups, id: \.key) { group in
                            VStack(alignment: .leading, spacing: 9) {
                                sectionCaption(for: group.key)
                                if !store.board.isSectionCollapsed(group.key) {
                                    GridPackLayout {
                                        ForEach(group.envs) { env in
                                            EnvPanel(
                                                env: env, cols: effectiveSpan(for: env),
                                                isCollapsed: store.isCollapsed(env), now: now,
                                                store: store, onHover: handleHover,
                                                onReorderEnvDrop: { draggedPath in
                                                    store.reorderEnvs(draggedPath, toPositionOf: env.path, inSection: group.key)
                                                },
                                                onResetEnvOrder: { store.resetSectionEnvsToAuto(group.key) },
                                                onResizePreview: { setResizePreview($0, for: env) })
                                                .equatable()
                                                // Layout value MUST be outside `.equatable()`: an
                                                // EquatableView blocks the `.envSpanCols` set inside
                                                // HabitatView from reaching GridPackLayout, which then
                                                // reads the default span (1) and packs wide panels into
                                                // one column → they render full-width and overlap.
                                                .envSpanCols(store.isCollapsed(env) ? 1 : effectiveSpan(for: env))
                                        }
                                    }
                                }
                            }
                            .background(
                                GeometryReader { geo in
                                    Color.clear
                                        .onAppear { sectionHeights[group.key] = geo.size.height }
                                        .onChange(of: geo.size.height) { _, newHeight in
                                            sectionHeights[group.key] = newHeight
                                        }
                                }
                            )
                        }
                    }
                }
                if !store.board.asleepEnvs.isEmpty { asleepDisclosure(now: now) }
            }
            .padding(.horizontal, 22).padding(.bottom, 26)
        }
        .scrollIndicators(.hidden)
        .overlayPreferenceValue(HoverAnchorKey.self) { anchors in
            GeometryReader { geo in
                // Suppress the hover popover for the selected tile — the drawer and popover should
                // never describe the same agent at once.
                if let id = hoveredID, id != store.selectedAgentID, let anchor = anchors[id], let agent = agent(for: id) {
                    AgentPopover(agent: agent, now: now)
                        .environment(\.palette, palette)
                        .position(popoverPosition(for: geo[anchor], in: geo.size))
                        .transition(.scale(scale: 0.96, anchor: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: hoveredID)
        }
    }

    @ViewBuilder
    private func asleepDisclosure(now: Date) -> some View {
        let sleepers = store.board.asleepEnvs.flatMap(\.agents).count
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showAsleep.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showAsleep ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    Text("sleeping · \(store.board.asleepEnvs.count) environments · \(sleepers) agents").font(TerrariumFonts.mono(11))
                }.foregroundStyle(palette.faint)
            }.buttonStyle(.plain)
            if showAsleep {
                GridPackLayout {
                    ForEach(store.board.asleepEnvs) { env in
                        // No `onReorderEnvDrop`/`onResetEnvOrder` here: the asleep drawer is a flat
                        // list, not grouped into parent-dir sections, so per-section env order doesn't
                        // apply — the defaults leave that gesture's drop target simply unwired. Resize
                        // stays fully live, same as the active board.
                        EnvPanel(
                            env: env, cols: effectiveSpan(for: env),
                            isCollapsed: store.isCollapsed(env), now: now,
                            store: store, onHover: handleHover,
                            onResizePreview: { setResizePreview($0, for: env) })
                            .equatable()
                            .envSpanCols(store.isCollapsed(env) ? 1 : effectiveSpan(for: env))
                            .opacity(0.85)
                    }
                }
            }
        }
        .padding(.top, 6)
    }

    private func centered<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 10) { content() }
            .frame(maxWidth: .infinity).padding(.top, 60)
    }

    // MARK: - sections (Phase 3b: collapse chevron + grab-handle reorder)

    /// A section's (parent-dir group's) caption: the collapse chevron (reusing `asleepDisclosure`'s
    /// idiom, but at section granularity and persisted via `ManualLayoutStore` rather than
    /// `@State`), the path, and a trailing grab handle that reorders sections by dragging.
    private func sectionCaption(for key: String) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                    store.toggleSectionCollapse(key)
                }
            } label: {
                Image(systemName: store.board.isSectionCollapsed(key) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.faint)

            Text(Pretty.shortPath(key, keep: 2))
                .font(TerrariumFonts.mono(11))
                .foregroundStyle(palette.faint)
                .lineLimit(1).truncationMode(.middle)

            Spacer(minLength: 8)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(palette.faint.opacity(0.55))
                .contentShape(Rectangle().inset(by: -6))
                .gesture(sectionDragGesture(for: key))
                .help("Drag to reorder sections")
        }
        .padding(.leading, 2)
        .contextMenu {
            Button("Reset sections to auto") { store.resetSectionsToAuto() }
        }
    }

    /// A section-level drag: tracks vertical translation only, converts it into a slot delta using
    /// that section's own last-measured height (+ the 22pt inter-section spacing) as the pitch, and
    /// on release moves this section to the resulting index within today's section-key order.
    /// Bracketed in `beginInteraction`/`endInteraction` like every other Phase 3b gesture — `DragGesture`
    /// guarantees `onEnded` fires whenever `onChanged` did, so this can't leave the store's
    /// `isInteracting` flag stuck the way an OS-level drag session (with no "ended" callback) could.
    private func sectionDragGesture(for key: String) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { _ in store.beginInteraction() }
            .onEnded { value in
                defer { store.endInteraction() }
                let pitch = (sectionHeights[key] ?? 200) + 22
                let delta = Int((value.translation.height / pitch).rounded())
                guard delta != 0 else { return }
                let keys = store.board.parentGroups.map(\.key)
                guard let currentIndex = keys.firstIndex(of: key) else { return }
                let targetIndex = min(max(currentIndex + delta, 0), keys.count - 1)
                guard targetIndex != currentIndex else { return }
                var newOrder = keys
                newOrder.remove(at: currentIndex)
                newOrder.insert(key, at: targetIndex)
                store.reorderSections(newOrder)
            }
    }

    /// The effective column span for an env: its manual override if one is set, else the automatic
    /// per-count fallback. Computed at the call site (not inside `HabitatView`) so a pure span edit
    /// changes only `EnvPanel.cols` — `env` itself is untouched — letting `EnvPanel`'s `Equatable`
    /// re-render exactly the one panel whose span changed.
    private func effectiveSpan(for env: Habitat) -> Int {
        if let resizePreview, resizePreview.path == env.path { return resizePreview.span }
        return store.board.manualSpan(for: env.path) ?? HabitatView.columns(env.count)
    }

    /// Wired to every `EnvPanel.onResizePreview`: records (or, on `nil`, clears) this env's live
    /// resize-drag preview span. The `resizePreview?.path == env.path` guard on clear means only the
    /// env that's actually being tracked can clear the shared transient — cheap defensive symmetry,
    /// not a scenario expected to matter since only one resize drag can be in flight at a time.
    private func setResizePreview(_ span: Int?, for env: Habitat) {
        if let span { resizePreview = (env.path, span) }
        else if resizePreview?.path == env.path { resizePreview = nil }
    }

    // MARK: hover

    private func handleHover(_ agent: Agent, _ hovering: Bool) {
        if hovering { hoveredID = agent.id }
        else if hoveredID == agent.id {
            let id = agent.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if hoveredID == id { hoveredID = nil } }
        }
    }
    private func agent(for id: String) -> Agent? { store.terrarium.allAgents.first { $0.id == id } }

    private func popoverPosition(for rect: CGRect, in size: CGSize) -> CGPoint {
        let half: CGFloat = 92, gap: CGFloat = 10
        let above = rect.minY - gap - half
        let y = above - half < 8 ? rect.maxY + gap + half : above
        let x = min(max(rect.midX, 132), size.width - 132)
        return CGPoint(x: x, y: y)
    }
}

/// Wraps a single environment panel so SwiftUI can prove it unchanged and skip re-rendering it.
/// `HabitatView` takes several closures that capture `store`/`env` and are rebuilt fresh every body
/// pass; if those closures were stored properties of this wrapper, SwiftUI could never prove two
/// instances equal. Building them *inside* `body` instead keeps them out of the comparison
/// entirely — only `env`, `cols`, `isCollapsed` and `now` are compared. Combined with the store's
/// dirty-check publish, an idle board (frozen `now`, unchanged envs) re-renders no panel at all; a
/// collapse toggle re-renders exactly the one panel whose `isCollapsed` changed; a pure span edit
/// (`cols` changes, `env` doesn't) re-renders exactly that one panel too; a running board's `now`
/// advances every accepted publish so every panel re-renders, but cheaply and non-repacking since
/// the model is precomputed and the layout is cached.
private struct EnvPanel: View, Equatable {
    let env: Habitat
    /// The effective column span (manual override, else the automatic per-count fallback) — see
    /// `BoardView.effectiveSpan(for:)`. A stored property (not recomputed in `body`) and part of
    /// `==` specifically so a span-only change is provably a change to *this* panel alone.
    let cols: Int
    let isCollapsed: Bool
    let now: Date
    let store: AgentStore
    let onHover: (Agent, Bool) -> Void
    /// Commits an env-CARD reorder drop targeting THIS env — see `HabitatView.onDropEnv`. No-op
    /// default (not part of `==`, like every other closure here) so a call site with no per-section
    /// env order (the asleep drawer) can simply omit it.
    var onReorderEnvDrop: (String) -> Void = { _ in }
    /// Clears this env's section's manual env-CARD order — see `HabitatView.onResetEnvOrder`.
    var onResetEnvOrder: () -> Void = {}
    /// Reports a transient resize-drag preview span up to `BoardView` — see `HabitatView.onResizePreview`.
    var onResizePreview: (Int?) -> Void = { _ in }

    static func == (lhs: EnvPanel, rhs: EnvPanel) -> Bool {
        lhs.env == rhs.env && lhs.cols == rhs.cols && lhs.isCollapsed == rhs.isCollapsed && lhs.now == rhs.now
    }

    var body: some View {
        HabitatView(
            env: env, now: now,
            isCollapsed: isCollapsed,
            cols: cols,
            onRename: { store.rename($0, to: $1) },
            onToggleCollapse: {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { store.toggleCollapse(env) }
            },
            onHoverChange: onHover,
            onPickTint: { store.setTint($0, for: env) },
            onReorderTiles: { store.reorderTiles($0, for: env) },
            onSetSpan: { store.setSpan($0, for: env) },
            onResetEnv: { store.resetEnvToAuto(env) },
            onBeginInteraction: { store.beginInteraction() },
            onEndInteraction: { store.endInteraction() },
            onDropEnv: onReorderEnvDrop,
            onResetEnvOrder: onResetEnvOrder,
            onResizePreview: onResizePreview
        )
    }
}

/// The desk's faint dot-grid — a whisper of texture for the glass to refract (17pt pitch, 1pt dots).
struct DeskDots: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let pitch: CGFloat = 17
            var y: CGFloat = pitch / 2
            while y < size.height {
                var x: CGFloat = pitch / 2
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)), with: .color(color))
                    x += pitch
                }
                y += pitch
            }
        }
        .allowsHitTesting(false)
    }
}
