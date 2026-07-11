import SwiftUI
import AppKit

/// Best-effort actions on a agent. Primary click tries to open the session in the Claude desktop
/// app via a deep link; if that isn't handled, it falls back to revealing the working folder.
/// Codex has no verified per-session deep link (every rollout lives inside one ChatGPT.app/Codex.app
/// process), so its "open" is honestly just revealing the working folder in Finder.
enum AgentActions {
    static func open(_ agent: Agent, openURL: OpenURLAction) {
        switch agent.provider {
        case .codex:
            revealFolder(agent.cwd)
        case .claude:
            if let url = URL(string: "claude://session/\(agent.sessionId)") {
                openURL(url) { accepted in
                    if !accepted { revealFolder(agent.cwd) }
                }
            } else {
                revealFolder(agent.cwd)
            }
        }
    }

    /// Open the working directory in Finder.
    static func revealFolder(_ path: String) {
        guard !path.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    /// Reveal (select) a specific file in Finder.
    static func revealFile(_ path: String) {
        guard !path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func copy(_ string: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
    }
}
