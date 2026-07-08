import SwiftUI

/// The agent's name pill, carrying the status dot. Click to rename; Return/blur commits, Esc cancels.
struct NamePill: View {
    let agent: Agent
    let status: AgentStatus
    @Binding var isEditing: Bool
    var onRename: (String?) -> Void

    @Environment(\.palette) private var palette
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(status.dotColor(palette))
                .frame(width: 7, height: 7)
                .overlay {
                    if status == .running {
                        Circle().stroke(palette.running.opacity(0.18), lineWidth: 3).frame(width: 7, height: 7)
                    }
                }
            if isEditing {
                TextField("name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(TerrariumFonts.mono(11))
                    .foregroundStyle(palette.ink)
                    .tint(palette.indigo)
                    .focused($focused)
                    .frame(minWidth: 40)
                    .onSubmit(commit)
                    .onExitCommand(perform: cancel)
                    .onChange(of: focused) { _, f in if !f { commit() } }
            } else {
                Text(agent.displayName)
                    .font(TerrariumFonts.mono(11))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: 108)
        .fixedSize(horizontal: !isEditing, vertical: true)
        .namePillGlass(palette)
        .contentShape(Rectangle())
        // Click the name to rename (the editor's own taps place the cursor; guard avoids re-triggering).
        .onTapGesture { if !isEditing { isEditing = true } }
        .onChange(of: isEditing) { _, editing in if editing { begin() } }
        .onAppear { if isEditing { begin() } }
        .help("Click to rename")
        .accessibilityLabel("\(agent.displayName), \(status.label)")
    }

    private func begin() { draft = agent.displayName; DispatchQueue.main.async { focused = true } }
    private func commit() {
        guard isEditing else { return }
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        onRename(t.isEmpty || t == agent.defaultName || t == agent.generatedName ? nil : t)
    }
    private func cancel() { isEditing = false; focused = false }
}
