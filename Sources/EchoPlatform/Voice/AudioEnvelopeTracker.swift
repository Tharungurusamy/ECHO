import Foundation
import Synchronization

/// Lock-free EMA audio RMS envelope smoother safe for real-time audio callbacks (`PHASE-L L4`).
public final class AtomicAudioEnvelopeSmoother: @unchecked Sendable {
    public let attackCoefficient: Float
    public let releaseCoefficient: Float
    public let noiseFloorRMS: Float
    public let peakReferenceRMS: Float

    // Single-word lock-free atomic bit pattern storage for current [0.0, 1.0] Float envelope.
    private let atomicLevelBits = Atomic<UInt32>(Float(0.0).bitPattern)

    public init(
        attackCoefficient: Float = 0.55,
        releaseCoefficient: Float = 0.18,
        noiseFloorRMS: Float = 0.005,
        peakReferenceRMS: Float = 0.25
    ) {
        self.attackCoefficient = attackCoefficient.isFinite ? min(max(attackCoefficient, 0.05), 1.0) : 0.55
        self.releaseCoefficient = releaseCoefficient.isFinite ? min(max(releaseCoefficient, 0.05), 1.0) : 0.18
        self.noiseFloorRMS = noiseFloorRMS.isFinite ? max(0.0001, noiseFloorRMS) : 0.005
        self.peakReferenceRMS = peakReferenceRMS.isFinite ? max(self.noiseFloorRMS + 0.01, peakReferenceRMS) : 0.25
    }

    public var currentLevel: Float {
        Float(bitPattern: atomicLevelBits.load(ordering: .relaxed))
    }

    /// Updates and returns the smoothed `[0.0, 1.0]` normalized amplitude using hardware atomic CAS.
    @discardableResult
    public func ingest(rms: Float) -> Float {
        let sanitized = rms.isFinite ? max(0.0, rms) : 0.0
        let normalized: Float
        if sanitized <= noiseFloorRMS {
            normalized = 0.0
        } else {
            let scaled = (sanitized - noiseFloorRMS) / (peakReferenceRMS - noiseFloorRMS)
            normalized = min(max(scaled, 0.0), 1.0)
        }

        while true {
            let prevBits = atomicLevelBits.load(ordering: .relaxed)
            let prev = Float(bitPattern: prevBits)
            let alpha = normalized >= prev ? attackCoefficient : releaseCoefficient
            let next = min(max((alpha * normalized) + ((1.0 - alpha) * prev), 0.0), 1.0)
            let (exchanged, _) = atomicLevelBits.compareExchange(
                expected: prevBits,
                desired: next.bitPattern,
                ordering: .relaxed
            )
            if exchanged {
                return next
            }
        }
    }

    public func reset() {
        atomicLevelBits.store(Float(0.0).bitPattern, ordering: .relaxed)
    }
}
