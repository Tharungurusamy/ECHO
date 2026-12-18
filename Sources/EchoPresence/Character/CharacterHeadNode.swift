import AppKit
import SpriteKit

/// Modular face node holding individually addressable eyes and mouth inside the head visor.
@MainActor
public final class CharacterFaceNode: SKNode {
    public let leftEye: SKShapeNode
    public let rightEye: SKShapeNode
    public let mouth: SKShapeNode

    public init(configuration: CharacterAppearanceConfiguration) {
        let eyeRect = CGRect(
            x: -configuration.eyeSize.width / 2.0,
            y: -configuration.eyeSize.height / 2.0,
            width: configuration.eyeSize.width,
            height: configuration.eyeSize.height
        )
        let eyeCorner = configuration.eyeSize.width / 2.0

        self.leftEye = SKShapeNode(rect: eyeRect, cornerRadius: eyeCorner)
        self.rightEye = SKShapeNode(rect: eyeRect, cornerRadius: eyeCorner)

        let mouthPath = CGMutablePath()
        let halfMouth = configuration.mouthWidth / 2.0
        mouthPath.move(to: CGPoint(x: -halfMouth, y: 1.5))
        mouthPath.addQuadCurve(
            to: CGPoint(x: halfMouth, y: 1.5),
            control: CGPoint(x: 0, y: -2.5)
        )
        self.mouth = SKShapeNode(path: mouthPath)

        super.init()
        name = "echo.face"
        configureFeatures(with: configuration)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }

    private func configureFeatures(with configuration: CharacterAppearanceConfiguration) {
        let eyeOffsetX = configuration.eyeSpacing / 2.0

        leftEye.name = "echo.face.left_eye"
        leftEye.fillColor = configuration.accentColor
        leftEye.strokeColor = .clear
        leftEye.glowWidth = 1.3
        leftEye.position = CGPoint(x: -eyeOffsetX, y: configuration.eyeVerticalOffset)
        leftEye.zPosition = 1
        addChild(leftEye)

        rightEye.name = "echo.face.right_eye"
        rightEye.fillColor = configuration.accentColor
        rightEye.strokeColor = .clear
        rightEye.glowWidth = 1.3
        rightEye.position = CGPoint(x: eyeOffsetX, y: configuration.eyeVerticalOffset)
        rightEye.zPosition = 1
        addChild(rightEye)

        mouth.name = "echo.face.mouth"
        mouth.strokeColor = configuration.accentColor.withAlphaComponent(0.95)
        mouth.fillColor = .clear
        mouth.lineWidth = 2.2
        mouth.lineCap = .round
        mouth.glowWidth = 0.7
        mouth.position = CGPoint(x: 0, y: configuration.mouthVerticalOffset)
        mouth.zPosition = 1
        addChild(mouth)
    }
}

/// Modular head component containing the sculpted outer shell, recessed visor, and face node.
@MainActor
public final class CharacterHeadNode: SKNode {
    public let shell: SKShapeNode
    public let visor: SKShapeNode
    public let face: CharacterFaceNode
    public let perceptionBadge: SKShapeNode

    public init(configuration: CharacterAppearanceConfiguration) {
        self.shell = SKShapeNode(
            rectOf: configuration.headSize,
            cornerRadius: configuration.headCornerRadius
        )
        self.visor = SKShapeNode(
            rectOf: configuration.visorSize,
            cornerRadius: configuration.visorCornerRadius
        )
        self.face = CharacterFaceNode(configuration: configuration)
        self.perceptionBadge = SKShapeNode(circleOfRadius: 4.5)

        super.init()
        name = "echo.head"
        configureHead(with: configuration)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }

    private func configureHead(with configuration: CharacterAppearanceConfiguration) {
        shell.name = "echo.head.shell"
        shell.fillColor = configuration.shellColor
        shell.strokeColor = configuration.outlineColor
        shell.lineWidth = configuration.strokeWidth
        shell.zPosition = 1
        addChild(shell)

        visor.name = "echo.head.visor"
        visor.fillColor = configuration.visorColor
        visor.strokeColor = configuration.accentColor.withAlphaComponent(0.46)
        visor.lineWidth = 1.35
        visor.glowWidth = 1.5
        visor.position = CGPoint(x: 0, y: -1.5)
        visor.zPosition = 2
        addChild(visor)

        face.position = CGPoint(x: 0, y: -1.5)
        face.zPosition = 3
        addChild(face)

        perceptionBadge.name = "echo.head.perception_badge"
        perceptionBadge.fillColor = configuration.accentColor
        perceptionBadge.strokeColor = .white.withAlphaComponent(0.92)
        perceptionBadge.lineWidth = 1.1
        perceptionBadge.glowWidth = 2.0
        perceptionBadge.position = CGPoint(
            x: (configuration.visorSize.width * 0.5) - 7.0,
            y: (configuration.visorSize.height * 0.5) - 7.0
        )
        perceptionBadge.zPosition = 4
        perceptionBadge.isHidden = true
        perceptionBadge.alpha = 0.0
        addChild(perceptionBadge)
    }
}
