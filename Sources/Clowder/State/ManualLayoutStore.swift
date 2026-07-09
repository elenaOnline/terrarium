import Foundation

/// One environment's manual overrides: a pinned column span and/or a pinned within-env tile order.
/// Both are advisory — see `ManualLayoutStore`. No absolute grid coordinates are ever stored.
struct EnvLayout: Codable, Sendable, Hashable {
    /// Manual column-span override. `nil` means "no override" — the view falls back to
    /// `HabitatView.columns(count)`; that auto-cap logic is intentionally not duplicated here.
    var span: Int? = nil
    /// Manual within-env tile order, an ordered array of `sessionId`. Empty means "no override".
    var order: [String] = []
}

/// The whole persisted manual-layout override set — section order, section collapse, and
/// per-environment span/tile-order — all keyed by stable ids (`parentDir` path / `env.path` /
/// `sessionId`), never by absolute grid coordinates. Every entry is advisory: `BoardModel.make`
/// applies it as a total, idempotent transform where unknown/vanished ids are simply inert.
struct ManualLayout: Codable, Sendable, Hashable {
    /// Ordered `parentDir` paths — hand-set section order. Sections not listed keep today's
    /// automatic order, appended after the known ones.
    var sectionOrder: [String] = []
    /// `parentDir` paths currently collapsed to just their caption.
    var collapsedSections: Set<String> = []
    /// Per-environment overrides, keyed by `env.path`.
    var envs: [String: EnvLayout] = [:]
    /// Hand-set environment-CARD order *within* a section, keyed by that section's `parentDir` path —
    /// an ordered array of `env.path`. Advisory, exactly like `sectionOrder`/`envs`: `BoardModel.make`
    /// applies it as a total, idempotent, stable-id transform, so an env absent from the stored order
    /// (new, or from a section that's never been manually reordered) simply appends in automatic order.
    var envOrder: [String: [String]] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey {
        case sectionOrder, collapsedSections, envs, envOrder
    }

    /// Hand-written (not synthesized) so a field added in a later version — `envOrder` today — never
    /// breaks decoding of a `manuallayout.json` written by an older build: a synthesized decoder
    /// requires every key to be present despite the properties' default values (missing keys throw
    /// `keyNotFound`), which would otherwise make `ManualLayoutStore.load` discard an existing user's
    /// whole layout (section order, collapse state, every env override) just because it predates this
    /// field. `decodeIfPresent(...) ?? default` makes every field independently optional-on-read.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sectionOrder = try c.decodeIfPresent([String].self, forKey: .sectionOrder) ?? []
        collapsedSections = try c.decodeIfPresent(Set<String>.self, forKey: .collapsedSections) ?? []
        envs = try c.decodeIfPresent([String: EnvLayout].self, forKey: .envs) ?? [:]
        envOrder = try c.decodeIfPresent([String: [String]].self, forKey: .envOrder) ?? [:]
    }
}

/// Persists manual board-layout overrides (tile order, env span, section order/collapse) to
/// `~/Library/Application Support/Terrarium/manuallayout.json`. Modeled line-for-line on
/// `EnvTintStore`: a serial queue guards in-memory access, mutations apply synchronously and
/// persist asynchronously, and disk I/O is a best-effort, non-fatal Codable round-trip.
///
/// This is the *only* new write this phase introduces; it lives entirely under Application
/// Support, so the read-only rule over `~/.claude` is fully preserved.
final class ManualLayoutStore {
    private let url: URL
    private let queue = DispatchQueue(label: "com.terrarium.manuallayout")
    private var layout: ManualLayout

    init() {
        self.url = ClaudeHome.appSupport.appendingPathComponent("manuallayout.json")
        self.layout = ManualLayoutStore.load(from: url)
    }

    /// The whole persisted value, handed to the pure `BoardModel.make` transform.
    func snapshot() -> ManualLayout { queue.sync { layout } }

    // MARK: - reads

    var sectionOrder: [String] { queue.sync { layout.sectionOrder } }
    var collapsedSections: Set<String> { queue.sync { layout.collapsedSections } }

    func isSectionCollapsed(_ path: String) -> Bool {
        queue.sync { layout.collapsedSections.contains(path) }
    }

    /// The stored within-env tile order for `path`, or empty if none is set.
    func tileOrder(for path: String) -> [String] {
        queue.sync { layout.envs[path]?.order ?? [] }
    }

    /// The stored manual column-span override for `path`, or `nil` if none is set.
    func span(for path: String) -> Int? {
        queue.sync { layout.envs[path]?.span }
    }

    /// The stored env-CARD order for a section (`parentDir` path), or empty if none is set.
    func envOrder(for sectionKey: String) -> [String] {
        queue.sync { layout.envOrder[sectionKey] ?? [] }
    }

    // MARK: - writes

    func setTileOrder(_ order: [String], for path: String) {
        queue.sync { layout.envs[path, default: EnvLayout()].order = order }
        queue.async { self.persist() }
    }

    /// `nil` clears the override (falls back to the automatic `columns(count)` cap).
    func setSpan(_ span: Int?, for path: String) {
        queue.sync { layout.envs[path, default: EnvLayout()].span = span }
        queue.async { self.persist() }
    }

    func setSectionOrder(_ order: [String]) {
        queue.sync { layout.sectionOrder = order }
        queue.async { self.persist() }
    }

    /// Sets a section's env-CARD order. An empty array clears the override (falls back to automatic
    /// order) and removes the key entirely, mirroring `resetEnv`'s tidy-up.
    func setEnvOrder(_ order: [String], for sectionKey: String) {
        queue.sync {
            if order.isEmpty { layout.envOrder.removeValue(forKey: sectionKey) }
            else { layout.envOrder[sectionKey] = order }
        }
        queue.async { self.persist() }
    }

    func toggleSectionCollapse(_ path: String) {
        queue.sync {
            if layout.collapsedSections.contains(path) {
                layout.collapsedSections.remove(path)
            } else {
                layout.collapsedSections.insert(path)
            }
        }
        queue.async { self.persist() }
    }

    func setSectionCollapsed(_ collapsed: Bool, for path: String) {
        queue.sync {
            if collapsed { layout.collapsedSections.insert(path) }
            else { layout.collapsedSections.remove(path) }
        }
        queue.async { self.persist() }
    }

    /// Clears one environment's whole override entry (both span and tile order).
    func resetEnv(_ path: String) {
        queue.sync { _ = layout.envs.removeValue(forKey: path) }
        queue.async { self.persist() }
    }

    /// Clears section order, collapse state, and every section's env-CARD order (per-env span/tile
    /// overrides are untouched).
    func resetSections() {
        queue.sync {
            layout.sectionOrder = []
            layout.collapsedSections = []
            layout.envOrder = [:]
        }
        queue.async { self.persist() }
    }

    // MARK: disk

    private static func load(from url: URL) -> ManualLayout {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ManualLayout.self, from: data)
        else { return ManualLayout() }
        return decoded
    }

    /// Must run on `queue`.
    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(layout)
            try data.write(to: url, options: .atomic)
        } catch { /* nicety, non-fatal */ }
    }
}
