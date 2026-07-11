import Foundation

/// Which coding-agent product a session belongs to. Claude Code and Codex sessions are merged into
/// the same habitats; this tags each `Agent`/`Subagent` so provider-specific rendering (critter shape,
/// open action) can branch without otherwise treating them differently.
enum AgentProvider: String, Sendable, Hashable {
    case claude, codex

    /// A short capitalized noun for display ("Claude", "Codex").
    var noun: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        }
    }

    /// Derives the provider from a (possibly namespaced) session id — Codex ids are prefixed
    /// `codex:`, everything else is a Claude session.
    static func from(id: String) -> AgentProvider {
        id.hasPrefix("codex:") ? .codex : .claude
    }
}

/// A file the agent recently touched, pulled from transcript tool calls.
struct RecentFile: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case edit, write, read, notebook }
    var id: String { path + tool }
    let path: String
    let tool: String        // "Edit", "Write", "Read", "NotebookEdit", "MultiEdit"
    let at: Date?

    var kind: Kind {
        switch tool {
        case "Write": return .write
        case "Read": return .read
        case "NotebookEdit": return .notebook
        default: return .edit
        }
    }
    var fileName: String { (path as NSString).lastPathComponent }
}

/// A spun-off sub-agent (a "child" — head-only critter) belonging to a parent.
struct Subagent: Identifiable, Hashable, Sendable {
    var id: String
    var label: String?
    var lastActivity: Date?
    var provider: AgentProvider = .claude
}

/// One Claude Code session — a Claude living in the terrarium.
struct Agent: Identifiable, Hashable, Sendable {
    let sessionId: String
    var id: String { sessionId }

    /// Placeholder cwd for a just-started agent that hasn't reported a working directory yet.
    static let unknownLocation = "(starting up)"

    /// Which product this session belongs to (Claude Code vs. Codex). Defaults to `.claude` so every
    /// existing construction site (which never sets this) keeps producing Claude agents unchanged.
    var provider: AgentProvider = .claude

    // Presence
    var pid: Int32?
    /// Stored rather than derived: Claude sets this from its `kill(0)`-verified live-process scan,
    /// Codex sets it from its own mtime + ps-gate liveness model — `pid` alone can't express that.
    var isRunning: Bool = false

    /// `sessionId` with a leading `codex:` namespace prefix stripped for display; copy actions should
    /// still use the full `sessionId` so it stays a stable, collision-proof key.
    var displaySessionId: String {
        sessionId.hasPrefix("codex:") ? String(sessionId.dropFirst("codex:".count)) : sessionId
    }

    // Identity / naming
    var defaultName: String?
    var nameSource: String?
    var customName: String?
    var generatedName: String = ""
    /// Resolved display name: custom > a *real* default > a cute generated name.
    /// "derived" defaults are just the cwd slug (e.g. "07-02-2026-branding-cron-97") — redundant with
    /// the environment name and ugly on a tile — so we prefer the friendly generated name for those.
    var displayName: String {
        if let customName { return customName }
        if let defaultName, nameSource != "derived" { return defaultName }
        return generatedName
    }
    var isCustomNamed: Bool { customName != nil }

    // Location & context
    var cwd: String = ""
    var gitBranch: String?
    var title: String?
    var lastPrompt: String?

    // Runtime frame-of-reference (running agents)
    var model: String?
    var effort: String?
    var ultracode: Bool = false
    var addedDirs: [String] = []
    var startedAt: Date? = nil

    // Activity
    var lastActivity: Date?
    var recentFiles: [RecentFile] = []
    var subagents: [Subagent] = []

    var subagentCount: Int { subagents.count }
    var prettyModel: String? { Pretty.model(model) }
    var prettyEffort: String? { Pretty.effort(effort) }

    func respondedRecently(within window: TimeInterval, now: Date = Date()) -> Bool {
        guard let lastActivity else { return false }
        return now.timeIntervalSince(lastActivity) <= window
    }

    /// Sub-agents that look like they're currently working (transcript touched within `window`).
    /// Only meaningful for a running parent.
    func liveSubagents(within window: TimeInterval = 180, now: Date = Date()) -> [Subagent] {
        guard isRunning else { return [] }
        return subagents.filter { sub in
            guard let t = sub.lastActivity else { return false }
            return now.timeIntervalSince(t) <= window
        }
    }
}

/// A cluster of agents that share a working directory — a habitat / "environment".
struct Habitat: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    var agents: [Agent]
    var tint: EnvTint = .slate   // assigned post-scan from the tint store

    var name: String {
        path == Agent.unknownLocation ? "Starting up…" : Pretty.projectTitle(from: path)
    }
    var rawName: String { Pretty.projectName(from: path) }
    var shortPath: String { Pretty.shortPath(path) }
    var runningCount: Int { agents.filter(\.isRunning).count }
    var hasRunning: Bool { runningCount > 0 }
    var mostRecentActivity: Date? { agents.compactMap(\.lastActivity).max() }
    var count: Int { agents.count }

    /// A copy keeping only the agents that pass `keep` (path/tint preserved). Returns nil if none
    /// survive — used to drop stale sleeping Claudes, and empty environments with them.
    func filteringAgents(_ keep: (Agent) -> Bool) -> Habitat? {
        let kept = agents.filter(keep)
        guard !kept.isEmpty else { return nil }
        var copy = self
        copy.agents = kept
        return copy
    }
}

/// The full snapshot the UI renders.
struct Terrarium: Sendable, Equatable {
    var environments: [Habitat]
    var scannedAt: Date

    var allAgents: [Agent] { environments.flatMap(\.agents) }
    var runningCount: Int { allAgents.filter(\.isRunning).count }
    var environmentCount: Int { environments.count }
    var isEmpty: Bool { environments.isEmpty }

    static let empty = Terrarium(environments: [], scannedAt: .distantPast)

    /// Deliberately ignores `scannedAt`: two idle scans produce byte-identical `environments` but a
    /// fresh timestamp each time, and it's exactly that timestamp we want to ignore so an idle board
    /// stops republishing. A *running* agent's `lastActivity`/`recentFiles`/`subagents` genuinely
    /// change between scans and those fields live inside `environments`, so equality correctly fails
    /// and the publish still proceeds. Only byte-identical idle scans are suppressed.
    static func == (lhs: Terrarium, rhs: Terrarium) -> Bool {
        lhs.environments == rhs.environments
    }
}
