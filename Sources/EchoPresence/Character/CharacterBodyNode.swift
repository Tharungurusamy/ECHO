import AppKit
import SpriteKit

/// Reusable articulated limb node anchored at its top joint pivot (shoulder or hip).
@MainActor
public final class CharacterLimbNode: SKNode {
    public let shape: SKShapeNode
    public let jointAnchorOffsetY: CGFloat

    public init(
        name: String,
        size: CGSize,
        configuration: CharacterAppearanceConfiguration
    ) {
        let cornerRadius = size.width / 2.0
        // Anchor top joint inset so rotation around (0, 0) swings cleanly from the socket.
        let offsetY = -(size.height / 2.0) + cornerRadius
        self.jointAnchorOffsetY = offsetY
        self.shape = SKShapeNode(rectOf: size, cornerRadius: cornerRadius)

        super.init()
        self.name = name

        shape.name = "\(name).shape"
        shape.fillColor = configuration.limbColor
        shape.strokeColor = configuration.outlineColor.withAlphaComponent(0.75)
        shape.lineWidth = max(1.2, configuration.strokeWidth * 0.75)
        shape.position = CGPoint(x: 0, y: offsetY)
        addChild(shape)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }
}

/// Modular torso component with outer chassis and subtle luminous core badge.
@MainActor
public final class CharacterTorsoNode: SKNode {
    public let shell: SKShapeNode
    public let chestCore: SKShapeNode

    public init(configuration: CharacterAppearanceConfiguration) {
        self.shell = SKShapeNode(
            rectOf: configuration.torsoSize,
            cornerRadius: configuration.torsoCornerRadius
        )
        self.chestCore = SKShapeNode(circleOfRadius: configuration.chestCoreRadius)

        super.init()
        name = "echo.torso"
        configureTorso(with: configuration)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }

    private func configureTorso(with configuration: CharacterAppearanceConfiguration) {
        shell.name = "echo.torso.shell"
        shell.fillColor = configuration.shellColor
        shell.strokeColor = configuration.outlineColor
        shell.lineWidth = configuration.strokeWidth
        shell.zPosition = 1
        addChild(shell)

        chestCore.name = "echo.torso.core"
        chestCore.fillColor = configuration.accentColor.withAlphaComponent(0.78)
        chestCore.strokeColor = configuration.accentColor.withAlphaComponent(0.35)
        chestCore.lineWidth = 1.5
        chestCore.position = CGPoint(x: 0, y: 2)
        chestCore.zPosition = 2
        addChild(chestCore)
    }
}
