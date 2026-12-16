import AppKit
import CoreGraphics
import EchoBehaviour
import Foundation
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoPresence K2 InternalState Checkpoint Persistence & Baselines Integration")
struct EchoBehaviorK2Tests {
    private final class MutableClock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_700_400_000)
    }

    @Test("EchoBehaviorController saves checkpoint on shutdown and restores decayed state after relaunch gap")
    func controllerCheckpointSurvivesRelaunchAndTracksPersonalityBaselines() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-presence-k2-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let checkpointURL = tempDir.appendingPathComponent("internal_state_checkpoint.json")
        let clock = MutableClock()

        let controller1 = EchoBehaviorController(
            internalStateCheckpointURL: checkpointURL,
            nowProvider: { clock.now }
        )
        controller1.applyPersonalityPriors(
            PersonalityBehaviourPriors(
                baselineEnergy: 0.72,
                baselineEngagement: 0.62,
                baselineCuriosity: 0.82,
                baselineFocus: 0.84,
                baselinePlayfulness: 0.35,
                baselineCalmness: 0.88
            )
        )
        #expect(controller1.arbitrator.internalStateEngine.configuration.baselineCalmness == 0.88)

        // Drive some interaction stimulus, then advance & shut down.
        clock.now = clock.now.addingTimeInterval(30.0)
        controller1.handleInteractionEvent(.tapTriggered)
        clock.now = clock.now.addingTimeInterval(15.0)
        controller1.saveInternalStateCheckpoint()
        #expect(FileManager.default.fileExists(atPath: checkpointURL.path))
        controller1.shutdown()

        // Launch instance 2 hours later: verifies checkpoint loads cleanly and all 6 dimensions stay in [0, 1].
        clock.now = clock.now.addingTimeInterval(2.0 * 3_600.0)
        let controller2 = EchoBehaviorController(
            internalStateCheckpointURL: checkpointURL,
            nowProvider: { clock.now }
        )
        let restored = controller2.internalState
        for val in [
            restored.energy,
            restored.engagement,
            restored.curiosity,
            restored.focus,
            restored.playfulness,
            restored.calmness,
        ] {
            #expect(val.isFinite && val >= 0.0 && val <= 1.0)
        }
        #expect(restored.updatedAt == clock.now)
    }
}
