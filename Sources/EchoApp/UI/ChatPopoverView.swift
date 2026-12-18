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
        VStack(spacing: 0) {
            headerBar

            Divider()
                .opacity(0.35)

            transcriptArea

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
        .frame(width: 380, height: 460)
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
                    Text(turn.content)
                        .font(.system(size: 13))
                        .foregroundStyle(turn.role == .user ? Color.white : Color.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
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
                    ? AnyShapeStyle(Color.accentColor)
                    : AnyShapeStyle(
                        turn.isActionTurn
                            ? Color.accentColor.opacity(0.08)
                            : Color.primary.opacity(0.07)
                    ),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        turn.role == .user
                            ? Color.clear
                            : (turn.isActionTurn ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.08)),
                        lineWidth: 0.75
                    )
            )

            if turn.role == .assistant {
                Spacer(minLength: 28)
            }
        }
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
