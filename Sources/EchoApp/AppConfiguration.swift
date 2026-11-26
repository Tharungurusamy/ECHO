import AppKit
import Foundation

/// Immutable application configuration resolved from the bundle metadata or safe defaults.
public struct AppConfiguration: Sendable, Equatable {
    public let appName: String
    public let bundleIdentifier: String
    public let version: String
    public let buildNumber: String
    public let activationPolicy: NSApplication.ActivationPolicy

    public init(
        appName: String = "ECHO",
        bundleIdentifier: String = "com.echo.desktop",
        version: String = "0.1.0",
        buildNumber: String = "1",
        activationPolicy: NSApplication.ActivationPolicy = .regular
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.buildNumber = buildNumber
        self.activationPolicy = activationPolicy
    }

    /// Resolves configuration from the provided bundle's Info.plist, falling back to defaults when unbundled.
    public static func from(bundle: Bundle = .main) -> AppConfiguration {
        let info = bundle.infoDictionary ?? [:]
        let appName = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? "ECHO"
        let bundleIdentifier = bundle.bundleIdentifier
            ?? (info["CFBundleIdentifier"] as? String)
            ?? "com.echo.desktop"
        let version = (info["CFBundleShortVersionString"] as? String) ?? "0.1.0"
        let buildNumber = (info["CFBundleVersion"] as? String) ?? "1"
        let isUIElement = (info["LSUIElement"] as? Bool) ?? false

        return AppConfiguration(
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            version: version,
            buildNumber: buildNumber,
            activationPolicy: isUIElement ? .accessory : .regular
        )
    }
}
