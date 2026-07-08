import Foundation

/// Counts the subagents ("baby agents") a session spun off.
///
/// Subagent transcripts live at:
///   `projects/<enc>/<sessionId>/subagents/**/agent-*.jsonl`
/// We derive that folder from the parent transcript URL (drop `.jsonl`, append `/subagents`).
enum SubagentScanner {
    /// The `subagents` directory for a given parent transcript.
    static func directory(for parentTranscript: URL) -> URL {
        parentTranscript.deletingPathExtension().appendingPathComponent("subagents", isDirectory: true)
    }

    static func scan(parentTranscript: URL) -> [Subagent] {
        let base = directory(for: parentTranscript)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: base.path, isDirectory: &isDir), isDir.boolValue else { return [] }

        guard let walker = fm.enumerator(
            at: base,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var found: [Subagent] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            guard name.hasPrefix("agent-"), url.pathExtension == "jsonl" else { continue }
            // Parent workflow folder (e.g. "wf_28a0fde8-35e") makes a nice label.
            let workflow = url.deletingLastPathComponent().lastPathComponent
            let id = url.deletingPathExtension().lastPathComponent
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            found.append(Subagent(id: id, label: workflow.hasPrefix("wf_") ? workflow : nil, lastActivity: mtime))
        }
        return found
    }
}
