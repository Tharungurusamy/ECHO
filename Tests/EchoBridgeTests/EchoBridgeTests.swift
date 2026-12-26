import Darwin
import EchoBehaviour
import Foundation
import Testing
@testable import EchoBridge

@Suite("PHASE-F Milestones F3 & F4 — EchoBridge UDS Client & SidecarSupervisor Tests", .serialized)
struct EchoBridgeTests {
    private static func makeShortTempDirectory() throws -> URL {
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let dir = URL(fileURLWithPath: "/tmp/eb_\(shortId)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func locateWorkspaceBackend() -> (backendDir: URL, pythonURL: URL) {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let backendDir = repoRoot.appendingPathComponent("backend", isDirectory: true)
        let pythonURL = backendDir.appendingPathComponent(".venv/bin/python", isDirectory: false)
        return (backendDir, pythonURL)
    }

    @Test("BridgeDTOs decode snake_case FastAPI health, event, and error schemas")
    func bridgeDTOCodableRoundTrip() throws {
        let healthJSON = """
        {
          "status": "ok",
          "version": "0.1.0",
          "python_version": "3.12.16",
          "pid": 4242,
          "parent_pid": 1111,
          "uptime_seconds": 1.25,
          "data_dir": "/tmp/echo_data",
          "socket_path": "/tmp/echo_data/run/echo.sock",
          "subsystems": [
            {"name": "sqlite", "status": "ok", "detail": "ready"},
            {"name": "event_bus", "status": "ok", "detail": null}
          ]
        }
        """
        let decodedHealth = try JSONDecoder().decode(BridgeHealthResponse.self, from: Data(healthJSON.utf8))
        #expect(decodedHealth.status == "ok")
        #expect(decodedHealth.pythonVersion == "3.12.16")
        #expect(decodedHealth.pid == 4242)
        #expect(decodedHealth.parentPid == 1111)
        #expect(decodedHealth.subsystems.count == 2)
        #expect(decodedHealth.subsystems[0].name == "sqlite")
        #expect(decodedHealth.subsystems[1].detail == nil)

        let eventJSON = """
        {
          "type": "system.connected",
          "timestamp": "2026-12-03T13:00:00Z",
          "sequence": 1,
          "payload": {
            "pid": 4242,
            "ok": true,
            "label": "hello",
            "score": 0.95
          }
        }
        """
        let decodedEvent = try JSONDecoder().decode(BridgeEventMessage.self, from: Data(eventJSON.utf8))
        #expect(decodedEvent.type == "system.connected")
        #expect(decodedEvent.sequence == 1)
        #expect(decodedEvent.payload["pid"] == .number(4242))
        #expect(decodedEvent.payload["ok"] == .bool(true))
        #expect(decodedEvent.payload["label"] == .string("hello"))
        #expect(decodedEvent.payload["score"] == .number(0.95))

        let errorJSON = """
        {
          "error": {
            "code": "not_found",
            "message": "Resource missing",
            "details": {"path": "/v1/missing"}
          }
        }
        """
        let decodedError = try JSONDecoder().decode(BridgeErrorEnvelope.self, from: Data(errorJSON.utf8))
        #expect(decodedError.error.code == "not_found")
        #expect(decodedError.error.message == "Resource missing")
        #expect(decodedError.error.details?["path"] == .string("/v1/missing"))
    }

    @Test("UDSClient validates macOS sun_path length and reports missing sockets cleanly")
    func udsClientValidationAndErrors() async {
        let tooLongPath = URL(fileURLWithPath: "/tmp/" + String(repeating: "a", count: 120) + "/echo.sock")
        let longClient = UDSClient(socketPath: tooLongPath, defaultTimeout: 0.5)
        do {
            _ = try await longClient.getHealth()
            Issue.record("Expected invalidSocketPath error")
        } catch let error as UDSClientError {
            if case .invalidSocketPath(let message) = error {
                #expect(message.contains("103"))
            } else {
                Issue.record("Expected invalidSocketPath, got \(error)")
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }

        let missingSocket = URL(fileURLWithPath: "/tmp/eb_missing_\(String(UUID().uuidString.prefix(8))).sock")
        let missingClient = UDSClient(socketPath: missingSocket, defaultTimeout: 0.5)
        do {
            _ = try await missingClient.getHealth()
            Issue.record("Expected connectionFailed error")
        } catch let error as UDSClientError {
            if case .connectionFailed = error {
                // Expected ENOENT on missing socket file
            } else {
                Issue.record("Expected connectionFailed, got \(error)")
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("SidecarConfiguration discovers workspace .venv and honors ECHO_DISABLE_SIDECAR=1")
    func sidecarConfigurationDiscoveryAndDisableFlag() {
        let disabled = SidecarConfiguration.discoverDefault(environment: ["ECHO_DISABLE_SIDECAR": "1"])
        #expect(disabled.isEnabled == false)

        let discovered = SidecarConfiguration.discoverDefault(environment: [:])
        #expect(discovered.isEnabled == true)
        #expect(FileManager.default.isExecutableFile(atPath: discovered.pythonExecutableURL.path) == true)
    }

    @Test("SidecarSupervisor starts echo_core over UDS, streams WS events, achieves <5ms health pings, and stops with zero orphans")
    @MainActor
    func sidecarLifecycleHealthLatencyWebSocketAndCleanShutdown() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dataDir = tempDir
        let socketURL = tempDir.appendingPathComponent("echo.sock", isDirectory: false)

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        #expect(FileManager.default.isExecutableFile(atPath: pythonURL.path) == true)

        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: dataDir,
            socketPathURL: socketURL,
            startupTimeout: 10.0,
            healthPollInterval: 0.05,
            gracefulShutdownTimeout: 2.0
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true, "Sidecar failed to start: \(supervisor.lastErrorDescription ?? "unknown")")
        #expect(supervisor.state == .running)

        let childPID = try #require(supervisor.childPID)
        #expect(kill(childPID, 0) == 0)

        let initialHealth = try #require(supervisor.lastHealth)
        #expect(initialHealth.status == "ok")
        #expect(initialHealth.pid == Int(childPID))
        #expect(initialHealth.parentPid == Int(ProcessInfo.processInfo.processIdentifier))

        // Verify WS /v1/events connection and ping/pong round-trip over UDS
        let (eventStream, eventContinuation) = AsyncStream.makeStream(of: BridgeEventMessage.self)
        let wsTask = try await supervisor.udsClient.openEventStream(
            onEvent: { event in
                eventContinuation.yield(event)
            },
            onDisconnect: { _ in
                eventContinuation.finish()
            }
        )
        defer { wsTask.cancel() }

        var iterator = eventStream.makeAsyncIterator()
        let firstEvent = await iterator.next()
        #expect(firstEvent?.type == "system.connected")

        wsTask.sendPing()
        var pongEvent: BridgeEventMessage?
        for _ in 0..<4 {
            if let next = await iterator.next(), next.type == "pong" {
                pongEvent = next
                break
            }
        }
        #expect(pongEvent?.type == "pong")

        // Warmup + measure 10 UDS /v1/health calls (< 5 ms average round-trip target)
        _ = try await supervisor.udsClient.getHealth()
        let clock = ContinuousClock()
        var totalSeconds = 0.0
        for _ in 0..<10 {
            let duration = try await clock.measure {
                let h = try await supervisor.udsClient.getHealth()
                #expect(h.status == "ok")
            }
            let components = duration.components
            totalSeconds += Double(components.seconds) + Double(components.attoseconds) / 1e18
        }
        let averageMs = (totalSeconds / 10.0) * 1000.0
        #expect(averageMs < 5.0, "Expected UDS /v1/health average < 5.0 ms, measured \(averageMs) ms")

        wsTask.cancel()
        await supervisor.stop()

        #expect(supervisor.state == .stopped)
        #expect(supervisor.connectionState == .offline)
        #expect(supervisor.childPID == nil)
        #expect(FileManager.default.fileExists(atPath: socketURL.path) == false)
        #expect(kill(childPID, 0) != 0)
    }

    @Test("SidecarSupervisor recovers automatically with exponential backoff after SIGKILL and resets failures after stability window")
    @MainActor
    func sidecarAutoRestartsAfterKillAndResetsFailures() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketURL = tempDir.appendingPathComponent("echo.sock", isDirectory: false)
        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()

        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: socketURL,
            startupTimeout: 10.0,
            healthPollInterval: 0.04,
            gracefulShutdownTimeout: 1.5,
            autoRestartEnabled: true,
            maxRestartAttempts: 3,
            initialRestartDelay: 0.08,
            backoffMultiplier: 2.0,
            maxRestartDelay: 1.0,
            circuitBreakerResetWindow: 0.25
        )
        let supervisor = SidecarSupervisor(configuration: config)
        var transitions: [BackendConnectionState] = []
        supervisor.onConnectionStateChanged = { transitions.append($0) }

        let started = await supervisor.start()
        #expect(started == true)
        #expect(supervisor.connectionState == .healthy)
        let firstPID = try #require(supervisor.childPID)

        #expect(abs(supervisor.backoffDelay(forFailureAttempt: 1) - 0.08) < 0.001)
        #expect(abs(supervisor.backoffDelay(forFailureAttempt: 2) - 0.16) < 0.001)
        #expect(abs(supervisor.backoffDelay(forFailureAttempt: 3) - 0.32) < 0.001)

        // Simulate abrupt mid-run sidecar crash via SIGKILL.
        Darwin.kill(firstPID, SIGKILL)

        let recoveryDeadline = Date().addingTimeInterval(10.0)
        while Date() < recoveryDeadline {
            if supervisor.connectionState == .healthy,
               let currentPID = supervisor.childPID,
               currentPID != firstPID {
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }

        #expect(supervisor.connectionState == .healthy)
        #expect(supervisor.state == .running)
        let recoveredPID = try #require(supervisor.childPID)
        #expect(recoveredPID != firstPID)
        #expect(supervisor.totalRestartCount >= 1)
        #expect(supervisor.isCircuitBreakerOpen == false)
        #expect(transitions.contains(.degraded))
        #expect(transitions.contains(.starting))

        let postCrashHealth = try await supervisor.udsClient.getHealth()
        #expect(postCrashHealth.status == "ok")
        #expect(postCrashHealth.pid == Int(recoveredPID))

        // Wait past circuitBreakerResetWindow (0.25s) to verify failure counter resets when stable.
        try await Task.sleep(for: .milliseconds(400))
        #expect(supervisor.consecutiveRestartFailures == 0)

        await supervisor.stop()
        #expect(supervisor.connectionState == .offline)
        #expect(kill(recoveredPID, 0) != 0)
    }

    @Test("SidecarSupervisor trips circuit breaker after capped backoff retries and recovers on manual reset")
    @MainActor
    func sidecarCircuitBreakerCapsRetriesAndResetsCleanly() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let failingScript = tempDir.appendingPathComponent("fail_sidecar.sh", isDirectory: false)
        try "#!/bin/sh\nexit 2\n".write(to: failingScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failingScript.path)

        let (backendDir, _) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: failingScript,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("echo.sock"),
            startupTimeout: 2.0,
            healthPollInterval: 0.02,
            autoRestartEnabled: true,
            maxRestartAttempts: 2,
            initialRestartDelay: 0.04,
            backoffMultiplier: 2.0,
            maxRestartDelay: 0.5
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let initialResult = await supervisor.start()
        #expect(initialResult == false)
        #expect(supervisor.connectionState == .degraded)

        let breakerDeadline = Date().addingTimeInterval(4.0)
        while !supervisor.isCircuitBreakerOpen && Date() < breakerDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }

        #expect(supervisor.isCircuitBreakerOpen == true)
        #expect(supervisor.connectionState == .degraded)
        #expect(supervisor.state == .unavailable)
        #expect(supervisor.totalRestartCount == 2)
        #expect(supervisor.consecutiveRestartFailures == 3)
        #expect(supervisor.nextRetryAt == nil)

        // Ensure retries stop once breaker is open.
        try await Task.sleep(for: .milliseconds(150))
        #expect(supervisor.totalRestartCount == 2)

        // Manual reset clears breaker and restarts immediately, then stop clears cleanly.
        supervisor.resetCircuitBreakerAndRestart()
        #expect(supervisor.isCircuitBreakerOpen == false)
        #expect(supervisor.consecutiveRestartFailures == 0)

        await supervisor.stop()
        #expect(supervisor.connectionState == .offline)
        #expect(supervisor.isCircuitBreakerOpen == false)
    }

    @Test("RemoteNNScoreProvider validates v0.1.0 handshake, scores over UDS <5ms, and falls back when stopped")
    @MainActor
    func remoteNNProviderHandshakeLiveScoringAndOfflineFallback() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketURL = tempDir.appendingPathComponent("echo.sock", isDirectory: false)
        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()

        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: socketURL,
            startupTimeout: 10.0,
            healthPollInterval: 0.04
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true)

        let schema = BehaviourFeatureSchema.canonicalV1()
        let provider = RemoteNNScoreProvider(supervisor: supervisor, schema: schema, timeout: 0.05)
        #expect(provider.verifyHandshake() == true)

        let snapshot = BehaviourScoreContextSnapshot(
            contextCategoryName: "browser",
            activityStateName: "idle",
            isAutonomousMovementEnabled: true,
            allowsWanderingByPolicy: true,
            allowsAmbientCuesByPolicy: true,
            internalState: InternalState(energy: 0.88, engagement: 0.65, curiosity: 0.90)
        )
        let candidates = FeasibilityMask.defaultAutonomousCandidates
        // Warmup + live score check
        let scores = try #require(provider.scoreBehaviours(snapshot: snapshot, candidates: candidates))
        for candidate in candidates {
            let val = try #require(scores[candidate])
            #expect(val >= 0.0 && val <= 1.0)
        }
        let telemetry = provider.currentTelemetrySnapshot()
        #expect(telemetry.modelVersion == "v0.1.0")
        #expect(telemetry.schemaVerified == true)
        #expect(telemetry.schemaHash == schema.schemaHash)
        #expect((telemetry.roundTripMs ?? 99.0) < 10.0)

        // Schema mismatch rejects cleanly and returns nil
        let badSchema = BehaviourFeatureSchemaDocument(
            schemaVersion: schema.schemaVersion,
            schemaHash: String(repeating: "f", count: 64),
            behaviourClasses: schema.behaviourClasses,
            features: schema.features
        )
        let mismatchProvider = RemoteNNScoreProvider(supervisor: supervisor, schema: badSchema, timeout: 0.05)
        #expect(mismatchProvider.verifyHandshake() == false)
        #expect(mismatchProvider.scoreBehaviours(snapshot: snapshot, candidates: candidates) == nil)
        #expect(mismatchProvider.currentTelemetrySnapshot().schemaVerified == false)

        // Stopping sidecar reverts live provider seamlessly to nil offline fallback
        await supervisor.stop()
        #expect(provider.scoreBehaviours(snapshot: snapshot, candidates: candidates) == nil)
        #expect(provider.currentTelemetrySnapshot().statusDetail == "Offline fallback (rules only)")
    }

    @Test("RemoteNNScoreProvider enforces tight 25ms timeout without stalling caller on slow UDS server")
    func remoteNNProviderEnforcesTightTimeoutOnSlowSocket() throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appendingPathComponent("slow.sock", isDirectory: false)

        let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(listenFD >= 0)
        defer { Darwin.close(listenFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { ptr in
            ptr.initializeMemory(as: UInt8.self, repeating: 0)
            for (idx, b) in pathBytes.enumerated() {
                ptr[idx] = b
            }
        }
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                Darwin.bind(listenFD, sptr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bindRes == 0)
        #expect(Darwin.listen(listenFD, 4) == 0)

        let acceptDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD >= 0 {
                usleep(220_000) // Stall intentionally 220 ms (>> 25 ms provider timeout)
                Darwin.close(clientFD)
            }
            acceptDone.signal()
        }

        let provider = RemoteNNScoreProvider(
            socketPath: socketURL,
            schema: BehaviourFeatureSchema.canonicalV1(),
            timeout: 0.025
        )
        let snapshot = BehaviourScoreContextSnapshot()
        let start = CFAbsoluteTimeGetCurrent()
        let result = provider.scoreBehaviours(snapshot: snapshot, candidates: FeasibilityMask.defaultAutonomousCandidates)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        #expect(result == nil)
        #expect(elapsedMs < 120.0, "Expected tight ~25ms abort, took \(elapsedMs) ms")
        #expect(provider.currentTelemetrySnapshot().lastErrorDescription?.contains("timeout") == true)
        acceptDone.wait()
    }

    private static func collectRegularFiles(under dir: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return []
        }
        return enumerator.compactMap { $0 as? URL }
    }

    @Test("G1 UDS client syncs cognitive routing and RAM-only API keys without writing secrets to backend logs")
    @MainActor
    func udsCognitiveConfigAndSecretRedaction() async throws {
        let dir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: dir,
            socketPathURL: dir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        let initial = try await supervisor.udsClient.cognitiveHealth(verifyNetwork: false)
        #expect(initial.provider == "openai")
        #expect(initial.status == "unconfigured")
        #expect(initial.hasApiKey == false)

        let secret = "sk-proj-UdsSecretNeverOnDisk1234567890"
        let updated = try await supervisor.udsClient.configureCognitive(
            BridgeCognitiveConfigRequest(
                provider: "openai",
                defaultTier: "reasoning",
                fastModel: "gpt-4o-mini",
                reasoningModel: "gpt-4o",
                apiKey: secret,
                clearApiKey: false
            )
        )
        #expect(updated.status == "ready")
        #expect(updated.hasApiKey == true)
        #expect(updated.defaultTier == "reasoning")

        let cleared = try await supervisor.udsClient.configureCognitive(
            BridgeCognitiveConfigRequest(provider: "openai", clearApiKey: true)
        )
        #expect(cleared.status == "unconfigured")
        #expect(cleared.hasApiKey == false)

        // Ensure zero plaintext secret landed inside backend logs or data directory
        for fileURL in Self.collectRegularFiles(under: dir) {
            if let bytes = try? Data(contentsOf: fileURL),
               let text = String(data: bytes, encoding: .utf8) {
                #expect(!text.contains(secret), "Plaintext API key leaked into \(fileURL.path)")
            }
        }
    }

    private static func bindListeningUnixSocket(at socketURL: URL) throws -> Int32 {
        let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(listenFD >= 0)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { ptr in
            ptr.initializeMemory(as: UInt8.self, repeating: 0)
            for (idx, b) in pathBytes.enumerated() {
                ptr[idx] = b
            }
        }
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                Darwin.bind(listenFD, sptr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bindRes == 0)
        #expect(Darwin.listen(listenFD, 4) == 0)
        return listenFD
    }

    private static func makeHTTPChunk(_ payload: String) -> Data {
        let body = Data(payload.utf8)
        let header = String(format: "%x\r\n", body.count)
        var chunk = Data(header.utf8)
        chunk.append(body)
        chunk.append(Data("\r\n".utf8))
        return chunk
    }

    private static func sendAll(_ fd: Int32, data: Data) {
        var offset = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            while offset < data.count {
                let sent = Darwin.send(fd, base.advanced(by: offset), data.count - offset, 0)
                if sent <= 0 { break }
                offset += sent
            }
        }
    }

    private static func readHTTPRequestText(_ fd: Int32) -> String {
        var buffer = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let separator = Data("\r\n\r\n".utf8)
        while buffer.range(of: separator) == nil {
            let n = Darwin.recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            buffer.append(contentsOf: buf[0..<n])
        }
        if let headerEnd = buffer.range(of: separator) {
            let headerText = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
            var contentLength = 0
            for line in headerText.components(separatedBy: "\r\n") {
                if line.lowercased().hasPrefix("content-length:"),
                   let val = Int(line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "") {
                    contentLength = val
                }
            }
            let bodyStart = headerEnd.upperBound
            while buffer.count - bodyStart < contentLength {
                let n = Darwin.recv(fd, &buf, buf.count, 0)
                if n <= 0 { break }
                buffer.append(contentsOf: buf[0..<n])
            }
        }
        return String(decoding: buffer, as: UTF8.self)
    }

    @Test("G2 Cognitive DTOs encode and decode snake_case wire JSON contract")
    func g2CognitiveDTOWireContractRoundTrip() throws {
        let request = BridgeCognitiveChatRequest(
            messages: [
                BridgeCognitiveChatMessage(role: .system, content: "Be concise."),
                BridgeCognitiveChatMessage(role: .user, content: "Hello ECHO"),
            ],
            includeEmotionContext: true,
            tier: "reasoning",
            systemPrompt: "User persona",
            contextBlocks: [BridgePromptContextBlock(label: "memory", content: "likes swift", priority: 5)],
            temperature: 0.4,
            maxOutputTokens: 256,
            maxContextTokens: 2048,
            modelOverride: "gpt-4o"
        )
        let encoded = try JSONEncoder().encode(request)
        let rawObj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(rawObj["tier"] as? String == "reasoning")
        #expect(rawObj["include_emotion_context"] as? Bool == true)
        #expect(rawObj["system_prompt"] as? String == "User persona")
        #expect(rawObj["max_output_tokens"] as? Int == 256)
        #expect(rawObj["max_context_tokens"] as? Int == 2048)
        #expect(rawObj["model_override"] as? String == "gpt-4o")
        let decodedRequest = try JSONDecoder().decode(BridgeCognitiveChatRequest.self, from: encoded)
        #expect(decodedRequest == request)

        let metaJSON = """
        {"request_id":"req-1","provider":"openai","model":"gpt-4o","tier":"reasoning","estimated_prompt_tokens":42,"trimmed_turn_count":1,"dropped_context_count":2}
        """
        let meta = try JSONDecoder().decode(BridgeCognitiveMetadataEvent.self, from: Data(metaJSON.utf8))
        #expect(meta.requestId == "req-1")
        #expect(meta.estimatedPromptTokens == 42)
        #expect(meta.trimmedTurnCount == 1)
        #expect(meta.droppedContextCount == 2)
        #expect(meta.emotionTone == nil)

        let eqMetaJSON = """
        {"request_id":"req-2","provider":"ollama_local","model":"qwen2.5:7b","tier":"fast","estimated_prompt_tokens":64,"trimmed_turn_count":0,"dropped_context_count":0,"emotion_tone":{"primary_emotion":"gratitude","detected_emotions":[{"emotion":"gratitude","probability":0.93},{"emotion":"joy","probability":0.79}],"session_trend":"improving"}}
        """
        let eqMeta = try JSONDecoder().decode(BridgeCognitiveMetadataEvent.self, from: Data(eqMetaJSON.utf8))
        #expect(eqMeta.emotionTone?.primaryEmotion == "gratitude")
        #expect(eqMeta.emotionTone?.detectedEmotions.count == 2)
        #expect(eqMeta.emotionTone?.detectedEmotions.first?.probability == 0.93)
        #expect(eqMeta.emotionTone?.sessionTrend == "improving")
        #expect(eqMeta.emotionTone?.displayTrendLabel == "Improving")

        let doneJSON = """
        {"request_id":"req-1","provider":"openai","model":"gpt-4o","finish_reason":"stop","emitted_chunks":2,"usage":{"prompt_tokens":42,"completion_tokens":5}}
        """
        let done = try JSONDecoder().decode(BridgeCognitiveDoneEvent.self, from: Data(doneJSON.utf8))
        #expect(done.finishReason == "stop")
        #expect(done.emittedChunks == 2)
        #expect(done.usage?["completion_tokens"] == 5)

        let errJSON = """
        {"code":"rate_limited","message":"Quota reached","status_code":429}
        """
        let err = try JSONDecoder().decode(BridgeCognitiveErrorEvent.self, from: Data(errJSON.utf8))
        #expect(err.code == "rate_limited")
        #expect(err.statusCode == 429)

        let citedMetaJSON = """
        {"request_id":"req-rag","provider":"openai","model":"gpt-4o","tier":"fast","estimated_prompt_tokens":88,"trimmed_turn_count":0,"dropped_context_count":0,"citations":[{"citation_index":1,"chunk_id":9,"source_id":2,"collection":"guides","source_path":"/tmp/guide.pdf","file_uri":"file:///tmp/guide.pdf#page=2","section":"Intro","page_number":2,"chunk_index":0,"snippet":"Keychain stores API tokens cleanly.","rrf_score":0.03278,"lexical_score":0.74,"vector_score":0.52,"matched_modes":["lexical","vector"]}]}
        """
        let citedMeta = try JSONDecoder().decode(BridgeCognitiveMetadataEvent.self, from: Data(citedMetaJSON.utf8))
        #expect(citedMeta.citations?.count == 1)
        #expect(citedMeta.citations?.first?.fileUri == "file:///tmp/guide.pdf#page=2")
        #expect(citedMeta.citations?.first?.pageNumber == 2)
        #expect(citedMeta.citations?.first?.matchedModes == ["lexical", "vector"])
    }

    private final class MockChunkedServerState: @unchecked Sendable {
        private let lock = NSLock()
        private var token1Sent = false
        private var capturedRequest = ""

        func markToken1Sent() {
            lock.withLock { token1Sent = true }
        }

        func isToken1Sent() -> Bool {
            lock.withLock { token1Sent }
        }

        func setCapturedRequest(_ text: String) {
            lock.withLock { capturedRequest = text }
        }

        func getCapturedRequest() -> String {
            lock.withLock { capturedRequest }
        }
    }

    @Test("G2 UDSClient.streamCognitiveChat yields chunked SSE metadata and token 0 incrementally before token 1 is sent")
    func g2IncrementalChunkedSSEStreamingAndDone() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let socketURL = tempDir.appendingPathComponent("sse_chunked.sock", isDirectory: false)

        let listenFD = try Self.bindListeningUnixSocket(at: socketURL)
        defer { Darwin.close(listenFD) }

        let token1Gate = DispatchSemaphore(value: 0)
        let (serverDoneStream, serverDoneCont) = AsyncStream<Void>.makeStream()
        let serverState = MockChunkedServerState()

        DispatchQueue.global(qos: .utility).async {
            defer { serverDoneCont.finish() }
            let clientFD = Darwin.accept(listenFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }

            let reqText = Self.readHTTPRequestText(clientFD)
            serverState.setCapturedRequest(reqText)

            let responseHead = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/event-stream",
                "Cache-Control: no-cache",
                "Transfer-Encoding: chunked",
                "",
                "",
            ].joined(separator: "\r\n")
            Self.sendAll(clientFD, data: Data(responseHead.utf8))

            let metaFrame = """
            event: metadata
            data: {"request_id":"req-g2","provider":"openai","model":"gpt-4o-mini","tier":"fast","estimated_prompt_tokens":18,"trimmed_turn_count":0,"dropped_context_count":0}

            
            """
            Self.sendAll(clientFD, data: Self.makeHTTPChunk(metaFrame))

            let token0Frame = """
            event: token
            data: {"delta":"Hello ","index":0}

            
            """
            Self.sendAll(clientFD, data: Self.makeHTTPChunk(token0Frame))

            // Hold token 1 behind a gate until the client has already observed metadata + token 0.
            _ = token1Gate.wait(timeout: .now() + 5.0)
            usleep(20_000)

            serverState.markToken1Sent()
            let token1Frame = """
            event: token
            data: {"delta":"world!","index":1}

            
            """
            Self.sendAll(clientFD, data: Self.makeHTTPChunk(token1Frame))

            let doneFrame = """
            event: done
            data: {"request_id":"req-g2","provider":"openai","model":"gpt-4o-mini","finish_reason":"stop","emitted_chunks":2,"usage":{"total_tokens":24}}

            
            """
            Self.sendAll(clientFD, data: Self.makeHTTPChunk(doneFrame))
            Self.sendAll(clientFD, data: Data("0\r\n\r\n".utf8))
        }

        let client = UDSClient(socketPath: socketURL, defaultTimeout: 5.0)
        let request = BridgeCognitiveChatRequest(
            messages: [BridgeCognitiveChatMessage(role: .user, content: "Say hello")]
        )

        var received: [BridgeCognitiveSSEEvent] = []
        var iterator = client.streamCognitiveChat(request, timeout: 5.0).makeAsyncIterator()

        let first = try await iterator.next()
        let second = try await iterator.next()
        #expect(first != nil)
        #expect(second != nil)
        if let first { received.append(first) }
        if let second { received.append(second) }

        // Prove metadata + token 0 arrived strictly BEFORE server sent token 1.
        #expect(serverState.isToken1Sent() == false)

        token1Gate.signal()

        while let next = try await iterator.next() {
            received.append(next)
        }
        for await _ in serverDoneStream {}

        let reqText = serverState.getCapturedRequest()
        #expect(reqText.hasPrefix("POST /v1/cognitive/chat HTTP/1.1"))
        #expect(reqText.contains("Say hello"))

        #expect(received.count == 4)
        #expect(received[0] == .metadata(BridgeCognitiveMetadataEvent(
            requestId: "req-g2",
            provider: "openai",
            model: "gpt-4o-mini",
            tier: "fast",
            estimatedPromptTokens: 18,
            trimmedTurnCount: 0,
            droppedContextCount: 0
        )))
        #expect(received[1] == .token(BridgeCognitiveTokenEvent(delta: "Hello ", index: 0)))
        #expect(received[2] == .token(BridgeCognitiveTokenEvent(delta: "world!", index: 1)))
        #expect(received[3] == .done(BridgeCognitiveDoneEvent(
            requestId: "req-g2",
            provider: "openai",
            model: "gpt-4o-mini",
            finishReason: "stop",
            emittedChunks: 2,
            usage: ["total_tokens": 24]
        )))
    }

    @Test("G2 UDSClient.streamCognitiveChat handles raw CRLF SSE mid-stream errors, HTTP 400 envelopes, and task cancellation")
    func g2RawSSEErrorEventHTTPStatusAndCancellation() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Raw SSE (non-chunked, CRLF delimiters) with mid-stream `event: error`
        let rawSocketURL = tempDir.appendingPathComponent("sse_raw_err.sock", isDirectory: false)
        let rawListenFD = try Self.bindListeningUnixSocket(at: rawSocketURL)
        defer { Darwin.close(rawListenFD) }

        let (rawDoneStream, rawDoneCont) = AsyncStream<Void>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer { rawDoneCont.finish() }
            let clientFD = Darwin.accept(rawListenFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }
            _ = Self.readHTTPRequestText(clientFD)

            let rawResponse = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/event-stream",
                "Connection: close",
                "",
                "event: metadata",
                "data: {\"request_id\":\"req-err\",\"provider\":\"openai\",\"model\":\"gpt-4o\",\"tier\":\"reasoning\",\"estimated_prompt_tokens\":10,\"trimmed_turn_count\":0,\"dropped_context_count\":0}",
                "",
                "event: error",
                "data: {\"code\":\"provider_auth_failed\",\"message\":\"Invalid API key [REDACTED]\",\"status_code\":401}",
                "",
                "",
            ].joined(separator: "\r\n")
            Self.sendAll(clientFD, data: Data(rawResponse.utf8))
        }

        let rawClient = UDSClient(socketPath: rawSocketURL, defaultTimeout: 5.0)
        var rawEvents: [BridgeCognitiveSSEEvent] = []
        for try await event in rawClient.streamCognitiveChat(
            BridgeCognitiveChatRequest(messages: [BridgeCognitiveChatMessage(role: .user, content: "hi")])
        ) {
            rawEvents.append(event)
        }
        for await _ in rawDoneStream {}

        #expect(rawEvents.count == 2)
        #expect(rawEvents[1] == .error(BridgeCognitiveErrorEvent(
            code: "provider_auth_failed",
            message: "Invalid API key [REDACTED]",
            statusCode: 401
        )))

        // 2. HTTP >= 400 returns UDSClientError.serverError with decoded BridgeErrorEnvelope
        let httpErrSocketURL = tempDir.appendingPathComponent("sse_http400.sock", isDirectory: false)
        let httpErrListenFD = try Self.bindListeningUnixSocket(at: httpErrSocketURL)
        defer { Darwin.close(httpErrListenFD) }

        let (httpErrDoneStream, httpErrDoneCont) = AsyncStream<Void>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer { httpErrDoneCont.finish() }
            let clientFD = Darwin.accept(httpErrListenFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }
            _ = Self.readHTTPRequestText(clientFD)

            let body = #"{"error":{"code":"prompt_budget_exceeded","message":"Prompt exceeds budget","request_id":null,"details":null}}"#
            let resp = [
                "HTTP/1.1 400 Bad Request",
                "Content-Type: application/json",
                "Content-Length: \(body.utf8.count)",
                "Connection: close",
                "",
                body,
            ].joined(separator: "\r\n")
            Self.sendAll(clientFD, data: Data(resp.utf8))
        }

        let httpErrClient = UDSClient(socketPath: httpErrSocketURL, defaultTimeout: 5.0)
        do {
            for try await _ in httpErrClient.streamCognitiveChat(
                BridgeCognitiveChatRequest(messages: [BridgeCognitiveChatMessage(role: .user, content: "hi")])
            ) {
                Issue.record("Expected serverError before yielding SSE events")
            }
            Issue.record("Expected serverError to be thrown")
        } catch let error as UDSClientError {
            if case .serverError(let statusCode, let envelope) = error {
                #expect(statusCode == 400)
                #expect(envelope?.error.code == "prompt_budget_exceeded")
            } else {
                Issue.record("Expected serverError, got \(error)")
            }
        }
        for await _ in httpErrDoneStream {}

        // 3. Task cancellation closes UDS fd cleanly without waiting for timeout
        let cancelSocketURL = tempDir.appendingPathComponent("sse_cancel.sock", isDirectory: false)
        let cancelListenFD = try Self.bindListeningUnixSocket(at: cancelSocketURL)
        defer { Darwin.close(cancelListenFD) }

        let (disconnectStream, disconnectCont) = AsyncStream<Bool>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            let clientFD = Darwin.accept(cancelListenFD, nil, nil)
            guard clientFD >= 0 else {
                disconnectCont.yield(false)
                disconnectCont.finish()
                return
            }
            defer { Darwin.close(clientFD) }
            _ = Self.readHTTPRequestText(clientFD)

            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
            Self.sendAll(clientFD, data: Data(head.utf8))
            let meta = "event: metadata\ndata: {\"request_id\":\"req-c\",\"provider\":\"openai\",\"model\":\"gpt-4o\",\"tier\":\"fast\",\"estimated_prompt_tokens\":5,\"trimmed_turn_count\":0,\"dropped_context_count\":0}\n\n"
            Self.sendAll(clientFD, data: Self.makeHTTPChunk(meta))

            // Wait until client closes socket on cancellation
            var pfd = pollfd(fd: clientFD, events: Int16(POLLIN), revents: 0)
            let pollRes = Darwin.poll(&pfd, 1, 2000)
            var tmp = [UInt8](repeating: 0, count: 64)
            let n = pollRes > 0 ? Darwin.recv(clientFD, &tmp, tmp.count, 0) : -1
            disconnectCont.yield(pollRes > 0 && n == 0)
            disconnectCont.finish()
        }

        let cancelClient = UDSClient(socketPath: cancelSocketURL, defaultTimeout: 10.0)
        let (firstEventStream, firstEventCont) = AsyncStream<Bool>.makeStream()
        let streamTask = Task {
            for try await _ in cancelClient.streamCognitiveChat(
                BridgeCognitiveChatRequest(messages: [BridgeCognitiveChatMessage(role: .user, content: "hi")]),
                timeout: 10.0
            ) {
                firstEventCont.yield(true)
                firstEventCont.finish()
            }
        }
        var firstIter = firstEventStream.makeAsyncIterator()
        let sawFirst = await firstIter.next()
        #expect(sawFirst == true)
        streamTask.cancel()
        _ = await streamTask.result

        var disconnectIter = disconnectStream.makeAsyncIterator()
        let sawCleanClose = await disconnectIter.next()
        #expect(sawCleanClose == true)
    }

    @Test("G2 Autonomous desktop behaviour and presence layers never reference /v1/cognitive")
    func g2AutonomousLayersNeverInvokeCognitiveEndpoints() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let protectedDirs = [
            repoRoot.appendingPathComponent("Sources/EchoBehaviour", isDirectory: true),
            repoRoot.appendingPathComponent("Sources/EchoPresence", isDirectory: true),
        ]

        for dir in protectedDirs {
            for fileURL in Self.collectRegularFiles(under: dir) where fileURL.pathExtension == "swift" {
                let contents = try String(contentsOf: fileURL, encoding: .utf8)
                #expect(!contents.contains("/v1/cognitive"), "Boundary violation in \(fileURL.path)")
            }
        }
    }

    private static func bindLoopbackHTTPServer() throws -> (fd: Int32, port: UInt16) {
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #expect(listenFD >= 0)

        var reuse: Int32 = 1
        Darwin.setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                Darwin.bind(listenFD, sptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bindRes == 0)
        #expect(Darwin.listen(listenFD, 4) == 0)

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                Darwin.getsockname(listenFD, sptr, &len)
            }
        }
        #expect(nameRes == 0)
        return (listenFD, UInt16(bigEndian: boundAddr.sin_port))
    }

    @Test("G2 Live SidecarSupervisor E2E streams trimmed cognitive chat over UDS from loopback OpenAI SSE mock")
    @MainActor
    func g2LiveSidecarEndToEndTrimmedCognitiveChatStream() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (mockFD, mockPort) = try Self.bindLoopbackHTTPServer()
        defer { Darwin.close(mockFD) }

        let secret = "sk-live-e2e-TestKeyNeverOnDisk987654"
        let trimmedTurnOne = String(repeating: "a", count: 160)
        let trimmedTurnTwo = String(repeating: "b", count: 160)
        let droppedContext = String(repeating: "x", count: 280)
        let keptContext = "Keep this high-priority block."
        let latestPrompt = "Hello live sidecar!"

        let serverState = MockChunkedServerState()
        let (mockDoneStream, mockDoneCont) = AsyncStream<Void>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer { mockDoneCont.finish() }
            let clientFD = Darwin.accept(mockFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }

            let reqText = Self.readHTTPRequestText(clientFD)
            serverState.setCapturedRequest(reqText)

            let head = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/event-stream",
                "Cache-Control: no-cache",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            Self.sendAll(clientFD, data: Data(head.utf8))

            let chunk0 = "data: {\"id\":\"chatcmpl-e2e\",\"model\":\"gpt-4o-mini\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hi \"},\"finish_reason\":null}]}\n\n"
            Self.sendAll(clientFD, data: Data(chunk0.utf8))
            usleep(20_000)

            let chunk1 = "data: {\"id\":\"chatcmpl-e2e\",\"model\":\"gpt-4o-mini\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"ECHO\"},\"finish_reason\":null}]}\n\n"
            Self.sendAll(clientFD, data: Data(chunk1.utf8))

            let finalChunk = "data: {\"id\":\"chatcmpl-e2e\",\"model\":\"gpt-4o-mini\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":60,\"completion_tokens\":2,\"total_tokens\":62}}\n\n"
            Self.sendAll(clientFD, data: Data(finalChunk.utf8))
            Self.sendAll(clientFD, data: Data("data: [DONE]\n\n".utf8))
        }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true, "Sidecar failed to start: \(supervisor.lastErrorDescription ?? "unknown")")
        defer { supervisor.stopBlocking() }

        let health = try await supervisor.udsClient.configureCognitive(
            BridgeCognitiveConfigRequest(
                provider: "openai",
                defaultTier: "fast",
                fastModel: "gpt-4o-mini",
                baseUrl: "http://127.0.0.1:\(mockPort)/v1",
                apiKey: secret,
                clearApiKey: false
            )
        )
        #expect(health.status == "ready")
        #expect(health.hasApiKey == true)

        let chatRequest = BridgeCognitiveChatRequest(
            messages: [
                BridgeCognitiveChatMessage(role: .user, content: trimmedTurnOne),
                BridgeCognitiveChatMessage(role: .assistant, content: trimmedTurnTwo),
                BridgeCognitiveChatMessage(role: .user, content: latestPrompt),
            ],
            tier: "fast",
            systemPrompt: "Keep replies brief.",
            contextBlocks: [
                BridgePromptContextBlock(label: "low", content: droppedContext, priority: 1),
                BridgePromptContextBlock(label: "high", content: keptContext, priority: 10),
            ],
            temperature: 0.2,
            maxOutputTokens: 32,
            maxContextTokens: 160
        )

        var events: [BridgeCognitiveSSEEvent] = []
        for try await event in supervisor.udsClient.streamCognitiveChat(chatRequest, timeout: 10.0) {
            events.append(event)
        }
        for await _ in mockDoneStream {}

        // Verify mock OpenAI endpoint received Authorization header and trimmed prompt only
        let upstreamReq = serverState.getCapturedRequest()
        #expect(upstreamReq.hasPrefix("POST /v1/chat/completions HTTP/1.1"))
        #expect(upstreamReq.contains("Bearer \(secret)"))
        #expect(upstreamReq.contains(latestPrompt))
        #expect(upstreamReq.contains(keptContext))
        #expect(!upstreamReq.contains(trimmedTurnOne))
        #expect(!upstreamReq.contains(trimmedTurnTwo))
        #expect(!upstreamReq.contains(droppedContext))

        // Verify live SSE sequence delivered over UDS
        #expect(events.count == 4)
        guard case .metadata(let metadata) = events[0] else {
            Issue.record("Expected metadata event first, got \(events[0])")
            return
        }
        #expect(metadata.provider == "openai")
        #expect(metadata.model == "gpt-4o-mini")
        #expect(metadata.tier == "fast")
        #expect(metadata.trimmedTurnCount == 2)
        #expect(metadata.droppedContextCount == 1)
        #expect(metadata.estimatedPromptTokens > 0 && metadata.estimatedPromptTokens <= 128)

        #expect(events[1] == .token(BridgeCognitiveTokenEvent(delta: "Hi ", index: 0)))
        #expect(events[2] == .token(BridgeCognitiveTokenEvent(delta: "ECHO", index: 1)))
        guard case .done(let doneEvent) = events[3] else {
            Issue.record("Expected done event fourth, got \(events[3])")
            return
        }
        #expect(doneEvent.requestId == metadata.requestId)
        #expect(doneEvent.provider == "openai")
        #expect(doneEvent.model == "gpt-4o-mini")
        #expect(doneEvent.finishReason == "stop")
        #expect(doneEvent.emittedChunks == 2)
        #expect(doneEvent.usage == ["prompt_tokens": 60, "completion_tokens": 2, "total_tokens": 62])
        #expect(doneEvent.retryCount == 0)

        let childPID = supervisor.childPID
        supervisor.stopBlocking()
        #expect(supervisor.state == .stopped)
        if let childPID {
            #expect(kill(childPID, 0) != 0)
        }

        // Verify neither API key nor raw user prompt text was written to backend logs or data dir
        for fileURL in Self.collectRegularFiles(under: tempDir) {
            if let bytes = try? Data(contentsOf: fileURL),
               let text = String(data: bytes, encoding: .utf8) {
                #expect(!text.contains(secret), "Plaintext API key leaked into \(fileURL.path)")
                #expect(!text.contains(latestPrompt), "Raw user prompt leaked into \(fileURL.path)")
            }
        }
    }

    @Test("G3 Live SidecarSupervisor retries pre-first-token 429/503 and maps non-retryable 401 cleanly")
    @MainActor
    func g3RetryBackoffAndAuthenticationErrorMapping() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (mockFD, mockPort) = try Self.bindLoopbackHTTPServer()
        defer { Darwin.close(mockFD) }

        let (mockDoneStream, mockDoneCont) = AsyncStream<Void>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer { mockDoneCont.finish() }
            // Attempt 1: 429 with short Retry-After
            // Attempt 2: 503 upstream unavailable
            // Attempt 3: 200 SSE stream
            // Attempt 4: 401 authentication failure (second chat call)
            for attempt in 1...4 {
                let clientFD = Darwin.accept(mockFD, nil, nil)
                guard clientFD >= 0 else { return }
                _ = Self.readHTTPRequestText(clientFD)
                if attempt == 1 {
                    let resp = [
                        "HTTP/1.1 429 Too Many Requests",
                        "Retry-After: 0.02",
                        "Content-Length: 2",
                        "Connection: close",
                        "",
                        "{}",
                    ].joined(separator: "\r\n")
                    Self.sendAll(clientFD, data: Data(resp.utf8))
                } else if attempt == 2 {
                    let resp = [
                        "HTTP/1.1 503 Service Unavailable",
                        "Content-Length: 4",
                        "Connection: close",
                        "",
                        "busy",
                    ].joined(separator: "\r\n")
                    Self.sendAll(clientFD, data: Data(resp.utf8))
                } else if attempt == 3 {
                    let head = [
                        "HTTP/1.1 200 OK",
                        "Content-Type: text/event-stream",
                        "Connection: close",
                        "",
                        "",
                    ].joined(separator: "\r\n")
                    Self.sendAll(clientFD, data: Data(head.utf8))
                    let chunk = "data: {\"model\":\"gpt-4o-mini\",\"choices\":[{\"delta\":{\"content\":\"OK\"},\"finish_reason\":\"stop\"}]}\n\n"
                    Self.sendAll(clientFD, data: Data(chunk.utf8))
                    Self.sendAll(clientFD, data: Data("data: [DONE]\n\n".utf8))
                } else {
                    let resp = [
                        "HTTP/1.1 401 Unauthorized",
                        "Content-Length: 12",
                        "Connection: close",
                        "",
                        "invalid auth",
                    ].joined(separator: "\r\n")
                    Self.sendAll(clientFD, data: Data(resp.utf8))
                }
                Darwin.close(clientFD)
            }
        }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        _ = try await supervisor.udsClient.configureCognitive(
            BridgeCognitiveConfigRequest(
                provider: "openai",
                defaultTier: "fast",
                fastModel: "gpt-4o-mini",
                baseUrl: "http://127.0.0.1:\(mockPort)/v1",
                apiKey: "sk-proj-G3RetryTestKey123456789",
                clearApiKey: false
            )
        )

        var recoveredEvents: [BridgeCognitiveSSEEvent] = []
        let retryReq = BridgeCognitiveChatRequest(
            messages: [BridgeCognitiveChatMessage(role: .user, content: "ping")],
            requestId: "swift-g3-retry",
            maxRetries: 2
        )
        for try await event in supervisor.udsClient.streamCognitiveChat(retryReq, timeout: 10.0) {
            recoveredEvents.append(event)
        }
        guard case .done(let doneEvent) = recoveredEvents.last else {
            Issue.record("Expected terminal done event after retries, got \(recoveredEvents)")
            return
        }
        #expect(doneEvent.retryCount == 2)
        #expect(doneEvent.emittedChunks == 1)
        #expect(doneEvent.firstTokenMs != nil)

        var authEvents: [BridgeCognitiveSSEEvent] = []
        let authReq = BridgeCognitiveChatRequest(
            messages: [BridgeCognitiveChatMessage(role: .user, content: "ping again")],
            requestId: "swift-g3-auth-fail",
            maxRetries: 3
        )
        for try await event in supervisor.udsClient.streamCognitiveChat(authReq, timeout: 10.0) {
            authEvents.append(event)
        }
        for await _ in mockDoneStream {}

        guard case .error(let errEvent) = authEvents.last else {
            Issue.record("Expected terminal error event for 401, got \(authEvents)")
            return
        }
        #expect(errEvent.code == "authentication_failed")
        #expect(errEvent.statusCode == 401)
        #expect(errEvent.retryable == false)
        #expect(errEvent.userMessage?.contains("API key") == true)
    }

    @Test("G3 Live SidecarSupervisor cancelCognitiveChat aborts blocked stream under 200 ms")
    @MainActor
    func g3CooperativeCancellationStopsUpstreamWithin200Ms() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (mockFD, mockPort) = try Self.bindLoopbackHTTPServer()
        defer { Darwin.close(mockFD) }

        let (mockDoneStream, mockDoneCont) = AsyncStream<Void>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer { mockDoneCont.finish() }
            let clientFD = Darwin.accept(mockFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }
            _ = Self.readHTTPRequestText(clientFD)

            let head = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/event-stream",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            Self.sendAll(clientFD, data: Data(head.utf8))
            let chunk0 = "data: {\"model\":\"gpt-4o-mini\",\"choices\":[{\"delta\":{\"content\":\"First \"},\"finish_reason\":null}]}\n\n"
            Self.sendAll(clientFD, data: Data(chunk0.utf8))

            // Keep upstream open up to 5s unless peer closes upon cancellation
            var pollFD = pollfd(fd: clientFD, events: Int16(POLLHUP | POLLERR), revents: 0)
            _ = Darwin.poll(&pollFD, 1, 5000)
        }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )
        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        _ = try await supervisor.udsClient.configureCognitive(
            BridgeCognitiveConfigRequest(
                provider: "openai",
                defaultTier: "fast",
                fastModel: "gpt-4o-mini",
                baseUrl: "http://127.0.0.1:\(mockPort)/v1",
                apiKey: "sk-proj-G3CancelTestKey123456789",
                clearApiKey: false
            )
        )

        let req = BridgeCognitiveChatRequest(
            messages: [BridgeCognitiveChatMessage(role: .user, content: "Long story")],
            requestId: "swift-g3-cancel-me",
            timeoutSeconds: 10.0
        )

        var sawFirstToken = false
        var terminalErrorCode: String?
        var cancelStartTime: CFAbsoluteTime?
        var elapsedAfterCancelMs: Double?

        for try await event in supervisor.udsClient.streamCognitiveChat(req, timeout: 10.0) {
            switch event {
            case .token(let token) where !sawFirstToken:
                sawFirstToken = true
                #expect(token.delta == "First ")
                cancelStartTime = CFAbsoluteTimeGetCurrent()
                let cancelResp = try await supervisor.udsClient.cancelCognitiveChat(requestId: "swift-g3-cancel-me")
                #expect(cancelResp.accepted == true)
                #expect(cancelResp.status == "cancelled")
            case .error(let err):
                terminalErrorCode = err.code
                if let cancelStartTime {
                    elapsedAfterCancelMs = (CFAbsoluteTimeGetCurrent() - cancelStartTime) * 1000.0
                }
            default:
                break
            }
        }
        for await _ in mockDoneStream {}

        #expect(sawFirstToken == true)
        #expect(terminalErrorCode == "request_cancelled")
        let measuredMs = try #require(elapsedAfterCancelMs)
        #expect(measuredMs < 200.0, "Expected cooperative cancel < 200 ms, took \(measuredMs) ms")
    }

    @Test("Live SidecarSupervisor UDS memory CRUD, search, procedural outcomes, recall, and restart persistence (H4)")
    @MainActor
    func liveSidecarMemoryCRUDRecallAndRestartPersistence() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-h4-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )

        // Launch 1: create semantic + procedural records, verify search/recall/outcome/patch.
        let supervisor1 = SidecarSupervisor(configuration: config)
        let started1 = await supervisor1.start()
        #expect(started1 == true)

        let createdSemantic = try await supervisor1.udsClient.createMemory(
            BridgeMemoryCreateRequest(
                memoryType: .semantic,
                userPinned: false,
                subject: "workspace",
                fact: "Use verify.sh to validate Swift and Python builds",
                category: "workflow"
            )
        )
        #expect(createdSemantic.memoryType == .semantic)

        let createdProcedural = try await supervisor1.udsClient.createMemory(
            BridgeMemoryCreateRequest(
                memoryType: .procedural,
                userPinned: true,
                title: "Verify Build",
                triggerPattern: "verify build",
                steps: ["run verify.sh", "check codesign"]
            )
        )
        #expect(createdProcedural.memoryType == .procedural)
        #expect(createdProcedural.steps == ["run verify.sh", "check codesign"])

        let updatedProc = try await supervisor1.udsClient.recordProceduralOutcome(id: createdProcedural.id, succeeded: true)
        #expect(updatedProc.successCount == 1)
        #expect(updatedProc.lastVerifiedAt != nil)

        let searchResp = try await supervisor1.udsClient.searchMemories(query: "verify")
        #expect(searchResp.count >= 2)

        let recallResp = try await supervisor1.udsClient.recallMemories(
            BridgeMemoryRecallRequest(query: "How do I verify build?", maxMemories: 5, touchAccessed: true)
        )
        #expect(recallResp.count >= 1)

        let editedSemantic = try await supervisor1.udsClient.updateMemory(
            type: .semantic,
            id: createdSemantic.id,
            update: BridgeMemoryUpdateRequest(userPinned: true, fact: "Always run ./scripts/verify.sh")
        )
        #expect(editedSemantic.userPinned == true)
        #expect(editedSemantic.fact == "Always run ./scripts/verify.sh")

        supervisor1.stopBlocking()

        // Launch 2 on same dataDir: confirm edits persisted across restart, then delete and verify gone.
        let supervisor2 = SidecarSupervisor(configuration: config)
        let started2 = await supervisor2.start()
        #expect(started2 == true)
        defer { supervisor2.stopBlocking() }

        let persistedSearch = try await supervisor2.udsClient.searchMemories(query: "scripts/verify.sh")
        #expect(persistedSearch.items.contains { $0.id == createdSemantic.id && $0.userPinned })

        let deleted = try await supervisor2.udsClient.deleteMemory(type: .semantic, id: createdSemantic.id)
        #expect(deleted.deleted == true)

        let afterDelete = try await supervisor2.udsClient.searchMemories(query: "scripts/verify.sh")
        #expect(afterDelete.items.isEmpty)
    }

    @Test("SidecarSupervisor executes live RAG ingest, list, search, reindex, and delete over 0600 UDS (I4)")
    @MainActor
    func liveRagCollectionsIngestSearchAndDeleteOverUDS() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-uds-rag-i4-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let docsDir = tempDir.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        let guideURL = docsDir.appendingPathComponent("rag_guide.md")
        try "# Local Knowledge\n\nSpriteKit renders ECHO smoothly at 15 FPS idle.\n"
            .write(to: guideURL, atomically: true, encoding: .utf8)

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/rag.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )

        let supervisor = SidecarSupervisor(configuration: config)
        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        let ingested = try await supervisor.udsClient.ingestRagPath(
            BridgeRagIngestRequest(path: docsDir.path, collection: "docs")
        )
        #expect(ingested.ingestedCount == 1)
        #expect(ingested.stats.sourceCount == 1)
        #expect(ingested.stats.inSync == true)

        let listed = try await supervisor.udsClient.listRagCollections(collection: "docs")
        #expect(listed.sources.count == 1)
        guard let sourceId = listed.sources.first?.id else {
            Issue.record("Expected listed RAG source")
            return
        }

        let search = try await supervisor.udsClient.searchRag(
            BridgeRagSearchRequest(query: "SpriteKit 15 FPS idle", collections: ["docs"], limit: 5)
        )
        #expect(search.count == 1)
        #expect(search.citations.first?.fileUri.hasPrefix("file://") == true)

        let deleted = try await supervisor.udsClient.deleteRagSource(id: sourceId)
        #expect(deleted.deleted == true)
        #expect(deleted.stats.sourceCount == 0)

        let reindex = try await supervisor.udsClient.reindexRag()
        #expect(reindex.stats.chunkCount == 0)
    }

    @Test("SidecarSupervisor receives live WS learning.policy_delta_updated push over 0600 UDS (J2)")
    @MainActor
    func liveWebSocketPolicyDeltaPushAndPersistence() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )

        let supervisor = SidecarSupervisor(configuration: config)
        var capturedUpdate: BridgePolicyDeltaUpdatePayload?
        supervisor.onEventReceived = { event in
            if let decoded = event.decodePolicyDeltaUpdate() {
                capturedUpdate = decoded
            }
        }

        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        try await Task.sleep(for: .milliseconds(250))

        let applyResponse = try await supervisor.udsClient.applyLearningFeedback(
            BridgeLearningApplyRequest(
                text: "Stop wandering while coding",
                source: "chat_turn",
                context: ["app_category": .string("coding")]
            )
        )
        #expect(applyResponse.appliedCount == 1)
        #expect(applyResponse.deltas.count == 1)
        #expect(applyResponse.deltas[0].targetKey == "wander")
        #expect(applyResponse.deltas[0].contextScope == "development")
        #expect(applyResponse.deltas[0].delta >= -0.5 && applyResponse.deltas[0].delta < 0.0)

        let deadline = Date().addingTimeInterval(2.5)
        while capturedUpdate == nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }

        let push = try #require(capturedUpdate)
        #expect(push.updatedDeltas.count == 1)
        #expect(push.activeDeltas.contains { $0.targetKey == "wander" && $0.contextScope == "development" })

        let fetched = try await supervisor.udsClient.fetchPolicyDeltas(contextScope: "development")
        #expect(fetched.count == 1)
        #expect(fetched.items[0].targetKey == "wander")
    }

    @Test("Live SidecarSupervisor applies then rolls back policy delta over UDS + WS (J3)")
    @MainActor
    func liveRollbackClearsPolicyDeltaOverWebSocket() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )

        let supervisor = SidecarSupervisor(configuration: config)
        var updates: [BridgePolicyDeltaUpdatePayload] = []
        supervisor.onEventReceived = { event in
            if let decoded = event.decodePolicyDeltaUpdate() {
                updates.append(decoded)
            }
        }

        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        try await Task.sleep(for: .milliseconds(250))

        let applyResponse = try await supervisor.udsClient.applyLearningFeedback(
            BridgeLearningApplyRequest(
                text: "Stop following my cursor while coding",
                source: "chat_turn",
                context: ["app_category": .string("coding")]
            )
        )
        let eventId = try #require(applyResponse.events.first?.id)

        let deadline1 = Date().addingTimeInterval(2.5)
        while updates.count < 1 && Date() < deadline1 {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(updates.last?.activeDeltas.count == 1)

        let rollbackResp = try await supervisor.udsClient.rollbackLearningEvent(id: eventId)
        #expect(rollbackResp.reverted == true)
        #expect(rollbackResp.activeDeltas.isEmpty)

        let deadline2 = Date().addingTimeInterval(2.5)
        while updates.count < 2 && Date() < deadline2 {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(updates.last?.activeDeltas.isEmpty == true)

        let events = try await supervisor.udsClient.fetchLearningEvents()
        #expect(events.count == 1)
        #expect(events.items[0].isReverted == true)
    }

    @Test("SidecarSupervisor fetches PersonalityProfile and receives live WS personality.updated push (K1)")
    @MainActor
    func livePersonalityFetchUpdateAndWebSocketPush() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )

        let supervisor = SidecarSupervisor(configuration: config)
        var capturedUpdate: BridgePersonalityUpdatedPayload?
        supervisor.onEventReceived = { event in
            if let decoded = event.decodePersonalityUpdated() {
                capturedUpdate = decoded
            }
        }

        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        try await Task.sleep(for: .milliseconds(250))

        let initial = try await supervisor.udsClient.fetchPersonalityState()
        #expect(initial.profile.preset == "balanced")

        let updated = try await supervisor.udsClient.updatePersonalityState(
            BridgePersonalityUpdateRequest(preset: "playful")
        )
        #expect(updated.profile.preset == "playful")
        let domainPriors = updated.priors.toDomainPriors()
        #expect(domainPriors.wanderUtilityBias > 0.0)
        #expect(domainPriors.wanderMultiplier > 1.0)

        let deadline = Date().addingTimeInterval(2.5)
        while capturedUpdate == nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        let pushed = try #require(capturedUpdate)
        #expect(pushed.profile.preset == "playful")
        #expect(pushed.priors.wanderUtilityBias == updated.priors.wanderUtilityBias)
    }

    @Test("K3 SidecarSupervisor cross-system evaluation: preset switch updates both EchoBehaviour UtilityScorer and CognitiveEngine tone while preserving Rapid Learning overrides")
    @MainActor
    func k3LiveCrossSystemCoherenceEvaluation() async throws {
        let tempDir = try Self.makeShortTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (mockFD, mockPort) = try Self.bindLoopbackHTTPServer()
        defer { Darwin.close(mockFD) }

        let (reqStream, reqCont) = AsyncStream<String>.makeStream()
        let (mockDoneStream, mockDoneCont) = AsyncStream<Void>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer {
                reqCont.finish()
                mockDoneCont.finish()
            }
            for idx in 0..<2 {
                let clientFD = Darwin.accept(mockFD, nil, nil)
                guard clientFD >= 0 else { return }
                let reqText = Self.readHTTPRequestText(clientFD)
                reqCont.yield(reqText)

                let head = [
                    "HTTP/1.1 200 OK",
                    "Content-Type: text/event-stream",
                    "Cache-Control: no-cache",
                    "Connection: close",
                    "",
                    "",
                ].joined(separator: "\r\n")
                Self.sendAll(clientFD, data: Data(head.utf8))
                let chunk = "data: {\"id\":\"chatcmpl-k3-\(idx)\",\"model\":\"gpt-4o-mini\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"OK\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":40,\"completion_tokens\":1,\"total_tokens\":41}}\n\n"
                Self.sendAll(clientFD, data: Data(chunk.utf8))
                Self.sendAll(clientFD, data: Data("data: [DONE]\n\n".utf8))
                Darwin.close(clientFD)
            }
        }

        let (backendDir, pythonURL) = Self.locateWorkspaceBackend()
        let config = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )
        let supervisor = SidecarSupervisor(configuration: config)
        var deltaStore = BehaviourPolicyDeltaStore()
        var wsPersonalityCount = 0
        supervisor.onEventReceived = { event in
            if let deltaUpdate = event.decodePolicyDeltaUpdate() {
                deltaStore.replaceAll(deltaUpdate.activeDeltas.map { $0.toBehaviourPolicyDelta() })
            } else if event.decodePersonalityUpdated() != nil {
                wsPersonalityCount += 1
            }
        }

        let started = await supervisor.start()
        #expect(started == true)
        defer { supervisor.stopBlocking() }

        _ = try await supervisor.udsClient.configureCognitive(
            BridgeCognitiveConfigRequest(
                provider: "openai",
                defaultTier: "fast",
                fastModel: "gpt-4o-mini",
                baseUrl: "http://127.0.0.1:\(mockPort)/v1",
                apiKey: "sk-live-k3-eval-test",
                clearApiKey: false
            )
        )

        // 1. Seed a PHASE-J Rapid Learning behaviour policy delta first.
        _ = try await supervisor.udsClient.applyLearningFeedback(
            BridgeLearningApplyRequest(
                text: "Stop following my cursor while coding",
                source: "chat_turn",
                context: ["app_category": .string("coding")]
            )
        )
        let fetchedDeltas = try await supervisor.udsClient.fetchPolicyDeltas()
        deltaStore.replaceAll(fetchedDeltas.items.map { $0.toBehaviourPolicyDelta() })

        // 2. Switch to "calm" preset, score desktop candidates, and run a cognitive turn.
        let calmState = try await supervisor.udsClient.updatePersonalityState(
            BridgePersonalityUpdateRequest(preset: "calm")
        )
        let calmPriors = calmState.priors.toDomainPriors()

        let baseSnapshot = BehaviourScoreContextSnapshot(
            timestamp: Date(timeIntervalSince1970: 1_765_000_000),
            contextCategoryName: "creative",
            isFullscreen: false,
            activityStateName: "active",
            awayDurationSeconds: 0.0,
            typingInactivitySeconds: 18.0,
            isQuietModeEnabled: false,
            isAutonomousMovementEnabled: true
        )
        let activeDeltas = deltaStore.resolvedBehaviourDeltas(forContextCategory: "coding")
        #expect(deltaStore.resolvedModifier(forKey: "cursor_gaze", contextCategoryName: "coding") < 0.0)
        let calmScores = UtilityScorer.score(
            candidates: [.wander, .sit, .idle],
            snapshot: baseSnapshot,
            learningDeltas: activeDeltas,
            personalityPriors: calmPriors
        )

        for try await _ in supervisor.udsClient.streamCognitiveChat(
            BridgeCognitiveChatRequest(
                messages: [BridgeCognitiveChatMessage(role: .user, content: "Help me review this diff.")],
                tier: "fast"
            ),
            timeout: 10.0
        ) {}

        // 3. Switch to "playful" preset and verify coherent change across BOTH systems.
        let playfulState = try await supervisor.udsClient.updatePersonalityState(
            BridgePersonalityUpdateRequest(preset: "playful")
        )
        let playfulPriors = playfulState.priors.toDomainPriors()
        let playfulScores = UtilityScorer.score(
            candidates: [.wander, .sit, .idle],
            snapshot: baseSnapshot,
            learningDeltas: activeDeltas,
            personalityPriors: playfulPriors
        )

        for try await _ in supervisor.udsClient.streamCognitiveChat(
            BridgeCognitiveChatRequest(
                messages: [BridgeCognitiveChatMessage(role: .user, content: "Let us pick a color theme!")],
                tier: "fast"
            ),
            timeout: 10.0
        ) {}

        for await _ in mockDoneStream {}
        let wsDeadline = Date().addingTimeInterval(2.5)
        while wsPersonalityCount < 2 && Date() < wsDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }

        // Motion coherence assertions: Playful boosts wander & lowers sit relative to Calm.
        let playfulWander: Double = playfulScores.finalScores[BehaviourID.wander] ?? 0.0
        let calmWander: Double = calmScores.finalScores[BehaviourID.wander] ?? 0.0
        let calmSit: Double = calmScores.finalScores[BehaviourID.sit] ?? 0.0
        let playfulSit: Double = playfulScores.finalScores[BehaviourID.sit] ?? 0.0
        #expect(playfulWander > calmWander)
        #expect(calmSit > playfulSit)
        #expect(playfulPriors.baselinePlayfulness > calmPriors.baselinePlayfulness)
        #expect(calmPriors.baselineCalmness > playfulPriors.baselineCalmness)

        // Non-regression: Rapid Learning deltas survive preset switches completely intact.
        let persistedDeltas = try await supervisor.udsClient.fetchPolicyDeltas()
        #expect(persistedDeltas.count == 1)
        #expect(persistedDeltas.items[0].targetKey == "cursor_gaze")
        #expect(persistedDeltas.items[0].delta < 0.0)
        #expect(wsPersonalityCount >= 2)

        // Conversation coherence assertions: CognitiveEngine system prompts carry matching preset directives.
        var reqs: [String] = []
        for await req in reqStream {
            reqs.append(req)
        }
        #expect(reqs.count == 2)
        #expect(reqs[0].contains("Active persona preset: Calm."))
        #expect(reqs[1].contains("Active persona preset: Playful."))
    }
}
