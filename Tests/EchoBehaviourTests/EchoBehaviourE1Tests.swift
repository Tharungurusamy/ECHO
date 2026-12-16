import Foundation
import Testing
@testable import EchoBehaviour

@Suite("Milestone E1 — Canonical Swift Feature Schema Contract Tests")
struct EchoBehaviourE1Tests {
    private static let expectedFrozenHash = "a5e7f0fee17fa787e9e158d08cafe7fd153a39ccc09ae02caa263c1a0ddfeebf"

    @Test("Canonical v1 BehaviourFeatureSchema matches frozen Python contract, 32 dims, 10 classes, and SHA-256")
    func canonicalSchemaMatchesFrozenContract() {
        let canonical = BehaviourFeatureSchema.canonicalV1()
        #expect(canonical.schemaVersion == 1)
        #expect(canonical.behaviourClasses == BehaviourID.allCases.map(\.rawValue))
        #expect(canonical.behaviourClasses.count == 10)
        #expect(canonical.features.count == 32)
        #expect(canonical.verifyIntegrity() == true)
        #expect(canonical.schemaHash == Self.expectedFrozenHash)

        let ctxOneHot = canonical.features.filter { $0.group == "context_onehot" }
        let actOneHot = canonical.features.filter { $0.group == "activity_onehot" }
        #expect(ctxOneHot.count == 8)
        #expect(actOneHot.count == 6)
    }

    @Test("Resources/Config/feature_schema.json loads cleanly, verifies SHA-256, and rejects tampering")
    func jsonFileLoadsVerifiesAndRejectsTamper() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let jsonURL = repoRoot.appendingPathComponent("Resources/Config/feature_schema.json")
        #expect(FileManager.default.fileExists(atPath: jsonURL.path) == true)

        let loaded = try BehaviourFeatureSchema.load(fromFileURL: jsonURL)
        #expect(loaded == BehaviourFeatureSchema.canonicalV1())
        #expect(loaded.verifyIntegrity() == true)
        #expect(loaded.schemaHash == Self.expectedFrozenHash)

        let defaultLoaded = BehaviourFeatureSchema.loadDefault()
        #expect(defaultLoaded.schemaHash == Self.expectedFrozenHash)

        let tampered = BehaviourFeatureSchemaDocument(
            schemaVersion: loaded.schemaVersion,
            schemaHash: String(repeating: "0", count: 64),
            behaviourClasses: loaded.behaviourClasses,
            features: loaded.features
        )
        #expect(tampered.verifyIntegrity() == false)
    }
}
