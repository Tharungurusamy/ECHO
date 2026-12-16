import EchoBehaviour
import EchoBridge
import Foundation
import Observation

/// Uniform descriptor for ECHO's 8 normalized conversational and behavioural personality traits (`PHASE-K K3`).
public enum PersonalityTraitDimension: String, CaseIterable, Identifiable, Sendable {
    case curiosity
    case humor
    case playfulness
    case sociability
    case confidence
    case patience
    case calmness
    case initiative

    public var id: String { rawValue }

    public var title: String {
        rawValue.capitalized
    }

    public var subtitle: String {
        switch self {
        case .curiosity:
            return "Visual exploration & optional focused follow-up questions"
        case .humor:
            return "Light conversational wit (always suppressed by brevity rules)"
        case .playfulness:
            return "Lively ambient motion & warmer phrasing"
        case .sociability:
            return "Responsiveness during active user exchanges"
        case .confidence:
            return "Directness of recommendations vs. tentative options"
        case .patience:
            return "Tolerance for quiet intervals and calm phrasing"
        case .calmness:
            return "Tendency toward settled sitting & measured tone"
        case .initiative:
            return "Proactive next-step suggestions & idle curiosity"
        }
    }

    public func value(in traits: BridgePersonalityTraits) -> Double {
        switch self {
        case .curiosity: return traits.curiosity
        case .humor: return traits.humor
        case .playfulness: return traits.playfulness
        case .sociability: return traits.sociability
        case .confidence: return traits.confidence
        case .patience: return traits.patience
        case .calmness: return traits.calmness
        case .initiative: return traits.initiative
        }
    }
}

/// Manages 8D personality presets, trait tuning, style preview, and live 6-variable InternalState display (`PHASE-K K3`).
@MainActor
@Observable
public final class PersonalitySettingsViewModel {
    public typealias FetchHandler = @Sendable () async throws -> BridgePersonalityStateResponse
    public typealias UpdateHandler = @Sendable (BridgePersonalityUpdateRequest) async throws -> BridgePersonalityStateResponse

    public static let nonSentienceNotice: String =
        "Simulated parameters only: these sliders adjust conversational style hints and motion priors. " +
        "ECHO is non-sentient software with no real feelings, consciousness, or emotional attachments."

    public private(set) var availablePresets: [String] = ["balanced", "calm", "playful", "curious", "focused_mentor"]
    public var selectedPreset: String = "balanced"
    public var profileName: String = "Balanced"
    public var traits: BridgePersonalityTraits = BridgePersonalityTraits()
    public private(set) var priors: BridgePersonalityBehaviourPriors = BridgePersonalityBehaviourPriors(
        wanderUtilityBias: 0.0,
        lookAroundUtilityBias: 0.0,
        sitUtilityBias: 0.0,
        wanderMultiplier: 1.0,
        ambientCueMultiplier: 1.0,
        sitMultiplier: 1.0,
        baselineEnergy: 0.65,
        baselineEngagement: 0.50,
        baselineCuriosity: 0.55,
        baselineFocus: 0.55,
        baselinePlayfulness: 0.50,
        baselineCalmness: 0.55
    )
    public private(set) var stylePreview: String = ""
    public private(set) var internalState: InternalState = InternalState()
    public private(set) var isLoading: Bool = false
    public private(set) var isSaving: Bool = false
    public private(set) var hasUnsavedCustomChanges: Bool = false
    public private(set) var statusBanner: String?
    public private(set) var errorBanner: String?

    private let fetchHandler: FetchHandler
    private let updateHandler: UpdateHandler
    private let internalStateProvider: () -> InternalState
    private let onPersonalityApplied: (@MainActor (BridgePersonalityStateResponse) -> Void)?

    public init(
        fetchHandler: @escaping FetchHandler,
        updateHandler: @escaping UpdateHandler,
        internalStateProvider: @escaping () -> InternalState = { InternalState() },
        onPersonalityApplied: (@MainActor (BridgePersonalityStateResponse) -> Void)? = nil
    ) {
        self.fetchHandler = fetchHandler
        self.updateHandler = updateHandler
        self.internalStateProvider = internalStateProvider
        self.onPersonalityApplied = onPersonalityApplied
        self.internalState = internalStateProvider()
    }

    public convenience init(
        client: UDSClient,
        internalStateProvider: @escaping () -> InternalState = { InternalState() },
        onPersonalityApplied: (@MainActor (BridgePersonalityStateResponse) -> Void)? = nil
    ) {
        self.init(
            fetchHandler: {
                try await client.fetchPersonalityState()
            },
            updateHandler: { request in
                try await client.updatePersonalityState(request)
            },
            internalStateProvider: internalStateProvider,
            onPersonalityApplied: onPersonalityApplied
        )
    }

    public static func displayTitle(forPreset presetID: String) -> String {
        switch presetID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "balanced": return "Balanced"
        case "calm": return "Calm"
        case "playful": return "Playful"
        case "curious": return "Curious"
        case "focused_mentor": return "Focused Mentor"
        case "custom": return "Custom"
        default:
            return presetID
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }

    public func traitValue(for dimension: PersonalityTraitDimension) -> Double {
        dimension.value(in: traits)
    }

    public func updateTrait(_ dimension: PersonalityTraitDimension, value: Double) {
        let fallback = dimension.value(in: traits)
        let clamped = BehaviourValueNormalizer.clampUnit(value, fallback: fallback)
        traits = BridgePersonalityTraits(
            curiosity: dimension == .curiosity ? clamped : traits.curiosity,
            humor: dimension == .humor ? clamped : traits.humor,
            playfulness: dimension == .playfulness ? clamped : traits.playfulness,
            sociability: dimension == .sociability ? clamped : traits.sociability,
            confidence: dimension == .confidence ? clamped : traits.confidence,
            patience: dimension == .patience ? clamped : traits.patience,
            calmness: dimension == .calmness ? clamped : traits.calmness,
            initiative: dimension == .initiative ? clamped : traits.initiative
        )
        hasUnsavedCustomChanges = true
        statusBanner = nil
        errorBanner = nil
    }

    public func updateProfileName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profileName = trimmed.isEmpty ? Self.displayTitle(forPreset: selectedPreset) : String(trimmed.prefix(48))
        hasUnsavedCustomChanges = true
    }

    public func refreshInternalState() {
        internalState = internalStateProvider()
    }

    public func refresh() async {
        isLoading = true
        errorBanner = nil
        refreshInternalState()
        defer { isLoading = false }

        do {
            let response = try await fetchHandler()
            applyResponseState(response)
        } catch {
            errorBanner = "Personality controls require an active AI backend: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func selectPreset(_ presetID: String) async -> Bool {
        await submitUpdate(
            BridgePersonalityUpdateRequest(preset: presetID),
            successPrefix: "Switched personality preset to \(Self.displayTitle(forPreset: presetID))."
        )
    }

    @discardableResult
    public func applyCustomChanges() async -> Bool {
        let trimmedName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? "Custom" : String(trimmedName.prefix(48))
        return await submitUpdate(
            BridgePersonalityUpdateRequest(name: resolvedName, traits: traits),
            successPrefix: "Applied custom 8D personality traits."
        )
    }

    @discardableResult
    public func resetToBalanced() async -> Bool {
        await selectPreset("balanced")
    }

    @discardableResult
    private func submitUpdate(
        _ request: BridgePersonalityUpdateRequest,
        successPrefix: String
    ) async -> Bool {
        isSaving = true
        errorBanner = nil
        statusBanner = nil
        defer { isSaving = false }

        do {
            let response = try await updateHandler(request)
            applyResponseState(response)
            onPersonalityApplied?(response)
            refreshInternalState()
            statusBanner = successPrefix
            return true
        } catch {
            errorBanner = "Could not update personality: \(error.localizedDescription)"
            return false
        }
    }

    private func applyResponseState(_ response: BridgePersonalityStateResponse) {
        if !response.presets.isEmpty {
            availablePresets = response.presets
        }
        selectedPreset = response.profile.preset
        profileName = response.profile.name
        traits = response.profile.traits
        priors = response.priors
        stylePreview = response.stylePreview
        hasUnsavedCustomChanges = false
        refreshInternalState()
    }
}
