import Darwin
import Foundation

/// Configuration governing how `Echo.app` launches, health-checks, and recovers the Python `echo_core` sidecar (`PHASE-F F3–F4`).
public struct SidecarConfiguration: Equatable, Sendable {
    public let pythonExecutableURL: URL
    public let backendDirectoryURL: URL
    public let dataDirectoryURL: URL
    public let socketPathURL: URL
    public let parentPID: Int32
    public let startupTimeout: TimeInterval
    public let healthPollInterval: TimeInterval
    public let gracefulShutdownTimeout: TimeInterval
    public let logLevel: String
    public let isEnabled: Bool
    public let autoRestartEnabled: Bool
    public let maxRestartAttempts: Int
    public let initialRestartDelay: TimeInterval
    public let backoffMultiplier: Double
    public let maxRestartDelay: TimeInterval
    public let circuitBreakerResetWindow: TimeInterval

    public init(
        pythonExecutableURL: URL,
        backendDirectoryURL: URL,
        dataDirectoryURL: URL = SidecarConfiguration.defaultDataDirectory(),
        socketPathURL: URL? = nil,
        parentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        startupTimeout: TimeInterval = 8.0,
        healthPollInterval: TimeInterval = 0.05,
        gracefulShutdownTimeout: TimeInterval = 2.0,
        logLevel: String = "INFO",
        isEnabled: Bool = true,
        autoRestartEnabled: Bool = true,
        maxRestartAttempts: Int = 4,
        initialRestartDelay: TimeInterval = 0.25,
        backoffMultiplier: Double = 2.0,
        maxRestartDelay: TimeInterval = 4.0,
        circuitBreakerResetWindow: TimeInterval = 30.0
    ) {
        self.pythonExecutableURL = pythonExecutableURL
        self.backendDirectoryURL = backendDirectoryURL
        self.dataDirectoryURL = dataDirectoryURL
        self.socketPathURL = socketPathURL
            ?? dataDirectoryURL.appendingPathComponent("run", isDirectory: true).appendingPathComponent("echo.sock")
        self.parentPID = parentPID
        self.startupTimeout = startupTimeout.isFinite ? min(max(0.5, startupTimeout), 30.0) : 8.0
        self.healthPollInterval = healthPollInterval.isFinite ? min(max(0.01, healthPollInterval), 1.0) : 0.05
        self.gracefulShutdownTimeout = gracefulShutdownTimeout.isFinite
            ? min(max(0.2, gracefulShutdownTimeout), 10.0)
            : 2.0
        self.logLevel = logLevel
        self.isEnabled = isEnabled
        self.autoRestartEnabled = autoRestartEnabled
        self.maxRestartAttempts = min(max(0, maxRestartAttempts), 10)
        self.initialRestartDelay = initialRestartDelay.isFinite ? min(max(0.02, initialRestartDelay), 30.0) : 0.25
        self.backoffMultiplier = backoffMultiplier.isFinite ? min(max(1.0, backoffMultiplier), 5.0) : 2.0
        let boundedMaxDelay = maxRestartDelay.isFinite ? min(max(0.05, maxRestartDelay), 60.0) : 4.0
        self.maxRestartDelay = max(self.initialRestartDelay, boundedMaxDelay)
        self.circuitBreakerResetWindow = circuitBreakerResetWindow.isFinite
            ? min(max(0.1, circuitBreakerResetWindow), 300.0)
            : 30.0
    }

    public static func defaultDataDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport.appendingPathComponent("ECHO", isDirectory: true)
    }

    /// Discovers the local isolated `backend/.venv/bin/python` runtime across dev, bundle, and env paths.
    public static func discoverDefault(
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        currentDirectoryPath: String = FileManager.default.currentDirectoryPath,
        sourceFilePath: String = #filePath
    ) -> SidecarConfiguration {
        let dataDir = defaultDataDirectory(fileManager: fileManager)
        if environment["ECHO_DISABLE_SIDECAR"] == "1" {
            let disabledURL = URL(fileURLWithPath: "/usr/bin/false")
            return SidecarConfiguration(
                pythonExecutableURL: disabledURL,
                backendDirectoryURL: dataDir,
                dataDirectoryURL: dataDir,
                isEnabled: false
            )
        }

        var candidateBackends: [URL] = []
        if let envBackend = environment["ECHO_BACKEND_DIR"], !envBackend.isEmpty {
            candidateBackends.append(URL(fileURLWithPath: envBackend, isDirectory: true))
        }
        let cwdURL = URL(fileURLWithPath: currentDirectoryPath, isDirectory: true)
        candidateBackends.append(cwdURL.appendingPathComponent("backend", isDirectory: true))

        // Sources/EchoBridge/SidecarSupervisor.swift -> <repo>/backend
        let repoRootFromSource = URL(fileURLWithPath: sourceFilePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidateBackends.append(repoRootFromSource.appendingPathComponent("backend", isDirectory: true))
        candidateBackends.append(dataDir.appendingPathComponent("backend", isDirectory: true))

        for backendURL in candidateBackends {
            let pythonURL = backendURL
                .appendingPathComponent(".venv", isDirectory: true)
                .appendingPathComponent("bin", isDirectory: true)
                .appendingPathComponent("python", isDirectory: false)
            if fileManager.isExecutableFile(atPath: pythonURL.path) {
                return SidecarConfiguration(
                    pythonExecutableURL: pythonURL,
                    backendDirectoryURL: backendURL,
                    dataDirectoryURL: dataDir,
                    isEnabled: true
                )
            }
        }

        let fallbackBackend = repoRootFromSource.appendingPathComponent("backend", isDirectory: true)
        let fallbackPython = fallbackBackend
            .appendingPathComponent(".venv/bin/python", isDirectory: false)
        return SidecarConfiguration(
            pythonExecutableURL: fallbackPython,
            backendDirectoryURL: fallbackBackend,
            dataDirectoryURL: dataDir,
            isEnabled: false
        )
    }
}

/// Lifecycle state of the supervised Python `echo_core` sidecar process.
public enum SidecarLifecycleState: String, Equatable, Sendable {
    case stopped
    case starting
    case running
    case stopping
    case unavailable
}

/// User-facing connection health taxonomy for the `echo_core` AI sidecar (`PHASE-F F4`).
public enum BackendConnectionState: String, Equatable, Sendable {
    case offline
    case starting
    case healthy
    case degraded

    public var displayLabel: String {
        switch self {
        case .offline: "Offline"
        case .starting: "Starting"
        case .healthy: "Healthy"
        case .degraded: "Degraded"
        }
    }
}

/// Spawns, health-checks, streams WebSocket events from, recovers with backoff, and cleanly terminates `echo_core` (`F3`–`F4`).
@MainActor
public final class SidecarSupervisor {
    public let configuration: SidecarConfiguration
    public let udsClient: UDSClient

    public private(set) var state: SidecarLifecycleState = .stopped
    public private(set) var connectionState: BackendConnectionState = .offline
    public private(set) var lastHealth: BridgeHealthResponse?
    public private(set) var lastErrorDescription: String?
    public private(set) var childPID: Int32?
    public private(set) var consecutiveRestartFailures: Int = 0
    public private(set) var isCircuitBreakerOpen: Bool = false
    public private(set) var nextRetryAt: Date?
    public private(set) var totalRestartCount: Int = 0

    public var onStateChanged: ((SidecarLifecycleState) -> Void)?
    public var onConnectionStateChanged: ((BackendConnectionState) -> Void)?
    public var onEventReceived: ((BridgeEventMessage) -> Void)?

    private var process: Process?
    private var outputDrainHandle: FileHandle?
    private var errorDrainHandle: FileHandle?
    private var eventStream: UDSEventStreamTask?
    private var startupTask: Task<Void, Never>?
    private var restartTask: Task<Void, Never>?
    private var stabilityResetTask: Task<Void, Never>?

    private let mirrorLock = NSLock()
    nonisolated(unsafe) private var mirroredConnectionState: BackendConnectionState = .offline
    nonisolated(unsafe) private var mirroredHealth: BridgeHealthResponse?

    public init(configuration: SidecarConfiguration) {
        self.configuration = configuration
        self.udsClient = UDSClient(socketPath: configuration.socketPathURL)
    }

    isolated deinit {
        stopBlocking()
    }

    /// Launches the sidecar asynchronously (never blocking main UI startup) and opens `WS /v1/events`.
    public func startInBackground() {
        guard startupTask == nil else { return }
        restartTask?.cancel()
        restartTask = nil
        nextRetryAt = nil
        if state == .stopped {
            updateState(.starting)
        }
        updateConnectionState(configuration.isEnabled ? .starting : .offline)
        startupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.start()
            self.startupTask = nil
        }
    }

    /// Resets any open circuit breaker / failure counter and schedules an immediate background restart (`F4`).
    public func resetCircuitBreakerAndRestart() {
        restartTask?.cancel()
        restartTask = nil
        stabilityResetTask?.cancel()
        stabilityResetTask = nil
        consecutiveRestartFailures = 0
        isCircuitBreakerOpen = false
        nextRetryAt = nil
        lastErrorDescription = nil
        startInBackground()
    }

    /// Computes the capped exponential backoff delay (in seconds) for a 1-indexed failure attempt.
    public func backoffDelay(forFailureAttempt attempt: Int) -> TimeInterval {
        let exponent = Double(max(0, attempt - 1))
        return min(
            configuration.maxRestartDelay,
            configuration.initialRestartDelay * pow(configuration.backoffMultiplier, exponent)
        )
    }

    /// Spawns `echo_core.server` and waits up to `startupTimeout` for `/v1/health` (`200 ok`).
    @discardableResult
    public func start() async -> Bool {
        if state == .running, process?.isRunning == true {
            updateConnectionState(.healthy)
            return true
        }
        restartTask?.cancel()
        restartTask = nil
        nextRetryAt = nil

        guard configuration.isEnabled else {
            lastErrorDescription = "Sidecar disabled or Python 3.12 virtualenv not found."
            updateState(.unavailable)
            updateConnectionState(.offline)
            return false
        }
        guard FileManager.default.isExecutableFile(atPath: configuration.pythonExecutableURL.path) else {
            lastErrorDescription = "Missing executable at \(configuration.pythonExecutableURL.path)"
            updateState(.unavailable)
            updateConnectionState(.degraded)
            return false
        }

        cleanupLaunchedProcessResources()
        lastErrorDescription = nil
        updateState(.starting)
        updateConnectionState(.starting)

        let child = Process()
        child.executableURL = configuration.pythonExecutableURL
        child.currentDirectoryURL = configuration.backendDirectoryURL
        child.arguments = [
            "-m", "echo_core.server",
            "--data-dir", configuration.dataDirectoryURL.path,
            "--uds", configuration.socketPathURL.path,
            "--ppid", "\(configuration.parentPID)",
            "--log-level", configuration.logLevel,
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        child.standardOutput = stdoutPipe
        child.standardError = stderrPipe
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
        outputDrainHandle = stdoutPipe.fileHandleForReading
        errorDrainHandle = stderrPipe.fileHandleForReading

        child.terminationHandler = { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.process === finished else { return }
                let unexpectedExit = self.state != .stopping && self.state != .stopped
                self.cleanupLaunchedProcessResources()
                if unexpectedExit {
                    self.handleUnexpectedFailure(
                        reason: "Sidecar exited unexpectedly (status=\(finished.terminationStatus))"
                    )
                }
            }
        }

        do {
            try child.run()
        } catch {
            cleanupLaunchedProcessResources()
            handleUnexpectedFailure(reason: error.localizedDescription)
            return false
        }

        self.process = child
        self.childPID = child.processIdentifier

        let deadline = Date().addingTimeInterval(configuration.startupTimeout)
        while Date() < deadline {
            if Task.isCancelled || state == .stopping || state == .stopped || self.process !== child {
                return false
            }
            if !child.isRunning {
                cleanupLaunchedProcessResources()
                handleUnexpectedFailure(
                    reason: "Sidecar terminated during startup (status=\(child.terminationStatus))"
                )
                return false
            }
            if let health = try? await udsClient.getHealth(timeout: 0.4), health.status == "ok" {
                guard self.process === child, state != .stopping, state != .stopped, !Task.isCancelled else {
                    return false
                }
                lastHealth = health
                lastErrorDescription = nil
                isCircuitBreakerOpen = false
                nextRetryAt = nil
                connectEventStreamIfNeeded()
                updateState(.running)
                updateConnectionState(.healthy)
                scheduleStabilityFailureReset()
                return true
            }
            try? await Task.sleep(for: .seconds(configuration.healthPollInterval))
        }

        if self.process === child {
            cleanupLaunchedProcessResources()
            handleUnexpectedFailure(reason: "Sidecar failed health check within \(configuration.startupTimeout)s")
        }
        return false
    }

    /// Gracefully stops the sidecar via `/v1/system/shutdown`, falling back to `SIGTERM`/`SIGKILL`.
    public func stop() async {
        updateState(.stopping)
        startupTask?.cancel()
        startupTask = nil
        restartTask?.cancel()
        restartTask = nil
        stabilityResetTask?.cancel()
        stabilityResetTask = nil
        nextRetryAt = nil
        isCircuitBreakerOpen = false
        consecutiveRestartFailures = 0
        eventStream?.cancel()
        eventStream = nil

        guard let child = process else {
            lastHealth = nil
            childPID = nil
            cleanupPipeHandlers()
            updateState(.stopped)
            updateConnectionState(.offline)
            return
        }

        if child.isRunning && FileManager.default.fileExists(atPath: configuration.socketPathURL.path) {
            _ = try? await udsClient.requestShutdown(reason: "sidecar_supervisor_stop", timeout: 0.75)
        }

        let deadline = Date().addingTimeInterval(configuration.gracefulShutdownTimeout)
        while child.isRunning && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }

        if child.isRunning {
            let pid = child.processIdentifier
            child.terminate()
            let termDeadline = Date().addingTimeInterval(0.6)
            while child.isRunning && Date() < termDeadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            if child.isRunning && pid > 0 {
                Darwin.kill(pid, SIGKILL)
            }
        }

        cleanupLaunchedProcessResources()
        lastHealth = nil
        updateState(.stopped)
        updateConnectionState(.offline)
    }

    /// Synchronous shutdown helper safe for `NSApplicationDelegate.applicationWillTerminate` and `deinit`.
    public func stopBlocking() {
        updateState(.stopping)
        startupTask?.cancel()
        startupTask = nil
        restartTask?.cancel()
        restartTask = nil
        stabilityResetTask?.cancel()
        stabilityResetTask = nil
        nextRetryAt = nil
        isCircuitBreakerOpen = false
        consecutiveRestartFailures = 0
        eventStream?.cancel()
        eventStream = nil

        guard let child = process else {
            cleanupPipeHandlers()
            childPID = nil
            lastHealth = nil
            updateState(.stopped)
            updateConnectionState(.offline)
            return
        }

        if child.isRunning {
            let pid = child.processIdentifier
            child.terminate()
            let deadline = Date().addingTimeInterval(min(1.0, configuration.gracefulShutdownTimeout))
            while child.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if child.isRunning && pid > 0 {
                Darwin.kill(pid, SIGKILL)
                usleep(30_000)
            }
        }

        cleanupLaunchedProcessResources()
        lastHealth = nil
        updateState(.stopped)
        updateConnectionState(.offline)
    }

    private func handleUnexpectedFailure(reason: String) {
        stabilityResetTask?.cancel()
        stabilityResetTask = nil
        eventStream?.cancel()
        eventStream = nil
        lastHealth = nil
        lastErrorDescription = reason
        consecutiveRestartFailures += 1

        guard configuration.isEnabled else {
            nextRetryAt = nil
            isCircuitBreakerOpen = false
            updateState(.unavailable)
            updateConnectionState(.offline)
            return
        }

        guard configuration.autoRestartEnabled, configuration.maxRestartAttempts > 0 else {
            nextRetryAt = nil
            isCircuitBreakerOpen = configuration.autoRestartEnabled && configuration.maxRestartAttempts == 0
            updateState(.unavailable)
            updateConnectionState(.degraded)
            return
        }

        guard consecutiveRestartFailures <= configuration.maxRestartAttempts else {
            nextRetryAt = nil
            isCircuitBreakerOpen = true
            updateState(.unavailable)
            updateConnectionState(.degraded)
            return
        }

        let delay = backoffDelay(forFailureAttempt: consecutiveRestartFailures)
        nextRetryAt = Date().addingTimeInterval(delay)
        isCircuitBreakerOpen = false
        updateState(.unavailable)
        updateConnectionState(.degraded)

        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            guard self.state != .stopping && self.state != .stopped else { return }
            self.restartTask = nil
            self.nextRetryAt = nil
            self.totalRestartCount += 1
            _ = await self.start()
        }
    }

    private func scheduleStabilityFailureReset() {
        stabilityResetTask?.cancel()
        let resetWindow = configuration.circuitBreakerResetWindow
        stabilityResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(resetWindow))
            guard !Task.isCancelled, let self else { return }
            if self.state == .running && self.connectionState == .healthy {
                self.consecutiveRestartFailures = 0
            }
            self.stabilityResetTask = nil
        }
    }

    private func connectEventStreamIfNeeded() {
        guard eventStream == nil else { return }
        Task { [weak self] in
            guard let self else { return }
            let stream = try? await self.udsClient.openEventStream(
                onEvent: { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.onEventReceived?(event)
                    }
                },
                onDisconnect: nil
            )
            await MainActor.run {
                if self.state == .running {
                    self.eventStream = stream
                } else {
                    stream?.cancel()
                }
            }
        }
    }

    private func cleanupLaunchedProcessResources() {
        if let existing = process, existing.isRunning {
            let pid = existing.processIdentifier
            existing.terminate()
            if existing.isRunning && pid > 0 {
                Darwin.kill(pid, SIGKILL)
            }
        }
        process = nil
        childPID = nil
        cleanupPipeHandlers()
        if FileManager.default.fileExists(atPath: configuration.socketPathURL.path) {
            try? FileManager.default.removeItem(at: configuration.socketPathURL)
        }
    }

    private func cleanupPipeHandlers() {
        outputDrainHandle?.readabilityHandler = nil
        try? outputDrainHandle?.close()
        outputDrainHandle = nil

        errorDrainHandle?.readabilityHandler = nil
        try? errorDrainHandle?.close()
        errorDrainHandle = nil
    }

    private func updateState(_ newState: SidecarLifecycleState) {
        guard state != newState else { return }
        state = newState
        onStateChanged?(newState)
    }

    private func updateConnectionState(_ newState: BackendConnectionState) {
        let snapshotHealth = lastHealth
        mirrorLock.withLock {
            mirroredConnectionState = newState
            mirroredHealth = snapshotHealth
        }
        guard connectionState != newState else { return }
        connectionState = newState
        onConnectionStateChanged?(newState)
    }

    /// Thread-safe read-only view of sidecar connection state & last health for `RemoteNNScoreProvider`.
    nonisolated public func currentThreadSafeHealthSnapshot() -> (connectionState: BackendConnectionState, health: BridgeHealthResponse?) {
        mirrorLock.withLock {
            (mirroredConnectionState, mirroredHealth)
        }
    }
}
