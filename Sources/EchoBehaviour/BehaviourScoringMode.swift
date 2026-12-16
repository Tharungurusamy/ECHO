import Foundation

/// Active advisory scoring policy mode behind `EchoBehaviour` Stage 1–4 guardrails (`PHASE-O O3`).
public enum BehaviourScoringPolicyMode: String, Codable, Equatable, Sendable, CaseIterable {
    case supervisedMLP = "mlp"
    case contextualBandit = "bandit"

    public var displayName: String {
        switch self {
        case .supervisedMLP:
            return "Supervised MLP (v0.1.0)"
        case .contextualBandit:
            return "Contextual Bandit (Conservative LinUCB)"
        }
    }
}

/// Pure-Swift advisory scoring routing preferences passed across `EchoBridge` (`O3`).
public struct BehaviourPolicyRoutingOptions: Codable, Equatable, Sendable {
    public let policyMode: BehaviourScoringPolicyMode
    public let shadowModeEnabled: Bool

    public static let supervisedDefault = BehaviourPolicyRoutingOptions(
        policyMode: .supervisedMLP,
        shadowModeEnabled: false
    )

    public init(
        policyMode: BehaviourScoringPolicyMode = .supervisedMLP,
        shadowModeEnabled: Bool = false
    ) {
        self.policyMode = policyMode
        self.shadowModeEnabled = shadowModeEnabled
    }
}
