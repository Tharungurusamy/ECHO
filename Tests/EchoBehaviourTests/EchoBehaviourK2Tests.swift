import Foundation
import Testing
@testable import EchoBehaviour

@Suite("EchoBehaviour K2 Full 6-Variable Homeostatic InternalState & Checkpoint Tests")
struct EchoBehaviourK2Tests {
    @Test("InternalState clamps all 6 variables to [0, 1] and decodes legacy 3-field JSON safely")
    func sixVariableClampingAndLegacyDecode() throws {
        let clamped = InternalState(
            energy: 2.5,
            engagement: -0.4,
            curiosity: .nan,
            focus: .infinity,
            playfulness: -1.0,
            calmness: 1.8
        )
        #expect(clamped.energy == 1.0)
        #expect(clamped.engagement == 0.0)
        #expect(clamped.curiosity == 0.55)
        #expect(clamped.focus == 1.0)
        #expect(clamped.playfulness == 0.0)
        #expect(clamped.calmness == 1.0)

        let legacyJSON = Data("""
        {"energy": 0.42, "engagement": 0.77, "curiosity": 0.61, "updatedAt": 0}
        """.utf8)
        let decoded = try JSONDecoder().decode(InternalState.self, from: legacyJSON)
        #expect(decoded.energy == 0.42)
        #expect(decoded.engagement == 0.77)
        #expect(decoded.curiosity == 0.61)
        #expect(decoded.focus == 0.60)
        #expect(decoded.playfulness == 0.50)
        #expect(decoded.calmness == 0.55)
    }

    @Test("Homeostatic drift converges monotonically toward PersonalityBehaviourPriors baselines and respects [0, 1] invariants")
    func homeostaticDriftAndActivityDynamics() {
        let start = Date(timeIntervalSince1970: 1_700_200_000)
        let calmPriors = PersonalityBehaviourPriors(
            baselineEnergy: 0.65,
            baselineEngagement: 0.45,
            baselineCuriosity: 0.40,
            baselineFocus: 0.85,
            baselinePlayfulness: 0.20,
            baselineCalmness: 0.90
        )
        let config = InternalStateConfiguration(halfLifeSeconds: 120.0).updatingBaselines(from: calmPriors)
        var engine = InternalStateEngine(
            configuration: config,
            initialState: InternalState(
                energy: 0.95,
                engagement: 0.90,
                curiosity: 0.85,
                focus: 0.25,
                playfulness: 0.90,
                calmness: 0.20,
                updatedAt: start
            ),
            initialTime: start
        )

        // 1. Sleep restores energy & calmness while calming engagement.
        var clock = start.addingTimeInterval(180.0)
        let slept = engine.advance(to: clock, activeBehaviour: .sleep)
        #expect(slept.calmness > 0.20)
        #expect(slept.playfulness < 0.90)
        #expect(slept.focus > 0.25)

        // 2. Repeated interaction consumes slight energy while raising engagement & playfulness.
        let beforeInteraction = engine.state
        clock = clock.addingTimeInterval(10.0)
        let interacted = engine.applyStimulus(.userInteraction, at: clock, activeBehaviour: .idle)
        #expect(interacted.engagement > beforeInteraction.engagement)
        #expect(interacted.energy <= beforeInteraction.energy)

        // 3. Long idle nudges curiosity gently without leaving [0, 1].
        let beforeIdle = engine.state
        clock = clock.addingTimeInterval(300.0)
        let idled = engine.advance(to: clock, activeBehaviour: .idle)
        #expect(idled.curiosity <= 0.88)
        #expect(abs(idled.playfulness - calmPriors.baselinePlayfulness) < abs(beforeIdle.playfulness - calmPriors.baselinePlayfulness))

        // 4. 500-tick interleaved stress simulation keeps all 6 dimensions in [0, 1] and finite.
        let behaviours: [BehaviourID] = [.idle, .wander, .sit, .sleep, .workFocus, .listen, .talk]
        let stimuli: [InternalStateStimulus] = [
            .userInteraction,
            .wanderCompleted,
            .ambientCueTriggered,
            .contextChanged(isFocusedContext: true),
            .contextChanged(isFocusedContext: false),
        ]
        for tick in 0..<500 {
            clock = clock.addingTimeInterval(30.0)
            let b = behaviours[tick % behaviours.count]
            let s = if tick % 3 == 0 {
                engine.applyStimulus(stimuli[tick % stimuli.count], at: clock, activeBehaviour: b)
            } else {
                engine.advance(to: clock, activeBehaviour: b)
            }
            for value in [s.energy, s.engagement, s.curiosity, s.focus, s.playfulness, s.calmness] {
                #expect(value.isFinite && value >= 0.0 && value <= 1.0)
            }
        }
    }

    @Test("InternalStateCheckpointStore persists cleanly and applies 8-hour offline catch-up decay on relaunch")
    func checkpointSaveAndEightHourCatchUpDecay() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-k2-chk-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("state/internal_state_checkpoint.json")
        let store = InternalStateCheckpointStore(fileURL: fileURL)

        let savedAt = Date(timeIntervalSince1970: 1_700_300_000)
        let tiredOverexcited = InternalState(
            energy: 0.25,
            engagement: 0.95,
            curiosity: 0.90,
            focus: 0.20,
            playfulness: 0.92,
            calmness: 0.15,
            updatedAt: savedAt
        )
        try store.save(state: tiredOverexcited, lastBehaviourID: .wander, at: savedAt)

        // Enforce 0600 file permissions.
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = attrs[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)

        // Relaunch 8 hours (28,800s) later under calm baseline config -> catches up cleanly to baseline.
        let config = InternalStateConfiguration(
            baselineEnergy: 0.70,
            baselineEngagement: 0.50,
            baselineCuriosity: 0.55,
            baselineFocus: 0.75,
            baselinePlayfulness: 0.40,
            baselineCalmness: 0.80,
            halfLifeSeconds: 180.0
        )
        let relaunchAt = savedAt.addingTimeInterval(8.0 * 3_600.0)
        let restored = try #require(store.loadRestoredState(configuration: config, now: relaunchAt))

        #expect(restored.energy >= 0.65 && restored.energy <= 1.0)
        #expect(abs(restored.engagement - 0.50) < 0.001)
        #expect(abs(restored.curiosity - 0.55) < 0.001)
        #expect(abs(restored.focus - 0.75) < 0.001)
        #expect(abs(restored.playfulness - 0.40) < 0.001)
        #expect(abs(restored.calmness - 0.80) < 0.001)
        #expect(restored.updatedAt == relaunchAt)
    }
}
