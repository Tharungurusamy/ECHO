import AppKit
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
