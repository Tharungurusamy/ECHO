import EchoPlatform
import SwiftUI

/// Transparent onboarding & control sheet for Perception tiers, TCC permissions, and denylist rules (`PHASE-M M1`).
public struct PerceptionOnboardingView: View {
    @Bindable private var viewModel: PerceptionOnboardingViewModel

    public init(viewModel: PerceptionOnboardingViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard

                if let banner = viewModel.statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? Color.orange : Color.green)
                        Text(banner.message)
                            .font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                tiersSection
                multimodalConsentSection
                denylistSection
                auditLogSection
            }
            .padding(16)
        }
        .frame(minWidth: 640, minHeight: 540)
        .onAppear {
            viewModel.refresh()
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Desktop Perception & Privacy Controls")
                .font(.headline)
            Text("All Perception tiers start OFF by default. Screen and Accessibility access only run on explicit requests—never in hidden background loops—and denylisted or private windows remain 100% blocked.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var tiersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Perception Tiers")
                .font(.subheadline.weight(.semibold))

            ForEach(PerceptionTier.allCases) { tier in
                tierRow(for: tier)
            }
        }
    }

    private func tierRow(for tier: PerceptionTier) -> some View {
        let status = viewModel.permissionStatus(for: tier)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(
                    tier.title,
                    isOn: Binding(
                        get: { viewModel.isEnabled(for: tier) },
                        set: { viewModel.setTierEnabled($0, for: tier) }
                    )
                )
                .font(.body.weight(.medium))

                Spacer()

                statusBadge(for: status, requiresTCC: tier.requiresSystemTCCPermission)
            }

            VStack(alignment: .leading, spacing: 4) {
                Label("Allowed: \(tier.allowedAccessSummary)", systemImage: "checkmark.shield")
                    .font(.caption)
                Label("Never accesses: \(tier.blockedAccessSummary)", systemImage: "nosign")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if tier.requiresSystemTCCPermission && status != .granted {
                HStack(spacing: 8) {
                    Button("Request Access") {
                        _ = viewModel.requestAccess(for: tier)
                    }
                    Button("Open System Settings…") {
                        _ = viewModel.openSystemSettings(for: tier)
                    }
                    Spacer()
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func statusBadge(for status: PerceptionPermissionStatus, requiresTCC: Bool) -> some View {
        let label: String
        let color: Color
        if !requiresTCC {
            label = "No TCC Prompt Required"
            color = .blue
        } else if status == .granted {
            label = "Authorized"
            color = .green
        } else {
            label = "Not Authorized"
            color = .orange
        }
        return Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var denylistSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sensitive-App & Private Window Denylist")
                .font(.subheadline.weight(.semibold))

            Text("Built-in blocks (\(viewModel.builtInDenylistCount)+ rules): Apple Keychain & Passwords, 1Password, Bitwarden, LastPass, KeePassXC, Dashlane, System Settings, Tor Browser, and Private/Incognito windows are unconditionally excluded.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField("Add bundle ID (e.g. com.chase.app)", text: $viewModel.customDenylistDraft)
                    .textFieldStyle(.roundedBorder)
                Button("Add App") {
                    _ = viewModel.addCustomDenylistBundleID()
                }
            }

            if !viewModel.settings.perceptionCustomDenylistBundleIDs.isEmpty {
                ForEach(viewModel.settings.perceptionCustomDenylistBundleIDs, id: \.self) { bundleID in
                    HStack {
                        Text(bundleID)
                            .font(.caption.monospaced())
                        Spacer()
                        Button("Remove", role: .destructive) {
                            viewModel.removeCustomDenylistBundleID(bundleID)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private var multimodalConsentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                "Allow Multimodal Screen Image Queries (Tier 2)",
                isOn: Binding(
                    get: { viewModel.isMultimodalConsentEnabled },
                    set: { viewModel.setMultimodalConsentEnabled($0) }
                )
            )
            .font(.subheadline.weight(.semibold))

            Text("Off by default. Requires BOTH this setting and explicit per-request confirmation. Crops & downscales one frame strictly in volatile RAM, respects all denylist/private-window rules, and never writes screenshots to disk.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private var auditLogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Perception Privacy Audit Log")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !viewModel.auditEntries.isEmpty {
                    Button("Clear Log", role: .destructive) {
                        viewModel.clearAuditLog()
                    }
                    .controlSize(.small)
                }
            }

            Text("Records only timestamps, tier, coarse app name/bundle ID, redaction count, and outcome—never screen text, window titles, URLs, or pixels.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if viewModel.auditEntries.isEmpty {
                Text("No perception reads recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(viewModel.auditEntries.prefix(20)) { entry in
                    HStack(spacing: 8) {
                        Text(entry.tier.uppercased())
                            .font(.caption2.monospaced().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.14), in: Capsule())
                        Text(entry.appName ?? entry.bundleIdentifier ?? "Unknown app")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        if entry.usedMultimodalImage {
                            Text("IMAGE")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.purple.opacity(0.14), in: Capsule())
                        }
                        if entry.redactionCount > 0 {
                            Text("\(entry.redactionCount) redacted")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.outcome.rawValue)
                            .font(.caption2.monospaced())
                            .foregroundStyle(entry.outcome == .captured ? Color.green : Color.orange)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}
