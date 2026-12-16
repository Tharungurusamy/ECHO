import Foundation

/// Bounded rapid-learning behavioural modifier scoped to a desktop context (`PHASE-J J2`).
///
/// Deltas are strictly clamped into `[-UtilityScorerConfiguration.maxRapidLearningDelta, +maxRapidLearningDelta]`
/// (`[-0.5, +0.5]`) and evaluated exclusively inside Stage 3 utility/policy scoring so they can never
/// override Stage 1 `HardSafetyGate` or Stage 2 `FeasibilityMask` safety invariants.
public struct BehaviourPolicyDelta: Equatable, Codable, Sendable, Identifiable {
    public static let globalScope = "global"

    public let id: String
    public let targetKey: String
    public let contextScope: String
    public let delta: Double
    public let sourceEventID: Int?
    public let updatedAt: Date

    public init(
        id: String,
        targetKey: String,
        contextScope: String = BehaviourPolicyDelta.globalScope,
        delta: Double,
        sourceEventID: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetKey = Self.normalizeTargetKey(targetKey)
        self.contextScope = Self.normalizeContextScope(contextScope)
        self.delta = Self.clampDelta(delta)
        self.sourceEventID = sourceEventID
        self.updatedAt = updatedAt
    }

    /// Maps `targetKey` onto a concrete Stage 3 `BehaviourID` when the modifier targets a discrete behaviour.
    public var targetBehaviourID: BehaviourID? {
        switch targetKey {
        case "wander":
            return .wander
        case "look_around", "ambient_cue", "ambient_cues":
            return .lookAround
        case "sit":
            return .sit
        case "sleep":
            return .sleep
        case "greet":
            return .greet
        case "idle":
            return .idle
        case "listen":
            return .listen
        case "think":
            return .think
        case "talk":
            return .talk
        case "work_focus":
            return .workFocus
        default:
            return BehaviourID(rawValue: targetKey)
        }
    }

    public func matches(contextCategoryName: String) -> Bool {
        if contextScope == Self.globalScope || contextScope == "*" || contextScope.isEmpty {
            return true
        }
        return contextScope == Self.normalizeContextScope(contextCategoryName)
    }

    public static func clampDelta(_ rawValue: Double) -> Double {
        let bound = UtilityScorerConfiguration.maxRapidLearningDelta
        guard rawValue.isFinite else { return 0.0 }
        return min(max(rawValue, -bound), bound)
    }

    public static func normalizeTargetKey(_ rawKey: String) -> String {
        let normalized = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "ambient_cue", "ambient_cues", "lookaround":
            return "look_around"
        default:
            return normalized
        }
    }

    public static func normalizeContextScope(_ rawScope: String) -> String {
        let normalized = rawScope.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "", "*", "all", "global":
            return globalScope
        case "coding", "code", "ide", "programming":
            return "development"
        case "web", "browsing":
            return "browser"
        case "chat", "messaging":
            return "communication"
        case "docs", "reading":
            return "documentation"
        default:
            return normalized
        }
    }
}

/// Deterministic Stage 3 policy delta store that resolves clamped per-context offsets (`PHASE-J J2`).
public struct BehaviourPolicyDeltaStore: Equatable, Codable, Sendable {
    public private(set) var deltas: [BehaviourPolicyDelta]

    public init(deltas: [BehaviourPolicyDelta] = []) {
        var sanitized: [BehaviourPolicyDelta] = []
        sanitized.reserveCapacity(deltas.count)
        for item in deltas {
            Self.insertOrReplace(item, into: &sanitized)
        }
        self.deltas = sanitized
    }

    public mutating func replaceAll(_ newDeltas: [BehaviourPolicyDelta]) {
        var sanitized: [BehaviourPolicyDelta] = []
        sanitized.reserveCapacity(newDeltas.count)
        for item in newDeltas {
            Self.insertOrReplace(item, into: &sanitized)
        }
        self.deltas = sanitized
    }

    public mutating func upsert(_ delta: BehaviourPolicyDelta) {
        Self.insertOrReplace(delta, into: &deltas)
    }

    @discardableResult
    public mutating func remove(id: String) -> Bool {
        let before = deltas.count
        deltas.removeAll { $0.id == id }
        return deltas.count != before
    }

    public mutating func removeAll() {
        deltas.removeAll()
    }

    /// Resolves and strictly clamps (`[-0.5, +0.5]`) the net modifier for an arbitrary key (e.g. `cursor_gaze` or `wander`).
    public func resolvedModifier(forKey key: String, contextCategoryName: String) -> Double {
        let normalizedKey = BehaviourPolicyDelta.normalizeTargetKey(key)
        var total = 0.0
        for item in deltas where item.targetKey == normalizedKey && item.matches(contextCategoryName: contextCategoryName) {
            total += item.delta
        }
        return BehaviourPolicyDelta.clampDelta(total)
    }

    /// Resolves and strictly clamps (`[-0.5, +0.5]`) all active discrete behaviour deltas for the given desktop context.
    public func resolvedBehaviourDeltas(forContextCategory contextCategoryName: String) -> [BehaviourID: Double] {
        var sums: [BehaviourID: Double] = [:]
        for item in deltas where item.matches(contextCategoryName: contextCategoryName) {
            guard let behaviourID = item.targetBehaviourID else { continue }
            sums[behaviourID, default: 0.0] += item.delta
        }
        var clamped: [BehaviourID: Double] = [:]
        clamped.reserveCapacity(sums.count)
        for (behaviourID, rawSum) in sums {
            let bounded = BehaviourPolicyDelta.clampDelta(rawSum)
            if bounded != 0.0 {
                clamped[behaviourID] = bounded
            }
        }
        return clamped
    }

    /// Converts a clamped `[-0.5, +0.5]` delta into a clean `[0.0, 2.0]` frequency multiplier (`0.0 -> 1.0`).
    public static func probabilityMultiplier(forClampedDelta delta: Double) -> Double {
        let clamped = BehaviourPolicyDelta.clampDelta(delta)
        return min(max(1.0 + (clamped * 2.0), 0.0), 2.0)
    }

    private static func insertOrReplace(_ item: BehaviourPolicyDelta, into list: inout [BehaviourPolicyDelta]) {
        if let idx = list.firstIndex(where: { $0.id == item.id }) {
            list[idx] = item
        } else if let idx = list.firstIndex(where: {
            $0.targetKey == item.targetKey && $0.contextScope == item.contextScope
        }) {
            list[idx] = item
        } else {
            list.append(item)
        }
    }
}
