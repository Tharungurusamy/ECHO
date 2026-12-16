import AppKit
import EchoPlatform
import Foundation

/// AppKit adapter bridging `NSWorkspace.shared.frontmostApplication` cleanly into `EchoPlatform` Tier 0/1 Perception (`M2`).
@MainActor
public final class NSWorkspaceFrontmostAppProvider: FrontmostAppProviding {
    public init() {}

    public func currentFrontmostApplication() async -> FrontmostAppDescriptor? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        return FrontmostAppDescriptor(
            bundleIdentifier: frontmost.bundleIdentifier,
            localizedName: frontmost.localizedName,
            processIdentifier: frontmost.processIdentifier
        )
    }
}
