import Foundation
import SwiftUI

/// Owns the live `Terrarium` snapshot and refreshes it on a timer.
/// All published state is on the main actor; the heavy scan runs off-main.
@MainActor
final class AgentStore: ObservableObject {
    @Published private(set) var terrarium: Terrarium = .empty
    @Published private(set) var hasLoaded = false
    @Published var config = ScanConfig()

    /// False while `init` seeds values from disk. With `@Published` + a default value, in-`init`
    /// assignments DO fire `didSet` (the wrapper's storage is already initialized), so this guard
    /// keeps the loading assignments below from redundantly writing straight back to UserDefaults.
    private var didLoad = false

    /// How far back (in days, 1…7) sleeping Claudes are shown on the board. Persisted.
    @Published var sleepLookbackDays: Double = 2 {
        didSet { persist(sleepLookbackDays, "sleepLookbackDays") }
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
        didSet { persist(hideStaleSleepers, "hideStaleSleepers") }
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

    let nameStore = NameStore()
    let tintStore = EnvTintStore()
    private let cache = TranscriptCache()
    private var timer: Timer?
    private var isScanning = false
    private var needsRefresh = false

    var refreshInterval: TimeInterval = 4

    /// Idempotent: repeated calls (window + menu-bar scenes both start us) don't stack timers/scans.
    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() async {
        guard !isScanning else { needsRefresh = true; return }
        isScanning = true

        let names = nameStore.snapshot()
        let cfg = config
        let cache = self.cache
        var snapshot = await Task.detached(priority: .userInitiated) {
            AgentScanner.scan(config: cfg, customNames: names, cache: cache)
        }.value
        snapshot = decorate(snapshot)

        self.terrarium = snapshot
        self.hasLoaded = true
        isScanning = false

        if needsRefresh { needsRefresh = false; await refresh() }
    }

    /// Rename (or clear) an agent's nickname; persists and refreshes optimistically.
    func rename(_ agent: Agent, to name: String?) {
        nameStore.set(name, for: agent.sessionId)
        applyNameLocally(sessionId: agent.sessionId, name: nameStore.name(for: agent.sessionId))
        Task { await refresh() }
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

    // MARK: - post-scan decoration (nicknames + tints, authoritative on the main actor)

    private func decorate(_ snapshot: Terrarium) -> Terrarium {
        let names = nameStore.snapshot()
        var envs = snapshot.environments
        for ei in envs.indices {
            envs[ei].tint = tintStore.tint(for: envs[ei].path)
            for ai in envs[ei].agents.indices {
                envs[ei].agents[ai].customName = names[envs[ei].agents[ai].sessionId]
            }
        }
        return Terrarium(environments: envs, scannedAt: snapshot.scannedAt)
    }

    private func applyNameLocally(sessionId: String, name: String?) {
        var envs = terrarium.environments
        for ei in envs.indices {
            for ai in envs[ei].agents.indices where envs[ei].agents[ai].sessionId == sessionId {
                envs[ei].agents[ai].customName = name
            }
        }
        terrarium = Terrarium(environments: envs, scannedAt: terrarium.scannedAt)
    }

    private func applyTintLocally(path: String, tint: EnvTint) {
        var envs = terrarium.environments
        for ei in envs.indices where envs[ei].path == path {
            envs[ei].tint = tint
        }
        terrarium = Terrarium(environments: envs, scannedAt: terrarium.scannedAt)
    }
}
