import AppKit
import CoreGraphics
import QuartzCore

/// Coordinates smooth, screen-aware desktop window movement independently of animation and rendering.
@MainActor
public final class EchoMovementController: NSObject {
    public let configuration: MovementConfiguration
    public private(set) var state: MovementState = .idle
    public private(set) var currentVelocity: CGVector = .zero
    public private(set) var currentDirection: MovementDirection = .neutral
    public private(set) var validatedTarget: CGPoint?
    public private(set) var activeRequestID: UUID?

    public var onMovementEvent: ((MovementEvent) -> Void)?

    private weak var windowController: DesktopWindowController?
    private let screenProvider: () -> [ScreenDescriptor]
    private var activeRequest: MovementRequest?
    private var activeSpeedLimit: CGFloat = 0
    private var activeClampToVisible: Bool = true
    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval?
    private var screenObserver: NSObjectProtocol?

    public init(
        windowController: DesktopWindowController? = nil,
        configuration: MovementConfiguration = MovementConfiguration(),
        screenProvider: @escaping () -> [ScreenDescriptor] = { ScreenDescriptor.currentScreens() }
    ) {
        self.windowController = windowController
        self.configuration = configuration
        self.screenProvider = screenProvider
        super.init()
        observeScreenChanges()
    }

    isolated deinit {
        displayLink?.invalidate()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    /// Attaches the window controller whose desktop panel origin will be driven by movement.
    public func attach(to windowController: DesktopWindowController) {
        self.windowController = windowController
    }

    /// Starts a controlled movement toward the requested desktop coordinates.
    @discardableResult
    public func move(to request: MovementRequest) -> Bool {
        guard request.destination.x.isFinite, request.destination.y.isFinite else {
            finishWithFailure(.invalidDestination, completion: request.completion)
            return false
        }

        guard let windowController, let panel = windowController.panel else {
            finishWithFailure(.windowUnavailable, completion: request.completion)
            return false
        }

        guard windowController.isVisible else {
            finishWithFailure(.windowHidden, completion: request.completion)
            return false
        }

        let screens = screenProvider()
        guard !screens.isEmpty else {
            finishWithFailure(.noAvailableScreens, completion: request.completion)
            return false
        }

        // Interrupt any active movement cleanly before beginning the new request.
        if let previous = activeRequest {
            let currentOrigin = panel.frame.origin
            activeRequest = nil
            validatedTarget = nil
            activeRequestID = nil
            state = .interrupted
            let outcome = MovementOutcome.interrupted(atOrigin: currentOrigin)
            previous.completion?(outcome)
            onMovementEvent?(.ended(outcome: outcome))
        }

        state = .preparing
        let shouldClamp = request.clampToVisibleFrame ?? configuration.clampTargetsToVisibleFrame
        let resolvedTarget = resolveDestination(
            request.destination,
            windowSize: panel.frame.size,
            clampToVisible: shouldClamp,
            screens: screens
        )

        let speedLimit = min(
            max(20.0, request.preferredSpeed ?? configuration.baseSpeed),
            configuration.maxSpeed
        )

        activeRequest = request
        activeRequestID = request.id
        validatedTarget = resolvedTarget
        activeSpeedLimit = speedLimit
        activeClampToVisible = shouldClamp

        let startOrigin = panel.frame.origin
        let initialDistance = hypot(resolvedTarget.x - startOrigin.x, resolvedTarget.y - startOrigin.y)
        if initialDistance <= configuration.arrivalTolerance {
            windowController.setPosition(resolvedTarget, clampToVisibleFrame: shouldClamp)
            completeArrival(at: resolvedTarget)
            return true
        }

        let dx = resolvedTarget.x - startOrigin.x
        let initialDir: MovementDirection = abs(dx) > 1.0 ? (dx < 0 ? .left : .right) : .neutral
        currentDirection = initialDir
        state = .moving
        lastFrameTimestamp = nil

        onMovementEvent?(.started(direction: initialDir, speed: speedLimit))
        startDisplayLinkIfNeeded(for: windowController)
        return true
    }

    /// Convenience helper for requesting movement to a global Cocoa coordinate.
    @discardableResult
    public func move(
        to destination: CGPoint,
        speed: CGFloat? = nil,
        completion: (@MainActor (MovementOutcome) -> Void)? = nil
    ) -> Bool {
        move(to: MovementRequest(destination: destination, preferredSpeed: speed, completion: completion))
    }

    /// Cancels active movement cleanly, halting updates without teleporting.
    public func cancel() {
        stopActiveDisplayLink()
        guard let request = activeRequest else {
            if state == .moving || state == .decelerating || state == .preparing {
                state = .cancelled
            }
            currentVelocity = .zero
            currentDirection = .neutral
            return
        }

        let currentOrigin = windowController?.panel?.frame.origin ?? .zero
        activeRequest = nil
        activeRequestID = nil
        validatedTarget = nil
        currentVelocity = .zero
        currentDirection = .neutral
        state = .cancelled

        let outcome = MovementOutcome.cancelled(atOrigin: currentOrigin)
        request.completion?(outcome)
        onMovementEvent?(.ended(outcome: outcome))
    }

    /// Handles window hide/show transitions so hidden windows never run movement loops or jump on resume.
    public func handleVisibilityChanged(_ isVisible: Bool) {
        if !isVisible, activeRequest != nil {
            interruptForLifecycleChange()
        }
    }

    /// Advances movement deterministically by `dt` seconds (driven by CADisplayLink or unit tests).
    public func step(dt: TimeInterval) {
        guard let target = validatedTarget,
              let windowController,
              let panel = windowController.panel,
              state == .moving || state == .decelerating else {
            return
        }

        let currentOrigin = panel.frame.origin
        let result = MovementKinematics.step(
            currentOrigin: currentOrigin,
            currentVelocity: currentVelocity,
            targetOrigin: target,
            dt: dt,
            speedLimit: activeSpeedLimit,
            configuration: configuration,
            previousDirection: currentDirection
        )

        windowController.setPosition(result.origin, clampToVisibleFrame: activeClampToVisible)
        currentVelocity = result.velocity
        currentDirection = result.direction
        state = result.state

        if result.didArrive {
            let finalOrigin = windowController.panel?.frame.origin ?? result.origin
            completeArrival(at: finalOrigin)
        } else {
            onMovementEvent?(.updated(velocity: result.velocity, direction: result.direction))
        }
    }

    /// Revalidates current position and active target when display geometry changes or disconnects.
    public func handleScreenConfigurationChanged() {
        windowController?.ensureWithinVisibleScreenBounds()

        guard let target = validatedTarget,
              let panel = windowController?.panel else {
            return
        }

        let screens = screenProvider()
        guard !screens.isEmpty else {
            interruptForLifecycleChange()
            state = .failed(.noAvailableScreens)
            return
        }

        let targetFrame = CGRect(origin: target, size: panel.frame.size)
        let targetScreenStillExists = screens.contains { $0.frame.intersects(targetFrame) }

        if !targetScreenStillExists || activeClampToVisible {
            let revalidated = resolveDestination(
                target,
                windowSize: panel.frame.size,
                clampToVisible: true,
                screens: screens
            )
            validatedTarget = revalidated
        }
    }

    /// Releases timers and observers upon application shutdown.
    public func shutdown() {
        if activeRequest != nil {
            cancel()
        } else {
            stopActiveDisplayLink()
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    // MARK: - Private Helpers

    private func resolveDestination(
        _ destination: CGPoint,
        windowSize: CGSize,
        clampToVisible: Bool,
        screens: [ScreenDescriptor]
    ) -> CGPoint {
        guard clampToVisible else {
            return destination
        }
        let candidateFrame = CGRect(origin: destination, size: windowSize)
        guard let targetScreen = ScreenGeometry.targetScreen(for: candidateFrame, from: screens)
            ?? ScreenGeometry.primaryScreen(from: screens) else {
            return destination
        }
        return ScreenGeometry.clampOrigin(destination, windowSize: windowSize, within: targetScreen.visibleFrame)
    }

    private func completeArrival(at origin: CGPoint) {
        stopActiveDisplayLink()
        let finishedRequest = activeRequest
        activeRequest = nil
        activeRequestID = nil
        validatedTarget = nil
        currentVelocity = .zero
        if configuration.orientationResetsToNeutralOnStop {
            currentDirection = .neutral
        }
        state = .arrived

        let outcome = MovementOutcome.arrived(finalOrigin: origin)
        finishedRequest?.completion?(outcome)
        onMovementEvent?(.ended(outcome: outcome))
    }

    private func interruptForLifecycleChange() {
        stopActiveDisplayLink()
        guard let request = activeRequest else {
            return
        }
        let origin = windowController?.panel?.frame.origin ?? .zero
        activeRequest = nil
        activeRequestID = nil
        validatedTarget = nil
        currentVelocity = .zero
        currentDirection = .neutral
        state = .interrupted

        let outcome = MovementOutcome.interrupted(atOrigin: origin)
        request.completion?(outcome)
        onMovementEvent?(.ended(outcome: outcome))
    }

    private func finishWithFailure(
        _ reason: MovementFailureReason,
        completion: (@MainActor (MovementOutcome) -> Void)?
    ) {
        stopActiveDisplayLink()
        activeRequest = nil
        activeRequestID = nil
        validatedTarget = nil
        currentVelocity = .zero
        currentDirection = .neutral
        state = .failed(reason)
        let outcome = MovementOutcome.failed(reason)
        completion?(outcome)
        onMovementEvent?(.ended(outcome: outcome))
    }

    private func startDisplayLinkIfNeeded(for windowController: DesktopWindowController) {
        guard displayLink == nil, let view = windowController.contentView else {
            return
        }
        let link = view.displayLink(target: self, selector: #selector(handleDisplayLinkTick(_:)))
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    private func stopActiveDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameTimestamp = nil
    }

    @objc private func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt: TimeInterval
        if let last = lastFrameTimestamp {
            dt = max(1.0 / 240.0, now - last)
        } else {
            dt = link.targetTimestamp > now ? (link.targetTimestamp - now) : (1.0 / 60.0)
        }
        lastFrameTimestamp = now
        step(dt: dt)
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenConfigurationChanged()
            }
        }
    }
}
