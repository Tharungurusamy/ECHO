import Foundation

/// Coarse agent task status mirrored into `EchoBehaviour` / `EchoPresence` character cues (`PHASE-N N3`).
public enum AgentTaskPresenceState: String, Codable, Equatable, Sendable {
    case idle
    case planning
    case running
    case awaitingApproval = "awaiting_approval"
    case verifying
    case completed
    case failed
    case cancelled

    public init(wireStatus: String) {
        switch wireStatus.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "planning":
            self = .planning
        case "running":
            self = .running
        case "awaiting_approval":
            self = .awaitingApproval
        case "verifying":
            self = .verifying
        case "completed":
            self = .completed
        case "failed":
            self = .failed
        case "cancelled":
            self = .cancelled
        default:
            self = .idle
        }
    }

    /// Maps task activity to ECHO's physical `BehaviourID` cue without leaking cognitive internals.
    public var targetBehaviourCue: BehaviourID? {
        switch self {
        case .idle:
            return nil
        case .planning:
            return .think
        case .running, .verifying:
            return .workFocus
        case .awaitingApproval:
            return .listen
        case .completed:
            return .greet
        case .failed, .cancelled:
            return .idle
        }
    }
}
