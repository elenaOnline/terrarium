import Foundation

/// Reuses bounded-read Codex transcripts across refreshes when unchanged, keyed by rollout path +
/// mtime + size — mirrors `TranscriptCache`'s shape for the Claude pipeline. Guarded by a lock so it
/// can be shared with the off-main scan task; pruned each scan so it can't grow unbounded over a
/// long-lived process.
final class CodexTranscriptCache: @unchecked Sendable {
    private var store: [String: (mtime: Date, size: Int, parsed: ParsedCodexTranscript)] = [:]
    private let lock = NSLock()

    func parsed(url: URL, mtime: Date, size: Int) -> ParsedCodexTranscript {
        lock.lock()
        if let e = store[url.path], e.mtime == mtime, e.size == size {
            lock.unlock()
            return e.parsed
        }
        lock.unlock()
        let p = CodexTranscriptReader.read(url: url)
        lock.lock()
        store[url.path] = (mtime, size, p)
        lock.unlock()
        return p
    }

    /// Drop entries no longer in the working set.
    func evict(keeping paths: Set<String>) {
        lock.lock()
        store = store.filter { paths.contains($0.key) }
        lock.unlock()
    }
}

/// Orchestrates a full read of `~/.codex/sessions` into provider-tagged `[Agent]`, ready to be
/// concatenated onto Claude's agents before grouping (see `AgentScanner`). Pure I/O + value types —
/// safe to run off the main actor, exactly like `AgentScanner.scan`.
///
/// Strictly read-only over `~/.codex`, mirroring the discipline Terrarium holds over `~/.claude`.
enum CodexScanner {
    /// Codex has no per-session OS process, so liveness is activity-based: a rollout mtime within
    /// this many seconds of `now`, AND the global `CodexLiveness` app gate, counts as running. See
    /// `design/TERRARIUM_NOTES.md` / the Codex architecture note for the honesty tradeoff this implies.
    static let runningWindow: TimeInterval = 120

    private struct FileEntry {
        let url: URL
        let mtime: Date
        let size: Int
    }

    static func scan(
        config: ScanConfig = ScanConfig(),
        customNames: [String: String] = [:],
        cache: CodexTranscriptCache? = nil,
        now: Date = Date()
    ) -> [Agent] {
        let liveGate = CodexLiveness.isCodexAppRunning()
        let threadNames = loadSessionIndex()

        // Stat-only enumerate, then drop anything outside the historical window before we spend a
        // single bounded read on it — mirrors AgentScanner's own cutoff-before-parse ordering.
        let cutoff = now.addingTimeInterval(-config.historicalWindowDays * 86_400)
        let candidates = enumerateRolloutFiles().filter { $0.mtime >= cutoff }

        var topLevel: [(entry: FileEntry, parsed: ParsedCodexTranscript)] = []
        var subagentsByParent: [String: [Subagent]] = [:]
        var keepPaths: Set<String> = []

        for entry in candidates {
            keepPaths.insert(entry.url.path)
            let parsed = cache?.parsed(url: entry.url, mtime: entry.mtime, size: entry.size)
                ?? CodexTranscriptReader.read(url: entry.url)
            guard let id = parsed.id, !id.isEmpty else { continue }   // can't identify a headless/partial rollout

            if parsed.isSubagent {
                guard let parentId = parsed.parentThreadId, !parentId.isEmpty else { continue }  // orphan, drop
                let label = parsed.agentNickname
                    ?? parsed.agentPath.map { ($0 as NSString).lastPathComponent }
                subagentsByParent[parentId, default: []].append(
                    Subagent(id: "codex:" + id, label: label, lastActivity: entry.mtime, provider: .codex)
                )
            } else {
                topLevel.append((entry, parsed))
            }
        }

        cache?.evict(keeping: keepPaths)

        // Filter out non-coding cwds (general ChatGPT chats / app-launched noise) before applying the
        // historical cap, so the cap's "newest N" isn't spent on entries we'd drop anyway.
        let coding = topLevel.filter { isCodingCwd(resolvedCwd($0.parsed)) }
        let capped = coding
            .sorted { $0.entry.mtime > $1.entry.mtime }
            .prefix(config.maxHistorical)

        var agents: [Agent] = []
        agents.reserveCapacity(capped.count)
        for (entry, parsed) in capped {
            guard let id = parsed.id else { continue }
            let cwd = resolvedCwd(parsed)
            let sessionId = "codex:" + id

            var agent = Agent(sessionId: sessionId)
            agent.provider = .codex
            agent.customName = customNames[sessionId]
            agent.isRunning = liveGate && now.timeIntervalSince(entry.mtime) <= runningWindow
            agent.generatedName = NameGenerator.name(for: sessionId)
            agent.cwd = cwd
            agent.startedAt = parsed.startedAt
            agent.model = parsed.model
            agent.effort = parsed.effort
            agent.addedDirs = parsed.workspaceRoots.filter { $0 != cwd }
            agent.lastActivity = entry.mtime   // O(1) stat — the file is appended live, so mtime tracks activity
            agent.lastPrompt = parsed.lastPrompt
            agent.title = threadNames[id] ?? truncatedTitle(parsed.firstPrompt)
            agent.recentFiles = parsed.recentFiles
            agent.subagents = subagentsByParent[id] ?? []
            agents.append(agent)
        }

        return agents
    }

    // MARK: - cwd resolution + the non-coding filter

    /// Line-0 `session_meta.cwd`, falling back to the newest `turn_context.cwd` when the former is empty.
    private static func resolvedCwd(_ parsed: ParsedCodexTranscript) -> String {
        let c = parsed.cwd ?? ""
        return c.isEmpty ? (parsed.turnCwd ?? "") : c
    }

    /// Drops general ChatGPT chats and app-launched noise (Codex opened from inside another desktop
    /// app) so they never create junk environments alongside real project directories.
    private static func isCodingCwd(_ cwd: String) -> Bool {
        guard !cwd.isEmpty else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if cwd == home { return false }
        if cwd.hasPrefix("/Applications/") { return false }
        if cwd.hasPrefix(home + "/Library/") { return false }
        return true
    }

    // MARK: - rollout enumeration

    /// Recursively globs `~/.codex/sessions/**/rollout-*.jsonl` (nested `YYYY/MM/DD/`), stat-only.
    private static func enumerateRolloutFiles() -> [FileEntry] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(
            at: CodexHome.sessions,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var out: [FileEntry] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            guard name.hasPrefix("rollout-"), url.pathExtension == "jsonl" else { continue }
            let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mtime = rv?.contentModificationDate ?? .distantPast
            let size = rv?.fileSize ?? 0
            out.append(FileEntry(url: url, mtime: mtime, size: size))
        }
        return out
    }

    /// `~/.codex/session_index.jsonl` — a few KB, one line per thread `{id, thread_name, updated_at}`.
    /// Read whole (never large enough to need windowing); tolerant of a missing/malformed file.
    private static func loadSessionIndex() -> [String: String] {
        let url = CodexHome.root.appendingPathComponent("session_index.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var map: [String: String] = [:]
        text.enumerateLines { line, _ in
            guard let data = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = obj["id"] as? String,
                  let name = obj["thread_name"] as? String, !name.isEmpty
            else { return }
            map[id] = name
        }
        return map
    }

    private static func truncatedTitle(_ prompt: String?, limit: Int = 140) -> String? {
        guard let prompt else { return nil }
        // Collapse ALL internal whitespace runs (newlines included) to single spaces so a multi-line
        // first user_message reads as one tidy title line in the drawer's Task section.
        let collapsed = prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }
}
