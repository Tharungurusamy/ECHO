import AppKit
import SpriteKit

/// Protocol implemented by scene content nodes that scale proportionally inside `EchoRenderScene`.
@MainActor
public protocol SceneScalableContent: SKNode {
    func fitWithin(sceneSize: CGSize)
}

/// Root modular node representing ECHO's full desktop character and articulated rig hierarchy.
@MainActor
public final class EchoCharacterNode: SKNode, SceneScalableContent {
    public static let nodeName = "echo.character_root"

    public let configuration: CharacterAppearanceConfiguration
    public let shadow: CharacterShadowNode
    public let bodyRoot: SKNode
    public let torso: CharacterTorsoNode
    public let leftArmPivot: CharacterLimbNode
    public let rightArmPivot: CharacterLimbNode
    public let leftLegPivot: CharacterLimbNode
    public let rightLegPivot: CharacterLimbNode
    public let headPivot: SKNode
    public let head: CharacterHeadNode

    public var face: CharacterFaceNode { head.face }

    public init(configuration: CharacterAppearanceConfiguration = CharacterAppearanceConfiguration()) {
        self.configuration = configuration
        self.shadow = CharacterShadowNode(configuration: configuration)
        self.bodyRoot = SKNode()
        self.torso = CharacterTorsoNode(configuration: configuration)
        self.leftArmPivot = CharacterLimbNode(
            name: "echo.left_arm_pivot",
            size: configuration.armSize,
            configuration: configuration
        )
        self.rightArmPivot = CharacterLimbNode(
            name: "echo.right_arm_pivot",
            size: configuration.armSize,
            configuration: configuration
        )
        self.leftLegPivot = CharacterLimbNode(
            name: "echo.left_leg_pivot",
            size: configuration.legSize,
            configuration: configuration
        )
        self.rightLegPivot = CharacterLimbNode(
            name: "echo.right_leg_pivot",
            size: configuration.legSize,
            configuration: configuration
        )
        self.headPivot = SKNode()
        self.head = CharacterHeadNode(configuration: configuration)

        super.init()
        name = Self.nodeName
        assembleRig()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }

    private func assembleRig() {
        // 1. Independent grounding shadow below bodyRoot
        shadow.position = CGPoint(x: 0, y: configuration.shadowOffsetY)
        shadow.zPosition = 0
        addChild(shadow)

        // 2. Body root (pelvis/torso center offset slightly below geometric center so full figure centers cleanly)
        bodyRoot.name = "echo.body_root"
        bodyRoot.position = CGPoint(x: 0, y: -12)
        bodyRoot.zPosition = 10
        addChild(bodyRoot)

        // 3. Legs anchored at hip pivots behind torso lower edge
        leftLegPivot.position = CGPoint(
            x: -configuration.legHipOffset.x,
            y: configuration.legHipOffset.y
        )
        leftLegPivot.zPosition = 1
        bodyRoot.addChild(leftLegPivot)

        rightLegPivot.position = CGPoint(
            x: configuration.legHipOffset.x,
            y: configuration.legHipOffset.y
        )
        rightLegPivot.zPosition = 1
        bodyRoot.addChild(rightLegPivot)

        // 4. Arms anchored at shoulder pivots slightly behind torso sides
        leftArmPivot.position = CGPoint(
            x: -configuration.armShoulderOffset.x,
            y: configuration.armShoulderOffset.y
        )
        leftArmPivot.zPosition = 1.5
        bodyRoot.addChild(leftArmPivot)

        rightArmPivot.position = CGPoint(
            x: configuration.armShoulderOffset.x,
            y: configuration.armShoulderOffset.y
        )
        rightArmPivot.zPosition = 1.5
        bodyRoot.addChild(rightArmPivot)

        // 5. Torso centered inside bodyRoot
        torso.position = .zero
        torso.zPosition = 3
        bodyRoot.addChild(torso)

        // 6. Head pivot at neck; head sits above neck pivot so tilts rotate naturally around the neck
        headPivot.name = "echo.head_pivot"
        headPivot.position = CGPoint(x: 0, y: configuration.neckOffsetY)
        headPivot.zPosition = 5
        bodyRoot.addChild(headPivot)

        head.position = CGPoint(x: 0, y: configuration.headCenterAboveNeckY)
        headPivot.addChild(head)
    }

    /// Proportionally scales and centers the character inside the given scene dimensions without distortion.
    public func fitWithin(sceneSize: CGSize) {
        let minDimension = max(1.0, min(sceneSize.width, sceneSize.height))
        let baseScale = (minDimension * 0.78) / configuration.canonicalExtent
        setScale(baseScale * configuration.characterScale)
        position = .zero
    }
}
