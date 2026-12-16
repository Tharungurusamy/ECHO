import EchoBehaviour
import EchoBridge
import SwiftUI

/// Lazy SwiftUI panel for 8D personality presets, trait sliders, non-sentience framing, and live InternalState (`PHASE-K K3`).
public struct PersonalitySettingsView: View {
    @Bindable private var viewModel: PersonalitySettingsViewModel

    public init(viewModel: PersonalitySettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar
                nonSentienceCard

                if let errorBanner = viewModel.errorBanner {
                    bannerView(text: errorBanner, tint: .red, icon: "exclamationmark.triangle.fill")
                } else if let statusBanner = viewModel.statusBanner {
                    bannerView(text: statusBanner, tint: .green, icon: "checkmark.circle.fill")
                }

                presetsSection
                traitsSection
                styleAndPriorsSection
                internalStateSection
            }
            .padding(16)
        }
        .frame(minWidth: 660, minHeight: 560)
        .task {
            await viewModel.refresh()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Personality & Internal State")
                    .font(.headline)
                Text("Tune conversational tone and desktop motion baselines synchronously across EchoBehaviour & CognitiveEngine.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Reset to Balanced") {
                Task { _ = await viewModel.resetToBalanced() }
            }
            .disabled(viewModel.isLoading || viewModel.isSaving)

            Button("Refresh") {
                Task { await viewModel.refresh() }
            }
            .disabled(viewModel.isLoading || viewModel.isSaving)
        }
    }

    private var nonSentienceCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
                .padding(.top, 1)
            Text(PersonalitySettingsViewModel.nonSentienceNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Starter Presets")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                ForEach(viewModel.availablePresets, id: \.self) { presetID in
                    let isSelected = viewModel.selectedPreset == presetID && !viewModel.hasUnsavedCustomChanges
                    Button {
                        Task { _ = await viewModel.selectPreset(presetID) }
                    } label: {
                        Text(PersonalitySettingsViewModel.displayTitle(forPreset: presetID))
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isSelected ? .accentColor : .secondary.opacity(0.35))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .disabled(viewModel.isSaving)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var traitsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("8D Personality Traits")
                    .font(.subheadline.weight(.semibold))

                Spacer()

                Text("Profile Label:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    "Custom Label",
                    text: Binding(
                        get: { viewModel.profileName },
                        set: { viewModel.updateProfileName($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)

                Button("Apply Trait Changes") {
                    Task { _ = await viewModel.applyCustomChanges() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSaving || !viewModel.hasUnsavedCustomChanges)
            }

            Divider()

            VStack(spacing: 10) {
                ForEach(PersonalityTraitDimension.allCases) { dimension in
                    let current = viewModel.traitValue(for: dimension)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(dimension.title)
                                .font(.caption.weight(.semibold))
                            Text("— \(dimension.subtitle)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "%.2f", current))
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { viewModel.traitValue(for: dimension) },
                                set: { viewModel.updateTrait(dimension, value: $0) }
                            ),
                            in: 0.0...1.0,
                            step: 0.05
                        )
                        .disabled(viewModel.isSaving)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var styleAndPriorsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Synchronized Cross-System Effect")
                .font(.subheadline.weight(.semibold))

            if !viewModel.stylePreview.isEmpty {
                Text(viewModel.stylePreview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Connect or restart ECHO's AI backend to preview live `[Personality Style]` prompt translation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                priorBadge("Wander Bias", value: String(format: "%+.2f", viewModel.priors.wanderUtilityBias))
                priorBadge("Wander Mult", value: String(format: "%.2fx", viewModel.priors.wanderMultiplier))
                priorBadge("Sit Bias", value: String(format: "%+.2f", viewModel.priors.sitUtilityBias))
                priorBadge("Ambient Mult", value: String(format: "%.2fx", viewModel.priors.ambientCueMultiplier))
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var internalStateSection: some View {
        let s = viewModel.internalState
        let rows: [(String, Double)] = [
            ("Energy", s.energy),
            ("Engagement", s.engagement),
            ("Curiosity", s.curiosity),
            ("Focus", s.focus),
            ("Playfulness", s.playfulness),
            ("Calmness", s.calmness),
        ]

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live Simulated InternalState (Homeostatic `[0.0, 1.0]`)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Sample State") {
                    viewModel.refreshInternalState()
                }
                .controlSize(.small)
            }

            ForEach(rows, id: \.0) { label, value in
                HStack(spacing: 10) {
                    Text(label)
                        .font(.caption)
                        .frame(width: 90, alignment: .leading)
                    ProgressView(value: min(max(value, 0.0), 1.0), total: 1.0)
                    Text(String(format: "%.2f", value))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func priorBadge(_ label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }

    private func bannerView(text: String, tint: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
            Spacer()
        }
        .padding(8)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}
