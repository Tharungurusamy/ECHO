import Foundation

/// High-level semantic category of the active foreground macOS application (`PHASE-M M2`, isolated in `EchoPlatform`).
public enum PerceptionAppCategory: String, CaseIterable, Codable, Sendable {
    case unknown
    case development
    case communication
    case browser
    case creative
    case productivity
    case media
    case other
}

/// Lightweight metadata describing the frontmost macOS application (`PHASE-M M2`).
public struct FrontmostAppDescriptor: Equatable, Sendable {
    public let bundleIdentifier: String?
    public let localizedName: String?
    public let processIdentifier: pid_t

    public init(
        bundleIdentifier: String?,
        localizedName: String?,
        processIdentifier: pid_t
    ) {
        let trimmedBundle = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bundleIdentifier = (trimmedBundle?.isEmpty == false) ? trimmedBundle : nil
        self.localizedName = (trimmedName?.isEmpty == false) ? trimmedName : nil
        self.processIdentifier = processIdentifier
    }
}

/// Abstracts `NSWorkspace.shared.frontmostApplication` lookup so `EchoPlatform` stays AppKit-free and testable (`M2`).
public protocol FrontmostAppProviding: AnyObject, Sendable {
    func currentFrontmostApplication() async -> FrontmostAppDescriptor?
}

/// Deterministic mock for foreground app lookup in `EchoPlatformTests` and `EchoAppTests` (`M2`).
public final class MockFrontmostAppProvider: FrontmostAppProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var app: FrontmostAppDescriptor?

    public init(initialApp: FrontmostAppDescriptor? = nil) {
        self.app = initialApp
    }

    public func setFrontmostApp(_ newApp: FrontmostAppDescriptor?) {
        lock.lock()
        app = newApp
        lock.unlock()
    }

    public func currentFrontmostApplication() async -> FrontmostAppDescriptor? {
        lock.withLock { app }
    }
}

/// Sanitized Tier 0 active-application snapshot (`PHASE-M M2`).
public struct Tier0AppContextSnapshot: Equatable, Codable, Sendable {
    public let applicationName: String?
    public let bundleIdentifier: String?
    public let category: PerceptionAppCategory
    public let capturedAt: Date

    public init(
        applicationName: String?,
        bundleIdentifier: String?,
        category: PerceptionAppCategory,
        capturedAt: Date = Date()
    ) {
        self.applicationName = applicationName
        self.bundleIdentifier = bundleIdentifier
        self.category = category
        self.capturedAt = capturedAt
    }
}

/// Unified outcome for gated Perception Tier 0/1/2 reads (`PHASE-M M2`).
public enum PerceptionReadOutcome<Payload: Equatable & Sendable>: Equatable, Sendable {
    case captured(Payload)
    case blocked(PerceptionGateDecision)
    case unavailable(String)
    case timedOut
}

/// Classifies active frontmost applications into coarse categories when authorized by `PerceptionGate` Tier 0 (`M2`).
public final class AppContextProvider: @unchecked Sendable {
    private let perceptionGate: PerceptionGate
    private let frontmostAppProvider: any FrontmostAppProviding
    private let nowProvider: @Sendable () -> Date

    private static let exactBundleCategories: [String: PerceptionAppCategory] = [
        // Development
        "com.apple.dt.xcode": .development,
        "com.microsoft.vscode": .development,
        "com.microsoft.vscodeinsiders": .development,
        "com.todesktop.230313mzl4w4u92": .development,
        "com.anysphere.cursor": .development,
        "com.apple.terminal": .development,
        "com.googlecode.iterm2": .development,
        "dev.warp.warp-stable": .development,
        "com.mitchellh.ghostty": .development,
        "net.kovidgoyal.kitty": .development,
        "co.zeit.hyper": .development,
        "com.sublimetext.4": .development,
        // Communication
        "com.tinyspeck.slackmacgap": .communication,
        "com.hnc.discord": .communication,
        "com.microsoft.teams": .communication,
        "com.microsoft.teams2": .communication,
        "us.zoom.xos": .communication,
        "com.apple.mobilesms": .communication,
        "com.apple.facetime": .communication,
        "ru.keepcoder.telegram": .communication,
        "net.whatsapp.whatsapp": .communication,
        // Browser
        "com.apple.safari": .browser,
        "com.apple.safaritechnologypreview": .browser,
        "com.google.chrome": .browser,
        "com.google.chrome.canary": .browser,
        "org.mozilla.firefox": .browser,
        "org.mozilla.firefoxdeveloperedition": .browser,
        "company.thebrowser.browser": .browser,
        "com.brave.browser": .browser,
        "com.microsoft.edgemac": .browser,
        "com.operasoftware.opera": .browser,
        "com.vivaldi.vivaldi": .browser,
        "org.chromium.chromium": .browser,
        "com.kagi.kagimacos": .browser,
        // Creative
        "com.adobe.photoshop": .creative,
        "com.adobe.illustrator": .creative,
        "com.adobe.aftereffects": .creative,
        "com.adobe.premierepro": .creative,
        "com.apple.finalcut": .creative,
        "com.apple.logic10": .creative,
        "org.blenderfoundation.blender": .creative,
        "com.figma.desktop": .creative,
        "com.bohemiancoding.sketch3": .creative,
        // Productivity
        "notion.id": .productivity,
        "com.microsoft.word": .productivity,
        "com.microsoft.excel": .productivity,
        "com.microsoft.powerpoint": .productivity,
        "com.apple.notes": .productivity,
        "com.apple.iwork.pages": .productivity,
        "com.apple.iwork.numbers": .productivity,
        "com.apple.iwork.keynote": .productivity,
        "com.apple.textedit": .productivity,
        "com.apple.preview": .productivity,
        "md.obsidian": .productivity,
        "com.linear": .productivity,
        // Media
        "com.apple.music": .media,
        "com.apple.tv": .media,
        "com.spotify.client": .media,
        "org.videolan.vlc": .media,
        "io.mpv": .media,
        "com.colliderli.iina": .media,
    ]

    private static let nameKeywordCategories: [(String, PerceptionAppCategory)] = [
        ("xcode", .development),
        ("visual studio code", .development),
        ("cursor", .development),
        ("terminal", .development),
        ("iterm", .development),
        ("intellij", .development),
        ("pycharm", .development),
        ("slack", .communication),
        ("discord", .communication),
        ("teams", .communication),
        ("zoom", .communication),
        ("safari", .browser),
        ("chrome", .browser),
        ("firefox", .browser),
        ("figma", .creative),
        ("notes", .productivity),
        ("obsidian", .productivity),
        ("textedit", .productivity),
        ("spotify", .media),
        ("music", .media),
    ]

    public init(
        perceptionGate: PerceptionGate,
        frontmostAppProvider: any FrontmostAppProviding,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.perceptionGate = perceptionGate
        self.frontmostAppProvider = frontmostAppProvider
        self.nowProvider = nowProvider
    }

    /// Reads coarse Tier 0 foreground app metadata cleanly through `PerceptionGate`.
    public func readCurrentContext() async -> PerceptionReadOutcome<Tier0AppContextSnapshot> {
        guard let app = await frontmostAppProvider.currentFrontmostApplication() else {
            return .unavailable("No active foreground application detected.")
        }

        let decision = perceptionGate.evaluate(
            tier: .tier0AppMetadata,
            bundleIdentifier: app.bundleIdentifier,
            windowTitleHint: nil
        )
        guard decision.isAllowed else {
            return .blocked(decision)
        }

        let category = Self.classifyCategory(bundleIdentifier: app.bundleIdentifier, localizedName: app.localizedName)
        return .captured(
            Tier0AppContextSnapshot(
                applicationName: app.localizedName,
                bundleIdentifier: app.bundleIdentifier?.lowercased(),
                category: category,
                capturedAt: nowProvider()
            )
        )
    }

    public static func classifyCategory(
        bundleIdentifier: String?,
        localizedName: String?
    ) -> PerceptionAppCategory {
        if let rawBundle = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawBundle.isEmpty {
            if let exact = exactBundleCategories[rawBundle] {
                return exact
            }
            if rawBundle.hasPrefix("com.jetbrains.") {
                return .development
            }
            if rawBundle.hasPrefix("com.adobe.") {
                return .creative
            }
        }

        if let rawName = localizedName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawName.isEmpty {
            for (keyword, category) in nameKeywordCategories where rawName.contains(keyword) {
                return category
            }
        }

        if bundleIdentifier == nil && localizedName == nil {
            return .unknown
        }
        return .other
    }
}
