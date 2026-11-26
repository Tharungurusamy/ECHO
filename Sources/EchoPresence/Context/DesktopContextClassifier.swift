import Foundation

/// Deterministic, configurable classifier mapping foreground application metadata to `DesktopContextCategory`.
public struct DesktopContextClassifier: Sendable {
    public let configuration: ContextConfiguration

    public static let defaultBundleMappings: [String: DesktopContextCategory] = [
        // Development
        "com.apple.dt.xcode": .development,
        "com.microsoft.vscode": .development,
        "com.microsoft.vscodeinsiders": .development,
        "com.todesktop.230313mzl4w4u92": .development, // Cursor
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
        "company.thebrowser.browser": .browser, // Arc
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
        "com.seriflabs.affinityphoto2": .creative,
        "com.seriflabs.affinitydesigner2": .creative,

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

    public static let defaultBundlePrefixMappings: [(prefix: String, category: DesktopContextCategory)] = [
        ("com.jetbrains.", .development),
        ("com.adobe.", .creative),
    ]

    public static let defaultNameKeywords: [(keyword: String, category: DesktopContextCategory)] = [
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
        ("arc", .browser),
        ("photoshop", .creative),
        ("illustrator", .creative),
        ("final cut", .creative),
        ("blender", .creative),
        ("figma", .creative),
        ("notion", .productivity),
        ("notes", .productivity),
        ("word", .productivity),
        ("excel", .productivity),
        ("powerpoint", .productivity),
        ("spotify", .media),
        ("music", .media),
        ("vlc", .media),
        ("iina", .media),
    ]

    public init(configuration: ContextConfiguration = ContextConfiguration()) {
        self.configuration = configuration
    }

    /// Classifies foreground metadata into a `DesktopContextCategory`.
    /// Prioritizes bundle identifier rules over application names when bundle identifiers are present.
    public func classify(
        applicationName: String?,
        bundleIdentifier: String?
    ) -> DesktopContextCategory {
        let normalizedBundleID = bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let normalizedName = applicationName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if let bundleID = normalizedBundleID, !bundleID.isEmpty {
            if let exactCustom = configuration.customBundleMappings[bundleID] {
                return exactCustom
            }
            if let prefixCustom = matchingPrefix(in: bundleID, rules: sortedCustomPrefixMappings()) {
                return prefixCustom
            }
            if let exactDefault = Self.defaultBundleMappings[bundleID] {
                return exactDefault
            }
            if let prefixDefault = matchingPrefix(in: bundleID, rules: Self.defaultBundlePrefixMappings) {
                return prefixDefault
            }
            // Do not rely on application names when a non-empty bundle identifier is already available.
            return .other
        }

        guard let appName = normalizedName, !appName.isEmpty else {
            return .unknown
        }

        for (keyword, category) in configuration.fallbackNameKeywords.sorted(by: { $0.key.count > $1.key.count }) {
            if containsKeyword(keyword, in: appName) {
                return category
            }
        }
        for (keyword, category) in Self.defaultNameKeywords {
            if containsKeyword(keyword, in: appName) {
                return category
            }
        }
        return .other
    }

    /// Builds a normalized `DesktopContext` from application metadata.
    public func makeContext(
        applicationName: String?,
        bundleIdentifier: String?,
        isFullscreen: Bool = false,
        isContextAvailable: Bool = true
    ) -> DesktopContext {
        guard isContextAvailable else {
            return .unavailable
        }
        let category = classify(
            applicationName: applicationName,
            bundleIdentifier: bundleIdentifier
        )
        return DesktopContext(
            foregroundApplicationName: applicationName,
            foregroundBundleIdentifier: bundleIdentifier,
            contextCategory: category,
            isFullscreen: isFullscreen,
            isContextAvailable: true
        )
    }

    private func sortedCustomPrefixMappings() -> [(prefix: String, category: DesktopContextCategory)] {
        configuration.customBundleMappings
            .compactMap { key, category -> (String, DesktopContextCategory)? in
                guard key.hasSuffix(".*") || key.hasSuffix(".") else { return nil }
                let cleanPrefix = key.hasSuffix(".*") ? String(key.dropLast()) : key
                return (cleanPrefix, category)
            }
            .sorted { $0.0.count > $1.0.count }
    }

    private func matchingPrefix(
        in bundleID: String,
        rules: [(prefix: String, category: DesktopContextCategory)]
    ) -> DesktopContextCategory? {
        for rule in rules {
            if bundleID.hasPrefix(rule.prefix) {
                return rule.category
            }
        }
        return nil
    }

    private func containsKeyword(_ keyword: String, in text: String) -> Bool {
        if text == keyword {
            return true
        }
        return text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: keyword))\\b", options: .regularExpression) != nil
            || (keyword.count >= 4 && text.contains(keyword))
    }
}
