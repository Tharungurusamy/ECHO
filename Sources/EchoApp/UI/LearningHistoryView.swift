import EchoBridge
import SwiftUI

/// Inspectable audit trail of ECHO rapid-learning adaptations with one-click Undo (`PHASE-J J3`).
public struct LearningHistoryView: View {
    @Bindable private var viewModel: LearningHistoryViewModel

    public init(viewModel: LearningHistoryViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if let errorBanner = viewModel.errorBanner {
                bannerView(text: errorBanner, tint: .red, icon: "exclamationmark.triangle.fill")
            } else if let statusBanner = viewModel.statusBanner {
                bannerView(text: statusBanner, tint: .green, icon: "checkmark.circle.fill")
            }

            if !viewModel.activeDeltas.isEmpty {
                activeDeltasSection
            }

            Divider()

            eventsListSection
        }
        .padding(16)
        .frame(minWidth: 680, minHeight: 480)
        .task {
            await viewModel.refresh()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What ECHO Learned")
                    .font(.headline)
                Text("Confidence-gated adaptations with 100% reversible rollback (`NN` weights stay frozen)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("Domain", selection: $viewModel.selectedDomainFilter) {
                Text("All Domains").tag("")
                Text("Behaviour").tag("behaviour")
                Text("Preferences").tag("preference")
                Text("Semantic").tag("semantic")
            }
            .pickerStyle(.menu)
            .frame(width: 145)
            .onChange(of: viewModel.selectedDomainFilter) { _, _ in
                Task { await viewModel.refresh() }
            }

            Toggle("Show Reverted", isOn: $viewModel.includeReverted)
                .toggleStyle(.checkbox)
                .onChange(of: viewModel.includeReverted) { _, _ in
                    Task { await viewModel.refresh() }
                }

            Button("Refresh") {
                Task { await viewModel.refresh() }
            }
            .disabled(viewModel.isLoading)
        }
    }

    private var activeDeltasSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Active Behaviour Policy Deltas (Clamped [-0.5, +0.5])")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(viewModel.activeDeltas, id: \.deltaUid) { item in
                        HStack(spacing: 6) {
                            Text("\(item.targetKey) · \(item.contextScope)")
                                .font(.caption.weight(.medium))
                            Text(String(format: "%+.2f", item.delta))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(item.delta >= 0 ? .blue : .orange)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var eventsListSection: some View {
        if viewModel.isLoading && viewModel.events.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                ProgressView("Loading learning history…")
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.events.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                Text("No learning events recorded yet.")
                    .font(.subheadline.weight(.medium))
                Text("Corrections, response preferences, and behaviour cues appear here with one-click Undo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(viewModel.events, id: \.eventUid) { event in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(event.signalSummary)
                            .font(.body.weight(.medium))
                            .strikethrough(event.isReverted, color: .secondary)

                        Spacer()

                        Text(viewModel.gateBadgeTitle(for: event))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(badgeColor(for: event).opacity(0.16), in: Capsule())
                            .foregroundStyle(badgeColor(for: event))

                        if viewModel.canUndo(event) {
                            Button("Undo") {
                                Task { _ = await viewModel.undoEvent(event) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(viewModel.rollingBackEventID == event.id)
                        }
                    }

                    HStack(spacing: 12) {
                        Label(event.targetDomain, systemImage: "tag")
                        Text("Method: \(event.classifierMethod)")
                        Text(String(format: "Conf: %.2f · Pol: %+.2f", event.confidence, event.polarity))
                        if let key = event.extractedKey, let value = event.extractedValue {
                            Text("\(key): \(value)")
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset)
        }
    }

    private func badgeColor(for event: BridgeLearningEvent) -> Color {
        if event.isReverted { return .secondary }
        if event.applied { return .green }
        return .orange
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
