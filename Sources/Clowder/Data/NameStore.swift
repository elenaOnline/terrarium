import Foundation

/// Persists user-chosen agent nicknames to `~/Library/Application Support/Terrarium/names.json`.
///
/// This is the *only* file Terrarium writes. Keyed by sessionId so a nickname sticks to a
/// conversation across relaunches. Thread-safe via a small serial queue.
final class NameStore {
    private let url: URL
    private let queue = DispatchQueue(label: "com.terrarium.namestore")
    private var cache: [String: String]

    init() {
        self.url = ClaudeHome.appSupport.appendingPathComponent("names.json")
        self.cache = NameStore.load(from: url)
    }

    /// A snapshot copy for handing to the (off-main) scanner.
    func snapshot() -> [String: String] {
        queue.sync { cache }
    }

    func name(for sessionId: String) -> String? {
        queue.sync { cache[sessionId] }
    }

    /// Set or clear (empty/whitespace clears) a nickname. The in-memory update is synchronous
    /// (so readers see it immediately); the disk write happens off the caller's thread.
    func set(_ name: String?, for sessionId: String) {
        queue.sync {
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmed, !trimmed.isEmpty {
                cache[sessionId] = trimmed
            } else {
                cache.removeValue(forKey: sessionId)
            }
        }
        queue.async { self.persist() }
    }

    // MARK: - disk

    private static func load(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
        else { return [:] }
        return obj
    }

    /// Must be called on `queue`.
    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(
                withJSONObject: cache, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal: nicknames are a nicety, not core function.
        }
    }
}
