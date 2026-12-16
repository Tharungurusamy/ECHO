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

@Suite("Milestone M3 — AppDelegate On-Trigger Tier 2 Screen OCR Integration Tests", .serialized)
struct EchoAppM3Tests {
    private static func makeSampleImage(text: String) throws -> CGImage {
        let width = 720
        let height = 180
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
            throw ScreenFrameCaptureError.captureFailed("CGContext allocation failed")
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
            throw ScreenFrameCaptureError.captureFailed("Failed to create fixture image")
        }
        return cgImage
    }

    @Test("AppDelegate.captureOnDemandTier2Context runs local Vision OCR, scrubs secrets, drops image buffer, and respects opt-in & denylist")
    @MainActor
    func appDelegateTier2ScreenOCREndToEnd() async throws {
        let suiteName = "com.echo.tests.m3.ocr.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-m3-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let tcc = InMemoryPerceptionTCCProvider(screenCaptureStatus: .granted)
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(
                bundleIdentifier: "com.apple.TextEdit",
                localizedName: "TextEdit",
                processIdentifier: 910
            )
        )
        let rawToken = "github_pat_" + "1234567890ABCDEFGHIJKLMNOP"
        let cgImage = try Self.makeSampleImage(text: "Screen Context Ready")
        let frame = CapturedScreenFrame(
            cgImage: cgImage,
            matchedWindowTitle: "Notes token \(rawToken)",
            sourceBundleIdentifier: "com.apple.TextEdit"
        )
        let capturer = MockScreenFrameCapturer(frameToReturn: frame)

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            perceptionTCCProvider: tcc,
            frontmostAppProvider: frontmost,
            screenFrameCapturer: capturer,
            localTextRecognizer: VisionTextRecognizer()
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        // Disabled by default -> Tier 2 capture blocked.
        if case .blocked(let decision) = await delegate.captureOnDemandTier2Context() {
            #expect(decision.blockReason == .tierDisabled(.tier2ScreenCapture))
            #expect(capturer.captureCallCount == 0)
        } else {
            Issue.record("Expected Tier 2 disabled by default")
        }

        // Enable Tier 2 via SettingsStore -> runs single-shot capture + real Vision OCR + redacts token.
        settingsStore.update { $0.isPerceptionTier2Enabled = true }

        guard case .captured(let snapshot) = await delegate.captureOnDemandTier2Context() else {
            Issue.record("Expected captured Tier 2 snapshot")
            return
        }
        #expect(capturer.captureCallCount == 1)
        #expect(frame.cgImage == nil)
        #expect(snapshot.appCategory == .productivity)
        #expect(snapshot.ocrText?.contains("Screen Context Ready") == true)
        #expect(snapshot.redactionCount >= 1)
        #expect(snapshot.windowTitle?.contains(rawToken) == false)

        // Switching frontmost app to Bitwarden blocks Tier 2 with zero capture calls.
        frontmost.setFrontmostApp(
            FrontmostAppDescriptor(bundleIdentifier: "com.bitwarden.desktop", localizedName: "Bitwarden", processIdentifier: 911)
        )
        if case .blocked(let decision) = await delegate.captureOnDemandTier2Context() {
            #expect(decision.blockReason == .denylistedApplication(bundleIdentifier: "com.bitwarden.desktop"))
            #expect(capturer.captureCallCount == 1)
        } else {
            Issue.record("Expected Bitwarden denylist block")
        }
    }
}
