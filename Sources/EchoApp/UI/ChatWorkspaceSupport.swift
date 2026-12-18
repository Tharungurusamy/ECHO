import Foundation

/// Rendered message segment inside ECHO chat & workspace bubbles (`V2.2D`).
public enum ChatMessageSegment: Equatable, Sendable, Identifiable {
    case markdown(id: Int, text: String)
    case codeBlock(id: Int, language: String, code: String)

    public var id: Int {
        switch self {
        case .markdown(let id, _), .codeBlock(let id, _, _):
            return id
        }
    }
}

/// Entry displayed in ECHO's collapsible VS-Code-style Workspace Explorer drawer (`V2.2D`).
public struct WorkspaceFileEntry: Equatable, Sendable, Identifiable {
    public enum SourceKind: String, Equatable, Sendable {
        case project
        case file
        case snippet
    }

    public let id: String
    public let title: String
    public let path: String
    public let language: String
    public let sourceKind: SourceKind
    public let updatedAt: Date

    public init(
        id: String? = nil,
        title: String,
        path: String,
        language: String = "text",
        sourceKind: SourceKind = .file,
        updatedAt: Date = Date()
    ) {
        self.id = id ?? path
        self.title = title
        self.path = path
        self.language = language
        self.sourceKind = sourceKind
        self.updatedAt = updatedAt
    }

    public var isWebPreviewable: Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".html") || lower.hasSuffix(".htm")
    }
}

/// Pure parsers and file helpers supporting Markdown/Code cards and the expandable Workspace drawer.
public enum ChatWorkspaceParser {
    /// Splits markdown prose and fenced ```lang code blocks (supporting active partial streams).
    public static func parseSegments(_ rawText: String) -> [ChatMessageSegment] {
        guard !rawText.isEmpty else { return [] }
        let normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var segments: [ChatMessageSegment] = []
        var textBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCodeBlock = false
        var activeLanguage = "code"
        var nextId = 0

        func flushMarkdown() {
            let joined = textBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            textBuffer.removeAll()
            if !joined.isEmpty {
                segments.append(.markdown(id: nextId, text: joined))
                nextId += 1
            }
        }

        func flushCode() {
            let joined = codeBuffer.joined(separator: "\n")
            codeBuffer.removeAll()
            segments.append(.codeBlock(id: nextId, language: activeLanguage, code: joined))
            nextId += 1
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    flushCode()
                    inCodeBlock = false
                    activeLanguage = "code"
                } else {
                    flushMarkdown()
                    inCodeBlock = true
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                    activeLanguage = lang.isEmpty ? "code" : lang.lowercased()
                }
            } else if inCodeBlock {
                codeBuffer.append(line)
            } else {
                textBuffer.append(line)
            }
        }

        if inCodeBlock {
            flushCode()
        } else {
            flushMarkdown()
        }
        return segments
    }

    /// Maps a fenced code language tag to a safe default extension and filename.
    public static func suggestedFilename(forLanguage rawLanguage: String, index: Int = 1) -> String {
        let lower = rawLanguage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ext: String
        switch lower {
        case "python", "py":
            ext = "py"
        case "swift":
            ext = "swift"
        case "html", "htm":
            ext = "html"
        case "css":
            ext = "css"
        case "javascript", "js":
            ext = "js"
        case "typescript", "ts":
            ext = "ts"
        case "json":
            ext = "json"
        case "markdown", "md":
            ext = "md"
        case "yaml", "yml":
            ext = "yaml"
        default:
            ext = "txt"
        }
        return "echo_snippet_\(index).\(ext)"
    }

    /// Extracts Desktop/Documents/Downloads paths mentioned inside agent action confirmations.
    public static func extractWorkspaceEntries(from outcome: String) -> [WorkspaceFileEntry] {
        var found: [WorkspaceFileEntry] = []
        let pattern = #"(/[^\s"'`<>]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(outcome.startIndex..<outcome.endIndex, in: outcome)
        let matches = regex.matches(in: outcome, range: range)
        var seen: Set<String> = []
        for match in matches {
            guard let swiftRange = Range(match.range(at: 1), in: outcome) else { continue }
            var candidate = String(outcome[swiftRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:)"))
            guard candidate.contains("/EchoProjects/")
                || candidate.contains("/EchoSnippets/")
                || candidate.contains("/Desktop/")
                || candidate.contains("/Documents/") else {
                continue
            }
            if candidate.hasSuffix(".") {
                candidate.removeLast()
            }
            guard seen.insert(candidate).inserted else { continue }
            let url = URL(fileURLWithPath: candidate)
            let isProjectDir = url.pathExtension.isEmpty
            let entryPath = isProjectDir ? url.appendingPathComponent("index.html").path : candidate
            let displayPath: String
            if isProjectDir && FileManager.default.fileExists(atPath: entryPath) {
                displayPath = entryPath
            } else {
                displayPath = candidate
            }
            let title = isProjectDir ? url.lastPathComponent : URL(fileURLWithPath: displayPath).lastPathComponent
            let ext = URL(fileURLWithPath: displayPath).pathExtension.lowercased()
            found.append(
                WorkspaceFileEntry(
                    title: title,
                    path: displayPath,
                    language: ext.isEmpty ? "folder" : ext,
                    sourceKind: isProjectDir ? .project : .file
                )
            )
        }
        return found
    }

    /// Lists generated projects and snippets under standard macOS Desktop/Documents Echo folders.
    public static func scanDefaultWorkspaceEntries(homeURL: URL = FileManager.default.homeDirectoryForCurrentUser) -> [WorkspaceFileEntry] {
        let candidateFolders = [
            homeURL.appendingPathComponent("Desktop/EchoProjects", isDirectory: true),
            homeURL.appendingPathComponent("Desktop/EchoSnippets", isDirectory: true),
            homeURL.appendingPathComponent("Documents/EchoProjects", isDirectory: true),
        ]
        var entries: [WorkspaceFileEntry] = []
        let fm = FileManager.default
        for folder in candidateFolders where fm.fileExists(atPath: folder.path) {
            guard let children = try? fm.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                let isDir = values?.isDirectory ?? false
                let modified = values?.contentModificationDate ?? Date()
                if isDir {
                    let indexFile = child.appendingPathComponent("index.html")
                    let target = fm.fileExists(atPath: indexFile.path) ? indexFile : child
                    entries.append(
                        WorkspaceFileEntry(
                            title: child.lastPathComponent,
                            path: target.path,
                            language: target.pathExtension.isEmpty ? "project" : target.pathExtension.lowercased(),
                            sourceKind: .project,
                            updatedAt: modified
                        )
                    )
                } else {
                    entries.append(
                        WorkspaceFileEntry(
                            title: child.lastPathComponent,
                            path: child.path,
                            language: child.pathExtension.lowercased(),
                            sourceKind: .file,
                            updatedAt: modified
                        )
                    )
                }
            }
        }
        return entries
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(24)
            .map { $0 }
    }
}
