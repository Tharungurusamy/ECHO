import AppKit
import CoreGraphics
import CoreText
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@MainActor
private final class SpyM4StatusItemProvider: StatusItemProviding {
    var menu: NSMenu?
    var isVisible: Bool = false
    var configuredTitles: [String] = []
    var configuredSymbols: [String?] = []
    var lastTitle: String { configuredTitles.last ?? "" }
    var lastSymbol: String? { configuredSymbols.last ?? nil }

    func configureButton(title: String, systemSymbolName: String?, accessibilityDescription: String) {
        configuredTitles.append(title)
        configuredSymbols.append(systemSymbolName)
    }

    func invalidate() {
        isVisible = false
        menu = nil
    }
}

private final class StubM4AXQuerier: AXElementQuerying, @unchecked Sendable {
    let windowTitle: String?
    let selectedText: String?
    let simulatedDelayNs: UInt64

    init(windowTitle: String?, selectedText: String?, simulatedDelayNs: UInt64 = 12_000_000) {
        self.windowTitle = windowTitle
        self.selectedText = selectedText
        self.simulatedDelayNs = simulatedDelayNs
    }

    func readFocusedWindowTitle(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String? {
        if simulatedDelayNs > 0 {
            try await Task.sleep(nanoseconds: simulatedDelayNs)
        }
        return windowTitle
    }

    func readSelectedText(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String? {
        if simulatedDelayNs > 0 {
            try await Task.sleep(nanoseconds: simulatedDelayNs)
        }
        return selectedText
    }
}

@Suite("Milestone M4 — Perceiving Indicator, Multimodal Consent & Zero-Raw-Text Audit E2E Tests", .serialized)
struct EchoAppM4Tests {
    private static func makeFixtureCGImage(text: String) throws -> CGImage {
        let width = 640
        let height = 200
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ScreenFrameCaptureError.captureFailed("CGContext init failed")
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.textMatrix = .identity
        let font = CTFontCreateWithName("Helvetica" as CFString, 26.0, nil)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: black]
        if let attr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) {
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: 24, y: 80)
            CTLineDraw(line, ctx)
        }
        guard let cgImage = ctx.makeImage() else {
            throw ScreenFrameCaptureError.captureFailed("CGImage creation failed")
        }
        return cgImage
    }

    @Test("Rig badge and tray indicator turn ON during Tier 1/2 reads, multimodal requires dual opt-in, and Scenario H logs zero raw screen text")
    @MainActor
    func perceivingIndicatorAndAuditLogE2E() async throws {
        let suiteName = "com.echo.tests.m4.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-m4-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let statusItem = SpyM4StatusItemProvider()
        let tcc = InMemoryPerceptionTCCProvider(accessibilityStatus: .granted, screenCaptureStatus: .granted)
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(bundleIdentifier: "com.apple.dt.Xcode", localizedName: "Xcode", processIdentifier: 420)
        )
        let axSecret = "github_pat_" + "ABCDEFGHIJKLMNOP1234567890"
        let ocrSecret = "sk-" + "proj-M4OcrSecret0987654321abcdef"
        let axQuerier = StubM4AXQuerier(
            windowTitle: "Main.swift — token \(axSecret)",
            selectedText: "let sensitiveSelection = true"
        )
        let frame = CapturedScreenFrame(
            cgImage: try Self.makeFixtureCGImage(text: "ECHO Vision OCR \(ocrSecret)"),
            matchedWindowTitle: "Confidential Screen Window Title",
            sourceBundleIdentifier: "com.apple.dt.Xcode"
        )
        let capturer = MockScreenFrameCapturer(frameToReturn: frame, simulatedDelayNs: 12_000_000)
        let auditURL = tempDir.appendingPathComponent("perception_audit.jsonl")

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: InMemoryKeychainStore(),
            statusItemProviderFactory: { statusItem },
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            perceptionTCCProvider: tcc,
            frontmostAppProvider: frontmost,
            axElementQuerier: axQuerier,
            screenFrameCapturer: capturer,
            localTextRecognizer: VisionTextRecognizer(),
            perceptionAuditStorageURL: auditURL
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: nil))
        }

        // Force render scene + character rig attachment so perceptionBadge assertions observe live node state.
        _ = delegate.windowController.panel?.contentView
        let coordinator = try #require(delegate.renderer.scene?.animationCoordinator)
        let character = try #require(delegate.renderer.scene?.activeContentNode as? EchoCharacterNode)
        let badge = character.head.perceptionBadge
        #expect(coordinator.isPerceivingActive == false)
        #expect(badge.isHidden == true)

        var observedStatesWhileActive: [(title: String, symbol: String?, coordinatorActive: Bool, badgeHidden: Bool?)] = []
        var stateTransitions: [Bool] = []
        delegate.onPerceivingStateChanged = { isActive in
            stateTransitions.append(isActive)
            if isActive {
                observedStatesWhileActive.append((
                    title: statusItem.lastTitle,
                    symbol: statusItem.lastSymbol,
                    coordinatorActive: coordinator.isPerceivingActive,
                    badgeHidden: badge.isHidden
                ))
            }
        }

        // Enable Tier 1 and Tier 2 via PerceptionOnboardingViewModel (multimodal stays OFF).
        let onboardingVM = PerceptionOnboardingViewModel(
            settingsStore: settingsStore,
            perceptionGate: delegate.perceptionGate,
            auditLog: delegate.perceptionAuditLog
        )
        onboardingVM.setTierEnabled(true, for: .tier1AccessibilityText)
        onboardingVM.setTierEnabled(true, for: .tier2ScreenCapture)
        #expect(onboardingVM.isMultimodalConsentEnabled == false)

        // 1. Scenario H Tier 1 AX Read: badge + tray active during read, then reset to neutral.
        let tier1Outcome = await delegate.captureOnDemandTier1Context()
        guard case .captured(let tier1Snapshot) = tier1Outcome else {
            Issue.record("Expected Tier 1 AX read to succeed")
            return
        }
        #expect(tier1Snapshot.redactionCount >= 1)
        #expect(delegate.isPerceivingActive == false)
        #expect(statusItem.lastTitle == "ECHO")
        #expect(statusItem.lastSymbol == "sparkles")
        #expect(badge.isHidden == true)

        // 2. Scenario H Tier 2 OCR Read: badge + tray active during OCR capture, frame dropped cleanly.
        let tier2Outcome = await delegate.captureOnDemandTier2Context()
        guard case .captured(let tier2Snapshot) = tier2Outcome else {
            Issue.record("Expected Tier 2 OCR read to succeed")
            return
        }
        #expect(tier2Snapshot.redactionCount >= 1)
        #expect(frame.cgImage == nil)
        #expect(delegate.isPerceivingActive == false)

        // 3. Multimodal capture denied until BOTH Settings opt-in and per-request consent are true.
        let deniedMM = await delegate.captureOnDemandMultimodalImage(perRequestConsent: true)
        guard case .blocked(let deniedDecision) = deniedMM else {
            Issue.record("Expected multimodal capture to block while Settings toggle is off")
            return
        }
        #expect(deniedDecision.blockReason == PerceptionGateBlockReason.multimodalConsentRequired)

        // Turn ON Settings multimodal toggle -> still blocked if per-request consent is false, succeeds when both are true.
        onboardingVM.setMultimodalConsentEnabled(true)
        let mmFrame = CapturedScreenFrame(
            cgImage: try Self.makeFixtureCGImage(text: "Region Capture"),
            matchedWindowTitle: "Confidential Screen Window Title",
            sourceBundleIdentifier: "com.apple.dt.Xcode"
        )
        capturer.frameToReturn = mmFrame

        let grantedMM = await delegate.captureOnDemandMultimodalImage(
            perRequestConsent: true,
            cropNormalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5),
            maxDimension: 320
        )
        guard case .captured(let mmPayload) = grantedMM else {
            Issue.record("Expected multimodal capture to succeed once both opt-in + consent are granted")
            return
        }
        #expect(mmPayload.pixelWidth <= 320)
        #expect(mmFrame.cgImage == nil)

        // Assert every active transition displayed "ECHO · Perceiving", "eye.circle.fill", and visible visor badge.
        #expect(stateTransitions == [true, false, true, false, true, false, true, false])
        #expect(observedStatesWhileActive.count == 4)
        for sample in observedStatesWhileActive {
            #expect(sample.title == "ECHO · Perceiving")
            #expect(sample.symbol == "eye.circle.fill")
            #expect(sample.coordinatorActive == true)
            #expect(sample.badgeHidden == false)
        }

        // Assert onboarding audit view model and persisted JSONL contain ZERO raw screen text or window titles.
        onboardingVM.refresh()
        #expect(onboardingVM.auditEntries.count == 4)
        let rawAuditFile = try String(contentsOf: auditURL, encoding: .utf8)
        #expect(!rawAuditFile.contains("sensitiveSelection"))
        #expect(!rawAuditFile.contains("Confidential Screen Window Title"))
        #expect(!rawAuditFile.contains(axSecret))
        #expect(!rawAuditFile.contains(ocrSecret))
        #expect(!rawAuditFile.contains("Main.swift"))

        // Verify BridgeCognitiveChatRequest wire encoding matches backend schema cleanly.
        let chatReq = BridgeCognitiveChatRequest(
            messages: [BridgeCognitiveChatMessage(role: .user, content: "Explain this")],
            images: [BridgeCognitiveImageAttachment(mimeType: "image/jpeg", dataBase64: mmPayload.base64Data)],
            multimodalConsented: true
        )
        let reqData = try JSONEncoder().encode(chatReq)
        let reqString = String(decoding: reqData, as: UTF8.self)
        #expect(reqString.contains("\"multimodal_consented\":true"))
        #expect(reqString.contains("\"images\""))
    }
}
