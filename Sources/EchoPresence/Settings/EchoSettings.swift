import CoreGraphics
import Foundation

extension PersonalityPreset: Codable {}

/// Validated, finite desktop coordinate persisted cleanly across application launches.
public struct CodableWindowOrigin: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }

    public init?(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else {
            return nil
        }
        self.x = x
        self.y = y
    }

    public init?(point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let x = try container.decode(Double.self, forKey: .x)
        let y = try container.decode(Double.self, forKey: .y)
        guard x.isFinite, y.isFinite else {
            throw DecodingError.dataCorruptedError(
                forKey: .x,
                in: container,
                debugDescription: "Window origin coordinates must be finite."
            )
        }
        self.x = x
        self.y = y
    }

    private enum CodingKeys: String, CodingKey {
        case x
        case y
    }
}

/// Bounded, persistent user preferences governing ECHO's desktop presence, pacing, and subsystem toggles.
/// Defaults preserve exact `A1`–`A13` clean-launch behavior.
public struct EchoSettings: Codable, Sendable, Equatable {
    public static let `default` = EchoSettings()

    public var isDesktopPresenceVisible: Bool
    public var isAutonomousBehaviorEnabled: Bool
    public var windowLevel: DesktopWindowLevel
    public var windowOpacity: Double
    public var characterScale: Double
    public var menuBarOnlyMode: Bool
    public var adaptiveIdleFPS: Bool
    public var isActivityMonitoringEnabled: Bool
    public var allowsAutomaticMemoryProcessing: Bool
    public var personalityPreset: PersonalityPreset
    public var savedWindowOrigin: CodableWindowOrigin?
    public var llmProviderId: String
    public var llmDefaultTier: String
    public var llmFastModel: String
    public var llmReasoningModel: String
    public var llmCustomBaseURL: String
    public var llmFallbackProviderId: String
    public var isVoiceEnabled: Bool
    public var isAutoReadRepliesEnabled: Bool
    public var isVoiceMuted: Bool
    public var preferredVoiceIdentifier: String
    public var pushToTalkShortcutEnabled: Bool
    public var isPerceptionTier0Enabled: Bool
    public var isPerceptionTier1Enabled: Bool
    public var isPerceptionTier2Enabled: Bool
    public var isPerceptionMultimodalConsentEnabled: Bool
    public var perceptionCustomDenylistBundleIDs: [String]
    public var isAdaptiveBanditScoringEnabled: Bool
    public var isBehaviourShadowModeEnabled: Bool
    public var isWebResearchEnabled: Bool
    public var isEmotionAwarenessEnabled: Bool
    public var isAutoContinualLearningEnabled: Bool

    public init(
        isDesktopPresenceVisible: Bool = true,
        isAutonomousBehaviorEnabled: Bool = true,
        windowLevel: DesktopWindowLevel = .floating,
        windowOpacity: Double = 1.0,
        characterScale: Double = 1.0,
        menuBarOnlyMode: Bool = false,
        adaptiveIdleFPS: Bool = true,
        isActivityMonitoringEnabled: Bool = true,
        allowsAutomaticMemoryProcessing: Bool = true,
        personalityPreset: PersonalityPreset = .balanced,
        savedWindowOrigin: CodableWindowOrigin? = nil,
        llmProviderId: String = "ollama_local",
        llmDefaultTier: String = "fast",
        llmFastModel: String = "qwen2.5:7b",
        llmReasoningModel: String = "qwen2.5:14b",
        llmCustomBaseURL: String = "",
        llmFallbackProviderId: String = "",
        isVoiceEnabled: Bool = true,
        isAutoReadRepliesEnabled: Bool = false,
        isVoiceMuted: Bool = false,
        preferredVoiceIdentifier: String = "",
        pushToTalkShortcutEnabled: Bool = true,
        isPerceptionTier0Enabled: Bool = false,
        isPerceptionTier1Enabled: Bool = false,
        isPerceptionTier2Enabled: Bool = false,
        isPerceptionMultimodalConsentEnabled: Bool = false,
        perceptionCustomDenylistBundleIDs: [String] = [],
        isAdaptiveBanditScoringEnabled: Bool = false,
        isBehaviourShadowModeEnabled: Bool = false,
        isWebResearchEnabled: Bool = true,
        isEmotionAwarenessEnabled: Bool = false,
        isAutoContinualLearningEnabled: Bool = false
    ) {
        self.isDesktopPresenceVisible = isDesktopPresenceVisible
        self.isAutonomousBehaviorEnabled = isAutonomousBehaviorEnabled
        self.windowLevel = windowLevel
        self.windowOpacity = DesktopWindowConfiguration.clampOpacity(windowOpacity)
        self.characterScale = DesktopWindowConfiguration.clampCharacterScale(characterScale)
        self.menuBarOnlyMode = menuBarOnlyMode
        self.adaptiveIdleFPS = adaptiveIdleFPS
        self.isActivityMonitoringEnabled = isActivityMonitoringEnabled
        self.allowsAutomaticMemoryProcessing = allowsAutomaticMemoryProcessing
        self.personalityPreset = personalityPreset
        self.savedWindowOrigin = savedWindowOrigin
        self.llmProviderId = Self.normalizeToken(llmProviderId, fallback: "ollama_local")
        self.llmDefaultTier = Self.normalizeTier(llmDefaultTier)
        self.llmFastModel = Self.normalizeToken(llmFastModel, fallback: "qwen2.5:7b")
        self.llmReasoningModel = Self.normalizeToken(llmReasoningModel, fallback: "qwen2.5:14b")
        self.llmCustomBaseURL = llmCustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.llmFallbackProviderId = llmFallbackProviderId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isVoiceEnabled = isVoiceEnabled
        self.isAutoReadRepliesEnabled = isAutoReadRepliesEnabled
        self.isVoiceMuted = isVoiceMuted
        self.preferredVoiceIdentifier = preferredVoiceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pushToTalkShortcutEnabled = pushToTalkShortcutEnabled
        self.isPerceptionTier0Enabled = isPerceptionTier0Enabled
        self.isPerceptionTier1Enabled = isPerceptionTier1Enabled
        self.isPerceptionTier2Enabled = isPerceptionTier2Enabled
        self.isPerceptionMultimodalConsentEnabled = isPerceptionMultimodalConsentEnabled
        self.perceptionCustomDenylistBundleIDs = Self.normalizeBundleIDList(perceptionCustomDenylistBundleIDs)
        self.isAdaptiveBanditScoringEnabled = isAdaptiveBanditScoringEnabled
        self.isBehaviourShadowModeEnabled = isBehaviourShadowModeEnabled
        self.isWebResearchEnabled = isWebResearchEnabled
        self.isEmotionAwarenessEnabled = isEmotionAwarenessEnabled
        self.isAutoContinualLearningEnabled = isAutoContinualLearningEnabled
    }

    private static func normalizeBundleIDList(_ rawIDs: [String]) -> [String] {
        var seen: Set<String> = []
        var normalized: [String] = []
        for raw in rawIDs {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !token.isEmpty, seen.insert(token).inserted else { continue }
            normalized.append(token)
        }
        return normalized
    }

    private static func normalizeToken(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func normalizeTier(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (trimmed == "fast" || trimmed == "reasoning") ? trimmed : "fast"
    }

    /// Returns a copy with all numeric bounds sanitized after external mutation.
    public func sanitized() -> EchoSettings {
        EchoSettings(
            isDesktopPresenceVisible: isDesktopPresenceVisible,
            isAutonomousBehaviorEnabled: isAutonomousBehaviorEnabled,
            windowLevel: windowLevel,
            windowOpacity: windowOpacity,
            characterScale: characterScale,
            menuBarOnlyMode: menuBarOnlyMode,
            adaptiveIdleFPS: adaptiveIdleFPS,
            isActivityMonitoringEnabled: isActivityMonitoringEnabled,
            allowsAutomaticMemoryProcessing: allowsAutomaticMemoryProcessing,
            personalityPreset: personalityPreset,
            savedWindowOrigin: savedWindowOrigin,
            llmProviderId: llmProviderId,
            llmDefaultTier: llmDefaultTier,
            llmFastModel: llmFastModel,
            llmReasoningModel: llmReasoningModel,
            llmCustomBaseURL: llmCustomBaseURL,
            llmFallbackProviderId: llmFallbackProviderId,
            isVoiceEnabled: isVoiceEnabled,
            isAutoReadRepliesEnabled: isAutoReadRepliesEnabled,
            isVoiceMuted: isVoiceMuted,
            preferredVoiceIdentifier: preferredVoiceIdentifier,
            pushToTalkShortcutEnabled: pushToTalkShortcutEnabled,
            isPerceptionTier0Enabled: isPerceptionTier0Enabled,
            isPerceptionTier1Enabled: isPerceptionTier1Enabled,
            isPerceptionTier2Enabled: isPerceptionTier2Enabled,
            isPerceptionMultimodalConsentEnabled: isPerceptionMultimodalConsentEnabled,
            perceptionCustomDenylistBundleIDs: perceptionCustomDenylistBundleIDs,
            isAdaptiveBanditScoringEnabled: isAdaptiveBanditScoringEnabled,
            isBehaviourShadowModeEnabled: isBehaviourShadowModeEnabled,
            isWebResearchEnabled: isWebResearchEnabled,
            isEmotionAwarenessEnabled: isEmotionAwarenessEnabled,
            isAutoContinualLearningEnabled: isAutoContinualLearningEnabled
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default
        self.init(
            isDesktopPresenceVisible: try container.decodeIfPresent(Bool.self, forKey: .isDesktopPresenceVisible)
                ?? defaults.isDesktopPresenceVisible,
            isAutonomousBehaviorEnabled: try container.decodeIfPresent(Bool.self, forKey: .isAutonomousBehaviorEnabled)
                ?? defaults.isAutonomousBehaviorEnabled,
            windowLevel: try container.decodeIfPresent(DesktopWindowLevel.self, forKey: .windowLevel)
                ?? defaults.windowLevel,
            windowOpacity: try container.decodeIfPresent(Double.self, forKey: .windowOpacity)
                ?? defaults.windowOpacity,
            characterScale: try container.decodeIfPresent(Double.self, forKey: .characterScale)
                ?? defaults.characterScale,
            menuBarOnlyMode: try container.decodeIfPresent(Bool.self, forKey: .menuBarOnlyMode)
                ?? defaults.menuBarOnlyMode,
            adaptiveIdleFPS: try container.decodeIfPresent(Bool.self, forKey: .adaptiveIdleFPS)
                ?? defaults.adaptiveIdleFPS,
            isActivityMonitoringEnabled: try container.decodeIfPresent(Bool.self, forKey: .isActivityMonitoringEnabled)
                ?? defaults.isActivityMonitoringEnabled,
            allowsAutomaticMemoryProcessing: try container.decodeIfPresent(Bool.self, forKey: .allowsAutomaticMemoryProcessing)
                ?? defaults.allowsAutomaticMemoryProcessing,
            personalityPreset: try container.decodeIfPresent(PersonalityPreset.self, forKey: .personalityPreset)
                ?? defaults.personalityPreset,
            savedWindowOrigin: try container.decodeIfPresent(CodableWindowOrigin.self, forKey: .savedWindowOrigin),
            llmProviderId: try container.decodeIfPresent(String.self, forKey: .llmProviderId)
                ?? defaults.llmProviderId,
            llmDefaultTier: try container.decodeIfPresent(String.self, forKey: .llmDefaultTier)
                ?? defaults.llmDefaultTier,
            llmFastModel: try container.decodeIfPresent(String.self, forKey: .llmFastModel)
                ?? defaults.llmFastModel,
            llmReasoningModel: try container.decodeIfPresent(String.self, forKey: .llmReasoningModel)
                ?? defaults.llmReasoningModel,
            llmCustomBaseURL: try container.decodeIfPresent(String.self, forKey: .llmCustomBaseURL)
                ?? defaults.llmCustomBaseURL,
            llmFallbackProviderId: try container.decodeIfPresent(String.self, forKey: .llmFallbackProviderId)
                ?? defaults.llmFallbackProviderId,
            isVoiceEnabled: try container.decodeIfPresent(Bool.self, forKey: .isVoiceEnabled)
                ?? defaults.isVoiceEnabled,
            isAutoReadRepliesEnabled: try container.decodeIfPresent(Bool.self, forKey: .isAutoReadRepliesEnabled)
                ?? defaults.isAutoReadRepliesEnabled,
            isVoiceMuted: try container.decodeIfPresent(Bool.self, forKey: .isVoiceMuted)
                ?? defaults.isVoiceMuted,
            preferredVoiceIdentifier: try container.decodeIfPresent(String.self, forKey: .preferredVoiceIdentifier)
                ?? defaults.preferredVoiceIdentifier,
            pushToTalkShortcutEnabled: try container.decodeIfPresent(Bool.self, forKey: .pushToTalkShortcutEnabled)
                ?? defaults.pushToTalkShortcutEnabled,
            isPerceptionTier0Enabled: try container.decodeIfPresent(Bool.self, forKey: .isPerceptionTier0Enabled)
                ?? defaults.isPerceptionTier0Enabled,
            isPerceptionTier1Enabled: try container.decodeIfPresent(Bool.self, forKey: .isPerceptionTier1Enabled)
                ?? defaults.isPerceptionTier1Enabled,
            isPerceptionTier2Enabled: try container.decodeIfPresent(Bool.self, forKey: .isPerceptionTier2Enabled)
                ?? defaults.isPerceptionTier2Enabled,
            isPerceptionMultimodalConsentEnabled: try container.decodeIfPresent(Bool.self, forKey: .isPerceptionMultimodalConsentEnabled)
                ?? defaults.isPerceptionMultimodalConsentEnabled,
            perceptionCustomDenylistBundleIDs: try container.decodeIfPresent([String].self, forKey: .perceptionCustomDenylistBundleIDs)
                ?? defaults.perceptionCustomDenylistBundleIDs,
            isAdaptiveBanditScoringEnabled: try container.decodeIfPresent(Bool.self, forKey: .isAdaptiveBanditScoringEnabled)
                ?? defaults.isAdaptiveBanditScoringEnabled,
            isBehaviourShadowModeEnabled: try container.decodeIfPresent(Bool.self, forKey: .isBehaviourShadowModeEnabled)
                ?? defaults.isBehaviourShadowModeEnabled,
            isWebResearchEnabled: try container.decodeIfPresent(Bool.self, forKey: .isWebResearchEnabled)
                ?? defaults.isWebResearchEnabled,
            isEmotionAwarenessEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEmotionAwarenessEnabled)
                ?? defaults.isEmotionAwarenessEnabled,
            isAutoContinualLearningEnabled: try container.decodeIfPresent(Bool.self, forKey: .isAutoContinualLearningEnabled)
                ?? defaults.isAutoContinualLearningEnabled
        )
    }

    private enum CodingKeys: String, CodingKey {
        case isDesktopPresenceVisible
        case isAutonomousBehaviorEnabled
        case windowLevel
        case windowOpacity
        case characterScale
        case menuBarOnlyMode
        case adaptiveIdleFPS
        case isActivityMonitoringEnabled
        case allowsAutomaticMemoryProcessing
        case personalityPreset
        case savedWindowOrigin
        case llmProviderId
        case llmDefaultTier
        case llmFastModel
        case llmReasoningModel
        case llmCustomBaseURL
        case llmFallbackProviderId
        case isVoiceEnabled
        case isAutoReadRepliesEnabled
        case isVoiceMuted
        case preferredVoiceIdentifier
        case pushToTalkShortcutEnabled
        case isPerceptionTier0Enabled
        case isPerceptionTier1Enabled
        case isPerceptionTier2Enabled
        case isPerceptionMultimodalConsentEnabled
        case perceptionCustomDenylistBundleIDs
        case isAdaptiveBanditScoringEnabled
        case isBehaviourShadowModeEnabled
        case isWebResearchEnabled
        case isEmotionAwarenessEnabled
        case isAutoContinualLearningEnabled
    }
}
