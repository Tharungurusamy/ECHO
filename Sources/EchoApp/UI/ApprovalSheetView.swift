import EchoBridge
import SwiftUI

/// High-clarity human approval sheet inspecting RiskTier, exact targets, and arguments (`PHASE-N N2`).
public struct ApprovalSheetView: View {
    @Bindable private var viewModel: ApprovalSheetViewModel

    public init(viewModel: ApprovalSheetViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let request = viewModel.activeRequest {
                headerSection(for: request)
                targetsSection(for: request)
                if let diff = viewModel.activeDiffPreview {
                    diffPreviewSection(diff: diff)
                }
                argumentsSection
                controlsSection
            } else {
                Text("No pending approval requests.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .padding(16)
        .frame(minWidth: 500, maxWidth: 560)
    }

    private func headerSection(for request: BridgeAgentApprovalRequestPayload) -> some View {
        let isTier3 = request.riskTier >= 3
        let badgeColor: Color = isTier3 ? .red : .orange

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: isTier3 ? "exclamationmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.title2)
                    .foregroundStyle(badgeColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Action Requires Approval")
                        .font(.headline)
                    Text(request.toolName)
                        .font(.subheadline.monospaced().weight(.semibold))
                }
                Spacer()
                Text("Tier \(request.riskTier) · \(request.riskLabel)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(badgeColor)
            }

            if !request.expiresAt.isEmpty {
                Text("Single-use authorization · expires \(request.expiresAt)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(badgeColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func targetsSection(for request: BridgeAgentApprovalRequestPayload) -> some View {
        if !request.targetPaths.isEmpty || !request.targetUrls.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Verified Targets")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(request.targetPaths, id: \.self) { path in
                    Label(path, systemImage: "folder.fill")
                        .font(.caption.monospaced())
                        .lineLimit(2)
                }
                ForEach(request.targetUrls, id: \.self) { url in
                    Label(url, systemImage: "globe")
                        .font(.caption.monospaced())
                        .lineLimit(2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func diffPreviewSection(diff: String) -> some View {
        let lines = diff.components(separatedBy: "\n")
        return VStack(alignment: .leading, spacing: 6) {
            Text("Proposed Diff")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(diffLineColor(line))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 150)
            .padding(8)
            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private func diffLineColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return .green
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return .red
        }
        if line.hasPrefix("@@") {
            return .cyan
        }
        return .primary
    }

    private var argumentsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Exact Tool Parameters")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if viewModel.sortedArgumentPairs.isEmpty {
                Text("(no arguments)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(viewModel.sortedArgumentPairs, id: \.key) { pair in
                            HStack(alignment: .top, spacing: 8) {
                                Text(pair.key)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .frame(minWidth: 110, alignment: .leading)
                                Text(pair.value)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.primary)
                                    .lineLimit(4)
                                    .textSelection(.enabled)
                                Spacer()
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("Optional note if denying…", text: $viewModel.denialReason)
                .textFieldStyle(.roundedBorder)

            HStack {
                if viewModel.pendingRequests.count > 1 {
                    Text("\(viewModel.pendingRequests.count) pending requests")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Deny", role: .destructive) {
                    Task { await viewModel.submitDecision(approved: false) }
                }
                .disabled(viewModel.isSubmitting)
                .keyboardShortcut(.cancelAction)

                Button("Approve Action") {
                    Task { await viewModel.submitDecision(approved: true) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSubmitting)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
