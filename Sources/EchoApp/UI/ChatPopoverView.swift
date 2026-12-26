import EchoBridge
import SwiftUI

/// Compact, floating native SwiftUI conversation & desktop-action card anchored beside ECHO (`PHASE-G G4` / `ADR-078`).
public struct ChatPopoverView: View {
    @Bindable private var viewModel: ChatPopoverViewModel
    private let onDismiss: () -> Void
    @FocusState private var isComposerFocused: Bool

    private static let starterPrompts: [(icon: String, label: String, prompt: String)] = [
        ("message.fill", "Open WhatsApp", "open WhatsApp"),
        ("book.pages.fill", "Search Wikipedia", "Search Wikipedia for Quantum Computing"),
        ("gamecontroller.fill", "Build Snake Game", "Create a Snake game on Desktop"),
        ("folder.fill", "Desktop Files", "find files on Desktop"),
    ]

    public init(
        viewModel: ChatPopoverViewModel,
        onDismiss: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 0) {
            if viewModel.isWorkspaceExpanded {
                workspaceSidebar
                Divider()
                    .opacity(0.45)
            }

            VStack(spacing: 0) {
                headerBar

                Divider()
                    .opacity(0.35)

                if let toneBadge = viewModel.detectedToneBadge {
                    emotionToneStrip(tone: toneBadge)
                    Divider()
                        .opacity(0.25)
                }

                transcriptArea

                if let toast = viewModel.workspaceToast {
                    workspaceToastStrip(message: toast)
                }

                if let errorBanner = viewModel.errorBanner {
                    errorStrip(message: errorBanner)
                }

                if !viewModel.partialTranscript.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(viewModel.partialTranscript)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.blue.opacity(0.10))
                }

                Divider()
                    .opacity(0.35)

                composerBar
            }
        }
        .frame(
            width: viewModel.isWorkspaceExpanded ? 860 : 380,
            height: viewModel.isWorkspaceExpanded ? 600 : 460
        )
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .onAppear {
            viewModel.openPopover()
            isComposerFocused = true
        }
        .onChange(of: isComposerFocused) { _, focused in
            if focused {
                viewModel.focusInput()
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(phaseTintColor)
                .frame(width: 8, height: 8)
                .shadow(color: phaseTintColor.opacity(0.45), radius: 3)

            Text("ECHO")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))

            Text(viewModel.statusLabel)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(phaseTintColor.opacity(0.14), in: Capsule())

            Spacer()

            Button {
                viewModel.toggleWorkspaceExpansion()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.isWorkspaceExpanded ? "sidebar.squares.left" : "sidebar.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text(viewModel.isWorkspaceExpanded ? "Compact" : "Workspace")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(viewModel.isWorkspaceExpanded ? Color.white : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    viewModel.isWorkspaceExpanded
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(Color.primary.opacity(0.07)),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help("Expand or collapse interactive VS-Code-style Workspace panel")
            .accessibilityLabel(viewModel.isWorkspaceExpanded ? "Collapse Workspace" : "Expand Workspace")

            Button {
                viewModel.toggleActionMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.isActionModeEnabled ? "bolt.fill" : "bolt")
                        .font(.system(size: 10, weight: .semibold))
                    Text(viewModel.isActionModeEnabled ? "Action On" : "Chat")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(viewModel.isActionModeEnabled ? Color.white : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    viewModel.isActionModeEnabled
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(Color.primary.opacity(0.07)),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isSending)
            .help("Toggle Laptop Action Mode (run safe desktop/app tools with approval)")
            .accessibilityLabel(viewModel.isActionModeEnabled ? "Disable Laptop Action Mode" : "Enable Laptop Action Mode")

            if !viewModel.turns.isEmpty && !viewModel.isSending {
                Button {
                    viewModel.clearConversation()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Clear conversation")
                .accessibilityLabel("Clear conversation")
            }

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Close (Esc)")
            .accessibilityLabel("Close conversation")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var transcriptArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if viewModel.turns.isEmpty {
                        emptyPromptState
                    } else {
                        ForEach(viewModel.turns) { turn in
                            turnBubble(turn)
                                .id(turn.id)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("chat-bottom-anchor")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .onChange(of: viewModel.turns.count) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: viewModel.turns.last?.content) { _, _ in
                scrollToBottom(proxy: proxy)
            }
        }
    }

    private var emptyPromptState: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hey, what can I help with?")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("Ask me anything, research Wikipedia & the web, or run safe Mac actions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
            )

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                ForEach(Self.starterPrompts, id: \.prompt) { item in
                    Button {
                        _ = viewModel.submitQuickPrompt(item.prompt)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon)
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                            Text(item.label)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                Label("⌘K toggle", systemImage: "command")
                Label("⌥Space voice", systemImage: "mic")
                Label("Esc close", systemImage: "escape")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func turnBubble(_ turn: ChatConversationTurn) -> some View {
        HStack {
            if turn.role == .user {
                Spacer(minLength: 42)
            }

            VStack(alignment: turn.role == .user ? .trailing : .leading, spacing: 5) {
                if turn.role == .assistant && turn.isActionTurn {
                    HStack(spacing: 5) {
                        if turn.isStreaming {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(turn.isStreaming ? "Running desktop action…" : "Desktop Action")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(turn.isStreaming ? Color.secondary : Color.accentColor)
                    }
                }

                if turn.content.isEmpty && turn.isStreaming && !turn.isActionTurn {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Thinking…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if !turn.content.isEmpty {
                    if turn.role == .assistant {
                        let segments = ChatWorkspaceParser.parseSegments(turn.content)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(segments) { segment in
                                switch segment {
                                case .markdown(_, let prose):
                                    Text(markdownAttributedText(prose))
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.primary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                case .codeBlock(_, let language, let code):
                                    codeBlockCard(language: language, code: code)
                                }
                            }
                        }
                    } else {
                        Text(turn.content)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if turn.isCancelled {
                    Text("Stopped")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if turn.role == .assistant && !turn.citations.isEmpty && !turn.isStreaming {
                    citationStrip(for: turn.citations)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                turn.role == .user
                    ? AnyShapeStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.18, green: 0.51, blue: 0.97),
                                Color(red: 0.12, green: 0.40, blue: 0.88),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    : AnyShapeStyle(
                        turn.isActionTurn
                            ? Color.accentColor.opacity(0.09)
                            : Color.primary.opacity(0.075)
                    ),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        turn.role == .user
                            ? Color.white.opacity(0.14)
                            : (turn.isActionTurn ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.10)),
                        lineWidth: 0.75
                    )
            )

            if turn.role == .assistant {
                Spacer(minLength: 28)
            }
        }
    }

    private var workspaceSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Label("EXPLORER", systemImage: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    _ = viewModel.openWorkspaceFolder()
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Open Desktop/Documents folder")
                .accessibilityLabel("Open workspace folder")

                Button {
                    viewModel.refreshWorkspaceFiles()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Refresh Workspace")
                .accessibilityLabel("Refresh workspace files")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if let rootPath = viewModel.openedWorkspaceRootPath {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    Text(URL(fileURLWithPath: rootPath).lastPathComponent)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Button("Default") {
                        viewModel.resetWorkspaceToDefaultFolders()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }

            Divider().opacity(0.35)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if viewModel.workspaceFiles.isEmpty {
                        Text("Open a folder, build a project, or save snippets to browse, edit, and run code here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(10)
                    } else {
                        ForEach(viewModel.workspaceFiles) { entry in
                            let isSelected = viewModel.selectedWorkspaceFileId == entry.id
                            Button {
                                viewModel.selectWorkspaceFile(entry)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: entry.sourceKind == .project ? "folder.fill" : "doc.text.fill")
                                        .font(.caption)
                                        .foregroundStyle(entry.sourceKind == .project ? Color.accentColor : Color.secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(entry.language.uppercased())
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: viewModel.isConsoleExpanded || viewModel.consoleOutput != nil ? 135 : 195)

            if let selected = viewModel.selectedWorkspaceFile {
                Divider().opacity(0.35)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        if viewModel.hasUnsavedWorkspaceChanges {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                        }
                        Text(selected.title)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        if selected.isRunnableCode {
                            Button {
                                Task { _ = await viewModel.runSelectedWorkspaceCode() }
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(viewModel.isRunningWorkspaceCode)
                            .help("Run \(selected.title) in ECHO sandbox")
                            .accessibilityLabel("Run selected file")
                        }
                        Button(viewModel.workspaceViewMode == .view ? "• View" : "View") {
                            viewModel.setWorkspaceViewMode(.view)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        if selected.isEditableText {
                            Button(viewModel.workspaceViewMode == .edit ? "• Edit" : "Edit") {
                                viewModel.setWorkspaceViewMode(.edit)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        if selected.isWebPreviewable {
                            Button(viewModel.workspaceViewMode == .preview ? "• Play" : "Play") {
                                viewModel.setWorkspaceViewMode(.preview)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                        }
                        if viewModel.workspaceViewMode == .preview {
                            Button {
                                viewModel.reloadWorkspacePreview()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Reload live preview")
                        }
                        if viewModel.isWorkspaceEditing {
                            Button("Save") {
                                Task { _ = await viewModel.saveWorkspaceDraft() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(!viewModel.hasUnsavedWorkspaceChanges || viewModel.isWorkspaceSaving)
                        }
                        Button("VS Code") {
                            Task { await viewModel.openPathInVSCode(selected.path) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    if viewModel.workspaceViewMode == .preview && selected.isWebPreviewable {
                        WorkspaceWebPreviewView(
                            filePath: selected.path,
                            revision: viewModel.previewRevision
                        )
                        .frame(minHeight: 190, maxHeight: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        )
                    } else if viewModel.isWorkspaceEditing {
                        TextEditor(text: $viewModel.workspaceEditorDraft)
                            .font(.system(size: 11, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(minHeight: 120, maxHeight: 210)
                            .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6))
                    } else if let preview = viewModel.selectedWorkspacePreview {
                        ScrollView([.vertical, .horizontal]) {
                            Text(preview)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(6)
                        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    }

                    if selected.isEditableText {
                        HStack(spacing: 6) {
                            Button {
                                viewModel.isWorkspaceMultiFileEdit.toggle()
                            } label: {
                                Text(viewModel.isWorkspaceMultiFileEdit ? "Project" : "File")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        viewModel.isWorkspaceMultiFileEdit
                                            ? Color.accentColor.opacity(0.20)
                                            : Color.primary.opacity(0.08),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isAIEditingFile)
                            .help("Switch between single-file edit and multi-file Workspace coding loop")

                            TextField(
                                viewModel.isWorkspaceMultiFileEdit
                                    ? "Ask ECHO to edit workspace folder…"
                                    : "Ask ECHO to edit \(selected.title)…",
                                text: $viewModel.aiEditInstruction
                            )
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.mini)
                            .disabled(viewModel.isAIEditingFile)
                            .onSubmit {
                                Task { _ = await viewModel.submitAIEditForSelectedFile() }
                            }

                            Button {
                                Task { _ = await viewModel.submitAIEditForSelectedFile() }
                            } label: {
                                if viewModel.isAIEditingFile {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Text("AI Edit")
                                        .font(.caption2.weight(.semibold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(
                                viewModel.isAIEditingFile
                                    || viewModel.aiEditInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }
                    }
                }
                .padding(10)
            } else {
                Spacer()
            }

            if viewModel.isConsoleExpanded || viewModel.consoleOutput != nil || viewModel.isRunningWorkspaceCode {
                Divider().opacity(0.35)
                workspaceConsoleDrawer
            }

            Divider().opacity(0.35)
            HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 6, height: 6)
                Text("13 Tools · Skills · Diff Edit")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("Refresh Saved Skills") {
                        Task { await viewModel.loadLearnedSkills() }
                    }
                    Divider()
                    if viewModel.learnedSkills.isEmpty {
                        Text("No saved procedural skills yet")
                    } else {
                        ForEach(viewModel.learnedSkills.prefix(8)) { skill in
                            Button("\(skill.title ?? "Skill") (ok=\(skill.successCount ?? 0))") {
                                _ = viewModel.runLearnedSkill(skill)
                            }
                        }
                    }
                } label: {
                    Label("Skills", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .onAppear {
                    Task { await viewModel.loadLearnedSkills() }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 315)
        .background(Color.black.opacity(0.12))
    }

    private var workspaceConsoleDrawer: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Label("CONSOLE", systemImage: "terminal")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if viewModel.isRunningWorkspaceCode {
                    ProgressView()
                        .controlSize(.mini)
                } else if let output = viewModel.consoleOutput {
                    Text(output.timedOut ? "TIMEOUT" : "exit \(output.exitCode)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(output.succeeded ? Color.green : Color.orange)
                    Text("\(Int(output.durationMs.rounded()))ms")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Button {
                    viewModel.clearWorkspaceConsole()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Clear console output")
                .accessibilityLabel("Clear workspace console")
            }

            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 4) {
                    if let output = viewModel.consoleOutput {
                        if !output.stdout.isEmpty {
                            Text(output.stdout)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        if !output.stderr.isEmpty {
                            Text(output.stderr)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Color.orange)
                                .textSelection(.enabled)
                        }
                        if output.stdout.isEmpty && output.stderr.isEmpty {
                            Text("(no output)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else if viewModel.isRunningWorkspaceCode {
                        Text("Running inside sandbox…")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 105)
            .padding(6)
            .background(Color.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func codeBlockCard(language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language.uppercased())
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    viewModel.copyCodeSnippet(code)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.borderless)
                Button {
                    Task { _ = await viewModel.saveCodeSnippet(code, language: language) }
                } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.borderless)
                Button {
                    Task { await viewModel.saveAndOpenSnippetInVSCode(code, language: language) }
                } label: {
                    Label("VS Code", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.08))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color.primary)
                    .textSelection(.enabled)
                    .padding(9)
            }
        }
        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }

    private func workspaceToastStrip(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
            Text(message)
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button {
                viewModel.dismissWorkspaceToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.green.opacity(0.10))
    }

    private func markdownAttributedText(_ raw: String) -> AttributedString {
        if let parsed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return parsed
        }
        return AttributedString(raw)
    }

    private func citationStrip(for citations: [BridgeRagCitation]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(citations, id: \.chunkId) { citation in
                    let isWebCitation = citation.fileUri.lowercased().hasPrefix("http://")
                        || citation.fileUri.lowercased().hasPrefix("https://")
                    let displayLabel: String = {
                        if isWebCitation {
                            let hostOrTitle = citation.sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
                            return hostOrTitle.isEmpty ? (URL(string: citation.fileUri)?.host ?? "Web Source") : hostOrTitle
                        }
                        let filename = URL(fileURLWithPath: citation.sourcePath).lastPathComponent
                        let pageSuffix = citation.pageNumber.map { " p.\($0)" } ?? ""
                        return "\(filename)\(pageSuffix)"
                    }()
                    Button {
                        viewModel.openCitation(citation)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isWebCitation ? "globe" : "doc.text")
                                .font(.caption2)
                            Text("[\(citation.citationIndex)] \(displayLabel)")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(citationHelpText(for: citation))
                    .accessibilityLabel("Open citation \(citation.citationIndex): \(displayLabel)")
                }
            }
        }
    }

    private func citationHelpText(for citation: BridgeRagCitation) -> String {
        var parts: [String] = []
        if let section = citation.section, !section.isEmpty {
            parts.append("Section: \(section)")
        }
        parts.append(citation.snippet)
        parts.append(citation.sourcePath)
        return parts.joined(separator: "\n")
    }

    private func emotionToneStrip(tone: BridgeEmotionToneMetadata) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "heart.text.square.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.pink)
            Text("Tone: \(tone.primaryEmotion.capitalized)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
            if let top = tone.detectedEmotions.first {
                Text(String(format: "%.0f%%", top.probability * 100.0))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let trendLabel = tone.displayTrendLabel {
                Text("· \(trendLabel)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                viewModel.toggleEmotionAwareness()
            } label: {
                Text("GoEmotions On")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Click to turn off GoEmotions emotional tone awareness")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.pink.opacity(0.07))
    }

    private func errorStrip(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            if viewModel.permissionRecoveryURL != nil {
                Button("Open Settings") {
                    _ = viewModel.openPermissionSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityLabel("Open Microphone Settings")
            }
            Button {
                viewModel.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }

    private var composerBar: some View {
        HStack(spacing: 8) {
            Button {
                Task { await viewModel.toggleVoiceCapture() }
            } label: {
                Image(systemName: viewModel.isVoiceCapturing ? "mic.fill" : "mic")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(viewModel.isVoiceCapturing ? Color.red : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        viewModel.isVoiceCapturing
                            ? Color.red.opacity(0.14)
                            : Color.primary.opacity(0.05),
                        in: Circle()
                    )
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isSending)
            .help("Toggle voice capture (⌥Space)")
            .accessibilityLabel(viewModel.isVoiceCapturing ? "Stop voice capture" : "Start voice capture")

            Button {
                viewModel.toggleEmotionAwareness()
            } label: {
                Image(systemName: viewModel.isEmotionAwarenessEnabled ? "heart.text.square.fill" : "heart.text.square")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(viewModel.isEmotionAwarenessEnabled ? Color.pink : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        viewModel.isEmotionAwarenessEnabled
                            ? Color.pink.opacity(0.14)
                            : Color.primary.opacity(0.05),
                        in: Circle()
                    )
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isSending)
            .help(
                viewModel.isEmotionAwarenessEnabled
                    ? "Emotional Tone Awareness On (GoEmotions) — click to disable"
                    : "Enable Emotional Tone Awareness (GoEmotions)"
            )
            .accessibilityLabel(
                viewModel.isEmotionAwarenessEnabled
                    ? "Disable Emotional Tone Awareness"
                    : "Enable Emotional Tone Awareness"
            )

            TextField(
                viewModel.isActionModeEnabled
                    ? "Action mode: open app, find files, open URL…"
                    : "Message ECHO, or say \"open WhatsApp\"…",
                text: $viewModel.draftInput
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($isComposerFocused)
            .disabled(viewModel.isSending)
            .onSubmit {
                if viewModel.canSubmit {
                    viewModel.submitMessage()
                }
            }

            if viewModel.isSending {
                Button("Stop") {
                    viewModel.cancelActiveTurn(returnToListening: true)
                    isComposerFocused = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
                .accessibilityLabel("Cancel response")
            } else {
                Button {
                    viewModel.submitMessage()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(viewModel.canSubmit ? Color.accentColor : Color.secondary.opacity(0.45))
                }
                .buttonStyle(.borderless)
                .disabled(!viewModel.canSubmit)
                .accessibilityLabel("Send message")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Color.primary.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    viewModel.isActionModeEnabled ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var phaseTintColor: Color {
        switch viewModel.phase {
        case .idle:
            return .secondary
        case .listening:
            return .blue
        case .thinking:
            return .orange
        case .talking:
            return .green
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
    }
}
