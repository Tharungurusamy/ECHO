import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoContextTests — Passive Desktop Context & Policy")
struct EchoContextTests {
    @Test("ContextConfiguration normalizes custom rules and clamps monitoring interval")
    func configurationNormalizesAndClamps() {
        let config = ContextConfiguration(
            isMonitoringEnabled: true,
            usesEventDrivenMonitoring: false,
            monitoringInterval: 0.1,
            detectFullscreenState: false,
            customBundleMappings: ["  Com.Example.CustomIDE  ": .development],
            fallbackNameKeywords: ["  MyEditor ": .creative]
        )

        #expect(config.monitoringInterval == 1.0)
        #expect(config.customBundleMappings["com.example.customide"] == .development)
        #expect(config.fallbackNameKeywords["myeditor"] == .creative)

        let upper = ContextConfiguration(monitoringInterval: 999.0)
        #expect(upper.monitoringInterval == 300.0)
    }

    @Test("DesktopContextClassifier classifies bundle IDs accurately across categories without trusting misleading names")
    func classifierPrioritizesBundleIDs() {
        let config = ContextConfiguration(
            customBundleMappings: ["com.custom.*": .productivity]
        )
        let classifier = DesktopContextClassifier(configuration: config)

        // Core categories by bundle identifier
        #expect(classifier.classify(applicationName: "Xcode", bundleIdentifier: "com.apple.dt.Xcode") == .development)
        #expect(classifier.classify(applicationName: "Code", bundleIdentifier: "com.microsoft.VSCode") == .development)
        #expect(classifier.classify(applicationName: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92") == .development)
        #expect(classifier.classify(applicationName: "PyCharm", bundleIdentifier: "com.jetbrains.pycharm") == .development)
        #expect(classifier.classify(applicationName: "Terminal", bundleIdentifier: "com.apple.Terminal") == .development)

        #expect(classifier.classify(applicationName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap") == .communication)
        #expect(classifier.classify(applicationName: "Discord", bundleIdentifier: "com.hnc.Discord") == .communication)
        #expect(classifier.classify(applicationName: "Teams", bundleIdentifier: "com.microsoft.teams2") == .communication)
        #expect(classifier.classify(applicationName: "zoom.us", bundleIdentifier: "us.zoom.xos") == .communication)

        #expect(classifier.classify(applicationName: "Safari", bundleIdentifier: "com.apple.Safari") == .browser)
        #expect(classifier.classify(applicationName: "Google Chrome", bundleIdentifier: "com.google.Chrome") == .browser)
        #expect(classifier.classify(applicationName: "Firefox", bundleIdentifier: "org.mozilla.firefox") == .browser)
        #expect(classifier.classify(applicationName: "Arc", bundleIdentifier: "company.thebrowser.Browser") == .browser)

        #expect(classifier.classify(applicationName: "Adobe Photoshop", bundleIdentifier: "com.adobe.Photoshop") == .creative)
        #expect(classifier.classify(applicationName: "Adobe Illustrator", bundleIdentifier: "com.adobe.illustrator") == .creative)
        #expect(classifier.classify(applicationName: "Final Cut Pro", bundleIdentifier: "com.apple.FinalCut") == .creative)
        #expect(classifier.classify(applicationName: "Blender", bundleIdentifier: "org.blenderfoundation.blender") == .creative)
        #expect(classifier.classify(applicationName: "Figma", bundleIdentifier: "com.figma.Desktop") == .creative)

        #expect(classifier.classify(applicationName: "Notion", bundleIdentifier: "notion.id") == .productivity)
        #expect(classifier.classify(applicationName: "Microsoft Word", bundleIdentifier: "com.microsoft.Word") == .productivity)
        #expect(classifier.classify(applicationName: "Notes", bundleIdentifier: "com.apple.Notes") == .productivity)

        #expect(classifier.classify(applicationName: "Music", bundleIdentifier: "com.apple.Music") == .media)
        #expect(classifier.classify(applicationName: "Spotify", bundleIdentifier: "com.spotify.client") == .media)
        #expect(classifier.classify(applicationName: "VLC", bundleIdentifier: "org.videolan.vlc") == .media)

        // Custom wildcard override
        #expect(classifier.classify(applicationName: "Internal Tool", bundleIdentifier: "com.custom.Tracker") == .productivity)

        // When bundle identifier is present but unclassified, do not rely on app name alone
        #expect(classifier.classify(applicationName: "Slack Helper Clone", bundleIdentifier: "org.example.UnclassifiedTool") == .other)

        // When bundle identifier is absent, safely use keyword fallback or .other/.unknown
        #expect(classifier.classify(applicationName: "Spotify", bundleIdentifier: nil) == .media)
        #expect(classifier.classify(applicationName: "Unlisted App", bundleIdentifier: nil) == .other)
        #expect(classifier.classify(applicationName: nil, bundleIdentifier: nil) == .unknown)
    }

    @Test("EchoContextMonitor emits deduplicated events on meaningful changes and cleans up on stop/shutdown")
    func monitorLifecycleAndDeduplication() async {
        final class SnapshotBox: @unchecked Sendable {
            var current = ForegroundApplicationSnapshot(
                applicationName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                isFullscreen: false
            )
        }

        let box = SnapshotBox()
        let center = NotificationCenter()
        var events: [ContextEvent] = []

        let monitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: true, usesEventDrivenMonitoring: true),
            snapshotProvider: { box.current },
            workspaceNotificationCenter: center
        )
        monitor.onContextEvent = { events.append($0) }

        monitor.start()
        #expect(monitor.isMonitoring == true)
        #expect(monitor.currentContext.contextCategory == .development)
        #expect(events.count == 3) // monitoringStarted, foregroundApplicationChanged, contextUpdated

        // Identical refresh does not spam notifications.
        events.removeAll()
        monitor.refreshContext()
        #expect(events.isEmpty)

        // Fullscreen toggle emits contextUpdated without spurious foregroundApplicationChanged.
        box.current = ForegroundApplicationSnapshot(
            applicationName: "Xcode",
            bundleIdentifier: "com.apple.dt.Xcode",
            isFullscreen: true
        )
        monitor.refreshContext()
        #expect(events == [.contextUpdated(monitor.currentContext)])
        #expect(monitor.currentContext.isFullscreen == true)

        // Notification-driven activation switch to Slack triggers foregroundApplicationChanged + contextUpdated.
        events.removeAll()
        box.current = ForegroundApplicationSnapshot(
            applicationName: "Slack",
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            isFullscreen: false
        )
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        await Task.yield()
        #expect(monitor.currentContext.contextCategory == .communication)
        #expect(events.count == 2)
        if case .foregroundApplicationChanged(let previous, let current) = events[0] {
            #expect(previous.contextCategory == .development)
            #expect(current.contextCategory == .communication)
        } else {
            Issue.record("Expected foregroundApplicationChanged event first")
        }

        // Stopping removes workspace observers so further notifications are ignored.
        events.removeAll()
        monitor.stop()
        #expect(monitor.isMonitoring == false)
        #expect(events == [.contextMonitoringStopped])

        events.removeAll()
        box.current = ForegroundApplicationSnapshot(
            applicationName: "Spotify",
            bundleIdentifier: "com.spotify.client",
            isFullscreen: false
        )
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        await Task.yield()
        #expect(events.isEmpty)

        monitor.shutdown()
        #expect(monitor.currentContext == .unavailable)

        // Disabled monitoring stays inactive cleanly.
        let disabledMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: false),
            snapshotProvider: { box.current },
            workspaceNotificationCenter: center
        )
        disabledMonitor.start()
        #expect(disabledMonitor.isMonitoring == false)
        #expect(disabledMonitor.currentContext == .unavailable)
    }

    @Test("ContextBehaviorPolicy maps categories and fullscreen state deterministically")
    func policyRulesAndFullscreenConstraints() {
        let policy = ContextBehaviorPolicy.default

        let devRule = policy.effectiveRule(for: DesktopContext(
            foregroundApplicationName: "Xcode",
            foregroundBundleIdentifier: "com.apple.dt.Xcode",
            contextCategory: .development
        ))
        #expect(devRule.wanderProbabilityMultiplier < 0.5)
        #expect(devRule.idleDurationMultiplier > 1.2)
        #expect(devRule.allowsAmbientCues == true)

        let commRule = policy.effectiveRule(for: DesktopContext(
            foregroundApplicationName: "Slack",
            foregroundBundleIdentifier: "com.tinyspeck.slackmacgap",
            contextCategory: .communication
        ))
        #expect(commRule.allowsWandering == false)
        #expect(commRule.allowsAmbientCues == false)

        let mediaRule = policy.effectiveRule(for: DesktopContext(
            foregroundApplicationName: "Spotify",
            foregroundBundleIdentifier: "com.spotify.client",
            contextCategory: .media
        ))
        #expect(mediaRule.wanderProbabilityMultiplier >= 1.0)
        #expect(mediaRule.allowsWandering == true)

        let fullscreenMedia = policy.effectiveRule(for: DesktopContext(
            foregroundApplicationName: "VLC",
            foregroundBundleIdentifier: "org.videolan.vlc",
            contextCategory: .media,
            isFullscreen: true
        ))
        #expect(fullscreenMedia.allowsWandering == false)
        #expect(fullscreenMedia.allowsAmbientCues == false)
        #expect(fullscreenMedia.wanderProbabilityMultiplier == 0.0)

        #expect(policy.effectiveRule(for: .unavailable) == .neutral)
    }

    @Test("EchoBehaviorController adapts resting and wandering to context without overriding user interaction")
    func behaviorControllerContextIntegrationAndInteractionPriority() {
        let screen = ScreenDescriptor(
            id: "primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850),
            isPrimary: true
        )

        var wanderTargets: [CGPoint] = []
        var behaviorEvents: [BehaviorEvent] = []
        let behaviorConfig = BehaviorConfiguration(
            minIdleDuration: 5.0,
            maxIdleDuration: 10.0,
            wanderProbability: 0.6
        )

        // roll = 0.25 (< 0.6 default wanderProbability, > 0.6 * 0.30 = 0.18 development threshold)
        let controller = EchoBehaviorController(
            configuration: behaviorConfig,
            contextPolicy: .default,
            personalityCoordinator: PersonalityCoordinator(
                configuration: PersonalityConfiguration(isEnabled: false)
            ),
            screenProvider: { [screen] },
            originProvider: { CGPoint(x: 500, y: 350) },
            wanderExecutor: { target in
                wanderTargets.append(target)
                return true
            },
            randomUnit: { 0.25 }
        )
        controller.onBehaviorEvent = { behaviorEvents.append($0) }
        controller.start()

        // 1. Unknown/default context permits wandering when roll 0.25 < 0.6
        #expect(controller.effectiveIdleIntervalRange == 5.0...10.0)
        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .wandering)
        #expect(wanderTargets.count == 1)

        // Return to resting
        controller.handleMovementEvent(.ended(outcome: .arrived(finalOrigin: wanderTargets[0])))
        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .resting)

        // 2. Switching to .development reduces wander probability (0.6 * 0.30 = 0.18 < 0.25) -> ambient cue only + longer idle range
        let devContext = DesktopContext(
            foregroundApplicationName: "Xcode",
            foregroundBundleIdentifier: "com.apple.dt.Xcode",
            contextCategory: .development
        )
        controller.handleContextEvent(.contextUpdated(devContext))
        #expect(controller.effectiveIdleIntervalRange == 8.0...16.0)
        behaviorEvents.removeAll()
        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .resting)
        #expect(wanderTargets.count == 1)
        #expect(behaviorEvents.contains(where: {
            if case .ambientCueTriggered = $0 { return true }
            return false
        }))

        // 3. Switching to .communication suppresses both wandering and distracting ambient cues
        let commContext = DesktopContext(
            foregroundApplicationName: "Zoom",
            foregroundBundleIdentifier: "us.zoom.xos",
            contextCategory: .communication
        )
        controller.handleContextEvent(.contextUpdated(commContext))
        behaviorEvents.removeAll()
        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .resting)
        #expect(!behaviorEvents.contains(where: {
            if case .ambientCueTriggered = $0 { return true }
            return false
        }))
        #expect(wanderTargets.count == 1)

        // 4. Context changes NEVER override active direct user interaction (.observing)
        controller.handleInteractionEvent(.hoverChanged(isHovering: true))
        #expect(controller.mode == .observing)
        let mediaContext = DesktopContext(
            foregroundApplicationName: "Spotify",
            foregroundBundleIdentifier: "com.spotify.client",
            contextCategory: .media
        )
        controller.handleContextEvent(.foregroundApplicationChanged(previous: commContext, current: mediaContext))
        #expect(controller.mode == .observing)
        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .observing)

        controller.shutdown()
    }
}
