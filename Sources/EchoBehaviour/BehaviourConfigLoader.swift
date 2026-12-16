import Foundation

/// Decodable JSON configuration schema loaded from `Resources/Config/default_behaviour.json` (`PHASE-D D4`).
public struct BehaviourConfigurationDocument: Equatable, Codable, Sendable {
    public struct SafetyGateSection: Equatable, Codable, Sendable {
        public let typingSuppressionWindow: TimeInterval?
        public let suppressesCursorReactionWhileTyping: Bool?

        public init(
            typingSuppressionWindow: TimeInterval? = nil,
            suppressesCursorReactionWhileTyping: Bool? = nil
        ) {
            self.typingSuppressionWindow = typingSuppressionWindow
            self.suppressesCursorReactionWhileTyping = suppressesCursorReactionWhileTyping
        }
    }

    public struct FeasibilitySection: Equatable, Codable, Sendable {
        public let minDwellDurations: [String: TimeInterval]?
        public let cooldownDurations: [String: TimeInterval]?

        public init(
            minDwellDurations: [String: TimeInterval]? = nil,
            cooldownDurations: [String: TimeInterval]? = nil
        ) {
            self.minDwellDurations = minDwellDurations
            self.cooldownDurations = cooldownDurations
        }
    }

    public struct HysteresisSection: Equatable, Codable, Sendable {
        public let switchThreshold: Double?
        public let interruptionResumeMaxAge: TimeInterval?
        public let maxStackDepth: Int?

        public init(
            switchThreshold: Double? = nil,
            interruptionResumeMaxAge: TimeInterval? = nil,
            maxStackDepth: Int? = nil
        ) {
            self.switchThreshold = switchThreshold
            self.interruptionResumeMaxAge = interruptionResumeMaxAge
            self.maxStackDepth = maxStackDepth
        }
    }

    public struct InternalStateSection: Equatable, Codable, Sendable {
        public let baselineEnergy: Double?
        public let baselineEngagement: Double?
        public let baselineCuriosity: Double?
        public let baselineFocus: Double?
        public let baselinePlayfulness: Double?
        public let baselineCalmness: Double?
        public let halfLifeSeconds: TimeInterval?
        public let wanderEnergyDrainPerMinute: Double?
        public let sleepEnergyRecoveryPerMinute: Double?
        public let sitEnergyRecoveryPerMinute: Double?
        public let interactionEngagementBoost: Double?
        public let interactionCuriosityBoost: Double?
        public let cueCuriosityDelta: Double?
    }

    public struct UtilityScorerSection: Equatable, Codable, Sendable {
        public let baseWeight: Double?
        public let nnAdvisoryWeight: Double?
        public let awaySleepDelay: TimeInterval?
    }

    public let schemaVersion: Int?
    public let decisionCadenceHz: Double?
    public let safetyGate: SafetyGateSection?
    public let feasibility: FeasibilitySection?
    public let hysteresis: HysteresisSection?
    public let internalState: InternalStateSection?
    public let utilityScorer: UtilityScorerSection?

    public func toArbitratorConfiguration() -> BehaviourArbitratorConfiguration {
        let defaultConfig = BehaviourArbitratorConfiguration()

        let resolvedSafety = SafetyGateConfiguration(
            typingSuppressionWindow: safetyGate?.typingSuppressionWindow
                ?? defaultConfig.safetyGate.typingSuppressionWindow,
            suppressesCursorReactionWhileTyping: safetyGate?.suppressesCursorReactionWhileTyping
                ?? defaultConfig.safetyGate.suppressesCursorReactionWhileTyping
        )

        var resolvedDwells = FeasibilityMaskConfiguration.defaultMinDwellDurations
        resolvedDwells[.idle] = 0.0
        resolvedDwells[.workFocus] = 0.0
        if let rawDwells = feasibility?.minDwellDurations {
            for (rawKey, value) in rawDwells {
                if let id = BehaviourID(rawValue: rawKey) {
                    resolvedDwells[id] = value
                }
            }
        }

        var resolvedCooldowns = FeasibilityMaskConfiguration.defaultCooldownDurations
        if let rawCooldowns = feasibility?.cooldownDurations {
            for (rawKey, value) in rawCooldowns {
                if let id = BehaviourID(rawValue: rawKey) {
                    resolvedCooldowns[id] = value
                }
            }
        }

        let resolvedFeasibility = FeasibilityMaskConfiguration(
            minDwellDurations: resolvedDwells,
            cooldownDurations: resolvedCooldowns
        )

        let resolvedHysteresis = HysteresisConfiguration(
            switchThreshold: hysteresis?.switchThreshold ?? defaultConfig.hysteresis.switchThreshold,
            interruptionResumeMaxAge: hysteresis?.interruptionResumeMaxAge
                ?? defaultConfig.hysteresis.interruptionResumeMaxAge,
            maxStackDepth: hysteresis?.maxStackDepth ?? defaultConfig.hysteresis.maxStackDepth
        )

        let defaultInternal = defaultConfig.internalState
        let resolvedInternal = InternalStateConfiguration(
            baselineEnergy: internalState?.baselineEnergy ?? defaultInternal.baselineEnergy,
            baselineEngagement: internalState?.baselineEngagement ?? defaultInternal.baselineEngagement,
            baselineCuriosity: internalState?.baselineCuriosity ?? defaultInternal.baselineCuriosity,
            baselineFocus: internalState?.baselineFocus ?? defaultInternal.baselineFocus,
            baselinePlayfulness: internalState?.baselinePlayfulness ?? defaultInternal.baselinePlayfulness,
            baselineCalmness: internalState?.baselineCalmness ?? defaultInternal.baselineCalmness,
            halfLifeSeconds: internalState?.halfLifeSeconds ?? defaultInternal.halfLifeSeconds,
            wanderEnergyDrainPerMinute: internalState?.wanderEnergyDrainPerMinute
                ?? defaultInternal.wanderEnergyDrainPerMinute,
            sleepEnergyRecoveryPerMinute: internalState?.sleepEnergyRecoveryPerMinute
                ?? defaultInternal.sleepEnergyRecoveryPerMinute,
            sitEnergyRecoveryPerMinute: internalState?.sitEnergyRecoveryPerMinute
                ?? defaultInternal.sitEnergyRecoveryPerMinute,
            interactionEngagementBoost: internalState?.interactionEngagementBoost
                ?? defaultInternal.interactionEngagementBoost,
            interactionCuriosityBoost: internalState?.interactionCuriosityBoost
                ?? defaultInternal.interactionCuriosityBoost,
            cueCuriosityDelta: internalState?.cueCuriosityDelta ?? defaultInternal.cueCuriosityDelta
        )

        let defaultScorer = defaultConfig.utilityScorer
        let resolvedScorer = UtilityScorerConfiguration(
            baseWeight: utilityScorer?.baseWeight ?? defaultScorer.baseWeight,
            nnAdvisoryWeight: utilityScorer?.nnAdvisoryWeight ?? defaultScorer.nnAdvisoryWeight,
            awaySleepDelay: utilityScorer?.awaySleepDelay ?? defaultScorer.awaySleepDelay
        )

        return BehaviourArbitratorConfiguration(
            decisionCadenceHz: decisionCadenceHz ?? defaultConfig.decisionCadenceHz,
            safetyGate: resolvedSafety,
            feasibility: resolvedFeasibility,
            hysteresis: resolvedHysteresis,
            internalState: resolvedInternal,
            utilityScorer: resolvedScorer
        )
    }
}

/// Result returned by `BehaviourConfigLoader`, surfacing clean fallback metadata for diagnostics UI.
public struct BehaviourConfigLoadResult: Equatable, Sendable {
    public let configuration: BehaviourArbitratorConfiguration
    public let schemaVersion: Int
    public let sourceDescription: String
    public let wasFallback: Bool
    public let errorDescription: String?

    public init(
        configuration: BehaviourArbitratorConfiguration,
        schemaVersion: Int = 1,
        sourceDescription: String,
        wasFallback: Bool,
        errorDescription: String? = nil
    ) {
        self.configuration = configuration
        self.schemaVersion = schemaVersion
        self.sourceDescription = sourceDescription
        self.wasFallback = wasFallback
        self.errorDescription = errorDescription
    }
}

/// Resilient pure-Swift JSON configuration loader for `Resources/Config/default_behaviour.json` (`PHASE-D D4`).
public enum BehaviourConfigLoader {
    public static func load(
        fromData data: Data,
        sourceDescription: String = "in-memory JSON"
    ) -> BehaviourConfigLoadResult {
        do {
            let document = try JSONDecoder().decode(BehaviourConfigurationDocument.self, from: data)
            let resolved = document.toArbitratorConfiguration()
            return BehaviourConfigLoadResult(
                configuration: resolved,
                schemaVersion: document.schemaVersion ?? 1,
                sourceDescription: sourceDescription,
                wasFallback: false,
                errorDescription: nil
            )
        } catch {
            return fallbackResult(
                sourceDescription: sourceDescription,
                wasFallback: true,
                errorDescription: "Malformed behaviour config (\(sourceDescription)): \(error.localizedDescription)"
            )
        }
    }

    public static func load(fromFileURL url: URL) -> BehaviourConfigLoadResult {
        do {
            let data = try Data(contentsOf: url)
            return load(fromData: data, sourceDescription: url.path)
        } catch {
            return fallbackResult(
                sourceDescription: url.path,
                wasFallback: true,
                errorDescription: "Unable to read behaviour config at \(url.path): \(error.localizedDescription)"
            )
        }
    }

    public static func loadDefault(
        bundle: Bundle = .main,
        fallbackFileURL: URL? = nil
    ) -> BehaviourConfigLoadResult {
        if let bundleConfig = bundle.url(forResource: "default_behaviour", withExtension: "json", subdirectory: "Config") {
            return load(fromFileURL: bundleConfig)
        }
        if let bundleRootConfig = bundle.url(forResource: "default_behaviour", withExtension: "json") {
            return load(fromFileURL: bundleRootConfig)
        }
        if let fallbackFileURL {
            return load(fromFileURL: fallbackFileURL)
        }
        return fallbackResult(
            sourceDescription: "built-in defaults",
            wasFallback: false,
            errorDescription: nil
        )
    }

    private static func fallbackResult(
        sourceDescription: String,
        wasFallback: Bool,
        errorDescription: String?
    ) -> BehaviourConfigLoadResult {
        BehaviourConfigLoadResult(
            configuration: BehaviourArbitratorConfiguration(
                feasibility: FeasibilityMaskConfiguration(
                    minDwellDurations: [
                        .idle: 0.0,
                        .lookAround: 1.5,
                        .wander: 2.0,
                        .sit: 18.0,
                        .sleep: 10.0,
                        .workFocus: 0.0
                    ],
                    cooldownDurations: FeasibilityMaskConfiguration.defaultCooldownDurations
                )
            ),
            schemaVersion: 1,
            sourceDescription: sourceDescription,
            wasFallback: wasFallback,
            errorDescription: errorDescription
        )
    }
}
