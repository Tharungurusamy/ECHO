import AppKit
import CoreGraphics
import Testing
@testable import EchoPresence

@Suite("Milestone A2 — Transparent Desktop Window Tests")
struct DesktopWindowTests {
    private static let primaryScreen = ScreenDescriptor(
        id: "primary",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 800), // excludes Dock (70) and Menu Bar (30)
        backingScaleFactor: 2.0,
        isPrimary: true
    )

    private static let leftSecondaryScreen = ScreenDescriptor(
        id: "left-external",
        frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
        backingScaleFactor: 1.0,
        isPrimary: false
    )

    @Test("DesktopWindowConfiguration enforces minimum size and collection flags")
    func windowConfiguration() {
        let config = DesktopWindowConfiguration(
            size: CGSize(width: 10, height: 20),
            windowLevel: .floating,
            ignoresMouseEvents: true,
            joinsAllSpaces: true,
            stationaryInExpose: true,
            excludesFromWindowCycle: true
        )

        #expect(config.size == CGSize(width: 64, height: 64))
        #expect(config.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(config.collectionBehavior.contains(.stationary))
        #expect(config.collectionBehavior.contains(.ignoresCycle))
        #expect(config.windowLevel.nsWindowLevel == .floating)
    }

    @Test("ScreenGeometry clamps origins inside visibleFrame including Dock/Menu Bar and negative coords")
    func screenGeometryClamping() {
        let size = CGSize(width: 240, height: 240)
        let origin = ScreenGeometry.initialOrigin(
            for: size,
            in: Self.primaryScreen,
            placement: .bottomRight(margin: CGSize(width: 32, height: 32))
        )
        #expect(origin == CGPoint(x: 1168, y: 102)) // 1440 - 240 - 32 = 1168; 70 + 32 = 102

        // Off-screen top-right clamps inside visibleFrame.
        let clampedPrimary = ScreenGeometry.clampOrigin(
            CGPoint(x: 5000, y: 5000),
            windowSize: size,
            within: Self.primaryScreen.visibleFrame
        )
        #expect(clampedPrimary == CGPoint(x: 1200, y: 630)) // 1440-240=1200; (70+800)-240=630

        // Negative-coordinate secondary monitor resolves and clamps accurately.
        let secondaryFrame = CGRect(x: -1700, y: 200, width: 240, height: 240)
        let resolved = ScreenGeometry.targetScreen(
            for: secondaryFrame,
            from: [Self.primaryScreen, Self.leftSecondaryScreen]
        )
        #expect(resolved?.id == "left-external")

        let clampedSecondary = ScreenGeometry.clampOrigin(
            CGPoint(x: -2500, y: -100),
            windowSize: size,
            within: Self.leftSecondaryScreen.visibleFrame
        )
        #expect(clampedSecondary == CGPoint(x: -1920, y: 0))
    }

    @Test("DesktopPanel and DesktopContentView configure genuine borderless transparency")
    @MainActor
    func transparentPanelAndSurfaceProperties() throws {
        let config = DesktopWindowConfiguration(size: CGSize(width: 200, height: 200))
        let controller = DesktopWindowController(
            configuration: config,
            screenProvider: { [Self.primaryScreen] }
        )

        let panel = controller.createWindowIfNeeded()
        let surface = try #require(controller.contentView)

        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.isOpaque == false)
        #expect(panel.backgroundColor == .clear)
        #expect(panel.hasShadow == false)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.isReleasedWhenClosed == false)
        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.ignoresMouseEvents == true)
        #expect(panel.level == .floating)

        #expect(surface.isOpaque == false)
        #expect(surface.wantsLayer == true)
        #expect(surface.layer?.isOpaque == false)
        #expect(panel.contentView === surface)
        #expect(panel.frame.size == CGSize(width: 200, height: 200))
    }

    @Test("DesktopWindowController manages single window, visibility, positioning, and display disconnect recovery")
    @MainActor
    func controllerLifecycleAndRecovery() throws {
        var activeScreens = [Self.primaryScreen, Self.leftSecondaryScreen]
        let controller = DesktopWindowController(
            configuration: DesktopWindowConfiguration(size: CGSize(width: 240, height: 240)),
            screenProvider: { activeScreens }
        )

        let firstPanel = controller.createWindowIfNeeded()
        controller.show()
        let secondPanel = controller.createWindowIfNeeded()
        #expect(firstPanel === secondPanel)
        #expect(controller.isVisible == true)
        #expect(firstPanel.isVisible == true)

        controller.hide()
        #expect(controller.isVisible == false)
        #expect(firstPanel.isVisible == false)

        controller.show()
        #expect(controller.isVisible == true)
        #expect(firstPanel.isVisible == true)
        #expect(controller.panel === firstPanel)

        // Position onto left secondary monitor, then simulate disconnecting that monitor.
        controller.setPosition(CGPoint(x: -1000, y: 300), clampToVisibleFrame: true)
        #expect(firstPanel.frame.origin == CGPoint(x: -1000, y: 300))

        activeScreens = [Self.primaryScreen]
        controller.ensureWithinVisibleScreenBounds()
        #expect(Self.primaryScreen.visibleFrame.contains(firstPanel.frame))

        // Dynamic interaction & window-level changes.
        controller.setIgnoresMouseEvents(false)
        #expect(firstPanel.ignoresMouseEvents == false)
        #expect(controller.configuration.ignoresMouseEvents == false)

        controller.setWindowLevel(.desktop)
        #expect(firstPanel.level == DesktopWindowLevel.desktop.nsWindowLevel)

        controller.close()
        #expect(controller.isVisible == false)
    }

    @Test("DesktopWindowController updates opacity and character scale with edge clamping and attribute preservation")
    @MainActor
    func opacityAndCharacterScale() throws {
        let controller = DesktopWindowController(
            configuration: DesktopWindowConfiguration(size: CGSize(width: 240, height: 240)),
            screenProvider: { [Self.primaryScreen] }
        )
        let renderer = DesktopRenderer()

        let panel = controller.createWindowIfNeeded()
        let contentView = try #require(controller.contentView)
        contentView.onBoundsSizeChanged = { [weak renderer] size in
            renderer?.updateSize(size)
        }
        renderer.attach(to: contentView)
        defer {
            renderer.shutdown()
            controller.close()
        }

        // Opacity clamping & persistence across subsequent level/mouse-event updates.
        controller.setOpacity(0.10)
        #expect(controller.configuration.windowOpacity == DesktopWindowConfiguration.minOpacity)
        #expect(abs(Double(panel.alphaValue) - DesktopWindowConfiguration.minOpacity) < 0.001)

        // Move to right edge then scale up to verify visibleFrame containment.
        controller.setPosition(CGPoint(x: 1200, y: 120), clampToVisibleFrame: true)
        controller.setCharacterScale(1.50)
        #expect(controller.configuration.characterScale == 1.50)
        #expect(panel.frame.size == CGSize(width: 360, height: 360))
        #expect(Self.primaryScreen.visibleFrame.contains(panel.frame))
        #expect(renderer.scene?.size == CGSize(width: 360, height: 360))

        // Preserve opacity and scale across unrelated configuration updates.
        controller.setIgnoresMouseEvents(false)
        controller.setWindowLevel(.normal)
        #expect(controller.configuration.windowOpacity == DesktopWindowConfiguration.minOpacity)
        #expect(controller.configuration.characterScale == 1.50)

        // Scale down cleanly.
        controller.setCharacterScale(0.10)
        #expect(controller.configuration.characterScale == DesktopWindowConfiguration.minCharacterScale)
        #expect(panel.frame.size == CGSize(width: 156, height: 156))
    }

    @Test("DesktopWindowController restores saved origins safely across secondary display disconnect and invalid coordinates")
    @MainActor
    func savedOriginRestorationAndDisconnectRecovery() {
        var activeScreens = [Self.primaryScreen, Self.leftSecondaryScreen]
        let controller = DesktopWindowController(
            configuration: DesktopWindowConfiguration(size: CGSize(width: 240, height: 240)),
            screenProvider: { activeScreens }
        )
        defer { controller.close() }

        // Valid secondary monitor origin restores directly inside secondary visibleFrame.
        let restoredSecondary = controller.restoreWindowOrigin(CGPoint(x: -1100, y: 280))
        #expect(restoredSecondary == true)
        #expect(controller.panel?.frame.origin == CGPoint(x: -1100, y: 280))

        // After external monitor disconnects, restoring the stale negative origin clamps onto primary visibleFrame.
        activeScreens = [Self.primaryScreen]
        let restoredAfterDisconnect = controller.restoreWindowOrigin(CGPoint(x: -1100, y: 280))
        #expect(restoredAfterDisconnect == true)
        if let frame = controller.panel?.frame {
            #expect(Self.primaryScreen.visibleFrame.contains(frame))
        } else {
            Issue.record("Expected panel frame after disconnected origin restoration")
        }

        // Nil or non-finite origin falls back safely to default primary placement.
        #expect(controller.restoreWindowOrigin(nil) == false)
        if let defaultFrame = controller.panel?.frame {
            #expect(Self.primaryScreen.visibleFrame.contains(defaultFrame))
        }
        #expect(controller.restoreWindowOrigin(CGPoint(x: CGFloat.nan, y: 200)) == false)
        if let recoveredFrame = controller.panel?.frame {
            #expect(Self.primaryScreen.visibleFrame.contains(recoveredFrame))
        }
    }

    @Test("ScreenGeometry.anchoredPopoverOrigin repositions near screen edges and multi-display negative coordinates without clipping")
    func anchoredPopoverOriginStaysInsideScreenEdgesAndNegativeMonitor() {
        let popoverSize = CGSize(width: 356, height: 416)
        let visible = Self.primaryScreen.visibleFrame

        // Bottom-right anchor prefers placing above ECHO, horizontally clamped inside visibleFrame.
        let bottomRightAnchor = CGRect(x: visible.maxX - 250, y: visible.minY + 12, width: 240, height: 240)
        let aboveOrigin = ScreenGeometry.anchoredPopoverOrigin(
            for: popoverSize,
            anchorFrame: bottomRightAnchor,
            within: visible
        )
        let aboveRect = CGRect(origin: aboveOrigin, size: popoverSize)
        #expect(visible.contains(aboveRect))
        #expect(aboveOrigin.y >= bottomRightAnchor.maxY)

        // Top-right anchor falls back below ECHO so it clears menu bar / notch area.
        let topRightAnchor = CGRect(x: visible.maxX - 250, y: visible.maxY - 250, width: 240, height: 240)
        let belowOrigin = ScreenGeometry.anchoredPopoverOrigin(
            for: popoverSize,
            anchorFrame: topRightAnchor,
            within: visible
        )
        let belowRect = CGRect(origin: belowOrigin, size: popoverSize)
        #expect(visible.contains(belowRect))
        #expect(belowRect.maxY <= topRightAnchor.minY)

        // Negative-coordinate secondary monitor stays fully contained inside secondary visibleFrame.
        let secondaryVisible = Self.leftSecondaryScreen.visibleFrame
        let secondaryEdgeAnchor = CGRect(x: secondaryVisible.minX + 4, y: secondaryVisible.minY + 20, width: 240, height: 240)
        let secondaryOrigin = ScreenGeometry.anchoredPopoverOrigin(
            for: popoverSize,
            anchorFrame: secondaryEdgeAnchor,
            within: secondaryVisible
        )
        #expect(secondaryVisible.contains(CGRect(origin: secondaryOrigin, size: popoverSize)))
    }
}
