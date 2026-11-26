import AppKit
import CoreGraphics
import SpriteKit
import Testing
@testable import EchoPresence

@Suite("Milestone A4 — ECHO Character & Modular Rig Tests")
struct EchoCharacterTests {
    @Test("CharacterAppearanceConfiguration enforces safe scale and shadow bounds")
    func appearanceConfigurationBounds() {
        let defaults = CharacterAppearanceConfiguration()
        #expect(defaults.characterScale == 1.0)
        #expect(defaults.headSize.width > defaults.torsoSize.width)
        #expect(defaults.visorSize.width < defaults.headSize.width)
        #expect(defaults.visorSize.height < defaults.headSize.height)

        let clamped = CharacterAppearanceConfiguration(
            canonicalExtent: 10,
            shadowAlpha: 2.0,
            strokeWidth: 0.0,
            characterScale: 99.0
        )
        #expect(clamped.canonicalExtent == 80)
        #expect(clamped.shadowAlpha == 0.6)
        #expect(clamped.strokeWidth == 0.5)
        #expect(clamped.characterScale == 3.0)
    }

    @Test("EchoCharacterNode establishes full modular rig hierarchy and named accessors")
    @MainActor
    func characterHierarchyAndModularity() {
        let character = EchoCharacterNode()

        #expect(character.name == EchoCharacterNode.nodeName)
        #expect(character.shadow.parent === character)
        #expect(character.bodyRoot.parent === character)
        #expect(character.shadow.parent !== character.bodyRoot)

        #expect(character.torso.parent === character.bodyRoot)
        #expect(character.leftArmPivot.parent === character.bodyRoot)
        #expect(character.rightArmPivot.parent === character.bodyRoot)
        #expect(character.leftLegPivot.parent === character.bodyRoot)
        #expect(character.rightLegPivot.parent === character.bodyRoot)
        #expect(character.headPivot.parent === character.bodyRoot)

        #expect(character.head.parent === character.headPivot)
        #expect(character.face.parent === character.head)
        #expect(character.face.leftEye.parent === character.face)
        #expect(character.face.rightEye.parent === character.face)
        #expect(character.face.mouth.parent === character.face)

        // Eyes sit symmetrically inside the face around X = 0.
        #expect(character.face.leftEye.position.x < 0)
        #expect(character.face.rightEye.position.x > 0)
        #expect(abs(character.face.leftEye.position.x + character.face.rightEye.position.x) < 0.001)
        #expect(character.face.mouth.position.y < character.face.leftEye.position.y)
    }

    @Test("Character rig establishes anatomically meaningful joint pivot offsets")
    @MainActor
    func rigPivotGeometry() {
        let character = EchoCharacterNode()

        // Head sits above neck pivot so rotating headPivot tilts from the neck.
        #expect(character.headPivot.position.y > 0)
        #expect(character.head.position.y > 0)

        // Arms sit symmetrically at shoulder pivots with shapes extending downward from pivot.
        #expect(character.leftArmPivot.position.x < 0)
        #expect(character.rightArmPivot.position.x > 0)
        #expect(character.leftArmPivot.position.y > 0)
        #expect(character.leftArmPivot.shape.position.y < 0)
        #expect(character.rightArmPivot.shape.position.y < 0)

        // Legs sit symmetrically at hip pivots with shapes extending downward from pivot.
        #expect(character.leftLegPivot.position.x < 0)
        #expect(character.rightLegPivot.position.x > 0)
        #expect(character.leftLegPivot.position.y < 0)
        #expect(character.leftLegPivot.shape.position.y < 0)
        #expect(character.rightLegPivot.shape.position.y < 0)

        // Shadow rests below bodyRoot.
        #expect(character.shadow.position.y < character.bodyRoot.position.y)
    }

    @Test("EchoCharacterNode fits cleanly inside 240x240 scene with margins and scales proportionally on resize")
    @MainActor
    func sceneFitProportionsAndResize() throws {
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer()
        renderer.attach(to: hostView)

        let scene = try #require(renderer.scene)
        let character = try #require(scene.activeContentNode as? EchoCharacterNode)

        let bounds = character.calculateAccumulatedFrame()
        #expect(bounds.width > 75 && bounds.width < 200)
        #expect(bounds.height > 100 && bounds.height < 210)
        // Must not clip outside [-120, 120] centered bounds in a 240x240 scene.
        #expect(bounds.minX > -115 && bounds.maxX < 115)
        #expect(bounds.minY > -115 && bounds.maxY < 115)

        let initialScale = character.xScale
        #expect(abs(character.xScale - character.yScale) < 0.0001)

        renderer.updateSize(CGSize(width: 480, height: 320))
        #expect(abs(character.xScale - character.yScale) < 0.0001)
        #expect(character.xScale > initialScale)
        #expect(character.position == .zero)

        let resizedBounds = character.calculateAccumulatedFrame()
        #expect(resizedBounds.minX > -240 && resizedBounds.maxX < 240)
        #expect(resizedBounds.minY > -160 && resizedBounds.maxY < 160)

        renderer.shutdown()
    }
}
