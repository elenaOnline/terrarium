import SwiftUI

/// Status derived from read-only data. `running` = process alive; `done` = finished recently and
/// settled; `asleep` = long idle. (The spec's waiting/blocked need signals we can't read passively.)
enum AgentStatus {
    case running, done, asleep

    static let doneWindow: TimeInterval = 24 * 3600   // not running, but active within a day → "done"

    static func of(_ agent: Agent, now: Date = Date()) -> AgentStatus {
        if agent.isRunning { return .running }
        let secs = agent.lastActivity.map { max(0, now.timeIntervalSince($0)) } ?? .greatestFiniteMagnitude
        return secs < doneWindow ? .done : .asleep
    }

    var showsDot: Bool { self != .asleep }
    var usesSleepingFace: Bool { self == .asleep }

    /// Opacity of the critter — floored so even sleeping Claudes stay legible over the dither.
    var opacity: Double {
        switch self {
        case .running: return 1.0
        case .done: return 0.80
        case .asleep: return 0.78
        }
    }

    func dotColor(_ p: Palette) -> Color {
        switch self {
        case .running: return p.running
        case .done: return p.done
        case .asleep: return p.faint
        }
    }

    var label: String {
        switch self {
        case .running: return "running"
        case .done: return "done"
        case .asleep: return "asleep"
        }
    }
}
