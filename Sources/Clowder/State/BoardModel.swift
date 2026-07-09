import Foundation

/// The board's derived, ready-to-render shape — computed once per accepted `Terrarium` snapshot
/// (see `AgentStore.rebuildBoard`), never recomputed per `BoardView.body` pass.
///
/// `parentGroups` and `asleepEnvs` are the active/asleep partition, already filtered, sorted *and*
/// reordered by any manual overrides; the three counts are totals over the *full* snapshot (not
/// the filtered set), for the header; `now` is the accepted snapshot's `scannedAt`, threaded to
/// panels for status and relative-time so there is no board-wide standing clock.
///
/// `manualSpans` and `collapsedSections` carry the remaining manual overrides Phase 3b's views
/// need but that don't change *this* model's shape: a span override is a raw optional (no auto
/// fallback baked in — the view applies its own `columns(count)` cap), and a collapsed section is
/// still present in `parentGroups` (so re-expanding needs no rebuild) but flagged for the view to
/// hide its body.
struct BoardModel: Sendable {
    var parentGroups: [(key: String, envs: [Habitat])]
    var asleepEnvs: [Habitat]
    var agentCount: Int
    var runningCount: Int
    var environmentCount: Int
    var now: Date
    var manualSpans: [String: Int]
    var collapsedSections: Set<String>

    static let empty = BoardModel(
        parentGroups: [], asleepEnvs: [],
        agentCount: 0, runningCount: 0, environmentCount: 0,
        now: .distantPast,
        manualSpans: [:], collapsedSections: []
    )

    /// The raw manual column-span override for an environment's path, or `nil` if none is set.
    /// No auto-cap fallback is applied here — that's `HabitatView.columns(count)`'s job.
    func manualSpan(for path: String) -> Int? { manualSpans[path] }

    /// Whether a section (a `parentDir` group) is currently collapsed to just its caption.
    func isSectionCollapsed(_ path: String) -> Bool { collapsedSections.contains(path) }

    private static func parentDir(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// Reorders one environment's agents by a stored `sessionId` order: each stored id maps to its
    /// matching present agent (vanished ids simply miss), then every agent absent from the stored
    /// order is appended in current scan order — so a freshly spawned Claude is never dropped, and
    /// an empty/absent override is a no-op. Pure, total, idempotent.
    private static func reorderedAgents(_ env: Habitat, order: [String]) -> [Agent] {
        guard !order.isEmpty else { return env.agents }
        // `uniquingKeysWith` (not `uniqueKeysWithValues`) so a defensive duplicate sessionId within
        // one env can never trip a `fatalError` — keeps this transform total, as documented.
        var byId: [String: Agent] = Dictionary(env.agents.map { ($0.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [Agent] = []
        result.reserveCapacity(env.agents.count)
        for sessionId in order {
            if let agent = byId.removeValue(forKey: sessionId) {
                result.append(agent)
            }
        }
        // Anything left in `byId` wasn't in the stored order — append in original scan order.
        for agent in env.agents where byId[agent.sessionId] != nil {
            result.append(agent)
        }
        return result
    }

    /// Reorders one section's environment CARDS by a stored `env.path` order — mirrors
    /// `reorderedAgents` exactly, one level up (env-within-section instead of agent-within-env). Pure,
    /// total, idempotent: vanished paths simply miss, and any env not in the stored order (new, or a
    /// section that's never been manually reordered) appends in current order, so a freshly-appeared
    /// environment is never dropped or misplaced.
    private static func reorderedEnvs(_ envs: [Habitat], order: [String]) -> [Habitat] {
        guard !order.isEmpty else { return envs }
        var byPath: [String: Habitat] = Dictionary(envs.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [Habitat] = []
        result.reserveCapacity(envs.count)
        for path in order {
            if let env = byPath.removeValue(forKey: path) {
                result.append(env)
            }
        }
        for env in envs where byPath[env.path] != nil {
            result.append(env)
        }
        return result
    }

    /// Reproduces today's `BoardView` filter/sort/group logic verbatim (see that file's prior
    /// `activeEnvs`/`parentGroups`/`asleepEnvs`), so the board layout doesn't shuffle just from
    /// moving the computation here, then applies `manual`'s overrides as one pure, total,
    /// idempotent, stable-id-keyed transform on top. `now` is the snapshot's `scannedAt`, not
    /// `Date()`.
    ///
    /// Manual overrides apply in these steps:
    /// - **Step 0** (per-env agent reorder) runs *before* the filter/sort/group below, since the
    ///   env-level sort keys (`hasRunning`, `count`, `mostRecentActivity`) are order-independent —
    ///   reordering agents first is always safe.
    /// - **Step 1** (per-section env-CARD reorder) runs right after envs are grouped by parent
    ///   directory but before `parentGroups` is built: each section's `[Habitat]` is reordered by
    ///   that section's stored `envOrder`, known paths (in stored order, filtered to those present
    ///   today) first, then any env not in the stored order appended in the current automatic order —
    ///   same total/idempotent/stable-id shape as Step 0.
    /// - **Step 2** (section permutation) runs *after* the automatic section order is known: known
    ///   keys (manual order filtered to sections present today) come first, then unknown keys
    ///   (today's automatic order minus the known set) — so a hand-ordered section is pinned and a
    ///   brand-new section always still appears.
    /// - **Step 3** (spans) and **Step 4** (collapsed sections) are carried through as raw
    ///   overrides for Phase 3b's views to apply; this model bakes in no auto-fallback for either.
    static func make(
        from terrarium: Terrarium, manual: ManualLayout, hideStaleSleepers: Bool, lookbackDays: Double
    ) -> BoardModel {
        let now = terrarium.scannedAt
        let visibleWindow = lookbackDays * 86_400

        // Step 0: per-env agent reorder, before anything below reads agent order.
        let reorderedEnvironments = terrarium.environments.map { env -> Habitat in
            var copy = env
            copy.agents = reorderedAgents(env, order: manual.envs[env.path]?.order ?? [])
            return copy
        }

        var envs = reorderedEnvironments.filter { env in
            env.hasRunning || (env.mostRecentActivity.map { now.timeIntervalSince($0) < visibleWindow } ?? false)
        }
        // "Hide sleeping": drop individual stale Claudes even inside a live environment, and any
        // environment left empty by that filter.
        if hideStaleSleepers {
            envs = envs.compactMap { env in
                env.filteringAgents { $0.isRunning || $0.respondedRecently(within: visibleWindow, now: now) }
            }
        }
        // Group siblings under the same parent directory; float parents that have activity to the top.
        let liveParents = Set(envs.filter(\.hasRunning).map { parentDir($0.path) })
        envs.sort { a, b in
            let pa = parentDir(a.path), pb = parentDir(b.path)
            let la = liveParents.contains(pa), lb = liveParents.contains(pb)
            if la != lb { return la }
            if pa != pb { return pa < pb }
            if a.hasRunning != b.hasRunning { return a.hasRunning }
            if a.count != b.count { return a.count > b.count }
            return (a.mostRecentActivity ?? .distantPast) > (b.mostRecentActivity ?? .distantPast)
        }

        var order: [String] = []
        var map: [String: [Habitat]] = [:]
        for env in envs {
            let p = parentDir(env.path)
            if map[p] == nil { order.append(p) }
            map[p, default: []].append(env)
        }

        // Step 1: per-section env-CARD reorder, before `parentGroups` is built below.
        for key in map.keys {
            map[key] = reorderedEnvs(map[key] ?? [], order: manual.envOrder[key] ?? [])
        }

        // Step 2: section permutation. Known keys are manual.sectionOrder filtered to sections
        // present today (deduped, first occurrence wins); unknown keys are the auto order minus
        // the known set, preserving auto order — so hand-ordered sections are pinned and a
        // never-before-seen section always still appends.
        let autoOrderSet = Set(order)
        var seenKnown = Set<String>()
        var known: [String] = []
        for key in manual.sectionOrder where autoOrderSet.contains(key) && !seenKnown.contains(key) {
            known.append(key)
            seenKnown.insert(key)
        }
        let unknown = order.filter { !seenKnown.contains($0) }
        let finalOrder = known + unknown
        let parentGroups = finalOrder.map { (key: $0, envs: map[$0]!) }

        // When hiding stale sleepers, the fully-asleep drawer disappears too (nothing in it is recent).
        let asleepEnvs: [Habitat]
        if hideStaleSleepers {
            asleepEnvs = []
        } else {
            let active = Set(envs.map(\.id))
            asleepEnvs = reorderedEnvironments.filter { !active.contains($0.id) }
        }

        // Step 3: manual span overrides, raw (no auto fallback), covering every environment in the
        // snapshot — active and asleep alike.
        var manualSpans: [String: Int] = [:]
        for env in terrarium.environments {
            if let span = manual.envs[env.path]?.span {
                manualSpans[env.path] = span
            }
        }

        // Step 4: collapsed sections, intersected with today's visible section keys so the model
        // never flags a section that isn't in `parentGroups`.
        let collapsedSections = manual.collapsedSections.intersection(finalOrder)

        return BoardModel(
            parentGroups: parentGroups,
            asleepEnvs: asleepEnvs,
            agentCount: terrarium.allAgents.count,
            runningCount: terrarium.runningCount,
            environmentCount: terrarium.environmentCount,
            now: now,
            manualSpans: manualSpans,
            collapsedSections: collapsedSections
        )
    }
}
