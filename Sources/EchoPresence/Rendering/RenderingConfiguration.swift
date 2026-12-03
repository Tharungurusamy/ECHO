import SpriteKit

/// Configuration for ECHO's SpriteKit rendering surface and lifecycle pacing.
public struct RenderingConfiguration: Sendable, Equatable {
    public let preferredFramesPerSecond: Int
    public let idlePreferredFramesPerSecond: Int
    public let adaptiveIdlePacingEnabled: Bool
    public let ignoresSiblingOrder: Bool
    public let showsDebugStatistics: Bool
    public let pausesWhenHidden: Bool
    public let sceneScaleMode: SKSceneScaleMode

    public init(
        preferredFramesPerSecond: Int = 60,
        ignoresSiblingOrder: Bool = true,
        showsDebugStatistics: Bool = false,
        pausesWhenHidden: Bool = true,
        sceneScaleMode: SKSceneScaleMode = .resizeFill,
        idlePreferredFramesPerSecond: Int = 15,
        adaptiveIdlePacingEnabled: Bool = true
    ) {
        self.preferredFramesPerSecond = min(max(1, preferredFramesPerSecond), 120)
        self.idlePreferredFramesPerSecond = min(max(5, idlePreferredFramesPerSecond), 30)
        self.adaptiveIdlePacingEnabled = adaptiveIdlePacingEnabled
        self.ignoresSiblingOrder = ignoresSiblingOrder
        self.showsDebugStatistics = showsDebugStatistics
        self.pausesWhenHidden = pausesWhenHidden
        self.sceneScaleMode = sceneScaleMode
    }
}
