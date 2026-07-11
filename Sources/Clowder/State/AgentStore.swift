import Foundation
import SwiftUI

/// Owns the live `Terrarium` snapshot and refreshes it on a timer.
/// All published state is on the main actor; the heavy scan runs off-main.
@MainActor
final class AgentStore: ObservableObject {
    @Published private(set) var terrarium: Terrarium = .empty
    @Published private(set) var hasLoaded = false
    @Published var config = ScanConfig()

    /// The board's precomputed, ready-to-render shape — rebuilt only when a snapshot is accepted
    /// or when `hideStaleSleepers`/`sleepLookbackDays` change. `BoardView` renders this directly and
    /// never recomputes the filter/sort/grouping/header counts per body pass.
    @Published private(set) var board: BoardModel = .empty

    /// The currently-selected agent (drives the detail drawer + a tile's selection ring), keyed by
    /// `sessionId`. Deliberately ephemeral: never read from or written to UserDefaults, `NameStore`,
    /// `EnvTintStore` or `manuallayout.json`, and entirely off the refresh path — `refresh()` only
    /// ever assigns `terrarium`, `board`, `hasLoaded` and reschedules the timer, so a selection change
    /// never rebuilds the board and a board rebuild never touches selection.
    @Published private(set) var selectedAgentID: String?

    /// False while `init` seeds values from disk. With `@Published` + a default value, in-`init`
    /// assignments DO fire `didSet` (the wrapper's storage is already initialized), so this guard
    /// keeps the loading assignments below from redundantly writing straight back to UserDefaults.
    private var didLoad = false

    /// How far back (in days, 1…7) sleeping Claudes are shown on the board. Persisted.
    @Published var sleepLookbackDays: Double = 2 {
        didSet {
            persist(sleepLookbackDays, "sleepLookbackDays")
            rebuildBoard()
        }
    }

    /// Opacity (0…1) of the dither band composited over each panel. Persisted.
    @Published var ditherOpacity: Double = 0.42 {
        didSet { persist(ditherOpacity, "ditherOpacity") }
    }
    /// Opacity (0…1) of every frosted-glass material. Persisted.
    @Published var glassOpacity: Double = 1.0 {
        didSet { persist(glassOpacity, "glassOpacity") }
    }
    /// Blur (0…1, mapped to 0…4pt radius) softening the dither band. Live, no texture re-render. Persisted.
    @Published var ditherBlur: Double = 0 { didSet { persist(ditherBlur, "ditherBlur") } }
    /// Dither grain (1…5 → device-px cell 2…6; default 2 == today's 3px). Re-renders the cached texture. Persisted.
    @Published var ditherGrain: Double = 2 { didSet { persist(ditherGrain, "ditherGrain") } }
    /// When on, hide Claudes with no activity inside the lookback window — even inside a live
    /// environment — and tuck away the fully-asleep drawer. Persisted.
    @Published var hideStaleSleepers: Bool = false {
        didSet {
            persist(hideStaleSleepers, "hideStaleSleepers")
            rebuildBoard()
        }
    }

    /// Environments (keyed by path) collapsed to just their name + path. Persisted.
    @Published private(set) var collapsedEnvs: Set<String> = []

    private func persist(_ value: Any, _ key: String) {
        guard didLoad else { return }
        UserDefaults.standard.set(value, forKey: key)
    }

    init() {
        let d = UserDefaults.standard
        let savedDays = d.double(forKey: "sleepLookbackDays")
        if savedDays >= 1 { sleepLookbackDays = savedDays }
        if d.object(forKey: "ditherOpacity") != nil { ditherOpacity = d.double(forKey: "ditherOpacity") }
        if d.object(forKey: "glassOpacity") != nil { glassOpacity = d.double(forKey: "glassOpacity") }
        if d.object(forKey: "ditherBlur") != nil { ditherBlur = d.double(forKey: "ditherBlur") }
        if d.object(forKey: "ditherGrain") != nil { ditherGrain = d.double(forKey: "ditherGrain") }
        hideStaleSleepers = d.bool(forKey: "hideStaleSleepers")
        if let saved = d.stringArray(forKey: "collapsedEnvs") { collapsedEnvs = Set(saved) }
        didLoad = true
    }

    func isCollapsed(_ environment: Habitat) -> Bool { collapsedEnvs.contains(environment.path) }

    /// Collapse/expand an environment to just its header. Persists.
    func toggleCollapse(_ environment: Habitat) {
        if collapsedEnvs.contains(environment.path) { collapsedEnvs.remove(environment.path) }
        else { collapsedEnvs.insert(environment.path) }
        UserDefaults.standard.set(Array(collapsedEnvs), forKey: "collapsedEnvs")
    }

    /// Select an agent for the detail drawer (ephemeral, in-memory only — see `selectedAgentID`).
    func select(_ id: String) { selectedAgentID = id }

    /// Clear the current selection, closing the detail drawer.
    func clearSelection() { selectedAgentID = nil }

    let nameStore = NameStore()
    let tintStore = EnvTintStore()
    private let manualStore = ManualLayoutStore()
    private let cache = TranscriptCache()
    private let codexCache = CodexTranscriptCache()
    private var timer: Timer?
    private var isScanning = false
    private var needsRefresh = false
    private var followUpTask: Task<Void, Never>?

    /// Depth of active manual-layout interactions (Phase 3b). A single tile drag crosses several env
    /// panels, each bracketing begin/end on its own drop-target hover, so a plain `Bool` would drop
    /// suspension the moment the pointer left the first panel; a counter holds it for the whole drag.
    /// Refresh is suspended while `> 0`, mirroring `isScanning`'s coalescing guard: a refresh that
    /// fires mid-gesture early-returns and records `needsRefresh` instead of reassigning
    /// `terrarium`/`board` out from under the gesture.
    private var interactionDepth = 0
    /// When the outermost interaction began. Guards against a lost `endInteraction` (e.g. a
    /// drop-target panel destroyed mid-drag) stranding the counter and freezing refreshes forever:
    /// no real drag/resize outlasts the staleness window, so a counter still up past it is treated
    /// as leaked and cleared.
    private var interactionStartedAt: Date?
    private let interactionStaleAfter: TimeInterval = 12

    /// Suspends refresh during a live gesture, self-healing if an `endInteraction` was ever lost.
    private var isInteracting: Bool {
        guard interactionDepth > 0 else { return false }
        if let started = interactionStartedAt, Date().timeIntervalSince(started) > interactionStaleAfter {
            interactionDepth = 0
            interactionStartedAt = nil
            return false
        }
        return true
    }

    /// Call when a manual-layout gesture begins (tile drag, env resize, section reorder). Nestable:
    /// a tile drag hovering across panels increments once per panel entered.
    func beginInteraction() {
        if interactionDepth == 0 { interactionStartedAt = Date() }
        interactionDepth += 1
    }

    /// Call when a gesture (or a panel's drop-target hover) ends. When the last one ends, runs
    /// exactly one suspended refresh if one was requested while interacting, mirroring how a
    /// scan-coalesced `needsRefresh` is drained.
    func endInteraction() {
        interactionDepth = max(0, interactionDepth - 1)
        guard interactionDepth == 0 else { return }
        interactionStartedAt = nil
        if needsRefresh {
            needsRefresh = false
            scheduleFollowUpRefresh()
        }
    }

    /// Adaptive cadence: fast while any agent is running, slow when the board is fully idle. Worst
    /// case, a newly launched agent appears within `slowRefreshInterval` on an idle board — an
    /// acceptable tradeoff for a calm ambient utility.
    var refreshInterval: TimeInterval = 4
    var slowRefreshInterval: TimeInterval = 20

    /// Idempotent: repeated calls (window + menu-bar scenes both start us) don't stack timers/scans.
    /// Schedules an initial fast timer and fires the first refresh; every subsequent `refresh()`
    /// reschedules the timer itself at the adaptive cadence.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        followUpTask?.cancel()
        followUpTask = nil
    }

    func refresh() async {
        guard !isInteracting else { needsRefresh = true; return }
        guard !isScanning else { needsRefresh = true; return }
        isScanning = true

        let names = nameStore.snapshot()
        let cfg = config
        let cache = self.cache
        let codexCache = self.codexCache
        var snapshot = await Task.detached(priority: .userInitiated) {
            AgentScanner.scan(config: cfg, customNames: names, cache: cache, codexCache: codexCache)
        }.value
        snapshot = decorate(snapshot)

        // Dirty-check: Terrarium's Equatable ignores scannedAt, so two byte-identical idle scans
        // suppress the publish (and the board rebuild); a genuine change (or any live agent whose
        // lastActivity/recentFiles/subagents moved) still republishes and rebuilds once.
        if snapshot != terrarium {
            terrarium = snapshot
            rebuildBoard()
        }
        hasLoaded = true
        isScanning = false

        rescheduleTimer()

        // A refresh requested mid-scan is never dropped, but must not chain synchronously into
        // another scan (that's exactly the runaway a slow cold scan could cause). Clear the flag and
        // let the just-rescheduled timer — or this short one-shot floor, whichever comes first —
        // deliver exactly one more refresh.
        if needsRefresh {
            needsRefresh = false
            scheduleFollowUpRefresh()
        }
    }

    /// Reschedules the repeating timer at the end of every refresh: fast while something is running,
    /// slow when the board is idle.
    private func rescheduleTimer() {
        timer?.invalidate()
        let interval = board.runningCount > 0 ? refreshInterval : slowRefreshInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    /// A short coalescing floor (not a synchronous recursive call) so a pending `needsRefresh`
    /// always results in exactly one more refresh, without ever chaining scan-to-scan.
    private func scheduleFollowUpRefresh() {
        followUpTask?.cancel()
        followUpTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.refresh()
        }
    }

    /// Rename (or clear) an agent's nickname; persists and applies optimistically. The next
    /// scheduled scan reconciles — no extra refresh here (see `applyNameLocally`, which already
    /// rebuilds the board).
    func rename(_ agent: Agent, to name: String?) {
        nameStore.set(name, for: agent.sessionId)
        applyNameLocally(sessionId: agent.sessionId, name: nameStore.name(for: agent.sessionId))
    }

    /// Re-roll the tint for an environment; persists and applies immediately.
    func cycleTint(_ environment: Habitat) {
        tintStore.cycle(environment.path)
        applyTintLocally(path: environment.path, tint: tintStore.tint(for: environment.path))
    }

    func setTint(_ tint: EnvTint, for environment: Habitat) {
        tintStore.set(tint, for: environment.path)
        applyTintLocally(path: environment.path, tint: tint)
    }

    // MARK: - post-scan decoration (tints, authoritative on the main actor)

    /// Only tints need applying here: `AgentScanner.scan` already sets each agent's `customName`
    /// from the `customNames` snapshot it's passed, so re-assigning names on every tick was
    /// redundant O(agents) main-actor work.
    private func decorate(_ snapshot: Terrarium) -> Terrarium {
        var envs = snapshot.environments
        for ei in envs.indices {
            envs[ei].tint = tintStore.tint(for: envs[ei].path)
        }
        return Terrarium(environments: envs, scannedAt: snapshot.scannedAt)
    }

    /// Derives `board` from the current `terrarium` and the current manual-layout overrides. Safe
    /// to call while `terrarium` is still `.empty` (e.g. from a dial's `didSet` during `init`) — it
    /// just yields an empty board. Never scans, so it's safe to call from a live gesture.
    private func rebuildBoard() {
        board = BoardModel.make(
            from: terrarium, manual: manualStore.snapshot(),
            hideStaleSleepers: hideStaleSleepers, lookbackDays: sleepLookbackDays)
    }

    // MARK: - manual layout (Phase 3a data spine; Phase 3b wires the gestures)

    /// Reorders one environment's tiles by `sessionId`. Persists and rebuilds the board from the
    /// current `terrarium` — no scan — so it's safe to call mid-gesture.
    func reorderTiles(_ newOrder: [String], for environment: Habitat) {
        manualStore.setTileOrder(newOrder, for: environment.path)
        rebuildBoard()
    }

    /// Sets (or, with `nil`, clears) a manual column-span override for an environment.
    func setSpan(_ span: Int?, for environment: Habitat) {
        manualStore.setSpan(span, for: environment.path)
        rebuildBoard()
    }

    /// Reorders sections (parent-dir groups), by path.
    func reorderSections(_ newOrder: [String]) {
        manualStore.setSectionOrder(newOrder)
        rebuildBoard()
    }

    /// Reorders environment CARDS within one section: moves `draggedPath` to sit at `targetPath`'s
    /// current position, reading today's section order fresh from `board.parentGroups` (never a value
    /// baked into a closure earlier) so this is correct even if the section changed for any other
    /// reason since the drag began. A no-op if the section or either path can't be found (a stale
    /// drag, or a foreign/vanished env) or if `draggedPath == targetPath`.
    func reorderEnvs(_ draggedPath: String, toPositionOf targetPath: String, inSection sectionKey: String) {
        guard draggedPath != targetPath,
              let group = board.parentGroups.first(where: { $0.key == sectionKey })
        else { return }
        var order = group.envs.map(\.path)
        guard let from = order.firstIndex(of: draggedPath),
              let origTarget = order.firstIndex(of: targetPath) else { return }
        order.remove(at: from)
        guard let t = order.firstIndex(of: targetPath) else { return }
        // Directional insert (standard reorder feel): dragging a card toward a *later* target lands
        // it AFTER that target — so the very last slot is reachable by dropping on the last card —
        // while dragging toward an *earlier* target lands it before. Insert-before-only couldn't
        // reach the end.
        let insertAt = from < origTarget ? t + 1 : t
        order.insert(draggedPath, at: min(insertAt, order.count))
        manualStore.setEnvOrder(order, for: sectionKey)
        rebuildBoard()
    }

    /// Clears one section's manual env-CARD order, reverting that section's arrangement to automatic
    /// layout (per-env span/tile-order overrides are untouched).
    func resetSectionEnvsToAuto(_ sectionKey: String) {
        manualStore.setEnvOrder([], for: sectionKey)
        rebuildBoard()
    }

    /// Toggles a section's collapsed state.
    func toggleSectionCollapse(_ path: String) {
        manualStore.toggleSectionCollapse(path)
        rebuildBoard()
    }

    /// Clears one environment's manual span + tile-order overrides, reverting it to automatic layout.
    func resetEnvToAuto(_ environment: Habitat) {
        manualStore.resetEnv(environment.path)
        rebuildBoard()
    }

    /// Clears manual section order + collapse state, reverting every section to automatic layout.
    func resetSectionsToAuto() {
        manualStore.resetSections()
        rebuildBoard()
    }

    private func applyNameLocally(sessionId: String, name: String?) {
        var envs = terrarium.environments
        for ei in envs.indices {
            for ai in envs[ei].agents.indices where envs[ei].agents[ai].sessionId == sessionId {
                envs[ei].agents[ai].customName = name
            }
        }
        terrarium = Terrarium(environments: envs, scannedAt: terrarium.scannedAt)
        rebuildBoard()
    }

    private func applyTintLocally(path: String, tint: EnvTint) {
        var envs = terrarium.environments
        for ei in envs.indices where envs[ei].path == path {
            envs[ei].tint = tint
        }
        terrarium = Terrarium(environments: envs, scannedAt: terrarium.scannedAt)
        rebuildBoard()
    }
}
