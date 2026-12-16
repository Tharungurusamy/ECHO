import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import EchoPlatform

private final class SpyTextRecognizer: LocalTextRecognizing, @unchecked Sendable {
    private let lock = NSLock()
    public private(set) var invocationCount: Int = 0
    public var simulatedDelayNs: UInt64 = 0
    public var textToReturn: String

    init(textToReturn: String = "Spy OCR text", simulatedDelayNs: UInt64 = 0) {
        self.textToReturn = textToReturn
        self.simulatedDelayNs = simulatedDelayNs
    }

    func recognizeText(in image: CGImage, usesLanguageCorrection: Bool) async throws -> String {
        let (delay, text) = lock.withLock {
            invocationCount += 1
            return (simulatedDelayNs, textToReturn)
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        return text
    }
}

@Suite("Milestone M3 — SingleShot ScreenCaptureKit, Local Vision OCR & Ephemeral RAM Buffer Tests")
struct PerceptionScreenOCRM3Tests {
    private static func renderFixtureCGImage(lines: [String], width: Int = 900, height: Int = 260) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ScreenFrameCaptureError.captureFailed("Could not allocate CGContext.")
        }

        context.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.textMatrix = .identity

        let font = CTFontCreateWithName("Helvetica" as CFString, 28.0, nil)
        let blackColor = CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)

        var y: CGFloat = CGFloat(height) - 60.0
        for line in lines {
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: blackColor
            ]
            if let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, line as CFString, attrs as CFDictionary) {
                let ctLine = CTLineCreateWithAttributedString(attrStr)
                context.textPosition = CGPoint(x: 32.0, y: y)
                CTLineDraw(ctLine, context)
            }
            y -= 56.0
        }

        guard let cgImage = context.makeImage() else {
            throw ScreenFrameCaptureError.captureFailed("Failed to materialize CGImage.")
        }
        return cgImage
    }

    @Test("VisionTextRecognizer extracts clean fixture text in volatile RAM on Apple Silicon, scrubs secrets, releases CGImage, and writes 0 temp files")
    func localVisionOCRFixtureScrubbingAndZeroTempDiskWrites() async throws {
        let secret = "sk-" + "proj-VisionSecret1234567890abcdef"
        let cgImage = try Self.renderFixtureCGImage(lines: [
            "ECHO Build Verification Passed",
            "api_key=\(secret)"
        ])
        let frame = CapturedScreenFrame(
            cgImage: cgImage,
            matchedWindowTitle: "Build Log — Xcode",
            sourceBundleIdentifier: "com.apple.dt.Xcode"
        )

        let tcc = InMemoryPerceptionTCCProvider(screenCaptureStatus: .granted)
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(isTier0Enabled: true, isTier1AccessibilityEnabled: false, isTier2ScreenCaptureEnabled: true),
            tccProvider: tcc
        )
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(bundleIdentifier: "com.apple.dt.Xcode", localizedName: "Xcode", processIdentifier: 700)
        )
        let capturer = MockScreenFrameCapturer(frameToReturn: frame)
        let reader = ScreenContextReader(
            configuration: ScreenCaptureConfiguration(captureTimeoutSeconds: 4.0),
            perceptionGate: gate,
            frontmostAppProvider: frontmost,
            frameCapturer: capturer,
            textRecognizer: VisionTextRecognizer()
        )

        let tempSnapshotBefore = Set(
            (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        )

        let outcome = await reader.captureScreenOCRContext()
        let tempSnapshotAfter = Set(
            (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        )

        // Zero temp image files written to temporaryDirectory.
        #expect(tempSnapshotAfter == tempSnapshotBefore)
        // Ephemeral CGImage reference released immediately upon OCR completion.
        #expect(frame.cgImage == nil)

        guard case .captured(let snapshot) = outcome else {
            Issue.record("Expected captured Tier 2 snapshot, got \(outcome)")
            return
        }
        #expect(snapshot.pixelWidth == 900)
        #expect(snapshot.pixelHeight == 260)
        #expect(snapshot.ocrDurationMs > 0.0 && snapshot.ocrDurationMs < 4000.0)
        #expect(snapshot.ocrText?.contains("ECHO Build Verification") == true)
        #expect(snapshot.redactionCount >= 1)
        #expect(snapshot.ocrText?.contains(secret) == false)
        #expect(snapshot.ocrText?.contains("[REDACTED_SECRET]") == true)
    }

    @Test("ScreenContextReader enforces PerceptionGate, aborts before OCR on Private Browsing SCWindow, and enforces timeout")
    func tier2GatePrivateWindowAbortAndTimeout() async throws {
        let dummyImage = try Self.renderFixtureCGImage(lines: ["Private Tab Balance"])
        let privateFrame = CapturedScreenFrame(
            cgImage: dummyImage,
            matchedWindowTitle: "Safari — Private Browsing",
            sourceBundleIdentifier: "com.apple.Safari"
        )
        let capturer = MockScreenFrameCapturer(frameToReturn: privateFrame)
        let spyOCR = SpyTextRecognizer()

        let tcc = InMemoryPerceptionTCCProvider(screenCaptureStatus: .denied)
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(isTier2ScreenCaptureEnabled: false),
            tccProvider: tcc
        )
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(bundleIdentifier: "com.apple.Safari", localizedName: "Safari", processIdentifier: 800)
        )
        let reader = ScreenContextReader(
            configuration: ScreenCaptureConfiguration(captureTimeoutSeconds: 0.25),
            perceptionGate: gate,
            frontmostAppProvider: frontmost,
            frameCapturer: capturer,
            textRecognizer: spyOCR
        )

        // 1. Tier 2 disabled -> blocks immediately without calling capturer or OCR.
        if case .blocked(let decision) = await reader.captureScreenOCRContext() {
            #expect(decision.blockReason == .tierDisabled(.tier2ScreenCapture))
            #expect(capturer.captureCallCount == 0)
            #expect(spyOCR.invocationCount == 0)
        } else {
            Issue.record("Expected tierDisabled block")
        }

        // 2. Tier 2 enabled but TCC denied -> blocks without calling capturer or OCR.
        gate.updatePolicy(PerceptionTierPolicy(isTier2ScreenCaptureEnabled: true))
        if case .blocked(let decision) = await reader.captureScreenOCRContext() {
            if case .permissionDenied = decision.blockReason {
                // expected
            } else {
                Issue.record("Expected permissionDenied block")
            }
            #expect(capturer.captureCallCount == 0)
        } else {
            Issue.record("Expected TCC block")
        }

        // 3. Grant TCC + Safari Private Browsing SCWindow -> aborts BEFORE OCR and releases frame buffer!
        tcc.setStatus(.granted, for: .tier2ScreenCapture)
        if case .blocked = await reader.captureScreenOCRContext() {
            #expect(spyOCR.invocationCount == 0)
            #expect(privateFrame.cgImage == nil)
        } else {
            Issue.record("Expected Private Browsing block before OCR")
        }

        // 4. Timeout on slow capture/OCR resolves cleanly to .timedOut and drops CGImage.
        let slowImage = try Self.renderFixtureCGImage(lines: ["Slow Frame"])
        let slowFrame = CapturedScreenFrame(cgImage: slowImage, matchedWindowTitle: "Notes", sourceBundleIdentifier: "com.apple.Notes")
        frontmost.setFrontmostApp(FrontmostAppDescriptor(bundleIdentifier: "com.apple.Notes", localizedName: "Notes", processIdentifier: 801))
        capturer.frameToReturn = slowFrame
        spyOCR.simulatedDelayNs = 500_000_000

        let timedOutOutcome = await reader.captureScreenOCRContext()
        #expect(timedOutOutcome == .timedOut)
        #expect(slowFrame.cgImage == nil)
    }
}
