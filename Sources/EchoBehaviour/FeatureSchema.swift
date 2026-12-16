import Foundation

/// Feature encoding kind declared in `feature_schema.json` (`PHASE-E Milestone E1`).
public enum BehaviourFeatureKind: String, Codable, Equatable, Sendable {
    case continuous
    case binary
    case onehot
}

/// Single deterministic feature specification in the frozen Swift <-> Python contract (`E1`).
public struct BehaviourFeatureSpec: Codable, Equatable, Sendable {
    public let index: Int
    public let name: String
    public let group: String
    public let kind: BehaviourFeatureKind
    public let minValue: Double
    public let maxValue: Double

    public enum CodingKeys: String, CodingKey {
        case index
        case name
        case group
        case kind
        case minValue = "min_value"
        case maxValue = "max_value"
    }

    public init(
        index: Int,
        name: String,
        group: String,
        kind: BehaviourFeatureKind,
        minValue: Double = 0.0,
        maxValue: Double = 1.0
    ) {
        self.index = index
        self.name = name
        self.group = group
        self.kind = kind
        self.minValue = minValue
        self.maxValue = maxValue
    }
}

/// Versioned Swift <-> Python feature contract (`Resources/Config/feature_schema.json`).
public struct BehaviourFeatureSchemaDocument: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let schemaHash: String
    public let behaviourClasses: [String]
    public let features: [BehaviourFeatureSpec]

    public enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case schemaHash = "schema_hash"
        case behaviourClasses = "behaviour_classes"
        case features
    }

    public init(
        schemaVersion: Int,
        schemaHash: String,
        behaviourClasses: [String],
        features: [BehaviourFeatureSpec]
    ) {
        self.schemaVersion = schemaVersion
        self.schemaHash = schemaHash
        self.behaviourClasses = behaviourClasses
        self.features = features
    }

    /// Canonical cross-language digest string identical across Swift (`EchoBehaviour`) and Python (`echo_core`).
    public func canonicalRepresentation() -> String {
        var lines: [String] = []
        lines.append("schema_version=\(schemaVersion)")
        lines.append("classes=\(behaviourClasses.joined(separator: ","))")
        for spec in features.sorted(by: { $0.index < $1.index }) {
            let formattedMin = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), spec.minValue)
            let formattedMax = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), spec.maxValue)
            lines.append("feature=\(spec.index):\(spec.name):\(spec.group):\(spec.kind.rawValue):\(formattedMin):\(formattedMax)")
        }
        return lines.joined(separator: "\n")
    }

    public func computeCanonicalHash() -> String {
        PureSHA256.hexDigest(of: Data(canonicalRepresentation().utf8))
    }

    public func verifyIntegrity() -> Bool {
        guard schemaVersion >= 1 else { return false }
        let expectedClasses = BehaviourID.allCases.map(\.rawValue)
        guard behaviourClasses == expectedClasses else { return false }
        guard features.count == 32 else { return false }

        var seenNames = Set<String>()
        for (expectedIndex, spec) in features.sorted(by: { $0.index < $1.index }).enumerated() {
            guard spec.index == expectedIndex else { return false }
            guard !spec.name.isEmpty, seenNames.insert(spec.name).inserted else { return false }
            guard spec.minValue.isFinite, spec.maxValue.isFinite, spec.minValue <= spec.maxValue else { return false }
        }
        return computeCanonicalHash() == schemaHash
    }
}

/// Pure-Swift FIPS 180-4 SHA-256 helper keeping `EchoBehaviour` free of platform crypto imports.
enum PureSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func hexDigest(of data: Data) -> String {
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        var bytes = [UInt8](data)
        let bitLength = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 {
            bytes.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLength >> shift) & 0xff))
        }

        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            for i in 0..<16 {
                let offset = chunkStart + i * 4
                w[i] = (UInt32(bytes[offset]) << 24)
                    | (UInt32(bytes[offset + 1]) << 16)
                    | (UInt32(bytes[offset + 2]) << 8)
                    | UInt32(bytes[offset + 3])
            }
            for i in 16..<64 {
                let s0 = rotateRight(w[i - 15], by: 7) ^ rotateRight(w[i - 15], by: 18) ^ (w[i - 15] >> 3)
                let s1 = rotateRight(w[i - 2], by: 17) ^ rotateRight(w[i - 2], by: 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]

            for i in 0..<64 {
                let S1 = rotateRight(e, by: 6) ^ rotateRight(e, by: 11) ^ rotateRight(e, by: 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ S1 &+ ch &+ k[i] &+ w[i]
                let S0 = rotateRight(a, by: 2) ^ rotateRight(a, by: 13) ^ rotateRight(a, by: 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = S0 &+ maj

                hh = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }

        return h.map { String(format: "%08x", $0) }.joined()
    }

    private static func rotateRight(_ value: UInt32, by bits: UInt32) -> UInt32 {
        (value >> bits) | (value << (32 - bits))
    }
}

/// Frozen `v1` 32-feature schema definition shared with `Resources/Config/feature_schema.json` and Python `echo_core`.
public enum BehaviourFeatureSchema {
    public static let v1Features: [BehaviourFeatureSpec] = [
        // Continuous & boolean control signals (0..14)
        BehaviourFeatureSpec(index: 0, name: "internal_energy", group: "internal_state", kind: .continuous),
        BehaviourFeatureSpec(index: 1, name: "internal_engagement", group: "internal_state", kind: .continuous),
        BehaviourFeatureSpec(index: 2, name: "internal_curiosity", group: "internal_state", kind: .continuous),
        BehaviourFeatureSpec(index: 3, name: "typing_recency_norm", group: "activity", kind: .continuous),
        BehaviourFeatureSpec(index: 4, name: "away_duration_norm", group: "activity", kind: .continuous),
        BehaviourFeatureSpec(index: 5, name: "wander_multiplier_norm", group: "policy", kind: .continuous),
        BehaviourFeatureSpec(index: 6, name: "idle_multiplier_norm", group: "policy", kind: .continuous),
        BehaviourFeatureSpec(index: 7, name: "ambient_multiplier_norm", group: "policy", kind: .continuous),
        BehaviourFeatureSpec(index: 8, name: "hour_sin", group: "time", kind: .continuous),
        BehaviourFeatureSpec(index: 9, name: "hour_cos", group: "time", kind: .continuous),
        BehaviourFeatureSpec(index: 10, name: "is_fullscreen", group: "context", kind: .binary),
        BehaviourFeatureSpec(index: 11, name: "is_quiet_mode", group: "policy", kind: .binary),
        BehaviourFeatureSpec(index: 12, name: "is_autonomous_movement_enabled", group: "policy", kind: .binary),
        BehaviourFeatureSpec(index: 13, name: "allows_wandering_by_policy", group: "policy", kind: .binary),
        BehaviourFeatureSpec(index: 14, name: "allows_ambient_cues_by_policy", group: "policy", kind: .binary),

        // Desktop context category one-hot (15..22, matches DesktopContextCategory)
        BehaviourFeatureSpec(index: 15, name: "ctx_unknown", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 16, name: "ctx_development", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 17, name: "ctx_communication", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 18, name: "ctx_browser", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 19, name: "ctx_creative", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 20, name: "ctx_productivity", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 21, name: "ctx_media", group: "context_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 22, name: "ctx_other", group: "context_onehot", kind: .onehot),

        // Activity state one-hot (23..28, matches ActivityState)
        BehaviourFeatureSpec(index: 23, name: "act_active", group: "activity_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 24, name: "act_idle", group: "activity_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 25, name: "act_away", group: "activity_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 26, name: "act_locked", group: "activity_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 27, name: "act_sleeping", group: "activity_onehot", kind: .onehot),
        BehaviourFeatureSpec(index: 28, name: "act_unknown", group: "activity_onehot", kind: .onehot),

        // Guardrail & interaction context flags (29..31)
        BehaviourFeatureSpec(index: 29, name: "is_typing_suppressed", group: "safety", kind: .binary),
        BehaviourFeatureSpec(index: 30, name: "is_late_night", group: "time", kind: .binary),
        BehaviourFeatureSpec(index: 31, name: "interaction_recency_norm", group: "interaction", kind: .continuous),
    ]

    public static func canonicalV1() -> BehaviourFeatureSchemaDocument {
        let draft = BehaviourFeatureSchemaDocument(
            schemaVersion: 1,
            schemaHash: "",
            behaviourClasses: BehaviourID.allCases.map(\.rawValue),
            features: v1Features
        )
        return BehaviourFeatureSchemaDocument(
            schemaVersion: draft.schemaVersion,
            schemaHash: draft.computeCanonicalHash(),
            behaviourClasses: draft.behaviourClasses,
            features: draft.features
        )
    }

    /// Loads `Resources/Config/feature_schema.json` from bundle/workspace paths or falls back to `canonicalV1()`.
    public static func load(fromFileURL fileURL: URL) throws -> BehaviourFeatureSchemaDocument {
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(BehaviourFeatureSchemaDocument.self, from: data)
    }

    public static func loadDefault(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        sourceFilePath: String = #filePath
    ) -> BehaviourFeatureSchemaDocument {
        var candidates: [URL] = []
        if let bundleURL = bundle.url(forResource: "feature_schema", withExtension: "json", subdirectory: "Config") {
            candidates.append(bundleURL)
        }
        if let resourceURL = bundle.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("Config/feature_schema.json"))
        }
        let repoRoot = URL(fileURLWithPath: sourceFilePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(repoRoot.appendingPathComponent("Resources/Config/feature_schema.json"))

        for url in candidates where fileManager.isReadableFile(atPath: url.path) {
            if let doc = try? load(fromFileURL: url), doc.verifyIntegrity() {
                return doc
            }
        }
        return canonicalV1()
    }
}
