import EchoBehaviour
import Foundation

/// Live telemetry snapshot describing the last `RemoteNNScoreProvider` evaluation (`PHASE-E E4`).
public struct RemoteNNTelemetrySnapshot: Equatable, Sendable {
    public let modelVersion: String?
    public let schemaHash: String?
    public let schemaVerified: Bool
    public let topBehaviour: String?
    public let confidence: Double?
    public let inferenceMs: Double?
    public let roundTripMs: Double?
    public let lastScores: [BehaviourID: Double]?
    public let statusDetail: String
    public let lastErrorDescription: String?
    public let policyUsed: String?
    public let shadowTopBehaviour: String?
    public let shadowAgreed: Bool?

    public init(
        modelVersion: String? = nil,
        schemaHash: String? = nil,
        schemaVerified: Bool = false,
        topBehaviour: String? = nil,
        confidence: Double? = nil,
        inferenceMs: Double? = nil,
        roundTripMs: Double? = nil,
        lastScores: [BehaviourID: Double]? = nil,
        statusDetail: String = "Idle",
        lastErrorDescription: String? = nil,
        policyUsed: String? = nil,
        shadowTopBehaviour: String? = nil,
        shadowAgreed: Bool? = nil
    ) {
        self.modelVersion = modelVersion
        self.schemaHash = schemaHash
        self.schemaVerified = schemaVerified
        self.topBehaviour = topBehaviour
        self.confidence = confidence
        self.inferenceMs = inferenceMs
        self.roundTripMs = roundTripMs
        self.lastScores = lastScores
        self.statusDetail = statusDetail
        self.lastErrorDescription = lastErrorDescription
        self.policyUsed = policyUsed
        self.shadowTopBehaviour = shadowTopBehaviour
        self.shadowAgreed = shadowAgreed
    }
}

/// Advisory PyTorch behaviour scoring client conforming to `EchoBehaviour.BehaviourScoreProvider` (`E4`).
/// Enforces a tight request timeout (default 25 ms) and canonical SHA-256 schema verification; returns `nil`
/// seamlessly on offline, timeout, or schema mismatch so `UtilityScorer` falls back to pure deterministic rules.
public final class RemoteNNScoreProvider: BehaviourScoreProvider, @unchecked Sendable {
    public let schema: BehaviourFeatureSchemaDocument
    public let timeout: TimeInterval
    public let udsClient: UDSClient

    private let availabilityProvider: @Sendable () -> (available: Bool, health: BridgeHealthResponse?)
    private let stateLock = NSLock()
    private var latestSnapshot: RemoteNNTelemetrySnapshot = RemoteNNTelemetrySnapshot()
    private var routingOptions: BehaviourPolicyRoutingOptions = .supervisedDefault

    public func setPolicyOptions(banditEnabled: Bool, shadowModeEnabled: Bool) {
        stateLock.withLock {
            routingOptions = BehaviourPolicyRoutingOptions(
                policyMode: banditEnabled ? .contextualBandit : .supervisedMLP,
                shadowModeEnabled: shadowModeEnabled
            )
        }
    }

    public func revertToSupervisedMLP() {
        stateLock.withLock {
            routingOptions = BehaviourPolicyRoutingOptions(
                policyMode: .supervisedMLP,
                shadowModeEnabled: routingOptions.shadowModeEnabled
            )
        }
    }

    public func currentPolicyOptions() -> BehaviourPolicyRoutingOptions {
        stateLock.withLock { routingOptions }
    }

    public init(
        socketPath: URL,
        schema: BehaviourFeatureSchemaDocument = BehaviourFeatureSchema.loadDefault(),
        timeout: TimeInterval = 0.025,
        availabilityProvider: (@Sendable () -> (available: Bool, health: BridgeHealthResponse?))? = nil
    ) {
        let clampedTimeout = timeout.isFinite ? min(max(0.005, timeout), 0.25) : 0.025
        self.schema = schema
        self.timeout = clampedTimeout
        self.udsClient = UDSClient(socketPath: socketPath, defaultTimeout: clampedTimeout)
        self.availabilityProvider = availabilityProvider ?? { (true, nil) }
    }

    @MainActor
    public convenience init(
        supervisor: SidecarSupervisor,
        schema: BehaviourFeatureSchemaDocument = BehaviourFeatureSchema.loadDefault(),
        timeout: TimeInterval = 0.025
    ) {
        self.init(
            socketPath: supervisor.configuration.socketPathURL,
            schema: schema,
            timeout: timeout,
            availabilityProvider: { [weak supervisor] in
                guard let supervisor else { return (false, nil) }
                let snap = supervisor.currentThreadSafeHealthSnapshot()
                return (snap.connectionState == .healthy, snap.health)
            }
        )
    }

    public func currentTelemetrySnapshot() -> RemoteNNTelemetrySnapshot {
        stateLock.withLock { latestSnapshot }
    }

    /// Asserts that `GET /v1/health` advertises a matching `behaviour_nn` schema prefix and `"ready"` status.
    public func verifyHandshake(against health: BridgeHealthResponse? = nil) -> Bool {
        do {
            let resolvedHealth = try health ?? udsClient.getHealthBlocking(timeout: max(timeout, 0.05))
            guard resolvedHealth.status == "ok" else {
                recordFailure("Backend not ready (status=\(resolvedHealth.status))")
                return false
            }
            guard let nnSub = resolvedHealth.subsystems.first(where: { $0.name == "behaviour_nn" }) else {
                recordFailure("behaviour_nn subsystem missing from /v1/health")
                return false
            }
            guard nnSub.status == "ready" else {
                recordFailure("behaviour_nn subsystem status=\(nnSub.status)")
                return false
            }
            let expectedPrefix = "schema=\(String(schema.schemaHash.prefix(12)))"
            guard let detail = nnSub.detail, detail.contains(expectedPrefix) else {
                recordFailure("Handshake schema mismatch (expected \(expectedPrefix), got \(nnSub.detail ?? "nil"))")
                return false
            }
            return true
        } catch {
            recordFailure("Handshake failed: \(error.localizedDescription)")
            return false
        }
    }

    public func scoreBehaviours(
        snapshot: BehaviourScoreContextSnapshot,
        candidates: [BehaviourID]
    ) -> [BehaviourID: Double]? {
        let availability = availabilityProvider()
        guard availability.available else {
            recordOffline("Offline fallback (rules only)")
            return nil
        }

        if let health = availability.health, !verifyHandshake(against: health) {
            return nil
        }

        let currentOptions = stateLock.withLock { routingOptions }
        let encoded = BehaviourFeatureEncoder.encode(snapshot: snapshot, schema: schema)
        let request = BridgeBehaviourScoreRequest(
            schemaVersion: encoded.schemaVersion,
            schemaHash: encoded.schemaHash,
            features: encoded.values,
            policyMode: currentOptions.policyMode.rawValue,
            shadowMode: currentOptions.shadowModeEnabled
        )

        let started = CFAbsoluteTimeGetCurrent()
        do {
            let response = try udsClient.scoreBehaviourBlocking(request, timeout: timeout)
            let roundTripMs = max(0.0, (CFAbsoluteTimeGetCurrent() - started) * 1000.0)

            guard response.schemaVersion == schema.schemaVersion,
                  response.schemaHash == schema.schemaHash else {
                recordFailure(
                    "Response schema hash mismatch: \(response.schemaHash) != \(schema.schemaHash)"
                )
                return nil
            }

            var mapped: [BehaviourID: Double] = [:]
            for candidate in candidates {
                if let rawScore = response.scores[candidate.rawValue], rawScore.isFinite {
                    mapped[candidate] = BehaviourValueNormalizer.clampUnit(rawScore)
                }
            }

            let telemetry = RemoteNNTelemetrySnapshot(
                modelVersion: response.modelVersion,
                schemaHash: response.schemaHash,
                schemaVerified: true,
                topBehaviour: response.topBehaviour,
                confidence: response.confidence,
                inferenceMs: response.inferenceMs,
                roundTripMs: roundTripMs,
                lastScores: mapped,
                statusDetail: String(
                    format: "Active (%@, %.2f ms UDS)",
                    response.modelVersion,
                    roundTripMs
                ),
                lastErrorDescription: nil,
                policyUsed: response.policyUsed,
                shadowTopBehaviour: response.shadowTopBehaviour,
                shadowAgreed: response.shadowAgreed
            )
            stateLock.withLock {
                latestSnapshot = telemetry
            }
            return mapped
        } catch UDSClientError.timeout {
            recordFailure("Inference timeout (>\(Int(timeout * 1000)) ms); rules fallback")
            return nil
        } catch {
            recordFailure("Scoring error: \(error.localizedDescription)")
            return nil
        }
    }

    private func recordOffline(_ message: String) {
        stateLock.withLock {
            latestSnapshot = RemoteNNTelemetrySnapshot(
                schemaHash: schema.schemaHash,
                schemaVerified: false,
                statusDetail: message,
                lastErrorDescription: nil
            )
        }
    }

    private func recordFailure(_ message: String) {
        stateLock.withLock {
            latestSnapshot = RemoteNNTelemetrySnapshot(
                schemaHash: schema.schemaHash,
                schemaVerified: false,
                statusDetail: "Fallback (rules only)",
                lastErrorDescription: message
            )
        }
    }
}
