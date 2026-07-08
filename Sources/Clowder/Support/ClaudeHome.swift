import Foundation

/// Canonical locations inside `~/.claude`, plus Terrarium's own app-support folder.
///
/// Terrarium is strictly read-only over the Claude directories. The only thing it
/// ever *writes* is its own `names.json` (custom agent nicknames) under Application Support.
enum ClaudeHome {
    /// Allows overriding the Claude home via `TERRARIUM_CLAUDE_HOME` (or the legacy `CLOWDER_CLAUDE_HOME`)
    /// — used by tests / --scan on other machines.
    static let root: URL = {
        let env = ProcessInfo.processInfo.environment
        if let override = env["TERRARIUM_CLAUDE_HOME"] ?? env["CLOWDER_CLAUDE_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude", isDirectory: true)
    }()

    static var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }
    static var projects: URL { root.appendingPathComponent("projects", isDirectory: true) }
    static var tasks: URL { root.appendingPathComponent("tasks", isDirectory: true) }

    /// `~/Library/Application Support/Terrarium` — where we persist custom names.
    static var appSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Terrarium", isDirectory: true)
    }
}
