import CoreGraphics
import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone M4 — Multimodal Consent RAM Capture & Privacy Audit Log Tests")
struct PerceptionMultimodalAndAuditM4Tests {
    private static func makeGradientCGImage(width: Int = 1200, height: Int = 800) throws -> CGImage {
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
        ctx.setFillColor(red: 0.15, green: 0.45, blue: 0.85, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 0.95, green: 0.80, blue: 0.25, alpha: 1.0)
        ctx.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let image = ctx.makeImage() else {
            throw ScreenFrameCaptureError.captureFailed("CGContext.makeImage failed")
        }
        return image
    }

    @Test("Multimodal JPEG capture requires BOTH Settings opt-in and per-request consent")
    func multimodalRequiresDualConsent() async throws {
        let tcc = InMemoryPerceptionTCCProvider(screenCaptureStatus: .granted)
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(isTier0Enabled: true, isTier1AccessibilityEnabled: true, isTier2ScreenCaptureEnabled: true),
            tccProvider: tcc
        )
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(bundleIdentifier: "com.apple.Safari", localizedName: "Safari", processIdentifier: 44)
        )
        let frame = CapturedScreenFrame(
            cgImage: try Self.makeGradientCGImage(),
            matchedWindowTitle: "Swift Documentation",
            sourceBundleIdentifier: "com.apple.Safari"
        )
        let capturer = MockScreenFrameCapturer(frameToReturn: frame)
        let reader = ScreenContextReader(
            perceptionGate: gate,
            frontmostAppProvider: frontmost,
            frameCapturer: capturer,
            textRecognizer: VisionTextRecognizer()
        )

        // 1. Settings opt-in disabled, per-request true -> blocked BEFORE capture.
        let blockedNoSetting = await reader.captureConsentedMultimodalImage(
            settingsOptInEnabled: false,
            perRequestConsent: true
        )
        guard case .blocked(let decision1) = blockedNoSetting else {
            Issue.record("Expected block when Settings multimodal opt-in is false")
            return
        }
        #expect(decision1.blockReason == .multimodalConsentRequired)
        #expect(capturer.captureCallCount == 0)

        // 2. Settings opt-in enabled, per-request false -> blocked BEFORE capture.
        let blockedNoPrompt = await reader.captureConsentedMultimodalImage(
            settingsOptInEnabled: true,
            perRequestConsent: false
        )
        guard case .blocked(let decision2) = blockedNoPrompt else {
            Issue.record("Expected block when per-request consent is false")
            return
        }
        #expect(decision2.blockReason == .multimodalConsentRequired)
        #expect(capturer.captureCallCount == 0)
    }

    @Test("Consented multimodal capture crops, downscales in RAM to valid JPEG, drops pixel buffer, writes 0 temp files, and blocks denylist")
    func consentedMultimodalRAMOnlyAndDenylistBlock() async throws {
        let tcc = InMemoryPerceptionTCCProvider(screenCaptureStatus: .granted)
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(isTier0Enabled: true, isTier1AccessibilityEnabled: true, isTier2ScreenCaptureEnabled: true),
            tccProvider: tcc
        )
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(bundleIdentifier: "com.apple.dt.Xcode", localizedName: "Xcode", processIdentifier: 77)
        )
        let frame = CapturedScreenFrame(
            cgImage: try Self.makeGradientCGImage(width: 1200, height: 800),
            matchedWindowTitle: "Project.swift",
            sourceBundleIdentifier: "com.apple.dt.Xcode"
        )
        let capturer = MockScreenFrameCapturer(frameToReturn: frame)
        let reader = ScreenContextReader(
            perceptionGate: gate,
            frontmostAppProvider: frontmost,
            frameCapturer: capturer,
            textRecognizer: VisionTextRecognizer()
        )

        let tmpBefore = Set((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])

        let outcome = await reader.captureConsentedMultimodalImage(
            settingsOptInEnabled: true,
            perRequestConsent: true,
            cropNormalizedRect: CGRect(x: 0.25, y: 0.25, width: 0.50, height: 0.50),
            maxDimension: 300,
            jpegQuality: 0.70
        )
        let tmpAfter = Set((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
        #expect(tmpBefore == tmpAfter)
        #expect(frame.cgImage == nil)

        guard case .captured(let payload) = outcome else {
            Issue.record("Expected multimodal capture to succeed, got \(outcome)")
            return
        }
        #expect(payload.mimeType == "image/jpeg")
        #expect(payload.pixelWidth <= 300)
        #expect(payload.pixelHeight <= 300)
        #expect(payload.byteCount > 100)
        let rawBytes = try #require(Data(base64Encoded: payload.base64Data))
        #expect(rawBytes.prefix(2) == Data([0xFF, 0xD8]))

        // Switching to a private browser tab must abort and release CGImage immediately.
        let secretFrame = CapturedScreenFrame(
            cgImage: try Self.makeGradientCGImage(width: 400, height: 300),
            matchedWindowTitle: "Chase Online — Private Browsing",
            sourceBundleIdentifier: "com.apple.Safari"
        )
        frontmost.setFrontmostApp(
            FrontmostAppDescriptor(bundleIdentifier: "com.apple.Safari", localizedName: "Safari", processIdentifier: 88)
        )
        capturer.frameToReturn = secretFrame

        let blocked = await reader.captureConsentedMultimodalImage(
            settingsOptInEnabled: true,
            perRequestConsent: true
        )
        guard case .blocked = blocked else {
            Issue.record("Expected private tab multimodal capture to block")
            return
        }
        #expect(secretFrame.cgImage == nil)
    }

    @Test("PerceptionPrivacyAuditLog enforces 0600 permissions, bounded size, secret scrubbing, and zero raw screen text")
    func privacyAuditLogBoundsAndZeroRawText() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-m4-audit-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let fileURL = dir.appendingPathComponent("audit.jsonl")
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = PerceptionPrivacyAuditLog(storageURL: fileURL, maxEntries: 15)
        let rawToken = "sk-" + "proj-SecretAuditLeak999999999999"
        for i in 0..<20 {
            log.record(
                PerceptionAuditEntry(
                    tier: .tier2ScreenCapture,
                    appName: "Xcode \(rawToken) #\(i)",
                    bundleIdentifier: "COM.APPLE.DT.XCODE",
                    outcome: .captured,
                    usedMultimodalImage: i % 2 == 0,
                    redactionCount: 3
                )
            )
        }

        let recent = log.recentEntries(limit: 50)
        #expect(recent.count == 15)
        #expect(recent.first?.bundleIdentifier == "com.apple.dt.xcode")
        #expect(recent.first?.redactionCount == 3)

        let rawDisk = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(!rawDisk.contains("SecretAuditLeak999999999999"))
        #expect(!rawDisk.contains("ocr_text"))
        #expect(!rawDisk.contains("window_title"))

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #expect((fileAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let reloaded = PerceptionPrivacyAuditLog(storageURL: fileURL, maxEntries: 15)
        #expect(reloaded.recentEntries(limit: 50).count == 15)
    }
}
