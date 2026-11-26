import CoreGraphics
import Foundation

/// Pure coordinate planner that selects comfortable nearby wander targets within safe visible display bounds.
public struct WanderTargetPlanner: Sendable {
    private let randomUnit: @Sendable () -> Double

    public init(randomUnit: @escaping @Sendable () -> Double = { Double.random(in: 0.0..<1.0) }) {
        self.randomUnit = randomUnit
    }

    /// Selects a valid window origin within `visibleFrame` (inset by `edgePadding`), or `nil` if no valid target exists.
    public func planTarget(
        from currentOrigin: CGPoint,
        windowSize: CGSize,
        screens: [ScreenDescriptor],
        configuration: BehaviorConfiguration
    ) -> CGPoint? {
        guard !screens.isEmpty, windowSize.width > 0, windowSize.height > 0 else {
            return nil
        }

        let currentRect = CGRect(origin: currentOrigin, size: windowSize)
        guard let currentScreen = ScreenGeometry.targetScreen(for: currentRect, from: screens)
            ?? ScreenGeometry.primaryScreen(from: screens) else {
            return nil
        }

        if configuration.allowsCrossDisplayWander && screens.count > 1 {
            let otherScreens = screens.filter { $0 != currentScreen }
            if !otherScreens.isEmpty && nextUnit() < 0.25 {
                let index = min(otherScreens.count - 1, Int(nextUnit() * Double(otherScreens.count)))
                let chosen = otherScreens[index]
                if let bounds = paddedOriginBounds(
                    windowSize: windowSize,
                    visibleFrame: chosen.visibleFrame,
                    edgePadding: configuration.edgePadding
                ) {
                    let x = bounds.minX + CGFloat(nextUnit()) * bounds.width
                    let y = bounds.minY + CGFloat(nextUnit()) * bounds.height
                    return CGPoint(x: x, y: y)
                }
            }
        }

        guard let bounds = paddedOriginBounds(
            windowSize: windowSize,
            visibleFrame: currentScreen.visibleFrame,
            edgePadding: configuration.edgePadding
        ) else {
            return nil
        }

        let maxPossibleSpan = hypot(
            max(abs(bounds.minX - currentOrigin.x), abs(bounds.maxX - currentOrigin.x)),
            max(abs(bounds.minY - currentOrigin.y), abs(bounds.maxY - currentOrigin.y))
        )
        guard maxPossibleSpan >= configuration.minWanderDistance else {
            return nil
        }

        let spanDistance = configuration.maxWanderDistance - configuration.minWanderDistance
        for _ in 0..<16 {
            let angle = nextUnit() * (2.0 * .pi)
            let distance = configuration.minWanderDistance + CGFloat(nextUnit()) * spanDistance
            let raw = CGPoint(
                x: currentOrigin.x + cos(angle) * distance,
                y: currentOrigin.y + sin(angle) * distance
            )
            let clamped = clamp(raw, within: bounds)
            let actual = hypot(clamped.x - currentOrigin.x, clamped.y - currentOrigin.y)
            if actual >= configuration.minWanderDistance && actual <= configuration.maxWanderDistance {
                return clamped
            }
        }

        // Deterministic ray fallback toward the farthest valid corner inside padded bounds.
        let corners = [
            CGPoint(x: bounds.minX, y: bounds.minY),
            CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.minX, y: bounds.maxY),
            CGPoint(x: bounds.maxX, y: bounds.maxY),
        ]
        var bestTarget: CGPoint?
        var bestDistance: CGFloat = 0
        for corner in corners {
            let dx = corner.x - currentOrigin.x
            let dy = corner.y - currentOrigin.y
            let dist = hypot(dx, dy)
            guard dist >= configuration.minWanderDistance else { continue }
            let clampedDist = min(dist, configuration.maxWanderDistance)
            let candidate = clamp(
                CGPoint(
                    x: currentOrigin.x + (dx / dist) * clampedDist,
                    y: currentOrigin.y + (dy / dist) * clampedDist
                ),
                within: bounds
            )
            let actual = hypot(candidate.x - currentOrigin.x, candidate.y - currentOrigin.y)
            if actual >= configuration.minWanderDistance && actual <= configuration.maxWanderDistance && actual > bestDistance {
                bestDistance = actual
                bestTarget = candidate
            }
        }
        return bestTarget
    }

    /// Computes valid window origin bounds inside `visibleFrame` respecting `edgePadding` when space permits.
    public func paddedOriginBounds(
        windowSize: CGSize,
        visibleFrame: CGRect,
        edgePadding: CGFloat
    ) -> CGRect? {
        guard visibleFrame.width >= windowSize.width, visibleFrame.height >= windowSize.height else {
            return nil
        }

        let availableWidth = visibleFrame.width - windowSize.width
        let availableHeight = visibleFrame.height - windowSize.height
        let padX = min(max(0, edgePadding), availableWidth / 2)
        let padY = min(max(0, edgePadding), availableHeight / 2)

        return CGRect(
            x: visibleFrame.minX + padX,
            y: visibleFrame.minY + padY,
            width: max(0, availableWidth - 2 * padX),
            height: max(0, availableHeight - 2 * padY)
        )
    }

    private func clamp(_ point: CGPoint, within bounds: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    private func nextUnit() -> Double {
        let value = randomUnit()
        if !value.isFinite { return 0.0 }
        return min(0.999999999999, max(0.0, value))
    }
}
