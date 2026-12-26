import AppKit
import EchoPlatform
import EchoPresence
import SwiftUI
import UniformTypeIdentifiers

/// Narrow three-tab native macOS Settings & Memory Governance view (`Presence`, `Behavior`, `Memory`).
public struct SettingsView: View {
    @Bindable private var viewModel: SettingsViewModel

    @State private var pendingSupersedeItem: MemoryReviewItem?
    @State private var showingClearAllConfirmation = false

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        TabView(selection: $viewModel.selectedTab) {
            presenceTab
                .tabItem {
                    Label("Presence", systemImage: "macwindow")
                }
                .tag(SettingsTab.presence)

            behaviorTab
                .tabItem {
                    Label("Behavior", systemImage: "sparkles")
                }
                .tag(SettingsTab.behavior)

            memoryTab
                .tabItem {
                    Label("Memory", systemImage: "internaldrive")
                }
                .tag(SettingsTab.memory)
        }
        .padding(16)
        .frame(width: 560, height: 520)
        .onAppear {
            viewModel.refreshAllState()
        }
    }

    // MARK: - Tab 1: Presence

    private var presenceTab: some View {
        Form {
            Section("Desktop Window") {
                Toggle("Show ECHO on Desktop", isOn: binding(
                    get: { $0.isDesktopPresenceVisible },
                    set: { $0.isDesktopPresenceVisible = $1 }
                ))

                Picker("Window Level", selection: binding(
                    get: { $0.windowLevel },
                    set: { $0.windowLevel = $1 }
                )) {
                    ForEach(DesktopWindowLevel.allCases, id: \.self) { level in
                        Text(level.rawValue.capitalized).tag(level)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Character Scale")
                        Spacer()
                        Text(String(format: "%.2fx", viewModel.settings.characterScale))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: binding(
                            get: { $0.characterScale },
                            set: { $0.characterScale = $1 }
                        ),
                        in: DesktopWindowConfiguration.minCharacterScale...DesktopWindowConfiguration.maxCharacterScale,
                        step: 0.05
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Window Opacity")
                        Spacer()
                        Text("\(Int((viewModel.settings.windowOpacity * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: binding(
                            get: { $0.windowOpacity },
                            set: { $0.windowOpacity = $1 }
                        ),
                        in: DesktopWindowConfiguration.minOpacity...DesktopWindowConfiguration.maxOpacity,
                        step: 0.05
                    )
                }
            }

            Section("Position & Application Mode") {
                HStack {
                    if let savedOrigin = viewModel.settings.savedWindowOrigin {
                        Text("Saved Origin: (\(Int(savedOrigin.x.rounded())), \(Int(savedOrigin.y.rounded())))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Using Default Placement (Bottom-Right)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Clear Saved") {
                        viewModel.clearSavedWindowOrigin()
                    }
                    .disabled(viewModel.settings.savedWindowOrigin == nil)

                    Button("Reposition to Default") {
                        viewModel.repositionToDefault()
                    }
                }

                Toggle("Menu Bar Only (Hide Dock Icon)", isOn: binding(
                    get: { $0.menuBarOnlyMode },
                    set: { $0.menuBarOnlyMode = $1 }
                ))

                Toggle(
                    "Launch ECHO at Login",
                    isOn: Binding(
                        get: { viewModel.isLaunchAtLoginEnabled },
                        set: { value in viewModel.setLaunchAtLogin(value) }
                    )
                )
                HStack {
                    Text("Login Item Status")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(viewModel.launchAtLoginStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let loginErr = viewModel.launchAtLoginError {
                    Text(loginErr)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack {
                    Spacer()
                    Button("Reset All Settings to Defaults") {
                        viewModel.resetSettingsToDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Behavior

    private var behaviorTab: some View {
        Form {
            Section("Autonomous Presence & Pacing") {
                Toggle("Autonomous Desktop Movement", isOn: binding(
                    get: { $0.isAutonomousBehaviorEnabled },
                    set: { $0.isAutonomousBehaviorEnabled = $1 }
                ))

                Toggle("Adaptive Idle Frame Rate (15 FPS Idle / 60 FPS Active)", isOn: binding(
                    get: { $0.adaptiveIdleFPS },
                    set: { $0.adaptiveIdleFPS = $1 }
                ))

                Toggle("Coarse Activity & Sleep Awareness", isOn: binding(
                    get: { $0.isActivityMonitoringEnabled },
                    set: { $0.isActivityMonitoringEnabled = $1 }
                ))
            }

            Section("Adaptive Policy Routing (Beta)") {
                Toggle("Shadow-Mode Bandit Logging", isOn: binding(
                    get: { $0.isBehaviourShadowModeEnabled },
                    set: { $0.isBehaviourShadowModeEnabled = $1 }
                ))

                Toggle("Enable Contextual Bandit Scoring (Opt-In)", isOn: binding(
                    get: { $0.isAdaptiveBanditScoringEnabled },
                    set: { $0.isAdaptiveBanditScoringEnabled = $1 }
                ))

                Toggle("Auto-Improve Models While Idle (DL-4)", isOn: binding(
                    get: { $0.isAutoContinualLearningEnabled },
                    set: { $0.isAutoContinualLearningEnabled = $1 }
                ))
                .help("Automatically runs safe non-regression continual replay cycles during idle periods (6h cooldown).")

                HStack {
                    Text(
                        viewModel.settings.isAdaptiveBanditScoringEnabled
                            ? "Active Policy: Contextual Bandit (Guarded)"
                            : "Active Policy: Supervised MLP (v0.1.0)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button("Revert to Supervised MLP") {
                        viewModel.revertToSupervisedMLPScoring()
                    }
                    .controlSize(.small)
                    .disabled(!viewModel.settings.isAdaptiveBanditScoringEnabled)
                }
            }

            Section("Personality Identity") {
                Picker("Personality Preset", selection: binding(
                    get: { $0.personalityPreset },
                    set: { $0.personalityPreset = $1 }
                )) {
                    ForEach(PersonalityPreset.allCases, id: \.self) { preset in
                        Text(preset.profile.name).tag(preset)
                    }
                }

                let traits = viewModel.settings.personalityPreset.profile.traits
                VStack(alignment: .leading, spacing: 6) {
                    traitRow("Playfulness", value: traits.playfulness)
                    traitRow("Curiosity", value: traits.curiosity)
                    traitRow("Calmness", value: traits.calmness)
                    traitRow("Activity Tendency", value: traits.activityTendency)
                }
                .padding(.top, 4)

                Button("Tune 8D Personality & Style…") {
                    viewModel.openPersonalitySettings()
                }
                .controlSize(.small)
                .padding(.top, 4)
            }

            Section("Memory Governance") {
                Toggle("Automatic Memory Candidate Processing", isOn: binding(
                    get: { $0.allowsAutomaticMemoryProcessing },
                    set: { $0.allowsAutomaticMemoryProcessing = $1 }
                ))
            }

            Section("Animation Preview") {
                HStack {
                    Text("Active State")
                    Spacer()
                    Text(viewModel.previewState.displayTitle)
                        .font(.caption.bold())
                        .foregroundStyle(viewModel.previewState.isPreviewAvailable ? Color.accentColor : Color.secondary)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                    ForEach(AnimationPreviewPreset.allCases) { preset in
                        Button(preset.rawValue) {
                            _ = viewModel.triggerAnimationPreview(preset)
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(!viewModel.previewState.isPreviewAvailable)
                    }
                }
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Talk Intensity")
                        Spacer()
                        Text(String(format: "%.2f", viewModel.previewTalkIntensity))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { viewModel.previewTalkIntensity },
                                set: { _ = viewModel.updatePreviewTalkIntensity($0) }
                            ),
                            in: 0.0...1.0,
                            step: 0.05
                        )
                        .disabled(!viewModel.previewState.isPreviewAvailable)

                        Button("Speak") {
                            _ = viewModel.triggerAnimationPreview(.talkEnergetic, useSliderIntensity: true)
                        }
                        .controlSize(.small)
                        .disabled(!viewModel.previewState.isPreviewAvailable)
                    }
                }
            }

            Section("Cognitive LLM & Keychain") {
                Picker(
                    "Provider",
                    selection: Binding(
                        get: { viewModel.selectedLLMProvider },
                        set: { viewModel.selectLLMProvider($0) }
                    )
                ) {
                    ForEach(LLMProviderKind.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }

                Picker(
                    "Default Model Tier",
                    selection: Binding(
                        get: { viewModel.selectedLLMDefaultTier },
                        set: { viewModel.selectLLMDefaultTier($0) }
                    )
                ) {
                    ForEach(LLMModelTier.allCases, id: \.self) { tier in
                        Text(tier.displayName).tag(tier)
                    }
                }

                TextField("Fast Model", text: binding(
                    get: { $0.llmFastModel },
                    set: { $0.llmFastModel = $1 }
                ))

                TextField("Reasoning Model", text: binding(
                    get: { $0.llmReasoningModel },
                    set: { $0.llmReasoningModel = $1 }
                ))

                TextField(
                    "Endpoint URL (leave blank for default)",
                    text: Binding(
                        get: { viewModel.settings.llmCustomBaseURL },
                        set: { viewModel.updateCustomBaseURL($0) }
                    )
                )

                Picker(
                    "Fallback Provider",
                    selection: Binding(
                        get: { viewModel.selectedFallbackProvider },
                        set: { viewModel.selectFallbackProvider($0) }
                    )
                ) {
                    Text("None").tag(Optional<LLMProviderKind>.none)
                    ForEach(LLMProviderKind.allCases, id: \.self) { provider in
                        if provider != viewModel.selectedLLMProvider {
                            Text(provider.displayName).tag(Optional(provider))
                        }
                    }
                }

                HStack(spacing: 6) {
                    Text("Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("MLX Server") {
                        viewModel.applyCustomEndpointPreset(
                            baseURL: "http://127.0.0.1:8080/v1",
                            fastModel: "mlx-community/Qwen2.5-7B-Instruct-4bit",
                            reasoningModel: "mlx-community/Qwen2.5-14B-Instruct-4bit",
                            label: "Apple MLX (:8080)"
                        )
                    }
                    Button("LM Studio") {
                        viewModel.applyCustomEndpointPreset(
                            baseURL: "http://127.0.0.1:1234/v1",
                            fastModel: "qwen2.5-7b-instruct",
                            reasoningModel: "qwen2.5-14b-instruct",
                            label: "LM Studio (:1234)"
                        )
                    }
                    Button("Groq") {
                        viewModel.applyCustomEndpointPreset(
                            baseURL: "https://api.groq.com/openai/v1",
                            fastModel: "llama-3.1-8b-instant",
                            reasoningModel: "llama-3.3-70b-versatile",
                            label: "Groq Cloud"
                        )
                    }
                    Button("OpenRouter") {
                        viewModel.applyCustomEndpointPreset(
                            baseURL: "https://openrouter.ai/api/v1",
                            fastModel: "google/gemini-2.5-flash",
                            reasoningModel: "anthropic/claude-sonnet-4",
                            label: "OpenRouter"
                        )
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                HStack {
                    Text("Credential Status")
                    Spacer()
                    if let masked = viewModel.maskedAPIKeySummary {
                        Text("Keychain (\(masked))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.green)
                    } else if !viewModel.selectedLLMProvider.requiresAPIKey {
                        Text(viewModel.selectedLLMProvider == .custom ? "Optional (Bearer key if needed)" : "Local (No API key required)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not Configured")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                HStack {
                    Text("Active Endpoint")
                    Spacer()
                    Text(viewModel.effectiveBaseURLDisplay)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if viewModel.selectedLLMProvider.supportsOptionalAPIKey {
                    HStack(spacing: 8) {
                        SecureField(
                            "Paste API Key (saved only to macOS Keychain)",
                            text: Binding(
                                get: { viewModel.apiKeyDraft },
                                set: { viewModel.apiKeyDraft = $0 }
                            )
                        )
                        Button("Save Key") {
                            _ = viewModel.saveAPIKeyDraft()
                        }
                        .disabled(viewModel.apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if viewModel.maskedAPIKeySummary != nil {
                            Button("Remove", role: .destructive) {
                                _ = viewModel.removeStoredAPIKey()
                            }
                        }
                    }
                }

                if let banner = viewModel.cognitiveStatusBanner {
                    Text(banner.message)
                        .font(.caption)
                        .foregroundStyle(banner.isError ? Color.orange : Color.green)
                }

                Toggle(
                    "Free Wikipedia & Web Research",
                    isOn: Binding(
                        get: { viewModel.settings.isWebResearchEnabled },
                        set: { value in viewModel.updateSettings { $0.isWebResearchEnabled = value } }
                    )
                )
                .help("Automatically research Wikipedia and public web sources when asking factual or web questions in chat.")

                Toggle(
                    "Emotional Tone Awareness (GoEmotions)",
                    isOn: Binding(
                        get: { viewModel.settings.isEmotionAwarenessEnabled },
                        set: { value in viewModel.updateSettings { $0.isEmotionAwarenessEnabled = value } }
                    )
                )
                .help("Locally detect user emotional tone on interactive chat turns using GoEmotions so ECHO responds with fitting empathy. Never runs during idle loops.")
            }

            Section("Voice & Audio") {
                Toggle(
                    "Enable Voice Mode",
                    isOn: Binding(
                        get: { viewModel.settings.isVoiceEnabled },
                        set: { value in viewModel.updateSettings { $0.isVoiceEnabled = value } }
                    )
                )

                Toggle(
                    "Auto-Read Chat Replies Aloud",
                    isOn: Binding(
                        get: { viewModel.settings.isAutoReadRepliesEnabled },
                        set: { value in viewModel.updateSettings { $0.isAutoReadRepliesEnabled = value } }
                    )
                )
                .disabled(!viewModel.settings.isVoiceEnabled)

                Toggle(
                    "Mute Voice Output",
                    isOn: Binding(
                        get: { viewModel.settings.isVoiceMuted },
                        set: { value in viewModel.updateSettings { $0.isVoiceMuted = value } }
                    )
                )
                .disabled(!viewModel.settings.isVoiceEnabled)

                Toggle(
                    "Global Push-to-Talk Hotkey (⌥Space)",
                    isOn: Binding(
                        get: { viewModel.settings.pushToTalkShortcutEnabled },
                        set: { value in viewModel.updateSettings { $0.pushToTalkShortcutEnabled = value } }
                    )
                )
                .disabled(!viewModel.settings.isVoiceEnabled)

                Picker(
                    "Speech Voice",
                    selection: Binding(
                        get: { viewModel.settings.preferredVoiceIdentifier },
                        set: { value in viewModel.updateSettings { $0.preferredVoiceIdentifier = value } }
                    )
                ) {
                    ForEach(viewModel.availableVoices) { voice in
                        Text(voice.name).tag(voice.id)
                    }
                }
                .disabled(!viewModel.settings.isVoiceEnabled)

                Text("Uses on-device Apple Speech recognition & macOS system voices — zero cloud APIs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onAppear {
                viewModel.loadAvailableVoicesIfNeeded()
            }

            Section("Perception & Privacy") {
                HStack {
                    Text("Tiers enabled: \([viewModel.settings.isPerceptionTier0Enabled, viewModel.settings.isPerceptionTier1Enabled, viewModel.settings.isPerceptionTier2Enabled].filter { $0 }.count)/3 · All off by default")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Perception & TCC Access…") {
                        viewModel.openPerceptionSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 3: Memory

    private var memoryTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let banner = viewModel.operationBanner {
                    HStack(spacing: 8) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? Color.orange : Color.green)
                        Text(banner.message)
                            .font(.callout)
                        Spacer()
                        Button("Dismiss") {
                            viewModel.operationBanner = nil
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(banner.isError ? Color.orange.opacity(0.12) : Color.green.opacity(0.10))
                    )
                }

                storageHealthCard
                maintenanceCard
                reviewQueueCard
                portabilityActionsBar
            }
            .padding(4)
        }
        .confirmationDialog(
            "Confirm Superseding Existing Memory",
            isPresented: Binding(
                get: { pendingSupersedeItem != nil },
                set: { if !$0 { pendingSupersedeItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let item = pendingSupersedeItem {
                Button("Supersede Existing Memory", role: .destructive) {
                    viewModel.supersedeReviewItem(id: item.id, explicitUserConfirmed: true)
                    pendingSupersedeItem = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingSupersedeItem = nil
            }
        } message: {
            Text("The existing matched memory will be marked superseded and linked cleanly in history. Approve only if the new statement replaces it.")
        }
        .alert("Clear All Local Memories?", isPresented: $showingClearAllConfirmation) {
            Button("Clear All Memories", role: .destructive) {
                viewModel.clearAllMemoriesConfirmed()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes all persisted memories, relationships, and queued review items from ECHO's local store.")
        }
    }

    private var storageHealthCard: some View {
        GroupBox("Persistence Health") {
            VStack(alignment: .leading, spacing: 6) {
                switch viewModel.storeStatus {
                case .persistentSQLite(let url, let recovered):
                    HStack {
                        Image(systemName: recovered ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                            .foregroundStyle(recovered ? Color.yellow : Color.green)
                        Text(recovered ? "SQLite Persistent (Recovered from Corruption)" : "SQLite Persistent Storage Healthy")
                            .font(.headline)
                        Spacer()
                        Text("\(viewModel.activeMemoryCount) active / \(viewModel.totalStoredMemoryCount) total")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(url.path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                case .ephemeralFallback(let intendedURL, let errorDescription):
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.red)
                        Text("Degraded: Ephemeral In-Memory Fallback Active")
                            .font(.headline)
                        Spacer()
                    }
                    Text("Persistent SQLite storage failed to initialize (\(errorDescription)). Changes in this session will not persist after quit.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let intendedURL {
                        Text("Intended DB: \(intendedURL.path)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private var maintenanceCard: some View {
        GroupBox("Lifecycle Maintenance") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let at = viewModel.lastMaintenanceAt {
                        Text("Last Run: \(at.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                    } else {
                        Text("Last Run: Pending")
                            .font(.caption)
                    }
                    if let report = viewModel.lastMaintenanceReport {
                        Text("Archived: \(report.archivedExpiredCount + report.archivedStaleExperienceCount) · Purged tombstones: \(report.purgedDeletedCount) · Pruned old reviews: \(report.purgedResolvedReviewCount)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Run Maintenance") {
                    viewModel.runMaintenanceNow()
                }
            }
            .padding(4)
        }
    }

    private var reviewQueueCard: some View {
        GroupBox("Pending Candidate Review Queue") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Occupancy: \(viewModel.reviewDiagnostics.pendingCount) / \(viewModel.reviewDiagnostics.maxPendingItems)")
                        .font(.caption)
                        .monospacedDigit()
                    if viewModel.reviewDiagnostics.isAtCapacity {
                        Text("AT CAPACITY")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Text("Rejected Enqueues: \(viewModel.reviewDiagnostics.rejectedEnqueueCountSinceLaunch)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(viewModel.reviewDiagnostics.rejectedEnqueueCountSinceLaunch > 0 ? Color.orange : Color.secondary)
                }

                if viewModel.pendingReviewItems.isEmpty {
                    Text("No pending candidates require review.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(viewModel.pendingReviewItems) { item in
                        reviewRow(for: item)
                        if item.id != viewModel.pendingReviewItems.last?.id {
                            Divider()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private func reviewRow(for item: MemoryReviewItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.proposedCategory.rawValue.capitalized)
                    .font(.caption.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                Text(item.decisionKind == .conflictReview ? "Conflict Review" : "Deferred")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Score \(Int((item.qualityScore * 100).rounded()))%")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Text(item.proposedContent)
                .font(.callout)

            if let matchedID = item.matchedRecordID {
                if let matched = viewModel.matchedRecordPreviews[matchedID], matched.status == .active {
                    Text("Matched Existing (\(matched.source.rawValue)): \(matched.content)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Matched target is stale, modified, or deleted (cannot supersede).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if !item.reasonCodeRawValues.isEmpty {
                Text("Reasons: \(item.reasonCodeRawValues.joined(separator: ", "))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Approve as New") {
                    viewModel.approveReviewItem(id: item.id)
                }
                if let matchedID = item.matchedRecordID,
                   let matched = viewModel.matchedRecordPreviews[matchedID],
                   matched.status == .active,
                   matched.updatedAt <= item.createdAt {
                    Button("Supersede Matched…") {
                        pendingSupersedeItem = item
                    }
                }
                Spacer()
                Button("Dismiss") {
                    viewModel.dismissReviewItem(id: item.id)
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private var portabilityActionsBar: some View {
        HStack {
            Button("Export JSON…") {
                presentExportPanel()
            }
            Button("Import JSON…") {
                presentImportPanel()
            }
            Spacer()
            Button("Clear All Memories…", role: .destructive) {
                showingClearAllConfirmation = true
            }
        }
        .padding(.top, 4)
    }

    private func traitRow(_ label: String, value: Double) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .frame(width: 120, alignment: .leading)
            ProgressView(value: value)
            Text("\(Int((value * 100).rounded()))%")
                .font(.caption2)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func binding<Value>(
        get: @escaping (EchoSettings) -> Value,
        set: @escaping (inout EchoSettings, Value) -> Void
    ) -> Binding<Value> {
        Binding(
            get: { get(viewModel.settings) },
            set: { newValue in
                viewModel.updateSettings { settings in
                    set(&settings, newValue)
                }
            }
        )
    }

    private func presentExportPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "echo-memories.json"
        if panel.runModal() == .OK, let url = panel.url {
            _ = viewModel.writeExport(to: url)
        }
    }

    private func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            _ = viewModel.importMemories(from: url, mergePolicy: .skipExisting)
        }
    }
}
