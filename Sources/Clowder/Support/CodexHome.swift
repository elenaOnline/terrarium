import Foundation

/// Canonical locations inside `~/.codex`, mirroring `ClaudeHome`.
///
/// Terrarium is strictly read-only over the Codex directory, exactly as it is over `~/.claude`:
/// it only ever *reads* rollout files here. Custom names / overrides continue to live in the
/// shared `ClaudeHome.appSupport` (`names.json`/`envtints.json`), keyed by the provider-namespaced
/// session id — there is no separate Codex app-support folder.
enum CodexHome {
    /// Allows overriding the Codex home via `CODEX_HOME` (Codex's own convention) or a
    /// `TERRARIUM_CODEX_HOME` test override — used by tests / --scan on other machines.
    static let root: URL = {
        let env = ProcessInfo.processInfo.environment
        if let override = env["CODEX_HOME"] ?? env["TERRARIUM_CODEX_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
    }()

    static var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }
}
