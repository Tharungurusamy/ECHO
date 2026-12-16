import CoreGraphics
import Foundation
import Testing
@testable import EchoBehaviour

@Suite("Milestone D2 — FeasibilityMask, Hysteresis & Interruption Stack Tests")
struct EchoBehaviourD2Tests {
    @Test("FeasibilityMask enforces min-dwell, per-behaviour cooldowns, settings toggles, and non-bypassable Stage 1 overrides")
    func feasibilityMaskDwellCooldownSettingsAndSafetyGates() {
        let t0 = Date(timeIntervalSince1970: 5_000)
        let config = FeasibilityMaskConfiguration(
            minDwellDurations: [.sit: 18.0, .idle: 1.5],
            cooldownDurations: [.wander: 6.0, .greet: 240.0]
        )

        // 1. Inside `.sit` min-dwell (5s < 18s), transitions to other autonomous states are masked with `.minDwellActive`.
        let insideDwellContext = FeasibilityContext(
            now: t0.addingTimeInterval(5.0),
            currentBehaviour: .sit,
            currentBehaviourEnteredAt: t0,
            cooldownUntilByBehaviour: [:],
            isAutonomousMovementEnabled: true,
            isAutonomousSleepingEnabled: true,
            hasValidWanderTarget: true,
            allowsAutonomousCues: true,
            safetyDecision: .unrestricted
        )
        let dwellResult = FeasibilityMask.evaluate(context: insideDwellContext, configuration: config)
        #expect(dwellResult.isAllowed(.sit))
        #expect(!dwellResult.isAllowed(.wander))
        #expect(dwellResult.maskedReasons[.wander]?.contains(.minDwellActive) == true)
        #expect(dwellResult.dwellRemainingForCurrent == 13.0)

        // 2. Past dwell (20s >= 18s), active `.wander` cooldown & disabled sleep mask only those candidates.
        let cooldownContext = FeasibilityContext(
            now: t0.addingTimeInterval(20.0),
            currentBehaviour: .sit,
            currentBehaviourEnteredAt: t0,
            cooldownUntilByBehaviour: [.wander: t0.addingTimeInterval(25.0)],
            isAutonomousMovementEnabled: true,
            isAutonomousSleepingEnabled: false,
            hasValidWanderTarget: true,
            allowsAutonomousCues: true,
            safetyDecision: .unrestricted
        )
        let cooldownResult = FeasibilityMask.evaluate(context: cooldownContext, configuration: config)
        #expect(!cooldownResult.isAllowed(.wander))
        #expect(cooldownResult.maskedReasons[.wander]?.contains(.cooldownActive) == true)
        #expect(!cooldownResult.isAllowed(.sleep))
        #expect(cooldownResult.maskedReasons[.sleep] == [.sleepingDisabled])
        #expect(cooldownResult.isAllowed(.idle))
        #expect(cooldownResult.isAllowed(.lookAround))

        // 3. Stage 1 typing/Quiet Mode hard safety override cannot be bypassed by FeasibilityMask.
        let blockedSafety = HardSafetyGate.evaluate(
            input: SafetyGateInput(typingInactivitySeconds: 0.4),
            configuration: SafetyGateConfiguration(typingSuppressionWindow: 3.0)
        )
        let safetyContext = FeasibilityContext(
            now: t0.addingTimeInterval(30.0),
            currentBehaviour: .idle,
            currentBehaviourEnteredAt: t0,
            safetyDecision: blockedSafety
        )
        let safetyResult = FeasibilityMask.evaluate(context: safetyContext, configuration: config)
        #expect(safetyResult.allowedBehaviours == [.workFocus])
        #expect(safetyResult.maskedReasons[.wander] == [.safetyGateBlocked])
        #expect(safetyResult.maskedReasons[.sit] == [.safetyGateBlocked])
    }

    @Test("Hysteresis and 2.5 Hz simulated multi-minute timeline produce zero rapid state ping-pong under noisy scores")
    func hysteresisPreventsOscillationAcrossSimulatedTimeline() {
        var now = Date(timeIntervalSince1970: 10_000)
        let config = BehaviourArbitratorConfiguration(
            decisionCadenceHz: 2.5,
            feasibility: FeasibilityMaskConfiguration(
                minDwellDurations: [.idle: 0.0, .lookAround: 0.0, .sit: 0.0, .wander: 0.0],
                cooldownDurations: [:]
            ),
            hysteresis: HysteresisConfiguration(switchThreshold: 0.20)
        )
        #expect(config.tickInterval == 0.4)

        var arbitrator = BehaviourArbitrator(configuration: config, initialTime: now)
        var switchCount = 0

        // Simulate 250 noisy ticks (100 seconds at 2.5 Hz) oscillating within +/-0.14 (< 0.20 threshold).
        for stepIndex in 0..<250 {
            now = now.addingTimeInterval(config.tickInterval)
            let idleScore = 0.50
            let lookScore = (stepIndex % 2 == 0) ? 0.64 : 0.36
            let step = arbitrator.evaluateTick(
                safetyInput: SafetyGateInput(),
                utilityScores: [.idle: idleScore, .lookAround: lookScore, .sit: 0.45, .wander: 0.40],
                now: now
            )
            if step.didSwitch {
                switchCount += 1
            }
            #expect(step.directive.behaviourID == .idle)
        }
        #expect(switchCount == 0)
        #expect(arbitrator.lastHysteresisResult?.reason == .heldCurrentDueToHysteresis || arbitrator.lastHysteresisResult?.reason == .heldCurrentAsTopCandidate)

        // When `.lookAround` exceeds `switchThreshold` (0.78 - 0.50 = 0.28 > 0.20), switch occurs cleanly once.
        now = now.addingTimeInterval(config.tickInterval)
        let switchStep = arbitrator.evaluateTick(
            safetyInput: SafetyGateInput(),
            utilityScores: [.idle: 0.50, .lookAround: 0.78],
            now: now
        )
        #expect(switchStep.didSwitch)
        #expect(switchStep.directive.behaviourID == .lookAround)
        #expect(switchStep.hysteresisResult.reason == .switchedByScoreAdvantage)
    }

    @Test("InterruptionResumeStack pushes sit/sleep/wander cleanly, bounds depth, resumes valid frames, and expires stale frames")
    func interruptionStackPushPopResumeReevaluateAndExpiry() {
        var now = Date(timeIntervalSince1970: 20_000)
        let config = BehaviourArbitratorConfiguration(
            decisionCadenceHz: 4.0,
            feasibility: FeasibilityMaskConfiguration(
                minDwellDurations: [.idle: 0.0, .sit: 18.0, .sleep: 10.0, .wander: 2.0],
                cooldownDurations: [.greet: 240.0, .wander: 4.0]
            ),
            hysteresis: HysteresisConfiguration(
                switchThreshold: 0.15,
                interruptionResumeMaxAge: 45.0,
                maxStackDepth: 2
            )
        )
        var arbitrator = BehaviourArbitrator(configuration: config, initialTime: now)

        // 1. Enter `.sit`, spend 6s dwelling, then interrupt with `.listen` -> saves 12s remaining dwell.
        arbitrator.transition(to: BehaviourDirective(behaviourID: .sit, priority: .autonomousIdle, issuedAt: now), at: now)
        now = now.addingTimeInterval(6.0)
        let sitFrame = arbitrator.beginInterruption(
            with: BehaviourDirective(behaviourID: .listen, priority: .voiceOrChat, issuedAt: now),
            at: now
        )
        #expect(sitFrame?.resumeEligibility == .resumable)
        #expect(abs((sitFrame?.remainingMinDwell ?? 0.0) - 12.0) < 0.001)
        #expect(arbitrator.interruptionStack.count == 1)

        // Finish `.listen` within maxAge (10s <= 45s) -> restores `.sit` with remaining dwell intact.
        now = now.addingTimeInterval(10.0)
        let resumeOutcome = arbitrator.endInterruption(at: now)
        if case .resume(let restored) = resumeOutcome {
            #expect(restored.directive.behaviourID == .sit)
        } else {
            Issue.record("Expected `.resume` outcome for timely sit interruption")
        }
        #expect(arbitrator.currentDirective.behaviourID == .sit)
        #expect(abs(arbitrator.remainingDwell(at: now) - 12.0) < 0.001)

        // 2. Interrupt `.wander` with `.greet` -> classified `.reevaluate` and enforces greet cooldown.
        now = now.addingTimeInterval(20.0)
        arbitrator.transition(
            to: BehaviourDirective(behaviourID: .wander, priority: .autonomousIdle, targetPoint: CGPoint(x: 300, y: 200), issuedAt: now),
            at: now
        )
        let wanderFrame = arbitrator.beginInterruption(
            with: BehaviourDirective(behaviourID: .greet, priority: .expressiveReaction, issuedAt: now),
            at: now
        )
        #expect(wanderFrame?.resumeEligibility == .reevaluate)
        #expect(arbitrator.isCooldownActive(for: .greet, at: now.addingTimeInterval(5.0)))

        now = now.addingTimeInterval(3.0)
        let reevalOutcome = arbitrator.endInterruption(at: now)
        if case .reevaluate(let frame) = reevalOutcome {
            #expect(frame.directive.behaviourID == .wander)
        } else {
            Issue.record("Expected `.reevaluate` outcome when wander is interrupted")
        }
        #expect(arbitrator.currentDirective.behaviourID == .idle)

        // 3. Prolonged interruption beyond `interruptionResumeMaxAge` (60s > 45s) decays stale `.sleep` to `.idle`.
        now = now.addingTimeInterval(5.0)
        arbitrator.transition(to: BehaviourDirective(behaviourID: .sleep, priority: .autonomousIdle, issuedAt: now), at: now)
        _ = arbitrator.beginInterruption(
            with: BehaviourDirective(behaviourID: .talk, priority: .voiceOrChat, issuedAt: now),
            at: now
        )
        now = now.addingTimeInterval(60.0)
        let expiredOutcome = arbitrator.endInterruption(at: now)
        if case .expired(let expiredFrame) = expiredOutcome {
            #expect(expiredFrame.directive.behaviourID == .sleep)
        } else {
            Issue.record("Expected `.expired` outcome when interruption exceeds maxAge")
        }
        #expect(arbitrator.currentDirective.behaviourID == .idle)

        // 4. Stack depth is strictly bounded to `maxStackDepth` (2).
        var stack = InterruptionResumeStack()
        stack.push(InterruptionFrame(directive: BehaviourDirective(behaviourID: .sit, priority: .autonomousIdle, issuedAt: now), interruptedAt: now, resumeEligibility: .resumable), maxDepth: 2)
        stack.push(InterruptionFrame(directive: BehaviourDirective(behaviourID: .sleep, priority: .autonomousIdle, issuedAt: now), interruptedAt: now, resumeEligibility: .resumable), maxDepth: 2)
        stack.push(InterruptionFrame(directive: BehaviourDirective(behaviourID: .wander, priority: .autonomousIdle, issuedAt: now), interruptedAt: now, resumeEligibility: .reevaluate), maxDepth: 2)
        #expect(stack.count == 2)
        #expect(stack.topFrame?.directive.behaviourID == .wander)
    }
}
