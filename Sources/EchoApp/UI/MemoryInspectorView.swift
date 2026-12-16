import EchoBridge
import SwiftUI

/// Interactive SwiftUI Inspector for ECHO's 5-type Memory Engine (`PHASE-H H4`).
/// Supports full search, provenance & confidence inspection, inline editing, pinning, deletion,
/// procedural workflow steps, and live cognitive recall preview.
public struct MemoryInspectorView: View {
    @Bindable var viewModel: MemoryInspectorViewModel
    @State private var showAddSheet = false
    @State private var newType: BridgeMemoryType = .semantic
    @State private var newFieldA = ""
    @State private var newFieldB = ""
    @State private var newFieldC = ""
    @State private var newPinned = true

    public init(viewModel: MemoryInspectorViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbarBar
            Divider()
            bannersBar

            HSplitView {
                memoryListPane
                    .frame(minWidth: 270, idealWidth: 310, maxWidth: 390)
                detailPane
                    .frame(minWidth: 440, maxWidth: .infinity)
            }

            Divider()
            recallPreviewFooter
        }
        .frame(minWidth: 820, minHeight: 540)
        .task {
            await viewModel.refresh()
        }
        .sheet(isPresented: $showAddSheet) {
            addMemorySheet
        }
    }

    private var toolbarBar: some View {
        HStack(spacing: 10) {
            TextField("Search memories…", text: $viewModel.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    Task { await viewModel.refresh() }
                }

            Picker("Type", selection: $viewModel.selectedFilterType) {
                Text("All Types").tag(BridgeMemoryType?.none)
                ForEach(BridgeMemoryType.allCases) { type in
                    Text(type.displayName).tag(BridgeMemoryType?.some(type))
                }
            }
            .frame(width: 145)
            .onChange(of: viewModel.selectedFilterType) { _, _ in
                Task { await viewModel.refresh() }
            }

            Button("Search") {
                Task { await viewModel.refresh() }
            }

            Button("Add…") {
                showAddSheet = true
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var bannersBar: some View {
        if let err = viewModel.errorBanner {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.caption)
                Spacer()
                Button("Dismiss") { viewModel.dismissBanners() }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.12))
        } else if let status = viewModel.statusBanner {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(status)
                    .font(.caption)
                Spacer()
                Button("Dismiss") { viewModel.dismissBanners() }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.10))
        }
    }

    private var memoryListPane: some View {
        List(viewModel.records, id: \.uniqueKey, selection: $viewModel.selectedRecordKey) { item in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.memoryType.displayName.uppercased())
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    if item.userPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Text("\(Int((item.confidence * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(item.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(item.displayBody)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 4)
            .tag(item.uniqueKey)
        }
        .onChange(of: viewModel.selectedRecordKey) { _, newKey in
            let match = viewModel.records.first { $0.uniqueKey == newKey }
            viewModel.selectRecord(match)
        }
        .overlay {
            if viewModel.records.isEmpty && !viewModel.isLoading {
                ContentUnavailableView(
                    "No Matching Memories",
                    systemImage: "brain",
                    description: Text("Try clearing filters or adding a memory.")
                )
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let selected = viewModel.selectedRecord {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(selected.displayTitle)
                                .font(.headline)
                            Text("ID #\(selected.id) • \(selected.memoryType.displayName) • Source: \(selected.source)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(selected.userPinned ? "Unpin" : "Pin") {
                            Task { _ = await viewModel.togglePin(selected) }
                        }
                        Button("Delete", role: .destructive) {
                            Task { _ = await viewModel.deleteRecord(selected) }
                        }
                    }

                    GroupBox("Provenance & Lifecycle") {
                        VStack(alignment: .leading, spacing: 4) {
                            metadataRow("Created", selected.createdAt)
                            metadataRow("Last Accessed", selected.lastAccessedAt)
                            metadataRow("Expires At", selected.expiresAt ?? "Never")
                            if let supersededBy = selected.supersededBy {
                                metadataRow("Superseded By", "#\(supersededBy)")
                            }
                            if selected.memoryType == .procedural {
                                metadataRow(
                                    "Verification",
                                    "ok=\(selected.successCount ?? 0) / fail=\(selected.failureCount ?? 0) • last=\(selected.lastVerifiedAt ?? "never")"
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GroupBox("Edit Memory") {
                        VStack(alignment: .leading, spacing: 10) {
                            switch selected.memoryType {
                            case .semantic:
                                labeledField("Subject", text: $viewModel.draftSecondaryText)
                                labeledField("Category", text: $viewModel.draftTertiaryText)
                                labeledEditor("Fact", text: $viewModel.draftPrimaryText)
                            case .episodic:
                                labeledField("Tags (comma-separated)", text: $viewModel.draftSecondaryText)
                                labeledEditor("Summary", text: $viewModel.draftPrimaryText)
                            case .preference:
                                labeledField("Preference Key", text: $viewModel.draftSecondaryText)
                                labeledField("Scope", text: $viewModel.draftTertiaryText)
                                labeledEditor("Preference Value", text: $viewModel.draftPrimaryText)
                            case .procedural:
                                labeledField("Workflow Title", text: $viewModel.draftSecondaryText)
                                labeledField("Trigger Pattern", text: $viewModel.draftTertiaryText)
                                labeledEditor("Steps (one per line)", text: $viewModel.draftPrimaryText)
                            case .sessionTurn:
                                labeledEditor("Turn Content", text: $viewModel.draftPrimaryText)
                            }

                            HStack {
                                Text("Confidence: \(String(format: "%.2f", viewModel.draftConfidence))")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 115, alignment: .leading)
                                Slider(value: $viewModel.draftConfidence, in: 0.0...1.0, step: 0.05)
                            }
                            HStack {
                                Text("Importance: \(String(format: "%.2f", viewModel.draftImportance))")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 115, alignment: .leading)
                                Slider(value: $viewModel.draftImportance, in: 0.0...1.0, step: 0.05)
                            }
                            Toggle("Pinned (Protected from expiration)", isOn: $viewModel.draftPinned)

                            HStack {
                                Spacer()
                                Button("Save Changes") {
                                    Task { _ = await viewModel.saveDraftEdits() }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView(
                "Select a Memory",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Inspect provenance, edit values, pin, or delete records.")
            )
        }
    }

    private var recallPreviewFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recall Ranking Preview")
                    .font(.caption.bold())
                TextField("Test cognitive recall query…", text: $viewModel.recallPreviewQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await viewModel.runRecallPreview() } }
                Button("Simulate Recall") {
                    Task { await viewModel.runRecallPreview() }
                }
            }
            if !viewModel.recalledPreview.isEmpty {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.recalledPreview) { hit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("[\(hit.memoryType.displayName)] score=\(String(format: "%.2f", hit.score))")
                                    .font(.caption2.bold())
                                Text(hit.content)
                                    .font(.caption2)
                                    .lineLimit(2)
                                Text("rec=\(String(format: "%.2f", hit.recencyScore)) imp=\(String(format: "%.2f", hit.importanceScore)) rel=\(String(format: "%.2f", hit.relevanceScore))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(6)
                            .frame(width: 240, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.10)))
                        }
                    }
                }
            }
        }
        .padding(10)
    }

    private var addMemorySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Memory Record")
                .font(.headline)

            Picker("Memory Type", selection: $newType) {
                Text("Semantic").tag(BridgeMemoryType.semantic)
                Text("Preference").tag(BridgeMemoryType.preference)
                Text("Episodic").tag(BridgeMemoryType.episodic)
                Text("Procedural").tag(BridgeMemoryType.procedural)
            }

            switch newType {
            case .semantic:
                TextField("Subject (e.g. user)", text: $newFieldA).textFieldStyle(.roundedBorder)
                TextField("Fact (e.g. Prefers concise replies)", text: $newFieldB).textFieldStyle(.roundedBorder)
                TextField("Category (e.g. communication)", text: $newFieldC).textFieldStyle(.roundedBorder)
            case .preference:
                TextField("Preference Key (e.g. tone)", text: $newFieldA).textFieldStyle(.roundedBorder)
                TextField("Value (e.g. direct)", text: $newFieldB).textFieldStyle(.roundedBorder)
                TextField("Scope (default: global)", text: $newFieldC).textFieldStyle(.roundedBorder)
            case .episodic:
                TextField("Summary", text: $newFieldB).textFieldStyle(.roundedBorder)
                TextField("Tags (comma-separated)", text: $newFieldA).textFieldStyle(.roundedBorder)
            case .procedural:
                TextField("Workflow Title", text: $newFieldA).textFieldStyle(.roundedBorder)
                TextField("Trigger Pattern", text: $newFieldC).textFieldStyle(.roundedBorder)
                TextField("Steps (comma-separated)", text: $newFieldB).textFieldStyle(.roundedBorder)
            case .sessionTurn:
                EmptyView()
            }

            Toggle("Pin Memory", isOn: $newPinned)

            HStack {
                Spacer()
                Button("Cancel") { showAddSheet = false }
                Button("Create") {
                    Task {
                        let req = buildCreateRequest()
                        if await viewModel.createMemory(req) != nil {
                            newFieldA = ""
                            newFieldB = ""
                            newFieldC = ""
                            showAddSheet = false
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 420)
    }

    private func buildCreateRequest() -> BridgeMemoryCreateRequest {
        switch newType {
        case .semantic:
            return BridgeMemoryCreateRequest(
                memoryType: .semantic,
                userPinned: newPinned,
                subject: newFieldA.isEmpty ? "user" : newFieldA,
                fact: newFieldB,
                category: newFieldC.isEmpty ? "general" : newFieldC
            )
        case .preference:
            return BridgeMemoryCreateRequest(
                memoryType: .preference,
                userPinned: newPinned,
                scope: newFieldC.isEmpty ? "global" : newFieldC,
                prefKey: newFieldA,
                prefValue: newFieldB
            )
        case .episodic:
            let tags = newFieldA.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return BridgeMemoryCreateRequest(
                memoryType: .episodic,
                userPinned: newPinned,
                summary: newFieldB,
                contextTags: tags
            )
        case .procedural:
            let steps = newFieldB.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return BridgeMemoryCreateRequest(
                memoryType: .procedural,
                userPinned: newPinned,
                title: newFieldA,
                triggerPattern: newFieldC,
                steps: steps
            )
        case .sessionTurn:
            return BridgeMemoryCreateRequest(memoryType: .sessionTurn, content: newFieldB)
        }
    }

    private func metadataRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    private func labeledField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private func labeledEditor(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.callout)
                .frame(minHeight: 72, maxHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
        }
    }
}
