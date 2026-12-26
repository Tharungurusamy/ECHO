import AppKit
import EchoBridge
import EchoPlatform
import Foundation
import Observation

/// Conversation lifecycle state reflected in the ECHO chat popover and driven onto `EchoBehaviorController`.
public enum ChatConversationPhase: String, Equatable, Sendable {
    case idle
    case listening
    case thinking
    case talking
}

/// Speaker role for a visible turn in the ECHO chat popover.
public enum ChatTurnRole: String, Equatable, Sendable {
    case user
    case assistant
}

/// Single display turn inside the compact ECHO conversation popover.
public struct ChatConversationTurn: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let role: ChatTurnRole
    public var content: String
    public let timestamp: Date
    public var isStreaming: Bool
    public var isCancelled: Bool
    public var isActionTurn: Bool
    public var citations: [BridgeRagCitation]

    public init(
        id: UUID = UUID(),
        role: ChatTurnRole,
        content: String,
        timestamp: Date = Date(),
        isStreaming: Bool = false,
        isCancelled: Bool = false,
        isActionTurn: Bool = false,
        citations: [BridgeRagCitation] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.isStreaming = isStreaming
        self.isCancelled = isCancelled
        self.isActionTurn = isActionTurn
        self.citations = citations
    }
}

/// Manages bounded conversation state, SSE streaming, cooperative cancellation, and behavior phase sync for the chat popover (`G4`).
@MainActor
@Observable
public final class ChatPopoverViewModel {
    public typealias StreamHandler = @Sendable (BridgeCognitiveChatRequest) -> AsyncThrowingStream<BridgeCognitiveSSEEvent, Error>
    public typealias CancelHandler = @Sendable (String) async throws -> BridgeCognitiveCancelResponse
    public typealias AgentTaskHandler = @Sendable (String) async throws -> String
    public typealias IntentClassifierHandler = @Sendable (
        _ text: String,
        _ recentTurns: [ChatConversationTurn]
    ) async -> String?
    public typealias PhaseChangeHandler = @MainActor (ChatConversationPhase, CGFloat?) -> Void
    public typealias VoiceToggleHandler = @MainActor () async -> Void
    public typealias SpeakSentenceHandler = @MainActor (String) -> Void
    public typealias InterruptSpeechHandler = @MainActor () -> Void
    public typealias CopyTextHandler = @MainActor (String) -> Void
    public typealias SaveSnippetHandler = @Sendable (_ filename: String, _ content: String) async throws -> String
    public typealias SaveWorkspaceFileHandler = @Sendable (_ path: String, _ content: String) async throws -> Void
    public typealias AIEditFileHandler = @Sendable (_ path: String, _ instruction: String) async throws -> String
    public typealias AIEditWorkspaceHandler = @Sendable (_ folderPath: String, _ instruction: String) async throws -> [String]
    public typealias ProceduralSkillsLoader = @Sendable () async throws -> [BridgeMemoryRecord]
    public typealias RunCodeFileHandler = @Sendable (_ path: String) async throws -> WorkspaceExecutionOutput
    public typealias OpenInVSCodeHandler = @Sendable (_ targetPath: String) async throws -> Void
    public typealias WorkspaceScanner = @Sendable () -> [WorkspaceFileEntry]
    public typealias FolderScanner = @Sendable (URL) -> [WorkspaceFileEntry]
    public typealias FolderPickerHandler = @MainActor () -> URL?
    public typealias FolderValidator = @Sendable (URL) -> Bool
    public typealias EmotionToggleHandler = @MainActor (Bool) -> Void
    public typealias EmotionToneHandler = @MainActor (BridgeEmotionToneMetadata) -> Void

    public private(set) var phase: ChatConversationPhase = .idle
    public private(set) var turns: [ChatConversationTurn] = []
    public var draftInput: String = ""
    public var isActionModeEnabled: Bool = false
    public private(set) var isEmotionAwarenessEnabled: Bool = false
    public private(set) var detectedToneBadge: BridgeEmotionToneMetadata?
    public private(set) var isWorkspaceExpanded: Bool = false
    public private(set) var workspaceFiles: [WorkspaceFileEntry] = []
    public private(set) var openedWorkspaceRootPath: String?
    public private(set) var selectedWorkspaceFileId: String?
    public private(set) var selectedWorkspacePreview: String?
    public var workspaceEditorDraft: String = ""
    public private(set) var workspaceViewMode: WorkspaceViewMode = .view
    public var isWorkspaceEditing: Bool {
        workspaceViewMode == .edit
    }
    public private(set) var previewRevision: Int = 0
    public var aiEditInstruction: String = ""
    public var isWorkspaceMultiFileEdit: Bool = false
    public private(set) var isAIEditingFile: Bool = false
    public private(set) var learnedSkills: [BridgeMemoryRecord] = []
    public private(set) var isLoadingSkills: Bool = false
    public private(set) var isWorkspaceSaving: Bool = false
    public private(set) var isRunningWorkspaceCode: Bool = false
    public private(set) var consoleOutput: WorkspaceExecutionOutput?
    public var isConsoleExpanded: Bool = false
    public private(set) var workspaceToast: String?
    public private(set) var errorBanner: String?
    public private(set) var permissionRecoveryURL: URL?
    public private(set) var isVoiceCapturing: Bool = false
    public private(set) var voiceInputLevel: Float = 0.0
    public private(set) var partialTranscript: String = ""
    public private(set) var activeRequestId: String?

    public var isSending: Bool {
        phase == .thinking || phase == .talking
    }

    public var canSubmit: Bool {
        !isSending && !draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var statusLabel: String {
        if isVoiceCapturing {
            return "Listening (Mic)"
        }
        if !partialTranscript.isEmpty && !isSending {
            return "Transcribing…"
        }
        switch phase {
        case .idle:
            return "Ready"
        case .listening:
            return "Listening"
        case .thinking:
            return "Thinking…"
        case .talking:
            return "Speaking"
        }
    }

    public var hasUnsavedWorkspaceChanges: Bool {
        guard isWorkspaceEditing, selectedWorkspaceFile != nil else { return false }
        return workspaceEditorDraft != (selectedWorkspacePreview ?? "")
    }

    public var selectedWorkspaceFile: WorkspaceFileEntry? {
        guard let selectedWorkspaceFileId else { return nil }
        return workspaceFiles.first { $0.id == selectedWorkspaceFileId }
    }

    private let streamHandler: StreamHandler
    private let cancelHandler: CancelHandler
    private let agentTaskHandler: AgentTaskHandler?
    private let intentClassifier: IntentClassifierHandler?
    private let onPhaseChanged: PhaseChangeHandler
    private let systemPromptProvider: @MainActor () -> String?
    private let webResearchEnabledProvider: @MainActor () -> Bool
    private let emotionAwarenessEnabledProvider: @MainActor () -> Bool
    private let onSetEmotionAwarenessEnabled: EmotionToggleHandler?
    private let onEmotionToneDetected: EmotionToneHandler?
    private let onTurnsChanged: @MainActor ([ChatConversationTurn]) -> Void
    private let openURLHandler: @MainActor (URL) -> Bool
    private let onVoiceToggleHandler: VoiceToggleHandler?
    private let onSpeakSentence: SpeakSentenceHandler?
    private let onInterruptSpeech: InterruptSpeechHandler?
    private let copyTextHandler: CopyTextHandler
    private let saveSnippetHandler: SaveSnippetHandler?
    private let saveWorkspaceFileHandler: SaveWorkspaceFileHandler?
    private let aiEditFileHandler: AIEditFileHandler?
    private let aiEditWorkspaceHandler: AIEditWorkspaceHandler?
    private let proceduralSkillsLoader: ProceduralSkillsLoader?
    private let runCodeFileHandler: RunCodeFileHandler?
    private let openInVSCodeHandler: OpenInVSCodeHandler?
    private let workspaceScanner: WorkspaceScanner
    private let folderScanner: FolderScanner
    private let folderPickerHandler: FolderPickerHandler
    private let folderValidator: FolderValidator
    public var onWorkspaceExpansionChanged: (@MainActor (Bool) -> Void)?
    private let maxHistoryTurns: Int
    private let sessionId: String
    private var activeStreamTask: Task<Void, Never>?
    private var sentenceChunker = SentenceChunkBuffer()
    private var snippetSaveCounter: Int = 1

    public init(
        initialTurns: [ChatConversationTurn] = [],
        sessionId: String = "chat_\(UUID().uuidString.lowercased())",
        streamHandler: @escaping StreamHandler,
        cancelHandler: @escaping CancelHandler,
        agentTaskHandler: AgentTaskHandler? = nil,
        intentClassifier: IntentClassifierHandler? = nil,
        onPhaseChanged: @escaping PhaseChangeHandler = { _, _ in },
        systemPromptProvider: @escaping @MainActor () -> String? = { nil },
        webResearchEnabledProvider: @escaping @MainActor () -> Bool = { true },
        emotionAwarenessEnabledProvider: @escaping @MainActor () -> Bool = { false },
        onSetEmotionAwarenessEnabled: EmotionToggleHandler? = nil,
        onEmotionToneDetected: EmotionToneHandler? = nil,
        onTurnsChanged: @escaping @MainActor ([ChatConversationTurn]) -> Void = { _ in },
        openURLHandler: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) },
        onVoiceToggleHandler: VoiceToggleHandler? = nil,
        onSpeakSentence: SpeakSentenceHandler? = nil,
        onInterruptSpeech: InterruptSpeechHandler? = nil,
        copyTextHandler: @escaping CopyTextHandler = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        },
        saveSnippetHandler: SaveSnippetHandler? = nil,
        saveWorkspaceFileHandler: SaveWorkspaceFileHandler? = nil,
        aiEditFileHandler: AIEditFileHandler? = nil,
        aiEditWorkspaceHandler: AIEditWorkspaceHandler? = nil,
        proceduralSkillsLoader: ProceduralSkillsLoader? = nil,
        runCodeFileHandler: RunCodeFileHandler? = nil,
        openInVSCodeHandler: OpenInVSCodeHandler? = nil,
        workspaceScanner: @escaping WorkspaceScanner = {
            ChatWorkspaceParser.scanDefaultWorkspaceEntries()
        },
        folderScanner: @escaping FolderScanner = { folderURL in
            ChatWorkspaceParser.scanWorkspaceEntries(in: folderURL)
        },
        folderPickerHandler: FolderPickerHandler? = nil,
        folderValidator: @escaping FolderValidator = { folderURL in
            ChatWorkspaceParser.isAllowedWorkspaceFolder(folderURL)
        },
        maxHistoryTurns: Int = 24
    ) {
        let clampedLimit = max(4, maxHistoryTurns)
        self.turns = Array(initialTurns.suffix(clampedLimit))
        self.sessionId = sessionId
        self.streamHandler = streamHandler
        self.cancelHandler = cancelHandler
        self.agentTaskHandler = agentTaskHandler
        self.intentClassifier = intentClassifier
        self.onPhaseChanged = onPhaseChanged
        self.systemPromptProvider = systemPromptProvider
        self.webResearchEnabledProvider = webResearchEnabledProvider
        self.emotionAwarenessEnabledProvider = emotionAwarenessEnabledProvider
        self.onSetEmotionAwarenessEnabled = onSetEmotionAwarenessEnabled
        self.onEmotionToneDetected = onEmotionToneDetected
        self.isEmotionAwarenessEnabled = emotionAwarenessEnabledProvider()
        self.onTurnsChanged = onTurnsChanged
        self.openURLHandler = openURLHandler
        self.onVoiceToggleHandler = onVoiceToggleHandler
        self.onSpeakSentence = onSpeakSentence
        self.onInterruptSpeech = onInterruptSpeech
        self.copyTextHandler = copyTextHandler
        self.saveSnippetHandler = saveSnippetHandler
        self.saveWorkspaceFileHandler = saveWorkspaceFileHandler
        self.aiEditFileHandler = aiEditFileHandler
        self.aiEditWorkspaceHandler = aiEditWorkspaceHandler
        self.proceduralSkillsLoader = proceduralSkillsLoader
        self.runCodeFileHandler = runCodeFileHandler
        self.openInVSCodeHandler = openInVSCodeHandler
        self.workspaceScanner = workspaceScanner
        self.folderScanner = folderScanner
        self.folderPickerHandler = folderPickerHandler ?? { ChatPopoverViewModel.defaultOpenFolderPicker() }
        self.folderValidator = folderValidator
        self.maxHistoryTurns = clampedLimit
    }

    private static func defaultOpenFolderPicker() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Folder"
        panel.message = "Choose a folder inside Desktop, Documents, or Downloads for ECHO Workspace."
        let defaultProjects = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        if FileManager.default.fileExists(atPath: defaultProjects.path) {
            panel.directoryURL = defaultProjects
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Toggles ECHO's VS-Code-style expandable Workspace drawer and resizes the popover panel cleanly.
    public func toggleWorkspaceExpansion() {
        isWorkspaceExpanded.toggle()
        if isWorkspaceExpanded {
            refreshWorkspaceFiles()
        }
        onWorkspaceExpansionChanged?(isWorkspaceExpanded)
    }

    /// Refreshes tracked projects and files cleanly (either active opened folder or default Echo folders).
    public func refreshWorkspaceFiles() {
        if let openedWorkspaceRootPath {
            let folderURL = URL(fileURLWithPath: openedWorkspaceRootPath, isDirectory: true)
            let scanned = folderScanner(folderURL)
            workspaceFiles = Array(scanned.prefix(48))
            return
        }
        let scanned = workspaceScanner()
        var merged = workspaceFiles
        for item in scanned where !merged.contains(where: { $0.path == item.path }) {
            merged.append(item)
        }
        workspaceFiles = Array(merged.prefix(32))
    }

    /// Prompts for a local Desktop/Documents/Downloads folder and loads its file tree into the Workspace Explorer (`V2.4`).
    @discardableResult
    public func openWorkspaceFolder() -> Bool {
        guard let chosenURL = folderPickerHandler() else {
            return false
        }
        return loadWorkspaceFolder(at: chosenURL)
    }

    /// Loads an approved Desktop/Documents/Downloads folder into ECHO's Workspace Explorer (`V2.4`).
    @discardableResult
    public func loadWorkspaceFolder(at folderURL: URL) -> Bool {
        guard folderValidator(folderURL) else {
            errorBanner = "Choose a folder inside Desktop, Documents, or Downloads."
            return false
        }
        let resolved = folderURL.resolvingSymlinksInPath().standardizedFileURL
        openedWorkspaceRootPath = resolved.path
        let scanned = folderScanner(resolved)
        workspaceFiles = Array(scanned.prefix(48))
        workspaceViewMode = .view
        workspaceEditorDraft = ""
        if let firstFile = workspaceFiles.first(where: { $0.sourceKind != .project && $0.isEditableText }) ?? workspaceFiles.first {
            selectWorkspaceFile(firstFile)
        } else {
            selectedWorkspaceFileId = nil
            selectedWorkspacePreview = nil
        }
        workspaceToast = "Opened \(resolved.lastPathComponent)."
        return true
    }

    /// Returns Workspace Explorer from a custom opened folder back to default `EchoProjects`/`EchoSnippets`.
    public func resetWorkspaceToDefaultFolders() {
        openedWorkspaceRootPath = nil
        workspaceFiles = []
        workspaceViewMode = .view
        workspaceEditorDraft = ""
        refreshWorkspaceFiles()
        if let first = workspaceFiles.first {
            selectWorkspaceFile(first)
        } else {
            selectedWorkspaceFileId = nil
            selectedWorkspacePreview = nil
        }
    }

    /// Selects a tracked Workspace file and loads a safe bounded text preview when readable.
    public func selectWorkspaceFile(_ entry: WorkspaceFileEntry) {
        if !workspaceFiles.contains(where: { $0.id == entry.id }) {
            workspaceFiles.insert(entry, at: 0)
        }
        selectedWorkspaceFileId = entry.id
        if workspaceViewMode == .preview && !entry.isWebPreviewable {
            workspaceViewMode = .view
        } else if workspaceViewMode == .edit {
            workspaceViewMode = .view
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDir), !isDir.boolValue else {
            selectedWorkspacePreview = "Project folder: \(entry.path)"
            workspaceEditorDraft = ""
            return
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: entry.path)),
              let raw = String(data: data.prefix(32 * 1024), encoding: .utf8) else {
            selectedWorkspacePreview = "Preview unavailable for \(entry.title)."
            workspaceEditorDraft = ""
            return
        }
        selectedWorkspacePreview = raw
        workspaceEditorDraft = raw
        previewRevision += 1
    }

    /// Switches between View, Edit, and sandboxed WebKit Play/Preview modes (`V2.5`).
    public func setWorkspaceViewMode(_ mode: WorkspaceViewMode) {
        guard let selected = selectedWorkspaceFile else {
            workspaceViewMode = .view
            return
        }
        switch mode {
        case .view:
            workspaceViewMode = .view
        case .edit:
            guard selected.isEditableText else { return }
            workspaceEditorDraft = selectedWorkspacePreview ?? ""
            workspaceViewMode = .edit
        case .preview:
            guard selected.isWebPreviewable else { return }
            workspaceViewMode = .preview
            previewRevision += 1
        }
    }

    /// Forces a clean reload of the embedded local HTML/Game WebKit preview (`V2.5`).
    public func reloadWorkspacePreview() {
        previewRevision += 1
    }

    /// Toggles inline text editing for the active Workspace file (`V2.4`).
    public func toggleWorkspaceEditMode() {
        guard let selected = selectedWorkspaceFile, selected.isEditableText else { return }
        if workspaceViewMode != .edit {
            setWorkspaceViewMode(.edit)
        } else {
            workspaceEditorDraft = selectedWorkspacePreview ?? ""
            workspaceViewMode = .view
        }
    }

    /// Saves edits in the Workspace editor back through `fs.write_file` (`SecurityGate` + `ApprovalSheet`).
    @discardableResult
    public func saveWorkspaceDraft() async -> Bool {
        guard let selected = selectedWorkspaceFile,
              selected.isEditableText,
              !isWorkspaceSaving else {
            return false
        }
        guard let handler = saveWorkspaceFileHandler else {
            errorBanner = "Workspace file save handler is unavailable."
            return false
        }
        isWorkspaceSaving = true
        defer { isWorkspaceSaving = false }
        do {
            try await handler(selected.path, workspaceEditorDraft)
            selectedWorkspacePreview = workspaceEditorDraft
            workspaceViewMode = selected.isWebPreviewable ? .preview : .view
            previewRevision += 1
            workspaceToast = "Saved \(selected.title)."
            return true
        } catch {
            errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
            return false
        }
    }

    /// Resolves the active folder path eligible for multi-file Workspace AI editing (`V2.7B`).
    public var targetWorkspaceEditFolderPath: String? {
        if let root = openedWorkspaceRootPath {
            return root
        }
        guard let selected = selectedWorkspaceFile else { return nil }
        let url = URL(fileURLWithPath: selected.path)
        if selected.sourceKind == .project {
            return url.path
        }
        return url.deletingLastPathComponent().path
    }

    /// Refreshes saved `ProceduralMemory` skills (`V2.7C`).
    public func loadLearnedSkills() async {
        guard let loader = proceduralSkillsLoader, !isLoadingSkills else { return }
        isLoadingSkills = true
        defer { isLoadingSkills = false }
        if let items = try? await loader() {
            learnedSkills = items
        }
    }

    /// Replays a saved `ProceduralMemory` skill safely through Action Mode (`V2.7C`).
    @discardableResult
    public func runLearnedSkill(_ skill: BridgeMemoryRecord) -> Task<Void, Never>? {
        let prompt = (skill.triggerPattern ?? skill.title ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isSending else { return nil }
        isActionModeEnabled = true
        draftInput = prompt
        return submitMessage()
    }

    /// Asks ECHO to modify the selected Workspace file or multi-file folder through `ApprovalSheet` (`V2.5`–`V2.7B`).
    @discardableResult
    public func submitAIEditForSelectedFile() async -> Bool {
        let instruction = aiEditInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, !isAIEditingFile else {
            return false
        }

        if isWorkspaceMultiFileEdit, let folderPath = targetWorkspaceEditFolderPath {
            guard let workspaceHandler = aiEditWorkspaceHandler else {
                errorBanner = "Workspace multi-file AI editor handler is unavailable."
                return false
            }
            isAIEditingFile = true
            defer { isAIEditingFile = false }
            do {
                let touchedPaths = try await workspaceHandler(folderPath, instruction)
                aiEditInstruction = ""
                refreshWorkspaceFiles()
                if let selected = selectedWorkspaceFile {
                    selectWorkspaceFile(selected)
                }
                let fileCount = max(1, touchedPaths.count)
                workspaceToast = "Updated \(fileCount) workspace file(s)."
                return true
            } catch {
                errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
                return false
            }
        }

        guard let selected = selectedWorkspaceFile, selected.isEditableText else {
            return false
        }
        guard let handler = aiEditFileHandler else {
            errorBanner = "AI file editor handler is unavailable."
            return false
        }
        isAIEditingFile = true
        defer { isAIEditingFile = false }
        do {
            let updatedText = try await handler(selected.path, instruction)
            selectedWorkspacePreview = updatedText
            workspaceEditorDraft = updatedText
            aiEditInstruction = ""
            previewRevision += 1
            if selected.isWebPreviewable {
                workspaceViewMode = .preview
            } else if workspaceViewMode == .edit {
                workspaceViewMode = .view
            }
            workspaceToast = "Updated \(selected.title)."
            return true
        } catch {
            errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
            return false
        }
    }

    /// Runs the selected runnable Workspace script (`.py`/`.js`/`.mjs`/`.swift`) via `code.run` (`V2.4`).
    @discardableResult
    public func runSelectedWorkspaceCode() async -> WorkspaceExecutionOutput? {
        guard let selected = selectedWorkspaceFile,
              selected.isRunnableCode,
              !isRunningWorkspaceCode else {
            return nil
        }
        if hasUnsavedWorkspaceChanges {
            let saved = await saveWorkspaceDraft()
            if !saved {
                return nil
            }
        }
        guard let handler = runCodeFileHandler else {
            errorBanner = "Code runner handler is unavailable."
            return nil
        }
        isRunningWorkspaceCode = true
        isConsoleExpanded = true
        defer { isRunningWorkspaceCode = false }
        do {
            let result = try await handler(selected.path)
            consoleOutput = result
            workspaceToast = result.succeeded
                ? "Ran \(selected.title) (exit 0)."
                : "Finished \(selected.title) (exit \(result.exitCode))."
            return result
        } catch {
            errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
            return nil
        }
    }

    /// Clears captured Workspace Console stdout/stderr (`V2.4`).
    public func clearWorkspaceConsole() {
        consoleOutput = nil
        isConsoleExpanded = false
    }

    /// Opens a Workspace project or file externally via `NSWorkspace`.
    @discardableResult
    public func openWorkspaceFileExternally(_ entry: WorkspaceFileEntry) -> Bool {
        openURLHandler(URL(fileURLWithPath: entry.path))
    }

    /// Copies a code snippet or response cleanly on explicit user button click.
    public func copyCodeSnippet(_ code: String) {
        guard !code.isEmpty else { return }
        copyTextHandler(code)
        workspaceToast = "Copied snippet to clipboard."
    }

    /// Dismisses the transient workspace confirmation banner.
    public func dismissWorkspaceToast() {
        workspaceToast = nil
    }

    /// Saves a code snippet via `saveSnippetHandler` (gated by SecurityGate & ApprovalSheet) and indexes it.
    @discardableResult
    public func saveCodeSnippet(_ code: String, language: String) async -> String? {
        let filename = ChatWorkspaceParser.suggestedFilename(forLanguage: language, index: snippetSaveCounter)
        snippetSaveCounter += 1
        guard let handler = saveSnippetHandler else {
            errorBanner = "Save handler is unavailable."
            return nil
        }
        do {
            let savedPath = try await handler(filename, code)
            let entry = WorkspaceFileEntry(
                title: URL(fileURLWithPath: savedPath).lastPathComponent,
                path: savedPath,
                language: language,
                sourceKind: .snippet
            )
            workspaceFiles.removeAll { $0.path == entry.path }
            workspaceFiles.insert(entry, at: 0)
            selectedWorkspaceFileId = entry.id
            selectedWorkspacePreview = String(code.prefix(32 * 1024))
            workspaceToast = "Saved \(entry.title)."
            return savedPath
        } catch {
            errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
            return nil
        }
    }

    /// Opens a workspace file or folder cleanly in Visual Studio Code.
    public func openPathInVSCode(_ targetPath: String) async {
        if let handler = openInVSCodeHandler {
            do {
                try await handler(targetPath)
                workspaceToast = "Opened in Visual Studio Code."
            } catch {
                errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
            }
            return
        }
        workspaceToast = "Requested Visual Studio Code launch for \(URL(fileURLWithPath: targetPath).lastPathComponent)."
    }

    /// Saves an unsaved code card snippet and opens it cleanly inside Visual Studio Code.
    public func saveAndOpenSnippetInVSCode(_ code: String, language: String) async {
        if let savedPath = await saveCodeSnippet(code, language: language) {
            await openPathInVSCode(savedPath)
        }
    }

    /// Opens a cited local source file (`file://` URI or local path) cleanly via `NSWorkspace`.
    @discardableResult
    public func openCitation(_ citation: BridgeRagCitation) -> Bool {
        if let url = URL(string: citation.fileUri) {
            return openURLHandler(url)
        }
        return openURLHandler(URL(fileURLWithPath: citation.sourcePath))
    }

    isolated deinit {
        activeStreamTask?.cancel()
        activeStreamTask = nil
    }

    /// Transitions popover state into `.listening` when opened or presented.
    public func openPopover() {
        isEmotionAwarenessEnabled = emotionAwarenessEnabledProvider()
        if phase == .idle {
            phase = .listening
            onPhaseChanged(.listening, nil)
        }
    }

    /// Toggles GoEmotions conversational tone awareness (`PHASE-EQ EQ4.2`).
    public func toggleEmotionAwareness() {
        let next = !isEmotionAwarenessEnabled
        isEmotionAwarenessEnabled = next
        if !next {
            detectedToneBadge = nil
        }
        onSetEmotionAwarenessEnabled?(next)
    }

    /// Ensures active listening behavior when the composer receives input focus while idle.
    public func focusInput() {
        if phase == .idle {
            phase = .listening
            onPhaseChanged(.listening, nil)
        }
    }

    /// Cancels any active stream cleanly, resets to `.idle`, and releases background tasks.
    public func dismissPopover() {
        cancelActiveTurn(returnToListening: false)
        if phase != .idle {
            phase = .idle
            onPhaseChanged(.idle, nil)
        }
    }

    /// Clears prior completed turns from the popover history while idle/listening.
    public func clearConversation() {
        guard !isSending else { return }
        turns.removeAll()
        detectedToneBadge = nil
        errorBanner = nil
        onTurnsChanged(turns)
    }

    /// Dismisses any visible error banner.
    public func dismissError() {
        errorBanner = nil
        permissionRecoveryURL = nil
    }

    /// Toggles microphone capture via the coordinated voice activation controller (`PHASE-L L1`).
    public func toggleVoiceCapture() async {
        await onVoiceToggleHandler?()
    }

    /// Updates UI microphone state, RMS meter, and permission-denied System Settings recovery link (`L1`).
    public func setVoiceCaptureState(
        isCapturing: Bool,
        level: Float = 0.0,
        recoveryMessage: String? = nil,
        recoveryURL: URL? = nil
    ) {
        isVoiceCapturing = isCapturing
        voiceInputLevel = level.isFinite ? min(max(level, 0.0), 1.0) : 0.0
        if isCapturing {
            errorBanner = nil
            permissionRecoveryURL = nil
            if phase == .idle {
                phase = .listening
                onPhaseChanged(.listening, nil)
            }
        } else if let recoveryMessage {
            errorBanner = recoveryMessage
            permissionRecoveryURL = recoveryURL
        }
    }

    /// Streams incremental partial transcript text while listening/transcribing (`PHASE-L L2`).
    public func updatePartialTranscript(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partialTranscript = trimmed
        if !trimmed.isEmpty {
            draftInput = trimmed
        }
    }

    /// Returns cleanly to `.idle` when transcribed audio is empty or noise-only (`0` LLM calls, `L2`).
    public func finishVoiceTranscriptionWithEmptyOrNoise() {
        partialTranscript = ""
        isVoiceCapturing = false
        voiceInputLevel = 0.0
        if !isSending && phase != .idle {
            phase = .idle
            onPhaseChanged(.idle, nil)
        }
    }

    /// Validates a final voice transcript with `TranscriptNoiseGuard` before invoking `CognitiveEngine` (`L2`).
    @discardableResult
    public func submitVoiceTranscript(
        _ finalText: String,
        peakRMS: Float? = nil
    ) -> Task<Void, Never>? {
        guard let cleaned = TranscriptNoiseGuard.cleanAndValidate(finalText, peakRMS: peakRMS) else {
            finishVoiceTranscriptionWithEmptyOrNoise()
            return nil
        }
        partialTranscript = ""
        draftInput = cleaned
        return submitMessage()
    }

    /// Opens macOS System Settings > Privacy & Security > Microphone when permission is denied (`L1`).
    @discardableResult
    public func openPermissionSettings() -> Bool {
        guard let url = permissionRecoveryURL else { return false }
        return openURLHandler(url)
    }

    /// Toggles Laptop Action Mode (`true` routes next message to safe Agent/Tools instead of plain chat).
    public func toggleActionMode() {
        isActionModeEnabled.toggle()
    }

    /// Populates and submits a quick starter chip or suggested prompt cleanly.
    @discardableResult
    public func submitQuickPrompt(_ prompt: String) -> Task<Void, Never>? {
        guard !isSending else { return nil }
        draftInput = prompt
        return submitMessage()
    }

    /// Detects explicit desktop action requests (`/do ...`, allowlisted app launches, follow-up `open it`, folder searches, or URL opens).
    public static func detectDesktopActionGoal(
        _ rawInput: String,
        forceActionMode: Bool,
        recentTurns: [ChatConversationTurn] = []
    ) -> String? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        for prefix in ["/do ", "/act ", "/run "] {
            if lower.hasPrefix(prefix) {
                let goal = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                return goal.isEmpty ? nil : goal
            }
        }
        if forceActionMode {
            let greetingNormalized = lower
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;: "))
            let plainGreetings = [
                "hi", "hey", "hello", "hiya", "yo", "sup",
                "hey echo", "hi echo", "hello echo",
                "good morning", "good afternoon", "good evening",
                "thanks", "thank you", "ok", "okay", "bye",
            ]
            if plainGreetings.contains(greetingNormalized) {
                return nil
            }
            return trimmed
        }

        let appNames = [
            "app store", "appstore", "books", "calculator", "calendar", "chatgpt",
            "chrome", "claude", "clock", "contacts", "discord", "facetime",
            "finder", "google chrome", "imessage", "keynote", "mail", "maps",
            "messages", "music", "notes", "numbers", "ollama", "pages", "photos",
            "podcasts", "preview", "quicktime player", "quicktime", "reminders",
            "safari", "settings", "shortcuts", "slack", "spotify",
            "system preferences", "system settings", "textedit",
            "visual studio code", "voice memos", "vscode", "vs code", "weather",
            "whatsapp", "whatsap", "whats app", "xcode", "zoom",
        ]

        var originalCommand = trimmed
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!? "))
        var normalizedCommand = originalCommand.lowercased()
        for politePrefix in ["can you please ", "could you please ", "can you ", "could you ", "please "] {
            if normalizedCommand.hasPrefix(politePrefix) {
                originalCommand = String(originalCommand.dropFirst(politePrefix.count))
                normalizedCommand = originalCommand.lowercased()
                break
            }
        }
        if normalizedCommand.hasSuffix(" please") {
            originalCommand = String(originalCommand.dropLast(" please".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            normalizedCommand = originalCommand.lowercased()
        }

        for app in appNames {
            if normalizedCommand == "open \(app)" || normalizedCommand == "launch \(app)"
                || normalizedCommand == "start \(app)" || normalizedCommand == "open \(app) app"
                || normalizedCommand == "open the \(app)" || normalizedCommand == "open the \(app) app" {
                return originalCommand
            }
        }

        if ["open it", "launch it", "start it", "open that", "yes open it", "please open it"].contains(normalizedCommand) {
            let rankedApps = appNames.sorted { $0.count > $1.count }
            for previous in recentTurns.reversed() {
                let candidateText = previous.content.lowercased()
                if let matchedApp = rankedApps.first(where: { candidateText.contains($0) }) {
                    return "open \(matchedApp)"
                }
            }
        }

        if (normalizedCommand.hasPrefix("open ") || normalizedCommand.hasPrefix("visit ") || normalizedCommand.hasPrefix("browse "))
            && (normalizedCommand.contains("https://") || normalizedCommand.contains("http://")
                || normalizedCommand.contains("google.com") || normalizedCommand.contains("github.com")
                || normalizedCommand.contains("docs.python.org") || normalizedCommand.contains("developer.apple.com")
                || normalizedCommand.contains("ollama.com") || normalizedCommand.contains("wikipedia.org")
                || normalizedCommand.contains("stackoverflow.com")) {
            return trimmed
        }

        let mentionsUserFolder = lower.contains("desktop") || lower.contains("documents") || lower.contains("downloads")
        let hasFileVerb = lower.contains("find ") || lower.contains("search ") || lower.contains("list ")
            || lower.contains("show ") || lower.contains("organize ") || lower.contains("move ")
            || lower.contains("read ") || lower.contains("write ")
        if mentionsUserFolder && hasFileVerb {
            return trimmed
        }

        let questionStarters = ["how ", "why ", "what ", "when ", "where ", "who ", "explain ", "describe "]
        let isQuestion = lower.contains("?") || questionStarters.contains(where: { lower.hasPrefix($0) })
        let buildVerbs = ["create ", "build ", "make ", "generate ", "develop ", "design "]
        let projectNouns = [
            "game", "snake", "tetris", "pong", "breakout", "tic tac toe", "tic-tac-toe",
            "calculator", "timer", "pomodoro", "todo", "website", "webpage", "web app",
            "webapp", "landing page", "portfolio", "dashboard", "project", "app",
        ]
        var normalizedBuild = lower
        for prefix in ["can you please ", "could you please ", "can you ", "could you ", "please "] {
            if normalizedBuild.hasPrefix(prefix) {
                normalizedBuild = String(normalizedBuild.dropFirst(prefix.count))
                break
            }
        }
        if !isQuestion,
           buildVerbs.contains(where: { normalizedBuild.hasPrefix($0) }),
           projectNouns.contains(where: { normalizedBuild.contains($0) }) {
            return trimmed
        }

        return nil
    }

    /// Submits `draftInput` either to the safe Desktop Agent (`/v1/agent/run`) or streaming Cognitive Chat.
    @discardableResult
    public func submitMessage() -> Task<Void, Never>? {
        let trimmed = draftInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else {
            return nil
        }

        draftInput = ""
        partialTranscript = ""
        errorBanner = nil

        if let actionHandler = agentTaskHandler,
           let actionGoal = Self.detectDesktopActionGoal(
               trimmed,
               forceActionMode: isActionModeEnabled,
               recentTurns: turns
           ) {
            let userTurn = ChatConversationTurn(role: .user, content: trimmed)
            let assistantTurnId = UUID()
            let assistantPlaceholder = ChatConversationTurn(
                id: assistantTurnId,
                role: .assistant,
                content: "",
                isStreaming: true,
                isActionTurn: true
            )
            turns.append(userTurn)
            turns.append(assistantPlaceholder)
            trimHistoryIfNeeded()

            let requestId = "agent_\(UUID().uuidString.lowercased())"
            activeRequestId = requestId
            sentenceChunker.reset()
            onInterruptSpeech?()
            phase = .thinking
            onPhaseChanged(.thinking, nil)

            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.consumeAgentAction(
                    goal: actionGoal,
                    requestId: requestId,
                    assistantTurnId: assistantTurnId,
                    handler: actionHandler
                )
            }
            activeStreamTask = task
            return task
        }

        let historyMessages = turns
            .filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { turn -> BridgeCognitiveChatMessage in
                let role: BridgeCognitiveChatRole = (turn.role == .user) ? .user : .assistant
                return BridgeCognitiveChatMessage(role: role, content: turn.content)
            }

        let userTurn = ChatConversationTurn(role: .user, content: trimmed)
        let assistantTurnId = UUID()
        let assistantPlaceholder = ChatConversationTurn(
            id: assistantTurnId,
            role: .assistant,
            content: "",
            isStreaming: true
        )
        turns.append(userTurn)
        turns.append(assistantPlaceholder)
        trimHistoryIfNeeded()

        let requestId = UUID().uuidString.lowercased()
        activeRequestId = requestId
        sentenceChunker.reset()
        onInterruptSpeech?()
        phase = .thinking
        onPhaseChanged(.thinking, nil)

        var outboundMessages = historyMessages
        outboundMessages.append(BridgeCognitiveChatMessage(role: .user, content: trimmed))

        let webEnabled = webResearchEnabledProvider()
        let emotionEnabled = emotionAwarenessEnabledProvider()
        isEmotionAwarenessEnabled = emotionEnabled
        if !emotionEnabled {
            detectedToneBadge = nil
        }
        let request = BridgeCognitiveChatRequest(
            messages: outboundMessages,
            requestId: requestId,
            sessionId: sessionId,
            includeMemoryContext: true,
            includeEmotionContext: emotionEnabled,
            includeWebContext: webEnabled,
            webResearchMode: webEnabled ? "auto" : "off",
            systemPrompt: systemPromptProvider()
        )

        let priorTurnsSnapshot = Array(turns.dropLast(2).suffix(4))
        let resolvedAgentHandler = agentTaskHandler
        let resolvedClassifier = intentClassifier

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let actionHandler = resolvedAgentHandler,
               let classifier = resolvedClassifier,
               let neuralGoal = await classifier(trimmed, priorTurnsSnapshot) {
                guard !Task.isCancelled, self.activeRequestId == requestId else {
                    return
                }
                let agentRequestId = "agent_\(UUID().uuidString.lowercased())"
                self.activeRequestId = agentRequestId
                if let idx = self.turns.firstIndex(where: { $0.id == assistantTurnId }) {
                    self.turns[idx].isActionTurn = true
                    self.onTurnsChanged(self.turns)
                }
                await self.consumeAgentAction(
                    goal: neuralGoal,
                    requestId: agentRequestId,
                    assistantTurnId: assistantTurnId,
                    handler: actionHandler
                )
                return
            }
            await self.consumeStream(request: request, requestId: requestId, assistantTurnId: assistantTurnId)
        }
        activeStreamTask = task
        return task
    }

    /// Cooperatively cancels the active turn (if any) via task cancellation + backend cancel endpoint.
    public func cancelActiveTurn(returnToListening: Bool = true) {
        sentenceChunker.reset()
        onInterruptSpeech?()
        let requestId = activeRequestId
        activeRequestId = nil
        activeStreamTask?.cancel()
        activeStreamTask = nil

        if let index = turns.lastIndex(where: { $0.id == turns.last?.id && $0.isStreaming }) {
            let trimmedContent = turns[index].content.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedContent.isEmpty || trimmedContent == "Working on it…" {
                turns.remove(at: index)
            } else {
                turns[index].isStreaming = false
                turns[index].isCancelled = true
            }
            onTurnsChanged(turns)
        }

        if let requestId, !requestId.hasPrefix("agent_") {
            let cancel = cancelHandler
            Task {
                _ = try? await cancel(requestId)
            }
        }

        let targetPhase: ChatConversationPhase = returnToListening ? .listening : .idle
        if phase != targetPhase {
            phase = targetPhase
            onPhaseChanged(targetPhase, nil)
        }
    }

    private func consumeStream(
        request: BridgeCognitiveChatRequest,
        requestId: String,
        assistantTurnId: UUID
    ) async {
        defer {
            if activeRequestId == requestId {
                activeRequestId = nil
                activeStreamTask = nil
                finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: false)
                if phase != .idle {
                    phase = .listening
                    onPhaseChanged(.listening, nil)
                }
            }
        }

        do {
            for try await event in streamHandler(request) {
                if Task.isCancelled || activeRequestId != requestId {
                    finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: true)
                    return
                }

                switch event {
                case .metadata(let metadataEvent):
                    if let incomingCitations = metadataEvent.citations, !incomingCitations.isEmpty {
                        attachCitations(incomingCitations, to: assistantTurnId)
                    }
                    if let tone = metadataEvent.emotionTone,
                       !tone.detectedEmotions.isEmpty || tone.displayTrendLabel != nil {
                        detectedToneBadge = tone
                        onEmotionToneDetected?(tone)
                    } else {
                        detectedToneBadge = nil
                    }
                case .token(let tokenEvent):
                    appendToken(tokenEvent.delta, to: assistantTurnId)
                    for sentence in sentenceChunker.append(tokenEvent.delta) {
                        onSpeakSentence?(sentence)
                    }
                    let intensity = Self.computeTalkIntensity(for: tokenEvent.delta)
                    phase = .talking
                    onPhaseChanged(.talking, intensity)
                case .done(let doneEvent):
                    if let doneCitations = doneEvent.citations, !doneCitations.isEmpty {
                        attachCitations(doneCitations, to: assistantTurnId)
                    }
                    if let tailSentence = sentenceChunker.flushRemaining() {
                        onSpeakSentence?(tailSentence)
                    }
                    finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: false)
                case .error(let err):
                    sentenceChunker.reset()
                    finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: false)
                    errorBanner = Self.sanitizedErrorMessage(err.userMessage ?? err.message)
                }
            }
            if let tailSentence = sentenceChunker.flushRemaining() {
                onSpeakSentence?(tailSentence)
            }
        } catch is CancellationError {
            sentenceChunker.reset()
            finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: true)
        } catch {
            sentenceChunker.reset()
            if activeRequestId == requestId {
                finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: false)
                errorBanner = Self.sanitizedErrorMessage(error.localizedDescription)
            }
        }
    }

    private func consumeAgentAction(
        goal: String,
        requestId: String,
        assistantTurnId: UUID,
        handler: AgentTaskHandler
    ) async {
        defer {
            if activeRequestId == requestId {
                activeRequestId = nil
                activeStreamTask = nil
                finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: false)
                if phase != .idle {
                    phase = .listening
                    onPhaseChanged(.listening, nil)
                }
            }
        }

        do {
            let outcome = try await handler(goal)
            if Task.isCancelled || activeRequestId != requestId {
                finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: true)
                return
            }
            if let index = turns.firstIndex(where: { $0.id == assistantTurnId }) {
                turns[index].content = outcome
            }
            let discovered = ChatWorkspaceParser.extractWorkspaceEntries(from: outcome)
            if !discovered.isEmpty {
                for entry in discovered.reversed() {
                    workspaceFiles.removeAll { $0.path == entry.path }
                    workspaceFiles.insert(entry, at: 0)
                }
                if selectedWorkspaceFileId == nil, let first = discovered.first {
                    selectWorkspaceFile(first)
                }
            }
            onSpeakSentence?(outcome)
        } catch is CancellationError {
            finalizeTurnStreamingState(assistantTurnId: assistantTurnId, cancelled: true)
        } catch {
            if activeRequestId == requestId {
                let message = Self.sanitizedErrorMessage(error.localizedDescription)
                if let index = turns.firstIndex(where: { $0.id == assistantTurnId }) {
                    turns[index].content = "Could not complete action: \(message)"
                }
                errorBanner = message
            }
        }
    }

    private func appendToken(_ delta: String, to turnId: UUID) {
        guard !delta.isEmpty,
              let index = turns.firstIndex(where: { $0.id == turnId }) else {
            return
        }
        turns[index].content += delta
    }

    private func attachCitations(_ citations: [BridgeRagCitation], to turnId: UUID) {
        guard !citations.isEmpty,
              let index = turns.firstIndex(where: { $0.id == turnId }) else {
            return
        }
        turns[index].citations = citations
    }

    private func finalizeTurnStreamingState(assistantTurnId: UUID, cancelled: Bool) {
        guard let index = turns.firstIndex(where: { $0.id == assistantTurnId }) else {
            return
        }
        if turns[index].content.isEmpty {
            turns.remove(at: index)
        } else {
            turns[index].isStreaming = false
            if cancelled {
                turns[index].isCancelled = true
            }
        }
        onTurnsChanged(turns)
    }

    private func trimHistoryIfNeeded() {
        if turns.count > maxHistoryTurns {
            turns.removeFirst(turns.count - maxHistoryTurns)
        }
    }

    /// Maps an arriving token delta deterministically into a smooth talking intensity in `[0.38, 0.72]`.
    public static func computeTalkIntensity(for delta: String) -> CGFloat {
        let trimmed = delta.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return 0.42
        }
        let lengthScore = min(1.0, Double(trimmed.count) / 16.0)
        let emphasisBoost = trimmed.contains(where: { "!?.:;".contains($0) }) ? 0.14 : 0.0
        let normalized = 0.40 + (lengthScore * 0.22) + emphasisBoost
        return CGFloat(min(0.72, max(0.38, normalized)))
    }

    /// Redacts secret-like substrings and caps error banner text for safe UI display.
    public static func sanitizedErrorMessage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Unable to complete response right now."
        }
        var sanitized = trimmed
        let secretPatterns = [
            "sk-[A-Za-z0-9_\\-]{8,}",
            "AIza[A-Za-z0-9_\\-]{8,}",
            "(?i)bearer\\s+[A-Za-z0-9._\\-]{8,}",
            "(?i)(?:api[_\\-]?key|token|secret)\\s*[=:]\\s*[^\\s,;\"']+",
        ]
        for pattern in secretPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
                sanitized = regex.stringByReplacingMatches(in: sanitized, options: [], range: range, withTemplate: "[REDACTED]")
            }
        }
        if sanitized.count > 180 {
            let idx = sanitized.index(sanitized.startIndex, offsetBy: 180)
            sanitized = String(sanitized[..<idx]) + "…"
        }
        return sanitized
    }
}
