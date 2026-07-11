import Foundation

/// Tuning knobs for a scan.
struct ScanConfig: Sendable {
    /// How many historical (not-running) sessions to fully parse, newest first.
    var maxHistorical: Int = 60
    /// Only include historical sessions touched within this many days.
    var historicalWindowDays: Double = 45
}

/// Reuses parsed transcripts (and historical subagent walks) across refreshes when unchanged.
/// Guarded by a lock so it can be shared with the off-main scan task. Pruned each scan so it
/// can't grow unbounded over a long-lived process.
final class TranscriptCache: @unchecked Sendable {
    private var store: [String: (mtime: Date, size: Int, parsed: ParsedTranscript)] = [:]
    private var subStore: [String: (mtime: Date, subs: [Subagent])] = [:]
    private let lock = NSLock()

    func parsed(url: URL, sessionId: String, mtime: Date, size: Int) -> ParsedTranscript {
        lock.lock()
        if let e = store[url.path], e.mtime == mtime, e.size == size {
            lock.unlock()
            return e.parsed
        }
        lock.unlock()
        let p = TranscriptReader.read(url: url, sessionId: sessionId)
        lock.lock()
        store[url.path] = (mtime, size, p)
        lock.unlock()
        return p
    }

    /// Cache a subagent enumeration by its directory mtime (used for historical agents, which don't
    /// animate baby agents — running agents always re-scan fresh so their crew stays live).
    func subagents(dirPath: String, mtime: Date, compute: () -> [Subagent]) -> [Subagent] {
        lock.lock()
        if let e = subStore[dirPath], e.mtime == mtime {
            lock.unlock()
            return e.subs
        }
        lock.unlock()
        let s = compute()
        lock.lock()
        subStore[dirPath] = (mtime, s)
        lock.unlock()
        return s
    }

    /// Drop entries no longer in the working set.
    func evict(keepingTranscripts: Set<String>, keepingSubDirs: Set<String>) {
        lock.lock()
        store = store.filter { keepingTranscripts.contains($0.key) }
        subStore = subStore.filter { keepingSubDirs.contains($0.key) }
        lock.unlock()
    }
}

/// Orchestrates a full read of the Claude directories into a `Terrarium` snapshot.
/// Pure I/O + value types — safe to run off the main actor.
enum AgentScanner {
    private struct IndexEntry {
        let sessionId: String
        let url: URL
        let mtime: Date
        let size: Int
    }

    static func scan(
        config: ScanConfig = ScanConfig(),
        customNames: [String: String] = [:],
        cache: TranscriptCache? = nil,
        codexCache: CodexTranscriptCache? = nil,
        now: Date = Date()
    ) -> Terrarium {
        let index = buildIndex()
        let psMap = ProcessEnricher.snapshot()

        // Liveness: kill(pid,0) says the pid exists, but a stale session file + PID reuse could point
        // at an unrelated process. When we have a Claude-process set from `ps`, require membership so
        // a recycled pid can't surface as a phantom running agent. (Fall back to kill-only if ps failed.)
        let verifyLive = !psMap.isEmpty
        let live = LiveSessionScanner.scan().filter { !verifyLive || psMap[$0.pid] != nil }
        let liveIds = Set(live.map(\.sessionId))

        var agents: [Agent] = []
        var keepSubDirs: Set<String> = []

        // --- Live agents ---
        for session in live {
            let entry = index[session.sessionId]
            let parsed = entry.map { parse($0, cache: cache) }
            let bits = psMap[session.pid]

            var cwd = !session.cwd.isEmpty ? session.cwd : (parsed?.cwd ?? "")
            if cwd.isEmpty { cwd = Agent.unknownLocation }   // never render a blank "" courtyard
            let activity = parsed?.lastActivity ?? entry?.mtime ?? session.startedAt

            var agent = Agent(sessionId: session.sessionId)
            agent.pid = session.pid
            agent.isRunning = true
            agent.defaultName = session.name
            agent.nameSource = session.nameSource
            agent.customName = customNames[session.sessionId]
            agent.generatedName = NameGenerator.name(for: session.sessionId)
            agent.cwd = cwd
            agent.gitBranch = parsed?.gitBranch
            agent.title = parsed?.title
            agent.lastPrompt = parsed?.lastPrompt
            agent.model = bits?.model
            agent.effort = bits?.effort
            agent.ultracode = bits?.ultracode ?? false
            agent.addedDirs = bits?.addedDirs ?? []
            agent.startedAt = session.startedAt
            agent.lastActivity = activity
            // Running agents always re-scan subagents fresh so their baby-agent crew stays live.
            agent.subagents = entry.map { SubagentScanner.scan(parentTranscript: $0.url) } ?? []
            agent.recentFiles = parsed?.recentFiles ?? []
            agents.append(agent)
        }

        // --- Historical agents (recently talked to, not running) ---
        let cutoff = now.addingTimeInterval(-config.historicalWindowDays * 86_400)
        let historical = index.values
            .filter { !liveIds.contains($0.sessionId) && $0.mtime >= cutoff }
            .sorted { $0.mtime > $1.mtime }
            .prefix(config.maxHistorical)

        for entry in historical {
            let parsed = parse(entry, cache: cache)
            let cwd = parsed.cwd ?? ""
            guard !cwd.isEmpty else { continue }   // can't place a agent with no home

            var agent = Agent(sessionId: entry.sessionId)
            agent.customName = customNames[entry.sessionId]
            agent.generatedName = NameGenerator.name(for: entry.sessionId)
            agent.cwd = cwd
            agent.gitBranch = parsed.gitBranch
            agent.title = parsed.title
            agent.lastPrompt = parsed.lastPrompt
            agent.lastActivity = parsed.lastActivity ?? entry.mtime
            agent.recentFiles = parsed.recentFiles
            agent.subagents = historicalSubagents(for: entry.url, cache: cache, keep: &keepSubDirs)
            agents.append(agent)
        }

        cache?.evict(keepingTranscripts: Set(index.values.map { $0.url.path }),
                     keepingSubDirs: keepSubDirs)

        // Codex sessions are appended as the same provider-tagged Agent value type, right before
        // grouping — `group()` below is provider-agnostic (keys purely on `cwd`), so a Codex session
        // sharing a working directory with a Claude one lands in the same Habitat automatically.
        agents.append(contentsOf: CodexScanner.scan(config: config, customNames: customNames, cache: codexCache, now: now))

        return Terrarium(environments: group(agents), scannedAt: now)
    }

    /// Historical subagent walks are cached by directory mtime (they don't animate baby agents).
    private static func historicalSubagents(for transcript: URL, cache: TranscriptCache?, keep: inout Set<String>) -> [Subagent] {
        let dir = SubagentScanner.directory(for: transcript)
        let mtime = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        keep.insert(dir.path)
        if let cache {
            return cache.subagents(dirPath: dir.path, mtime: mtime) {
                SubagentScanner.scan(parentTranscript: transcript)
            }
        }
        return SubagentScanner.scan(parentTranscript: transcript)
    }

    // MARK: - grouping

    private static func group(_ agents: [Agent]) -> [Habitat] {
        let byCwd = Dictionary(grouping: agents, by: \.cwd)
        var groups = byCwd.map { path, members -> Habitat in
            let sorted = members.sorted { a, b in
                if a.isRunning != b.isRunning { return a.isRunning }   // running first
                return (a.lastActivity ?? .distantPast) > (b.lastActivity ?? .distantPast)
            }
            return Habitat(path: path, agents: sorted)
        }
        groups.sort { a, b in
            if a.hasRunning != b.hasRunning { return a.hasRunning }     // live neighborhoods first
            return (a.mostRecentActivity ?? .distantPast) > (b.mostRecentActivity ?? .distantPast)
        }
        return groups
    }

    // MARK: - transcript index

    private static func parse(_ entry: IndexEntry, cache: TranscriptCache?) -> ParsedTranscript {
        if let cache {
            return cache.parsed(url: entry.url, sessionId: entry.sessionId, mtime: entry.mtime, size: entry.size)
        }
        return TranscriptReader.read(url: entry.url, sessionId: entry.sessionId)
    }

    /// Map every top-level `<sessionId>.jsonl` under `projects/*/` to its file (newest wins on collision).
    private static func buildIndex() -> [String: IndexEntry] {
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: ClaudeHome.projects, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [:] }

        var index: [String: IndexEntry] = [:]
        for dir in projectDirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            guard let files = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
            ) else { continue }

            for file in files where file.pathExtension == "jsonl" {
                let sessionId = file.deletingPathExtension().lastPathComponent
                let rv = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let mtime = rv?.contentModificationDate ?? .distantPast
                let size = rv?.fileSize ?? 0
                let entry = IndexEntry(sessionId: sessionId, url: file, mtime: mtime, size: size)
                if let existing = index[sessionId], existing.mtime >= mtime { continue }
                index[sessionId] = entry
            }
        }
        return index
    }
}
