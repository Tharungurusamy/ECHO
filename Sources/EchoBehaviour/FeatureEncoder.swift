import Foundation

/// Validated `32`-dim encoded feature payload matching `Resources/Config/feature_schema.json` (`E4`).
public struct EncodedBehaviourFeatures: Equatable, Sendable {
    public let schemaVersion: Int
    public let schemaHash: String
    public let values: [Double]

    public init(schemaVersion: Int, schemaHash: String, values: [Double]) {
        self.schemaVersion = schemaVersion
        self.schemaHash = schemaHash
        self.values = values
    }
}

/// Deterministic, privacy-safe pure-Swift feature encoder mirroring `backend/echo_core/behaviour_nn/dataset.py` (`E4`).
public enum BehaviourFeatureEncoder {
    public static let contextCategoryOrder: [String] = [
        "unknown",
        "development",
        "communication",
        "browser",
        "creative",
        "productivity",
        "media",
        "other",
    ]

    public static let activityStateOrder: [String] = [
        "active",
        "idle",
        "away",
        "locked",
        "sleeping",
        "unknown",
    ]

    public static func encode(
        snapshot: BehaviourScoreContextSnapshot,
        schema: BehaviourFeatureSchemaDocument = BehaviourFeatureSchema.canonicalV1(),
        typingSuppressionWindow: TimeInterval = 3.0,
        interactionRecencySeconds: TimeInterval? = nil,
        calendar: Calendar = .current
    ) -> EncodedBehaviourFeatures {
        let state = snapshot.internalState
        let safeWindow = typingSuppressionWindow.isFinite ? max(0.0, typingSuppressionWindow) : 3.0

        let typingRecencyNorm: Double
        let isTypingSuppressed: Double
        if let typingInactivity = snapshot.typingInactivitySeconds, typingInactivity.isFinite {
            let clamped = min(max(0.0, typingInactivity), 30.0)
            typingRecencyNorm = BehaviourValueNormalizer.clampUnit(1.0 - (clamped / 30.0))
            isTypingSuppressed = typingInactivity < safeWindow ? 1.0 : 0.0
        } else {
            typingRecencyNorm = 0.0
            isTypingSuppressed = 0.0
        }

        let awayDurationNorm = BehaviourValueNormalizer.clampUnit(
            min(max(0.0, snapshot.awayDurationSeconds), 1_800.0) / 1_800.0
        )
        let wanderMultiplierNorm = BehaviourValueNormalizer.clampUnit(snapshot.wanderProbabilityMultiplier / 2.0)
        let idleMultiplierNorm = BehaviourValueNormalizer.clampUnit(snapshot.idleDurationMultiplier / 3.0)
        let ambientMultiplierNorm = BehaviourValueNormalizer.clampUnit(snapshot.ambientCueFrequencyMultiplier / 2.0)

        let components = calendar.dateComponents([.hour, .minute], from: snapshot.timestamp)
        let hourFloat = Double(components.hour ?? 12) + Double(components.minute ?? 0) / 60.0
        let angle = 2.0 * Double.pi * (hourFloat / 24.0)
        let hourSin = BehaviourValueNormalizer.clampUnit(0.5 * (sin(angle) + 1.0))
        let hourCos = BehaviourValueNormalizer.clampUnit(0.5 * (cos(angle) + 1.0))
        let isLateNight: Double = (hourFloat >= 22.0 || hourFloat < 6.0) ? 1.0 : 0.0

        let interactionRecencyNorm: Double
        if let interactionRecencySeconds, interactionRecencySeconds.isFinite {
            let clamped = min(max(0.0, interactionRecencySeconds), 15.0)
            interactionRecencyNorm = BehaviourValueNormalizer.clampUnit(1.0 - (clamped / 15.0))
        } else {
            interactionRecencyNorm = 0.0
        }

        var values: [Double] = [
            BehaviourValueNormalizer.clampUnit(state.energy),
            BehaviourValueNormalizer.clampUnit(state.engagement),
            BehaviourValueNormalizer.clampUnit(state.curiosity),
            typingRecencyNorm,
            awayDurationNorm,
            wanderMultiplierNorm,
            idleMultiplierNorm,
            ambientMultiplierNorm,
            hourSin,
            hourCos,
            snapshot.isFullscreen ? 1.0 : 0.0,
            snapshot.isQuietModeEnabled ? 1.0 : 0.0,
            snapshot.isAutonomousMovementEnabled ? 1.0 : 0.0,
            snapshot.allowsWanderingByPolicy ? 1.0 : 0.0,
            snapshot.allowsAmbientCuesByPolicy ? 1.0 : 0.0,
        ]

        let normalizedCategory = contextCategoryOrder.contains(snapshot.contextCategoryName)
            ? snapshot.contextCategoryName
            : "unknown"
        for category in contextCategoryOrder {
            values.append(category == normalizedCategory ? 1.0 : 0.0)
        }

        let normalizedActivity = activityStateOrder.contains(snapshot.activityStateName)
            ? snapshot.activityStateName
            : "unknown"
        for activity in activityStateOrder {
            values.append(activity == normalizedActivity ? 1.0 : 0.0)
        }

        values.append(isTypingSuppressed)
        values.append(isLateNight)
        values.append(interactionRecencyNorm)

        return EncodedBehaviourFeatures(
            schemaVersion: schema.schemaVersion,
            schemaHash: schema.schemaHash,
            values: values
        )
    }
}
