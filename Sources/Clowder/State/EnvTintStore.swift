import Foundation

/// Per-environment tint. A new environment gets a stable pseudo-random tint seeded from its path
/// (so colours look random but never change across launches without a write). When the user picks
/// a colour, that override is persisted to `envtints.json` — the only override we store.
final class EnvTintStore {
    private let url: URL
    private let queue = DispatchQueue(label: "com.terrarium.tintstore")
    private var overrides: [String: EnvTint]

    init() {
        self.url = ClaudeHome.appSupport.appendingPathComponent("envtints.json")
        self.overrides = EnvTintStore.load(from: url)
    }

    func snapshot() -> [String: EnvTint] { queue.sync { overrides } }

    /// The tint for a path: the user's override if set, else the stable seeded default.
    func tint(for path: String) -> EnvTint {
        queue.sync { overrides[path] } ?? EnvTint.seeded(path)
    }

    /// Advance to the next tint and persist (the "new colour" button).
    func cycle(_ path: String) {
        let current = tint(for: path)
        set(current.next, for: path)
    }

    func set(_ tint: EnvTint, for path: String) {
        queue.sync { overrides[path] = tint }
        queue.async { self.persist() }
    }

    // MARK: disk

    private static func load(from url: URL) -> [String: EnvTint] {
        guard let data = try? Data(contentsOf: url),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
        else { return [:] }
        return raw.reduce(into: [:]) { acc, kv in
            if let t = EnvTint(rawValue: kv.value) { acc[kv.key] = t }
        }
    }

    /// Must run on `queue`.
    private func persist() {
        let raw = overrides.mapValues(\.rawValue)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch { /* nicety, non-fatal */ }
    }
}
