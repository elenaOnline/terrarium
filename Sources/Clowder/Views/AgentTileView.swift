import SwiftUI

/// One Claude at rest inside its environment: critter + name pill + a small cluster of children.
/// The detail lives in the hover popover; the tile stays a face + name.
struct AgentTileView: View {
    let agent: Agent
    let tint: EnvTint
    let now: Date
    var onRename: (String?) -> Void
    var onHoverChange: (Bool) -> Void

    static let tileWidth: CGFloat = 100

    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var isHovered = false
    @State private var isEditing = false

    private var status: AgentStatus { AgentStatus.of(agent, now: now) }
    private var color: Color { palette.critter(for: tint) }
    private var liveKids: [Subagent] {
        var seen = Set<String>()
        return agent.liveSubagents(now: now).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(spacing: 8) {
            CritterView(status: status, color: color, seed: Bounce.seed(agent.sessionId))
                .frame(height: 54)
                .contentShape(Rectangle())
                .onTapGesture { AgentActions.open(agent, openURL: openURL) }

            NamePill(agent: agent, status: status, isEditing: $isEditing, onRename: onRename)

            if !liveKids.isEmpty {
                HStack(spacing: 7) {
                    ForEach(Array(liveKids.prefix(4))) { sub in
                        ChildHead(color: color, seed: Bounce.seed(sub.id))
                    }
                    if liveKids.count > 4 {
                        Text("+\(liveKids.count - 4)").font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
                    }
                }
                .frame(height: 20, alignment: .bottom)   // reserve hop headroom, bottom-anchored
                .transition(.opacity)
            } else {
                Spacer().frame(height: 20)               // match the row height so kid-less tiles don't jump
            }
        }
        .frame(maxWidth: .infinity)
        .scaleEffect(isHovered ? 1.03 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: isHovered)
        .zIndex(isHovered ? 10 : 0)
        .onHover { hovering in
            isHovered = hovering
            onHoverChange(hovering)
        }
        .anchorPreference(key: HoverAnchorKey.self, value: .bounds) { anchor in
            isHovered ? [agent.id: anchor] : [:]
        }
        .contextMenu {
            Button("Rename") { isEditing = true }
            Button("Reveal in Finder") { AgentActions.revealFolder(agent.cwd) }
            if agent.isRunning { Button("Open in Claude") { AgentActions.open(agent, openURL: openURL) } }
            Divider()
            Button("Copy Folder Path") { AgentActions.copy(agent.cwd) }
            Button("Copy Session ID") { AgentActions.copy(agent.sessionId) }
        }
    }
}
