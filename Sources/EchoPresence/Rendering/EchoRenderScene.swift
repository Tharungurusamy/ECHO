import AppKit
import SpriteKit

/// Transparent SpriteKit scene establishing ECHO's centered coordinate space for desktop rendering.
@MainActor
public final class EchoRenderScene: SKScene {
    public let contentRootNode = SKNode()
    public let animationCoordinator: CharacterAnimationCoordinator
    public private(set) var activeContentNode: SKNode?

    public init(
        size: CGSize,
        animationCoordinator: CharacterAnimationCoordinator = CharacterAnimationCoordinator()
    ) {
        self.animationCoordinator = animationCoordinator
        super.init(size: size)
        configureScene()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }

    private func configureScene() {
        backgroundColor = .clear
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)

        contentRootNode.name = "echo.content_root"
        contentRootNode.position = .zero
        if contentRootNode.parent == nil {
            addChild(contentRootNode)
        }
    }

    public override func didMove(to view: SKView) {
        super.didMove(to: view)
        backgroundColor = .clear
        if activeContentNode == nil {
            setContentNode(EchoCharacterNode())
        }
        layoutContent(for: size)
    }

    public override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        layoutContent(for: size)
    }

    /// Replaces the currently rendered scene content node without recreating the scene.
    public func setContentNode(_ node: SKNode?) {
        if activeContentNode is EchoCharacterNode {
            animationCoordinator.stop(immediate: true)
        }
        activeContentNode?.removeFromParent()
        activeContentNode = node
        if let node {
            contentRootNode.addChild(node)
            layoutContent(for: size)
            if let character = node as? EchoCharacterNode {
                animationCoordinator.attach(to: character)
                animationCoordinator.startIdle()
            }
        }
    }

    private func layoutContent(for sceneSize: CGSize) {
        contentRootNode.position = .zero
        if let scalable = activeContentNode as? any SceneScalableContent {
            scalable.fitWithin(sceneSize: sceneSize)
        }
    }
}
