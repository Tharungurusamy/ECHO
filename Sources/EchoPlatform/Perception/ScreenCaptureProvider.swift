import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

/// Bounded dimensions, character limits, and timeout settings for Tier 2 single-shot screen OCR (`PHASE-M M3`).
public struct ScreenCaptureConfiguration: Equatable, Sendable {
    public let maxWidth: Int
    public let maxHeight: Int
    public let maxExtractedCharacters: Int
    public let recognitionUsesLanguageCorrection: Bool
    public let captureTimeoutSeconds: TimeInterval

    public init(
        maxWidth: Int = 1920,
        maxHeight: Int = 1200,
        maxExtractedCharacters: Int = 4_000,
        recognitionUsesLanguageCorrection: Bool = true,
        captureTimeoutSeconds: TimeInterval = 2.0
    ) {
        self.maxWidth = min(max(maxWidth, 640), 3840)
        self.maxHeight = min(max(maxHeight, 480), 2400)
        self.maxExtractedCharacters = min(max(maxExtractedCharacters, 400), 12_000)
        self.recognitionUsesLanguageCorrection = recognitionUsesLanguageCorrection
        let safeTimeout = captureTimeoutSeconds.isFinite ? captureTimeoutSeconds : 2.0
        self.captureTimeoutSeconds = min(max(safeTimeout, 0.25), 8.0)
    }
}

/// Ephemeral in-memory frame returned by `ScreenFrameCapturing`; released immediately once OCR completes (`M3`).
public final class CapturedScreenFrame: @unchecked Sendable {
    public var cgImage: CGImage?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let matchedWindowTitle: String?
    public let sourceBundleIdentifier: String?

    public init(
        cgImage: CGImage,
        matchedWindowTitle: String? = nil,
        sourceBundleIdentifier: String? = nil
    ) {
        self.cgImage = cgImage
        self.pixelWidth = cgImage.width
        self.pixelHeight = cgImage.height
        self.matchedWindowTitle = matchedWindowTitle
        self.sourceBundleIdentifier = sourceBundleIdentifier
    }

    /// Explicitly drops the underlying CoreGraphics image buffer from volatile RAM.
    public func releaseImageBuffer() {
        cgImage = nil
    }
}

/// Errors emitted by `ScreenFrameCapturing` or `LocalTextRecognizing` (`PHASE-M M3`).
public enum ScreenFrameCaptureError: Error, Equatable, Sendable {
    case permissionDenied
    case noDisplayAvailable
    case blockedByDenylist(String)
    case timedOut
    case captureFailed(String)
}

/// Single-frame capture interface (`SCScreenshotManager` or deterministic fixture double; zero continuous streaming) (`M3`).
public protocol ScreenFrameCapturing: Sendable {
    func captureSingleFrame(
        preferredProcessID: pid_t?,
        denylist: PerceptionDenylist,
        configuration: ScreenCaptureConfiguration
    ) async throws -> CapturedScreenFrame
}

/// Local OCR recognizer interface (`VNRecognizeTextRequest` or test double) (`M3`).
public protocol LocalTextRecognizing: Sendable {
    func recognizeText(in image: CGImage, usesLanguageCorrection: Bool) async throws -> String
}

/// Single-shot on-demand `ScreenCaptureKit` capturer (`SCShareableContent` + `SCScreenshotManager`) (`M3`).
/// Never uses `SCStream` or continuous capture loops and excludes denylisted apps prior to rendering frames.
public final class SingleShotCapturer: ScreenFrameCapturing, @unchecked Sendable {
    public init() {}

    public func captureSingleFrame(
        preferredProcessID: pid_t?,
        denylist: PerceptionDenylist,
        configuration: ScreenCaptureConfiguration
    ) async throws -> CapturedScreenFrame {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenFrameCaptureError.permissionDenied
        }

        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = shareable.displays.first else {
            throw ScreenFrameCaptureError.noDisplayAvailable
        }

        // Check active matching window metadata BEFORE invoking SCScreenshotManager so private tabs never render pixels.
        let matchingWindow: SCWindow?
        if let preferredProcessID, preferredProcessID > 0 {
            matchingWindow = shareable.windows.first { win in
                win.isOnScreen
                    && win.owningApplication?.processID == preferredProcessID
                    && win.frame.width > 40
                    && win.frame.height > 40
            }
        } else {
            matchingWindow = shareable.windows.first { win in
                win.isOnScreen && win.windowLayer == 0 && win.frame.width > 40 && win.frame.height > 40
            }
        }

        let windowTitle = matchingWindow?.title
        let windowBundle = matchingWindow?.owningApplication?.bundleIdentifier
        if let blockReason = denylist.blockReason(bundleIdentifier: windowBundle, windowTitleHint: windowTitle) {
            throw ScreenFrameCaptureError.blockedByDenylist("\(blockReason)")
        }

        let excludedApps = shareable.applications.filter { app in
            denylist.blockReason(bundleIdentifier: app.bundleIdentifier, windowTitleHint: nil) != nil
        }

        let filter: SCContentFilter
        if let matchingWindow,
           denylist.blockReason(bundleIdentifier: matchingWindow.owningApplication?.bundleIdentifier, windowTitleHint: matchingWindow.title) == nil {
            filter = SCContentFilter(desktopIndependentWindow: matchingWindow)
        } else {
            filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        }

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = min(display.width, configuration.maxWidth)
        streamConfig.height = min(display.height, configuration.maxHeight)
        streamConfig.showsCursor = false

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: streamConfig)
        return CapturedScreenFrame(
            cgImage: cgImage,
            matchedWindowTitle: windowTitle,
            sourceBundleIdentifier: windowBundle
        )
    }
}

/// Local Apple `Vision` (`VNRecognizeTextRequest`) OCR processor operating strictly in volatile RAM (`M3`).
public final class VisionTextRecognizer: LocalTextRecognizing, @unchecked Sendable {
    private let ocrQueue = DispatchQueue(label: "com.echo.perception.vision-ocr", qos: .userInitiated)

    public init() {}

    public func recognizeText(in image: CGImage, usesLanguageCorrection: Bool) async throws -> String {
        let holder = UncheckedImageBox(image: image)
        return try await withCheckedThrowingContinuation { continuation in
            ocrQueue.async {
                do {
                    let extracted = try Self.runOCRInRAM(
                        image: holder.image,
                        usesLanguageCorrection: usesLanguageCorrection
                    )
                    continuation.resume(returning: extracted)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private struct UncheckedImageBox: @unchecked Sendable {
        let image: CGImage
    }

    private static func runOCRInRAM(image: CGImage, usesLanguageCorrection: Bool) throws -> String {
        try autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = usesLanguageCorrection
            request.minimumTextHeight = 0.01

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            // Sort top-to-bottom (higher boundingBox.midY comes first in Vision coordinates), then left-to-right.
            let sorted = observations.sorted { lhs, rhs in
                let dy = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
                if dy > 0.015 {
                    return lhs.boundingBox.midY > rhs.boundingBox.midY
                }
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }

            let lines = sorted.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return lines.joined(separator: "\n")
        }
    }
}

/// Deterministic mock capturer for headless tests (`M3`).
public final class MockScreenFrameCapturer: ScreenFrameCapturing, @unchecked Sendable {
    private let lock = NSLock()
    public var frameToReturn: CapturedScreenFrame?
    public var simulatedError: ScreenFrameCaptureError?
    public var simulatedDelayNs: UInt64 = 0
    public private(set) var captureCallCount: Int = 0

    public init(
        frameToReturn: CapturedScreenFrame? = nil,
        simulatedError: ScreenFrameCaptureError? = nil,
        simulatedDelayNs: UInt64 = 0
    ) {
        self.frameToReturn = frameToReturn
        self.simulatedError = simulatedError
        self.simulatedDelayNs = simulatedDelayNs
    }

    public func captureSingleFrame(
        preferredProcessID: pid_t?,
        denylist: PerceptionDenylist,
        configuration: ScreenCaptureConfiguration
    ) async throws -> CapturedScreenFrame {
        let (delay, err, frame) = lock.withLock {
            captureCallCount += 1
            return (simulatedDelayNs, simulatedError, frameToReturn)
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        if let err { throw err }
        guard let frame, frame.cgImage != nil else {
            throw ScreenFrameCaptureError.captureFailed("Mock frame missing image.")
        }
        if let blockReason = denylist.blockReason(
            bundleIdentifier: frame.sourceBundleIdentifier,
            windowTitleHint: frame.matchedWindowTitle
        ) {
            frame.releaseImageBuffer()
            throw ScreenFrameCaptureError.blockedByDenylist("\(blockReason)")
        }
        return frame
    }
}

/// Secret-redacted, RAM-only Tier 2 screen OCR snapshot (`PHASE-M M3`).
public struct Tier2ScreenContextSnapshot: Equatable, Codable, Sendable {
    public let bundleIdentifier: String?
    public let applicationName: String?
    public let appCategory: PerceptionAppCategory
    public let windowTitle: String?
    public let ocrText: String?
    public let redactionCount: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let ocrDurationMs: Double
    public let capturedAt: Date

    public init(
        bundleIdentifier: String?,
        applicationName: String?,
        appCategory: PerceptionAppCategory,
        windowTitle: String?,
        ocrText: String?,
        redactionCount: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        ocrDurationMs: Double,
        capturedAt: Date = Date()
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.appCategory = appCategory
        self.windowTitle = windowTitle
        self.ocrText = ocrText
        self.redactionCount = redactionCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.ocrDurationMs = ocrDurationMs
        self.capturedAt = capturedAt
    }
}

/// On-demand Tier 2 screen capture + local Vision OCR reader enforcing `PerceptionGate`, immediate RAM buffer cleanup, and `SecretRedactor` (`M3`).
public final class ScreenContextReader: @unchecked Sendable {
    public let configuration: ScreenCaptureConfiguration
    private let perceptionGate: PerceptionGate
    private let frontmostAppProvider: any FrontmostAppProviding
    private let frameCapturer: any ScreenFrameCapturing
    private let textRecognizer: any LocalTextRecognizing
    private let nowProvider: @Sendable () -> Date

    public init(
        configuration: ScreenCaptureConfiguration = ScreenCaptureConfiguration(),
        perceptionGate: PerceptionGate,
        frontmostAppProvider: any FrontmostAppProviding,
        frameCapturer: any ScreenFrameCapturing = SingleShotCapturer(),
        textRecognizer: any LocalTextRecognizing = VisionTextRecognizer(),
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.configuration = configuration
        self.perceptionGate = perceptionGate
        self.frontmostAppProvider = frontmostAppProvider
        self.frameCapturer = frameCapturer
        self.textRecognizer = textRecognizer
        self.nowProvider = nowProvider
    }

    /// Captures one still frame on explicit demand, runs local `Vision` OCR in RAM, drops pixels immediately, and scrubs secrets.
    public func captureScreenOCRContext() async -> PerceptionReadOutcome<Tier2ScreenContextSnapshot> {
        let frontmostApp = await frontmostAppProvider.currentFrontmostApplication()

        // 1. Pre-capture PerceptionGate & denylist enforcement (blocks before touching ScreenCaptureKit).
        let preDecision = perceptionGate.evaluate(
            tier: .tier2ScreenCapture,
            bundleIdentifier: frontmostApp?.bundleIdentifier,
            windowTitleHint: nil
        )
        guard preDecision.isAllowed else {
            return .blocked(preDecision)
        }

        let currentDenylist = PerceptionDenylist(customBundleIDs: perceptionGate.customDenylistBundleIDs)

        // 2. Single-shot capture under timeout guard (zero continuous SCStream).
        var frame: CapturedScreenFrame?
        defer {
            // Unconditionally release CoreGraphics pixel buffer reference on scope exit.
            frame?.releaseImageBuffer()
            frame = nil
        }

        do {
            frame = try await withCaptureTimeout(seconds: configuration.captureTimeoutSeconds) { [frameCapturer] in
                try await frameCapturer.captureSingleFrame(
                    preferredProcessID: frontmostApp?.processIdentifier,
                    denylist: currentDenylist,
                    configuration: self.configuration
                )
            }
        } catch let error as ScreenFrameCaptureError {
            return mapCaptureError(error)
        } catch {
            return .unavailable(error.localizedDescription)
        }

        guard let activeFrame = frame, let image = activeFrame.cgImage else {
            return .unavailable("Captured frame contained no image buffer.")
        }

        // 3. Post-metadata denylist check BEFORE OCR (guards private tabs revealed on SCWindow).
        let effectiveBundle = activeFrame.sourceBundleIdentifier ?? frontmostApp?.bundleIdentifier
        let postDecision = perceptionGate.evaluate(
            tier: .tier2ScreenCapture,
            bundleIdentifier: effectiveBundle,
            windowTitleHint: activeFrame.matchedWindowTitle
        )
        guard postDecision.isAllowed else {
            return .blocked(postDecision)
        }

        // 4. Run local Vision OCR cleanly inside RAM & drop CGImage right afterward.
        let clock = ContinuousClock()
        let startInstant = clock.now
        let rawOCR: String
        do {
            rawOCR = try await withCaptureTimeout(seconds: configuration.captureTimeoutSeconds) { [textRecognizer] in
                try await textRecognizer.recognizeText(
                    in: image,
                    usesLanguageCorrection: self.configuration.recognitionUsesLanguageCorrection
                )
            }
        } catch let error as ScreenFrameCaptureError {
            return mapCaptureError(error)
        } catch {
            return .unavailable("Local Vision OCR failed: \(error.localizedDescription)")
        }
        let elapsedDuration = clock.now - startInstant
        let ocrMs = Double(elapsedDuration.components.seconds) * 1000.0
            + Double(elapsedDuration.components.attoseconds) / 1_000_000_000_000_000.0

        let pixelW = activeFrame.pixelWidth
        let pixelH = activeFrame.pixelHeight
        let matchedTitle = activeFrame.matchedWindowTitle
        // Release CGImage before running regex/entropy redaction or building snapshot.
        activeFrame.releaseImageBuffer()
        frame = nil

        // 5. Truncate & scrub secrets before returning across EchoPlatform / EchoBridge boundaries.
        let cappedTitle = matchedTitle.flatMap { Self.cleanAndTruncate($0, maxCharacters: 160) }
        let cappedOCR = Self.cleanAndTruncate(rawOCR, maxCharacters: configuration.maxExtractedCharacters)

        let titleRedacted = cappedTitle.map { SecretRedactor.redact($0) }
        let ocrRedacted = cappedOCR.map { SecretRedactor.redact($0) }
        let totalRedactions = (titleRedacted?.redactionCount ?? 0) + (ocrRedacted?.redactionCount ?? 0)

        let category = AppContextProvider.classifyCategory(
            bundleIdentifier: effectiveBundle,
            localizedName: frontmostApp?.localizedName
        )

        return .captured(
            Tier2ScreenContextSnapshot(
                bundleIdentifier: effectiveBundle?.lowercased(),
                applicationName: frontmostApp?.localizedName,
                appCategory: category,
                windowTitle: titleRedacted?.sanitizedText,
                ocrText: ocrRedacted?.sanitizedText,
                redactionCount: totalRedactions,
                pixelWidth: pixelW,
                pixelHeight: pixelH,
                ocrDurationMs: ocrMs,
                capturedAt: nowProvider()
            )
        )
    }

    private func mapCaptureError(_ error: ScreenFrameCaptureError) -> PerceptionReadOutcome<Tier2ScreenContextSnapshot> {
        switch error {
        case .permissionDenied:
            let url = perceptionGate.systemSettingsURL(for: .tier2ScreenCapture)
            let decision = PerceptionGateDecision(
                isAllowed: false,
                tier: .tier2ScreenCapture,
                blockReason: .permissionDenied(
                    tier: .tier2ScreenCapture,
                    guidance: "macOS Screen Recording permission is required. Enable ECHO in System Settings → Privacy & Security → Screen Recording.",
                    settingsURL: url
                ),
                userGuidance: "macOS Screen Recording permission is required.",
                settingsURL: url
            )
            return .blocked(decision)
        case .blockedByDenylist(let reason):
            let decision = PerceptionGateDecision(
                isAllowed: false,
                tier: .tier2ScreenCapture,
                blockReason: .denylistedApplication(bundleIdentifier: reason),
                userGuidance: "Screen capture aborted by privacy denylist.",
                settingsURL: nil
            )
            return .blocked(decision)
        case .noDisplayAvailable:
            return .unavailable("No active display available for single-shot capture.")
        case .timedOut:
            return .timedOut
        case .captureFailed(let message):
            return .unavailable(message)
        }
    }

    private func withCaptureTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw ScreenFrameCaptureError.timedOut
            }
            guard let result = try await group.next() else {
                throw ScreenFrameCaptureError.timedOut
            }
            group.cancelAll()
            return result
        }
    }

    private static func cleanAndTruncate(_ raw: String, maxCharacters: Int) -> String? {
        let cleaned = raw
            .replacingOccurrences(of: "\u{0000}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count <= maxCharacters {
            return cleaned
        }
        return String(cleaned.prefix(maxCharacters))
    }

    /// Captures, crops/downscales in RAM, and JPEG-encodes a single frame ONLY when both
    /// user Settings multimodal opt-in AND per-request consent are explicitly granted (`PHASE-M M4`).
    public func captureConsentedMultimodalImage(
        settingsOptInEnabled: Bool,
        perRequestConsent: Bool,
        cropNormalizedRect: CGRect? = nil,
        maxDimension: Int = 1024,
        jpegQuality: Double = 0.72
    ) async -> PerceptionReadOutcome<Tier2MultimodalImagePayload> {
        guard settingsOptInEnabled else {
            return .blocked(
                PerceptionGateDecision(
                    isAllowed: false,
                    tier: .tier2ScreenCapture,
                    blockReason: .multimodalConsentRequired,
                    userGuidance: "Enable multimodal screen image queries in Settings → Perception first.",
                    settingsURL: nil
                )
            )
        }
        guard perRequestConsent else {
            return .blocked(
                PerceptionGateDecision(
                    isAllowed: false,
                    tier: .tier2ScreenCapture,
                    blockReason: .multimodalConsentRequired,
                    userGuidance: "Multimodal screen image attachment requires explicit per-request confirmation.",
                    settingsURL: nil
                )
            )
        }

        let frontmostApp = await frontmostAppProvider.currentFrontmostApplication()
        let initialDecision = perceptionGate.evaluate(
            tier: .tier2ScreenCapture,
            bundleIdentifier: frontmostApp?.bundleIdentifier,
            windowTitleHint: nil
        )
        guard initialDecision.isAllowed else {
            return .blocked(initialDecision)
        }

        let currentDenylist = PerceptionDenylist(customBundleIDs: perceptionGate.customDenylistBundleIDs)
        var frame: CapturedScreenFrame?
        defer {
            frame?.releaseImageBuffer()
            frame = nil
        }

        do {
            frame = try await withCaptureTimeout(seconds: configuration.captureTimeoutSeconds) { [frameCapturer] in
                try await frameCapturer.captureSingleFrame(
                    preferredProcessID: frontmostApp?.processIdentifier,
                    denylist: currentDenylist,
                    configuration: self.configuration
                )
            }
        } catch let captureError as ScreenFrameCaptureError {
            return mapMultimodalCaptureError(captureError)
        } catch {
            return .unavailable("Multimodal screen capture failed: \(error.localizedDescription)")
        }

        guard let activeFrame = frame, let cgImage = activeFrame.cgImage else {
            return .unavailable("Captured frame has no image buffer.")
        }

        let effectiveBundle = activeFrame.sourceBundleIdentifier ?? frontmostApp?.bundleIdentifier
        let postDecision = perceptionGate.evaluate(
            tier: .tier2ScreenCapture,
            bundleIdentifier: effectiveBundle,
            windowTitleHint: activeFrame.matchedWindowTitle
        )
        guard postDecision.isAllowed else {
            return .blocked(postDecision)
        }

        let encodedResult = Self.encodeCroppedDownscaledJPEGInRAM(
            cgImage: cgImage,
            cropNormalizedRect: cropNormalizedRect,
            maxDimension: max(256, min(maxDimension, 1600)),
            jpegQuality: min(max(jpegQuality.isFinite ? jpegQuality : 0.72, 0.35), 0.90)
        )
        activeFrame.releaseImageBuffer()
        frame = nil

        guard let encodedResult else {
            return .unavailable("Failed to encode in-RAM JPEG frame.")
        }

        let category = AppContextProvider.classifyCategory(
            bundleIdentifier: effectiveBundle,
            localizedName: frontmostApp?.localizedName
        )

        return .captured(
            Tier2MultimodalImagePayload(
                mimeType: "image/jpeg",
                base64Data: encodedResult.data.base64EncodedString(),
                pixelWidth: encodedResult.width,
                pixelHeight: encodedResult.height,
                byteCount: encodedResult.data.length,
                bundleIdentifier: effectiveBundle?.lowercased(),
                applicationName: frontmostApp?.localizedName,
                appCategory: category,
                capturedAt: nowProvider()
            )
        )
    }

    private func mapMultimodalCaptureError(_ error: ScreenFrameCaptureError) -> PerceptionReadOutcome<Tier2MultimodalImagePayload> {
        switch mapCaptureError(error) {
        case .captured:
            return .unavailable("Unexpected state")
        case .blocked(let decision):
            return .blocked(decision)
        case .unavailable(let reason):
            return .unavailable(reason)
        case .timedOut:
            return .timedOut
        }
    }

    private static func encodeCroppedDownscaledJPEGInRAM(
        cgImage: CGImage,
        cropNormalizedRect: CGRect?,
        maxDimension: Int,
        jpegQuality: Double
    ) -> (data: NSData, width: Int, height: Int)? {
        autoreleasepool {
            var workingImage: CGImage? = cgImage
            if let crop = cropNormalizedRect {
                let normX = min(max(crop.origin.x, 0.0), 0.95)
                let normY = min(max(crop.origin.y, 0.0), 0.95)
                let normW = min(max(crop.size.width, 0.05), 1.0 - normX)
                let normH = min(max(crop.size.height, 0.05), 1.0 - normY)
                let pixelRect = CGRect(
                    x: floor(normX * Double(cgImage.width)),
                    y: floor(normY * Double(cgImage.height)),
                    width: max(1.0, floor(normW * Double(cgImage.width))),
                    height: max(1.0, floor(normH * Double(cgImage.height)))
                )
                if let cropped = cgImage.cropping(to: pixelRect) {
                    workingImage = cropped
                }
            }

            guard let source = workingImage else { return nil }
            let srcW = max(1, source.width)
            let srcH = max(1, source.height)
            let longest = max(srcW, srcH)
            let targetImage: CGImage
            if longest > maxDimension {
                let scale = Double(maxDimension) / Double(longest)
                let dstW = max(1, Int((Double(srcW) * scale).rounded()))
                let dstH = max(1, Int((Double(srcH) * scale).rounded()))
                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(
                          data: nil,
                          width: dstW,
                          height: dstH,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return nil
                }
                context.interpolationQuality = .medium
                context.draw(source, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
                guard let scaled = context.makeImage() else { return nil }
                targetImage = scaled
            } else {
                targetImage = source
            }
            workingImage = nil

            let mutableData = CFDataCreateMutable(kCFAllocatorDefault, 0)
            guard let mutableData,
                  let destination = CGImageDestinationCreateWithData(
                      mutableData,
                      UTType.jpeg.identifier as CFString,
                      1,
                      nil
                  ) else {
                return nil
            }
            let props: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: jpegQuality
            ]
            CGImageDestinationAddImage(destination, targetImage, props as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                return nil
            }
            let outWidth = targetImage.width
            let outHeight = targetImage.height
            return (data: mutableData as NSData, width: outWidth, height: outHeight)
        }
    }
}

/// Strictly opt-in, cropped/downscaled RAM JPEG attachment for multimodal Tier 2 queries (`PHASE-M M4`).
public struct Tier2MultimodalImagePayload: Equatable, Sendable {
    public let mimeType: String
    public let base64Data: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let byteCount: Int
    public let bundleIdentifier: String?
    public let applicationName: String?
    public let appCategory: PerceptionAppCategory
    public let capturedAt: Date

    public init(
        mimeType: String,
        base64Data: String,
        pixelWidth: Int,
        pixelHeight: Int,
        byteCount: Int,
        bundleIdentifier: String?,
        applicationName: String?,
        appCategory: PerceptionAppCategory,
        capturedAt: Date
    ) {
        self.mimeType = mimeType
        self.base64Data = base64Data
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.appCategory = appCategory
        self.capturedAt = capturedAt
    }
}
