import SwiftUI

/// One Claude at rest inside its environment: critter + name pill + a small cluster of children.
/// The detail lives in the selection drawer (and, briefly, the hover popover); the tile stays a
/// face + name.
///
/// The shared per-tile clock lives here: ONE `TimelineView` wraps the tile's entire inner content
/// (critter, name pill, kid row) — never the panel/dither in HabitatView — so each animated frame
/// re-evaluates only that ~100pt-wide column. The clock only runs for tiles that need motion
/// (running, done) and only when reduce-motion is off; asleep and reduce-motion tiles render the
/// exact same tree with `time: nil` and NO `TimelineView` at all (zero standing clocks), which
/// every offset/scale/blink in CritterView and ChildHead short-circuits to neutral. (The name pill's
/// inputs are frame-stable, so including it under the clock doesn't actually re-execute its body
/// per frame — it costs nothing extra to fold it in.)
struct AgentTileView: View {
    let agent: Agent
    let tint: EnvTint
    let now: Date
    var onRename: (String?) -> Void
    var onHoverChange: (Bool) -> Void

    static let tileWidth: CGFloat = 100

    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.selectedAgentID) private var selectedAgentID
    @Environment(\.selectAgentAction) private var selectAgent
    @State private var isHovered = false
    @State private var isEditing = false
    @State private var popScale: CGFloat = 1   // event-driven one-shot spring (status transitions)

    private var status: AgentStatus { AgentStatus.of(agent, now: now) }
    private var color: Color { palette.critter(for: tint) }
    private var isSelected: Bool { selectedAgentID == agent.id }
    private var liveKids: [Subagent] {
        var seen = Set<String>()
        return agent.liveSubagents(now: now).filter { seen.insert($0.id).inserted }
    }
    /// Only running/done tiles get a clock (a gentle resting breath for done); asleep and
    /// reduce-motion never instantiate one, so there is zero per-frame work for them.
    private var clockActive: Bool {
        (status == .running || status == .done) && !reduceMotion
    }

    var body: some View {
        Group {
            if clockActive {
                TimelineView(.animation) { context in
                    tileContent(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                tileContent(time: nil)
            }
        }
        .scaleEffect((isHovered ? 1.03 : 1) * popScale)
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: isHovered)
        .zIndex(isHovered ? 10 : 0)
        .onHover { hovering in
            isHovered = hovering
            onHoverChange(hovering)
        }
        .anchorPreference(key: HoverAnchorKey.self, value: .bounds) { anchor in
            isHovered ? [agent.id: anchor] : [:]
        }
        // A non-resizing overlay ring: never changes the tile's measured size, so it can't trigger
        // a masonry repack when selection changes.
        .overlay(selectionRing)
        .contextMenu {
            Button("Rename") { isEditing = true }
            Button("Reveal in Finder") { AgentActions.revealFolder(agent.cwd) }
            if agent.isRunning && agent.provider == .claude {
                Button("Open in Claude") {
                    AgentActions.open(agent, openURL: openURL)
                }
            }
            Divider()
            Button("Copy Folder Path") { AgentActions.copy(agent.cwd) }
            Button("Copy Session ID") { AgentActions.copy(agent.sessionId) }
        }
        // One-shot springs: no standing timer, they fire once on the transition and relax to neutral.
        .onChange(of: status) { _, newStatus in
            guard !reduceMotion else { return }
            switch newStatus {
            case .running:
                popScale = 0.94   // anticipation squash…
                withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { popScale = 1.0 }   // …then pop
            case .asleep:
                popScale = 1.015   // brief settle down to rest
                withAnimation(.spring(response: 0.6, dampingFraction: 0.92)) { popScale = 1.0 }
            case .done:
                break
            }
        }
    }

    /// The tile's inner content, a pure function of an optionally-nil clock `time` threaded into
    /// both the critter and the kid row from the single outer `TimelineView` (or `nil`/no clock).
    @ViewBuilder
    private func tileContent(time: Double?) -> some View {
        VStack(spacing: 8) {
            CritterView(status: status, color: color, seed: Bounce.seed(agent.sessionId), time: time, provider: agent.provider)
                .frame(height: 54)
                .contentShape(Rectangle())
                // Tap toggles selection (opens/closes the detail drawer) — it never launches Claude;
                // that lives on the drawer's primary button and the context menu below.
                .onTapGesture { selectAgent(agent.id) }

            NamePill(agent: agent, status: status, isEditing: $isEditing, onRename: onRename)

            kidCluster(time: time)
        }
        .frame(maxWidth: .infinity)
    }

    // Emptiness (kid-count > 0 vs not) is the ONLY axis that carries the enter/exit transition;
    // clockActive is a nested, orthogonal switch upstream (in `tileContent`'s caller) so a status
    // change (e.g. running → asleep, which flips clockActive) never re-triggers the spring-in.
    @ViewBuilder
    private func kidCluster(time: Double?) -> some View {
        if liveKids.isEmpty {
            Spacer().frame(height: 36)               // match the row height so kid-less tiles don't jump
        } else {
            kidRow(time: time)
                .frame(height: 36, alignment: .bottom)   // reserve hop headroom, bottom-anchored
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .animation(.spring(response: 0.32, dampingFraction: 0.62), value: liveKids.count)
        }
    }

    private func kidRow(time: Double?) -> some View {
        HStack(spacing: 7) {
            ForEach(Array(liveKids.prefix(4))) { sub in
                ChildHead(color: color, seed: Bounce.seed(sub.id), time: time, provider: sub.provider)
            }
            if liveKids.count > 4 {
                Text("+\(liveKids.count - 4)").font(TerrariumFonts.mono(9)).foregroundStyle(palette.faint)
            }
        }
    }

    /// A quiet indigo ring (+ faint wash) around the selected tile, at roughly the tile bounds.
    @ViewBuilder
    private var selectionRing: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.indigo.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(palette.indigo.opacity(0.55), lineWidth: 1.5)
                )
                .padding(-6)
                .allowsHitTesting(false)
        }
    }
}
