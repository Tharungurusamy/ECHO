import EchoPlatform
import Foundation
import Testing

@Suite("Milestone N4 — Swift AgentWorkspaceAllowlist Parity Tests")
struct AgentAllowlistN4Tests {
    @Test("AgentAllowlistValidator enforces symlink-resolved file roots, approved apps, and HTTPS domains")
    func allowlistContainmentAndSchemes() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-n4-swift-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let workspaceDir = baseDir.appendingPathComponent("workspace", isDirectory: true)
        let outsideDir = baseDir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let safeFile = workspaceDir.appendingPathComponent("notes.md")
        let outsideSecret = outsideDir.appendingPathComponent("secret.txt")
        try "ok".write(to: safeFile, atomically: true, encoding: .utf8)
        try "secret".write(to: outsideSecret, atomically: true, encoding: .utf8)

        let symlinkEscape = workspaceDir.appendingPathComponent("evil_link.txt")
        try FileManager.default.createSymbolicLink(at: symlinkEscape, withDestinationURL: outsideSecret)

        let validator = AgentAllowlistValidator(
            allowedRoots: [workspaceDir],
            allowedHTTPSDomains: ["docs.python.org", "github.com"]
        )

        // Valid contained file succeeds
        let resolvedSafe = try validator.validateFileURL(safeFile)
        #expect(resolvedSafe.lastPathComponent == "notes.md")

        // Traversal & OS symlink escape fail cleanly
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateFileURL(outsideSecret)
        }
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateFileURL(workspaceDir.appendingPathComponent("../outside/secret.txt"))
        }
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateFileURL(symlinkEscape)
        }

        // Approved macOS app checks
        #expect(validator.isAppAllowed("Notes") == true)
        #expect(validator.isAppAllowed("  safari ") == true)
        #expect(validator.isAppAllowed("ArbitraryShellBinary") == false)

        // Strictly HTTPS + allowlisted domain checks
        let okURL = try validator.validateHTTPSURL("https://docs.python.org/3/library/")
        #expect(okURL.host == "docs.python.org")
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateHTTPSURL("http://docs.python.org/3/")
        }
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateHTTPSURL("file:///etc/passwd")
        }
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateHTTPSURL("https://evil.example.com")
        }
    }
}
