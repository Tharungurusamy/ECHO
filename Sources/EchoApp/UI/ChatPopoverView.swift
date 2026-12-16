import EchoBridge
import SwiftUI

/// Compact, floating native SwiftUI conversation card anchored beside ECHO (`PHASE-G G4`).
public struct ChatPopoverView: View {
    @Bindable private var viewModel: ChatPopoverViewModel
    private let onDismiss: () -> Void
    @FocusState private var isComposerFocused: Bool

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
                .opacity(0.45)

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
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.blue.opacity(0.08))
            }

            Divider()
                .opacity(0.45)

            composerBar
        }
        .frame(width: 356, height: 416)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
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

            Text("ECHO")
                .font(.headline.weight(.semibold))

            Text(viewModel.statusLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(phaseTintColor.opacity(0.14), in: Capsule())

            Spacer()

            if !viewModel.turns.isEmpty && !viewModel.isSending {
                Button {
                    viewModel.clearConversation()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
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
        .padding(.vertical, 10)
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
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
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
        VStack(alignment: .leading, spacing: 6) {
            Text("Ask ECHO anything…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Text("Press Return to send, Esc to close, or click ECHO anytime.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func turnBubble(_ turn: ChatConversationTurn) -> some View {
        HStack {
            if turn.role == .user {
                Spacer(minLength: 36)
            }

            VStack(alignment: turn.role == .user ? .trailing : .leading, spacing: 4) {
                if turn.content.isEmpty && turn.isStreaming {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Thinking…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(turn.content)
                        .font(.callout)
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
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                turn.role == .user
                    ? AnyShapeStyle(Color.accentColor)
                    : AnyShapeStyle(Color.primary.opacity(0.08)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                    let filename = URL(fileURLWithPath: citation.sourcePath).lastPathComponent
                    let pageSuffix = citation.pageNumber.map { " p.\($0)" } ?? ""
                    Button {
                        viewModel.openCitation(citation)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text")
                                .font(.caption2)
                            Text("[\(citation.citationIndex)] \(filename)\(pageSuffix)")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(citationHelpText(for: citation))
                    .accessibilityLabel("Open citation \(citation.citationIndex): \(filename)")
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
                    .font(.system(size: 16))
                    .foregroundStyle(viewModel.isVoiceCapturing ? Color.red : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isSending)
            .help("Toggle voice capture (⌥Space)")
            .accessibilityLabel(viewModel.isVoiceCapturing ? "Stop voice capture" : "Start voice capture")

            Button {
                viewModel.toggleActionMode()
            } label: {
                Image(systemName: viewModel.isActionModeEnabled ? "bolt.circle.fill" : "bolt.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(viewModel.isActionModeEnabled ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isSending)
            .help("Toggle Laptop Action Mode (run safe desktop/app tools with approval)")
            .accessibilityLabel(viewModel.isActionModeEnabled ? "Disable Laptop Action Mode" : "Enable Laptop Action Mode")

            TextField(
                viewModel.isActionModeEnabled
                    ? "Action mode: open app, search files, or open URL…"
                    : "Message ECHO or ask to open apps/files…",
                text: $viewModel.draftInput
            )
                .textFieldStyle(.plain)
                .font(.callout)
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
                        .font(.system(size: 20))
                }
                .buttonStyle(.borderless)
                .disabled(!viewModel.canSubmit)
                .accessibilityLabel("Send message")
            }
        }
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
