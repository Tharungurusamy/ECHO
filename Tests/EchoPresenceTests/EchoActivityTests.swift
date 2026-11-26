import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoActivityTests — Coarse Activity Monitoring & State Machine")
struct EchoActivityTests {
    @Test("ActivityConfiguration bounds thresholds and enforces awayThreshold > idleThreshold")
    func configurationBoundsAndThresholds() {
        let low = ActivityConfiguration(
            idleThreshold: -10.0,
            awayThreshold: 2.0,
            monitoringInterval: 0.05,
            isActivityMonitoringEnabled: true
        )
        #expect(low.idleThreshold == 5.0)
        #expect(low.awayThreshold > low.idleThreshold)
        #expect(low.awayThreshold == 10.0)
        #expect(low.monitoringInterval == 1.0)

        let high = ActivityConfiguration(
            idleThreshold: 99_999.0,
            awayThreshold: 999_999.0,
            monitoringInterval: 999.0
        )
        #expect(high.idleThreshold == 3_600.0)
        #expect(high.awayThreshold == 86_400.0)
        #expect(high.monitoringInterval == 300.0)
    }

    @Test("ActivityClassifier classifies sleeping, locked, away, idle, active, and unknown deterministically")
    func classifierPriorityAndStates() {
        let config = ActivityConfiguration(idleThreshold: 60.0, awayThreshold: 300.0)

        #expect(ActivityClassifier.classify(inactivityDuration: 5.0, isLocked: false, isSleeping: false, configuration: config) == .active)
        #expect(ActivityClassifier.classify(inactivityDuration: 59.9, isLocked: false, isSleeping: false, configuration: config) == .active)
        #expect(ActivityClassifier.classify(inactivityDuration: 60.0, isLocked: false, isSleeping: false, configuration: config) == .idle)
        #expect(ActivityClassifier.classify(inactivityDuration: 299.9, isLocked: false, isSleeping: false, configuration: config) == .idle)
        #expect(ActivityClassifier.classify(inactivityDuration: 300.0, isLocked: false, isSleeping: false, configuration: config) == .away)

        // Sleeping > Locked > Away/Idle/Active
        #expect(ActivityClassifier.classify(inactivityDuration: 400.0, isLocked: true, isSleeping: false, configuration: config) == .locked)
        #expect(ActivityClassifier.classify(inactivityDuration: 1.0, isLocked: true, isSleeping: true, configuration: config) == .sleeping)
        #expect(ActivityClassifier.classify(inactivityDuration: nil, isLocked: false, isSleeping: true, configuration: config) == .sleeping)
        #expect(ActivityClassifier.classify(inactivityDuration: nil, isLocked: true, isSleeping: false, configuration: config) == .locked)

        // Unavailable inactivity returns .unknown
        #expect(ActivityClassifier.classify(inactivityDuration: nil, isLocked: false, isSleeping: false, configuration: config) == .unknown)
        #expect(ActivityClassifier.classify(inactivityDuration: -1.0, isLocked: false, isSleeping: false, configuration: config) == .unknown)
    }

    @Test("EchoActivityMonitor deduplicates state transitions, handles sleep/wake & lock/unlock, and cleans timers")
    func monitorTransitionsLifecycleAndCleanup() async {
        final class StateBox: @unchecked Sendable {
            var inactivity: TimeInterval? = 3.0
            var now = Date(timeIntervalSince1970: 5_000)
        }

        let box = StateBox()
        let center = NotificationCenter()
        var events: [ActivityEvent] = []

        let monitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 5),
            inactivityProvider: { box.inactivity },
            nowProvider: { box.now },
            workspaceNotificationCenter: center
        )
        monitor.onActivityEvent = { events.append($0) }

        monitor.start()
        #expect(monitor.isMonitoring == true)
        #expect(monitor.hasScheduledTimer == true)
        #expect(monitor.currentState == .active)
        #expect(events == [.activityMonitoringStarted, .stateChanged(from: .unknown, to: .active)])

        // Duplicate refresh at active inactivity emits zero additional events.
        events.removeAll()
        box.inactivity = 15.0
        monitor.refreshActivityState()
        #expect(events.isEmpty)

        // Idle & away transitions
        box.now = box.now.addingTimeInterval(65)
        box.inactivity = 65.0
        monitor.refreshActivityState()
        #expect(monitor.currentState == .idle)
        #expect(events == [.stateChanged(from: .active, to: .idle)])

        events.removeAll()
        box.inactivity = 320.0
        monitor.refreshActivityState()
        #expect(monitor.currentState == .away)
        #expect(events == [.stateChanged(from: .idle, to: .away)])

        // Session lock/unlock via NSWorkspace notifications
        events.removeAll()
        center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        await Task.yield()
        #expect(monitor.currentState == .locked)
        #expect(events == [.stateChanged(from: .away, to: .locked)])

        events.removeAll()
        box.inactivity = 2.0
        center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        await Task.yield()
        #expect(monitor.currentState == .active)
        #expect(events == [.stateChanged(from: .locked, to: .active)])

        // System sleep & wake precedence
        events.removeAll()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        await Task.yield()
        #expect(monitor.currentState == .sleeping)
        #expect(events == [.stateChanged(from: .active, to: .sleeping)])

        events.removeAll()
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        await Task.yield()
        #expect(monitor.currentState == .active)
        #expect(events == [.stateChanged(from: .sleeping, to: .active)])

        // Disabling resets state to .unknown, stops timer, and drops observers cleanly.
        events.removeAll()
        monitor.setMonitoringEnabled(false)
        #expect(monitor.isMonitoring == false)
        #expect(monitor.hasScheduledTimer == false)
        #expect(monitor.currentState == .unknown)
        #expect(events == [.stateChanged(from: .active, to: .unknown), .activityMonitoringStopped])

        events.removeAll()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        await Task.yield()
        #expect(events.isEmpty)

        monitor.shutdown()
        #expect(monitor.hasScheduledTimer == false)
        #expect(monitor.currentState == .unknown)
    }

    @Test("EchoBehaviorController responds to sleep/lock/active/idle/away while preserving cooldown, context, and interactions")
    func behaviorControllerActivityIntegration() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 10_000)
        }
        let clock = Clock()
        let screen = ScreenDescriptor(
            id: "primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        windowController.show()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)

        var wanderTargets: [CGPoint] = []
        var sleepSuspensions: [Bool] = []
        var behaviorEvents: [BehaviorEvent] = []

        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 4.0,
                maxIdleDuration: 8.0,
                settlingDuration: 1.0,
                postInteractionCooldown: 5.0,
                wanderProbability: 0.6
            ),
            personalityCoordinator: PersonalityCoordinator(
                configuration: PersonalityConfiguration(isEnabled: false)
            ),
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [screen] },
            originProvider: { CGPoint(x: 500, y: 350) },
            wanderExecutor: { target in
                wanderTargets.append(target)
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.30 }
        )
        behavior.onSystemSleepSuspensionChanged = { sleepSuspensions.append($0) }
        behavior.onBehaviorEvent = { behaviorEvents.append($0) }
        windowController.onVisibilityChanged = { [weak behavior] visible in
            behavior?.handleVisibilityChanged(visible)
        }
        behavior.start()

        // Active suppresses roll 0.30 (0.6 * 0.25 = 0.15 < 0.30) and suppresses ambient cues
        behavior.handleActivityEvent(.stateChanged(from: .unknown, to: .active))
        #expect(behavior.currentActivityState == .active)
        behaviorEvents.removeAll()
        behavior.evaluateNextBehaviorStep()
        #expect(wanderTargets.isEmpty)
        #expect(!behaviorEvents.contains(where: { if case .ambientCueTriggered = $0 { return true }; return false }))

        // Idle permits gentle wandering (0.6 * 0.85 = 0.51 > 0.30)
        behavior.handleActivityEvent(.stateChanged(from: .active, to: .idle))
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)
        #expect(wanderTargets.count == 1)

        // Lock stops active wandering immediately & clears decision timer
        behavior.handleActivityEvent(.stateChanged(from: .idle, to: .locked))
        #expect(behavior.mode == .paused)
        #expect(behavior.hasScheduledDecisionTimer == false)

        // Unlock restores resting safely
        behavior.handleActivityEvent(.stateChanged(from: .locked, to: .idle))
        #expect(behavior.mode == .resting)
        #expect(behavior.hasScheduledDecisionTimer == true)

        // Sleep pauses behavior & emits animation suspension; wake restores
        behavior.handleActivityEvent(.stateChanged(from: .idle, to: .sleeping))
        #expect(behavior.mode == .paused)
        #expect(sleepSuspensions == [true])

        behavior.handleActivityEvent(.stateChanged(from: .sleeping, to: .idle))
        #expect(behavior.mode == .resting)
        #expect(sleepSuspensions == [true, false])

        // Post-interaction cooldown preserved across activity transitions
        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 520, y: 370)))
        interactionController.handle(.dragMoved(globalPoint: CGPoint(x: 540, y: 390), delta: CGSize(width: 20, height: 20)))
        behavior.handleInteractionEvent(.dragStarted)
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 540, y: 390), wasDragged: true))
        behavior.handleInteractionEvent(.dragEnded)
        #expect(behavior.mode == .settling)
        behavior.handleActivityEvent(.stateChanged(from: .idle, to: .away))
        behavior.handleActivityEvent(.stateChanged(from: .away, to: .idle))
        clock.now = clock.now.addingTimeInterval(2.0)
        behavior.evaluateNextBehaviorStep() // settles into resting, inside 5s cooldown
        #expect(behavior.mode == .resting)
        behavior.evaluateNextBehaviorStep() // still inside cooldown -> no new wander!
        #expect(wanderTargets.count == 1)

        // Disabling activity monitoring preserves context and cooldown cleanly
        let devContext = DesktopContext(
            foregroundApplicationName: "Xcode",
            foregroundBundleIdentifier: "com.apple.dt.Xcode",
            contextCategory: .development
        )
        behavior.handleContextEvent(.contextUpdated(devContext))
        behavior.handleActivityEvent(.stateChanged(from: .idle, to: .unknown))
        behavior.handleActivityEvent(.activityMonitoringStopped)
        #expect(behavior.currentActivityState == .unknown)
        #expect(behavior.currentContext == devContext)

        // Activity changes while window hidden keep .paused
        windowController.hide()
        #expect(behavior.mode == .paused)
        behavior.handleActivityEvent(.stateChanged(from: .unknown, to: .idle))
        #expect(behavior.mode == .paused)

        // Show resumes resting; changes during active user interaction never override .observing
        windowController.show()
        #expect(behavior.mode == .resting)
        interactionController.handle(.hoverEntered)
        behavior.handleInteractionEvent(.hoverChanged(isHovering: true))
        #expect(behavior.mode == .observing)
        behavior.handleActivityEvent(.stateChanged(from: .idle, to: .away))
        #expect(behavior.mode == .observing)
        behavior.handleContextEvent(.contextUpdated(DesktopContext(
            foregroundApplicationName: "Slack",
            foregroundBundleIdentifier: "com.tinyspeck.slackmacgap",
            contextCategory: .communication
        )))
        #expect(behavior.mode == .observing)
        interactionController.handle(.hoverExited)
        behavior.handleInteractionEvent(.hoverChanged(isHovering: false))
        #expect(behavior.mode == .settling)

        // Custom policy override & reset + explicit presence policy update
        let customPolicy = ActivityBehaviorPolicy(rulesByState: [
            .away: ActivityBehaviorRule(
                wanderProbabilityMultiplier: 0.0,
                idleDurationMultiplier: 2.5,
                allowsWandering: false,
                allowsAmbientCues: false
            )
        ])
        behavior.handleContextEvent(.contextUpdated(.unavailable))
        behavior.updateActivityPolicy(customPolicy)
        #expect(behavior.activePresencePolicy.allowsWandering == false)
        #expect(behavior.activePresencePolicy.idleDurationMultiplier == 2.5)
        behavior.resetActivityPolicy()
        #expect(behavior.activePresencePolicy.allowsWandering == true)

        behavior.updatePresencePolicy(ResolvedPresencePolicy(
            allowsAutonomousBehavior: false,
            allowsWandering: false,
            allowsAmbientCues: false,
            wanderProbabilityMultiplier: 0.0,
            idleDurationMultiplier: 2.0,
            behaviorModeOverride: .paused,
            suspendsAnimationLoops: false
        ))
        #expect(behavior.mode == .paused)

        behavior.shutdown()
        movementController.shutdown()
        windowController.close()
    }
}
