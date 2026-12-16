import Foundation

/// Errors thrown during Swift-side agent workspace/app/URL containment pre-checks (`PHASE-N N4`).
public enum AgentAllowlistError: Error, Equatable, Sendable {
    case emptyPath
    case emptyAllowlist
    case pathOutsideAllowlist(String)
    case forbiddenURLScheme(String)
    case hostNotAllowlisted(String)
}

/// Validates allowlisted workspace folders, approved app names, and HTTPS domains on macOS (`PHASE-N N4`).
public struct AgentAllowlistValidator: Equatable, Sendable {
    public let allowedRoots: [URL]
    public let allowedAppNames: Set<String>
    public let allowedHTTPSDomains: Set<String>

    public static let defaultAllowedAppNames: Set<String> = [
        "calculator",
        "calendar",
        "finder",
        "mail",
        "notes",
        "preview",
        "safari",
        "textedit",
        "visual studio code",
        "xcode"
    ]

    public init(
        allowedRoots: [URL] = [],
        allowedAppNames: Set<String> = AgentAllowlistValidator.defaultAllowedAppNames,
        allowedHTTPSDomains: Set<String> = []
    ) {
        self.allowedRoots = allowedRoots
            .map { $0.standardizedFileURL.resolvingSymlinksInPath() }
            .filter { $0.path != "/" }
        self.allowedAppNames = Set(allowedAppNames.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty })
        self.allowedHTTPSDomains = Set(allowedHTTPSDomains.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }.filter { !$0.isEmpty })
    }

    public func validateFileURL(_ rawURL: URL) throws -> URL {
        guard !allowedRoots.isEmpty else {
            throw AgentAllowlistError.emptyAllowlist
        }
        let resolved = rawURL.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedPath = resolved.path
        for root in allowedRoots {
            let rootPath = root.path
            if resolvedPath == rootPath || resolvedPath.hasPrefix(rootPath + "/") {
                return resolved
            }
        }
        throw AgentAllowlistError.pathOutsideAllowlist(resolvedPath)
    }

    public func isAppAllowed(_ appName: String) -> Bool {
        let token = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !token.isEmpty else { return false }
        return allowedAppNames.contains(token)
    }

    public func validateHTTPSURL(_ rawString: String) throws -> URL {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" else {
            throw AgentAllowlistError.forbiddenURLScheme(trimmed)
        }
        guard let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              !host.isEmpty else {
            throw AgentAllowlistError.hostNotAllowlisted(trimmed)
        }
        if allowedHTTPSDomains.contains(host) || allowedHTTPSDomains.contains(where: { host.hasSuffix("." + $0) }) {
            return url
        }
        throw AgentAllowlistError.hostNotAllowlisted(host)
    }
}
