import AppKit
import SpriteKit

/// Subtle translucent grounding shadow positioned independently beneath ECHO's body root.
@MainActor
public final class CharacterShadowNode: SKNode {
    public let ellipse: SKShapeNode

    public init(configuration: CharacterAppearanceConfiguration) {
        self.ellipse = SKShapeNode(ellipseOf: configuration.shadowSize)
        super.init()
        name = "echo.shadow"

        ellipse.name = "echo.shadow.ellipse"
        ellipse.fillColor = configuration.shadowColor
        ellipse.strokeColor = .clear
        addChild(ellipse)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }
}
