import AppKit
import CoreGraphics
import EchoBehaviour
import Foundation
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoPresence J2 Rapid Learning Policy Delta Integration")
struct EchoBehaviorJ2Tests {
    private final class MutableClock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_700_050_000)
    }

    private let primaryScreen = ScreenDescriptor(
        id: "primary",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850),
        isPrimary: true
    )

    @Test("EchoBehaviorController applies context-scoped deltas into Stage 3 scoring and cursor gaze immediately")
    func appliesContextScopedDeltasImmediatelyOnNextTick() {
        let clock = MutableClock()
        var wanderAttempted = 0
        let controller = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                wanderProbability: 0.45,
                sitProbability: 0.0,
                greetCooldown: 0.0
            ),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 400) },
            wanderExecutor: { _ in
                wanderAttempted += 1
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.10 }
        )

        controller.start()
        defer { controller.shutdown() }
        controller.handleTypingInactivityUpdated(10.0)
        controller.handleActivityEvent(.stateChanged(from: .unknown, to: .active))
        controller.handleContextEvent(
            .contextUpdated(
                DesktopContext(
                    foregroundApplicationName: "Xcode",
                    foregroundBundleIdentifier: "com.apple.dt.Xcode",
                    contextCategory: .development,
                    isFullscreen: false
                )
            )
        )

        // Disable cursor gaze & suppress wander during development (`coding`) with bounded negative deltas.
        controller.applyPolicyDeltas([
            BehaviourPolicyDelta(id: "d-wander", targetKey: "wander", contextScope: "coding", delta: -0.50),
            BehaviourPolicyDelta(id: "d-gaze", targetKey: "cursor_gaze", contextScope: "development", delta: -0.45),
        ])

        #expect(controller.allowsCursorGaze == false)
        #expect(controller.activeBehaviourDeltas[.wander] == -0.50)

        clock.now = clock.now.addingTimeInterval(2.0)
        controller.evaluateNextBehaviorStep()
        #expect(wanderAttempted == 0)
        #expect(controller.lastUtilityBreakdown?.learningDeltas[.wander] == -0.50)

        // Switching to browser context leaves development-only deltas inactive: cursor gaze & wander re-enable cleanly!
        controller.handleContextEvent(
            .contextUpdated(
                DesktopContext(
                    foregroundApplicationName: "Safari",
                    foregroundBundleIdentifier: "com.apple.Safari",
                    contextCategory: .browser,
                    isFullscreen: false
                )
            )
        )
        #expect(controller.allowsCursorGaze == true)
        #expect(controller.activeBehaviourDeltas[.wander] == nil)

        clock.now = clock.now.addingTimeInterval(2.0)
        controller.evaluateNextBehaviorStep()
        #expect(wanderAttempted >= 1)
    }

    @Test("EchoBehaviorController HardSafetyGate blocks autonomous wander during typing even with +0.5 delta")
    func typingSafetyGateBlocksMaxPositiveDelta() {
        let clock = MutableClock()
        var wanderAttempted = 0
        let controller = EchoBehaviorController(
            configuration: BehaviorConfiguration(wanderProbability: 0.90, sitProbability: 0.0),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 400) },
            wanderExecutor: { _ in
                wanderAttempted += 1
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.05 }
        )
        controller.start()
        defer { controller.shutdown() }
        controller.upsertPolicyDelta(
            BehaviourPolicyDelta(id: "d-max-wander", targetKey: "wander", contextScope: "global", delta: 0.50)
        )

        // Active typing (`0.4s` < 4.0s HardSafetyGate) must block wander unconditionally.
        controller.handleTypingInactivityUpdated(0.4)
        controller.handleActivityEvent(.stateChanged(from: .unknown, to: .active))
        clock.now = clock.now.addingTimeInterval(1.0)
        controller.evaluateNextBehaviorStep()
        #expect(wanderAttempted == 0)
        #expect(!controller.currentSafetyGateDecision.allowsAutonomousBehavior)
    }
}
