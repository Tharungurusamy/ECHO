import SpriteKit

/// Configuration for ECHO's SpriteKit rendering surface and lifecycle pacing.
public struct RenderingConfiguration: Sendable, Equatable {
    public let preferredFramesPerSecond: Int
    public let ignoresSiblingOrder: Bool
    public let showsDebugStatistics: Bool
    public let pausesWhenHidden: Bool
    public let sceneScaleMode: SKSceneScaleMode

    public init(
        preferredFramesPerSecond: Int = 60,
        ignoresSiblingOrder: Bool = true,
        showsDebugStatistics: Bool = false,
        pausesWhenHidden: Bool = true,
        sceneScaleMode: SKSceneScaleMode = .resizeFill
    ) {
        self.preferredFramesPerSecond = min(max(1, preferredFramesPerSecond), 120)
        self.ignoresSiblingOrder = ignoresSiblingOrder
        self.showsDebugStatistics = showsDebugStatistics
        self.pausesWhenHidden = pausesWhenHidden
        self.sceneScaleMode = sceneScaleMode
    }
}
