import EchoBehaviour
import EchoBridge
import EchoPresence
import SwiftUI

/// Live SwiftUI Debug Inspector rendering ECHO's full Stage 1–4 behaviour pipeline, `InternalState`,
/// desktop context, activity/policy multipliers, personality/emotion, rendering/window metrics, and opt-in telemetry.
public struct BehaviourInspectorView: View {
    @Bindable var viewModel: BehaviourInspectorViewModel

    public init(viewModel: BehaviourInspectorViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let s = viewModel.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerControls(s)

                if let statusMessage = viewModel.statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 1. Decision Overview + Controls
                groupBox("Active Directive & Presence") {
                    keyValue("Behaviour ID", s.currentDirective.behaviourID.rawValue, highlight: true)
                    keyValue("Priority Tier", "\(s.currentDirective.priority) (\(s.currentDirective.priority.rawValue))")
                    keyValue("Interruption Policy", s.currentDirective.interruptionPolicy.rawValue)
                    keyValue("Presence Mode", s.presenceMode.rawValue)
                    keyValue("Posture / Session", "\(s.activePostureIntent.rawValue) / \(s.activeExpressionSession.rawValue)")
                    keyValue("Greeting Active", s.isGreetingActive ? "Yes" : "No")
                    keyValue("Decision Cadence", String(format: "%.1f Hz", s.effectiveDecisionCadenceHz))
                    keyValue("Trace ID", s.currentDirective.decisionTraceID.uuidString)
                }

                // 2. Stage 1 Safety Gate
                groupBox("Stage 1 — Hard Safety Gates") {
                    HStack {
                        Toggle(
                            "Quiet Mode (Suppress Autonomous Actions)",
                            isOn: Binding(
                                get: { s.isQuietModeEnabled },
                                set: { viewModel.setQuietModeEnabled($0) }
                            )
                        )
                    }
                    keyValue(
                        "Autonomous Allowed",
                        s.safetyDecision.allowsAutonomousBehavior ? "YES" : "NO (Override: \(s.safetyDecision.overrideBehaviour?.rawValue ?? "none"))",
                        highlight: !s.safetyDecision.allowsAutonomousBehavior
                    )
                    keyValue("Wandering / Cues / Gaze", "\(boolLabel(s.safetyDecision.allowsWandering)) / \(boolLabel(s.safetyDecision.allowsAmbientCues)) / \(boolLabel(s.safetyDecision.allowsCursorReaction))")
                    keyValue(
                        "Typing Inactivity",
                        s.typingInactivitySeconds.map { String(format: "%.2fs (window %.1fs)", $0, s.typingSuppressionWindow) } ?? "N/A"
                    )
                    keyValue(
                        "Active Block Reasons",
                        s.safetyDecision.blockReasons.isEmpty ? "None" : s.safetyDecision.blockReasons.map(\.rawValue).joined(separator: ", ")
                    )
                }

                // 3. Stage 2 Feasibility & Cooldowns
                groupBox("Stage 2 — Feasibility & Cooldown Mask") {
                    if let feasibility = s.feasibilityResult {
                        keyValue("Current Dwell Remaining", String(format: "%.2fs", feasibility.dwellRemainingForCurrent))
                        keyValue(
                            "Allowed Candidates",
                            feasibility.allowedBehaviours.map(\.rawValue).sorted().joined(separator: ", ")
                        )
                        if !feasibility.maskedReasons.isEmpty {
                            Divider()
                            ForEach(feasibility.maskedReasons.keys.sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { id in
                                let reasons = feasibility.maskedReasons[id]?.map(\.rawValue).joined(separator: ", ") ?? ""
                                keyValue("Masked: \(id.rawValue)", reasons)
                            }
                        }
                    } else {
                        Text("Waiting for first evaluation step…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !s.cooldownRemainingByBehaviour.isEmpty {
                        Divider()
                        ForEach(s.cooldownRemainingByBehaviour.keys.sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { id in
                            if let remaining = s.cooldownRemainingByBehaviour[id] {
                                keyValue("Cooldown (\(id.rawValue))", String(format: "%.1fs", remaining))
                            }
                        }
                    }
                }

                // 4. Stage 3 Utility Scorer & Mechanical InternalState
                groupBox("Stage 3 — Utility Scorer & Mechanical InternalState") {
                    Text("InternalState is strictly a mechanical modulation signal (non-sentient).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    barRow("Energy", value: s.internalState.energy)
                    barRow("Engagement", value: s.internalState.engagement)
                    barRow("Curiosity", value: s.internalState.curiosity)
                    barRow("Focus", value: s.internalState.focus)
                    barRow("Playfulness", value: s.internalState.playfulness)
                    barRow("Calmness", value: s.internalState.calmness)

                    if let breakdown = s.utilityBreakdown {
                        Divider()
                        let candidates = breakdown.finalScores.keys.sorted { lhs, rhs in
                            (breakdown.finalScores[lhs] ?? 0) > (breakdown.finalScores[rhs] ?? 0)
                        }
                        ForEach(candidates, id: \.self) { candidate in
                            let base = breakdown.baseRuleScores[candidate] ?? 0.0
                            let nnText = breakdown.advisoryNNScores?[candidate].map { String(format: "%.2f", $0) } ?? "nil"
                            let delta = breakdown.learningDeltas[candidate] ?? 0.0
                            let finalScore = breakdown.finalScores[candidate] ?? 0.0
                            let allowed = s.feasibilityResult?.isAllowed(candidate) ?? true
                            keyValue(
                                "\(candidate.rawValue) \(allowed ? "✓" : "✕")",
                                String(format: "final %.3f (base %.2f | nn %@ | Δ %+.2f)", finalScore, base, nnText, delta)
                            )
                        }
                    }
                }

                // 5. Stage 4 Hysteresis & Interruption Stack
                groupBox("Stage 4 — Hysteresis & Interruption Stack") {
                    keyValue("Switch Threshold", String(format: "%.2f", s.hysteresisSwitchThreshold))
                    if let h = s.hysteresisResult {
                        keyValue("Last Decision", "\(h.selectedBehaviour.rawValue) (\(h.reason.rawValue))")
                        keyValue("Score Comparison", String(format: "current %.3f vs best %.3f", h.currentScore, h.bestCandidateScore))
                    }
                    keyValue("Stack Depth", "\(s.interruptionFrames.count)")
                    ForEach(Array(s.interruptionFrames.enumerated()), id: \.offset) { idx, frame in
                        keyValue(
                            "Frame #\(idx + 1): \(frame.directive.behaviourID.rawValue)",
                            "\(frame.resumeEligibility.rawValue), dwell rem \(String(format: "%.1fs", frame.remainingMinDwell))"
                        )
                    }
                }

                // 6. Sensors, Context, Activity, Personality, Rendering & Memory
                groupBox("Context, Activity, Personality, Rendering & Memory") {
                    keyValue("Foreground App", "\(s.desktopContext.foregroundApplicationName ?? "Unknown") (\(s.desktopContext.contextCategory.rawValue))")
                    keyValue("Bundle ID / Fullscreen", "\(s.desktopContext.foregroundBundleIdentifier ?? "none") / \(boolLabel(s.desktopContext.isFullscreen))")
                    keyValue("Activity State", "\(s.activityState.rawValue) (monitoring \(boolLabel(s.isActivityMonitoringEnabled)))")
                    keyValue(
                        "Resolved Multipliers",
                        String(format: "wander %.2fx | idle %.2fx | settle %.2fx | react %.2fx",
                               s.resolvedPolicy.wanderProbabilityMultiplier,
                               s.resolvedPolicy.idleDurationMultiplier,
                               s.resolvedPolicy.settlingDurationMultiplier,
                               Double(s.resolvedPolicy.reactionIntensity))
                    )
                    keyValue("Personality", s.personalityName)
                    keyValue(
                        "Emotional State",
                        String(format: "val %.2f | eng %.2f | calm %.2f | engage %.2f",
                               s.emotionalState.valence,
                               s.emotionalState.energy,
                               s.emotionalState.calmness,
                               s.emotionalState.engagement)
                    )
                    keyValue(
                        "Window & Renderer",
                        "\(s.renderPacingMode.rawValue) (\(s.preferredFPS) FPS, paused: \(boolLabel(s.isRendererPaused)), scale: \(String(format: "%.2f", Double(s.windowScale))), opacity: \(String(format: "%.2f", Double(s.windowOpacity))))"
                    )
                    keyValue("Animation State", s.animationSummary)
                    keyValue(
                        "Memory Health",
                        "\(s.activeMemoryCount) active, \(s.pendingReviewCount) pending review\(s.isDegradedMemoryStore ? " (EPHEMERAL FALLBACK)" : "")"
                    )
                }

                // 7. Config & Telemetry Controls
                groupBox("Config & Local Opt-In Telemetry") {
                    keyValue("Config Source", s.configLoadResult.sourceDescription)
                    keyValue("Schema / Fallback", "v\(s.configLoadResult.schemaVersion) / \(s.configLoadResult.wasFallback ? "FALLBACK" : "Loaded")")
                    if let err = s.configLoadResult.errorDescription {
                        Text(err).font(.caption2).foregroundStyle(.orange)
                    }
                    Toggle(
                        "Opt-In Local JSONL Decision Telemetry",
                        isOn: Binding(
                            get: { s.isTelemetryEnabled },
                            set: { viewModel.setTelemetryEnabled($0) }
                        )
                    )
                    keyValue("Buffered / Written", "\(s.telemetryPendingCount) pending / \(s.telemetryWrittenCount) written")
                    keyValue("Last Outcome", s.lastTelemetryOutcome ?? "none")
                    keyValue("Log File", s.telemetryLogPath ?? "none")
                    HStack {
                        Button("Flush Telemetry") { _ = viewModel.flushTelemetryNow() }
                            .disabled(!s.isTelemetryEnabled || s.telemetryPendingCount == 0)
                        Button("Reload Config") { _ = viewModel.reloadConfig() }
                    }
                }

                // 8. AI Backend Sidecar Health (PHASE-F)
                groupBox("AI Backend Sidecar (echo_core)") {
                    keyValue(
                        "Connection State",
                        s.backendConnectionState.displayLabel,
                        highlight: s.backendConnectionState == .degraded
                    )
                    keyValue("Sidecar PID", s.backendChildPID.map { "\($0)" } ?? "none")
                    keyValue(
                        "Uptime",
                        s.backendUptimeSeconds.map { String(format: "%.1fs", $0) } ?? "N/A"
                    )
                    keyValue(
                        "Failures / Restarts",
                        "\(s.backendConsecutiveFailures) consecutive / \(s.backendTotalRestarts) total"
                    )
                    keyValue(
                        "Circuit Breaker",
                        s.backendCircuitBreakerOpen ? "OPEN (manual reconnect needed)" : "Closed",
                        highlight: s.backendCircuitBreakerOpen
                    )
                    if let err = s.backendErrorDescription {
                        Text(err).font(.caption2).foregroundStyle(.orange)
                    }
                    Divider()
                    if let nn = s.nnTelemetry {
                        keyValue("NN Advisory Status", nn.statusDetail, highlight: !nn.schemaVerified && nn.lastErrorDescription != nil)
                        keyValue(
                            "NN Model / Schema",
                            "\(nn.modelVersion ?? "none") / \(nn.schemaHash.map { String($0.prefix(12)) } ?? "none") (\(nn.schemaVerified ? "Verified" : "Unverified"))"
                        )
                        if let top = nn.topBehaviour {
                            let pct = nn.confidence.map { String(format: "%.1f%%", $0 * 100.0) } ?? "--"
                            keyValue("NN Top vs Chosen", "\(top) (\(pct)) -> final: \(s.currentDirective.behaviourID.rawValue)")
                        }
                        if let inferMs = nn.inferenceMs {
                            keyValue("NN CPU Forward", String(format: "%.4f ms", inferMs))
                        }
                        if let nnErr = nn.lastErrorDescription {
                            Text(nnErr).font(.caption2).foregroundStyle(.orange)
                        }
                    } else {
                        keyValue("NN Advisory Status", "Custom/Null provider (Rules Only)")
                    }
                    HStack {
                        Button("Reconnect Backend") { viewModel.reconnectBackend() }
                            .disabled(s.backendConnectionState == .starting)
                    }
                }

                // 9. Deep Learning Stack & Continual Control (DL-1..DL-4)
                groupBox("Deep Learning Stack (DL-1–DL-4)") {
                    if let bench = viewModel.dlBenchReport {
                        keyValue(
                            "Overall Gate",
                            bench.allGatesPassed ? "PASSED (\(String(format: "%.2fs", bench.totalEvalSeconds)))" : "FAILED (\(bench.failedGates.joined(separator: ", ")))",
                            highlight: !bench.allGatesPassed
                        )
                        let behVer = bench.behaviour["bundle_version"]?.stringValue ?? "--"
                        let behAcc = bench.behaviour["val_top1_accuracy"]?.doubleValue.map { String(format: "%.1f%%", $0 * 100.0) } ?? "--"
                        let behSafe = bench.behaviour["golden_safety_violations"]?.intValue ?? -1
                        let ucbUpdates = bench.behaviour["neural_ucb_updates"]?.intValue ?? 0
                        keyValue("DL-1 Behaviour", "\(behVer) • top1 \(behAcc) • violations \(behSafe) • UCB \(ucbUpdates)")

                        if let rag = bench.rag {
                            let ragVer = rag["bundle_version"]?.stringValue ?? "--"
                            let rec5 = rag["neural_recall_at_5"]?.doubleValue.map { String(format: "%.1f%%", $0 * 100.0) } ?? "--"
                            let mrr = rag["neural_mrr"]?.doubleValue.map { String(format: "%.3f", $0) } ?? "--"
                            keyValue("DL-2 Neural RAG", "\(ragVer) • Recall@5 \(rec5) • MRR \(mrr)")
                        }
                        if let router = bench.intentRouter {
                            let rVer = router["bundle_version"]?.stringValue ?? "--"
                            let rAcc = router["neural_intent_accuracy"]?.doubleValue.map { String(format: "%.1f%%", $0 * 100.0) } ?? "--"
                            let rP95 = router["neural_latency_p95_ms"]?.doubleValue.map { String(format: "%.3f ms", $0) } ?? "--"
                            keyValue("DL-3 Intent Router", "\(rVer) • acc \(rAcc) • p95 \(rP95)")
                        }
                    } else {
                        Text("Run offline bench to inspect DL-1, DL-2, and DL-3 model health, SHA-256, and latency.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let cont = viewModel.continualResult {
                        Divider()
                        keyValue("DL-4 Bandit Updates", "\(cont.banditUpdatesApplied)")
                        keyValue("DL-4 Replay Samples", "\(cont.routerReplaySamples)")
                        keyValue(
                            "DL-4 Router Promotion",
                            cont.routerPromoted
                                ? "Promoted \(cont.previousRouterVersion ?? "--") -> \(cont.newRouterVersion ?? "--")"
                                : "Kept \(cont.previousRouterVersion ?? "--")\(cont.rejectedReasons.isEmpty ? "" : " (\(cont.rejectedReasons.joined(separator: ", ")))")",
                            highlight: !cont.rejectedReasons.isEmpty
                        )
                    }

                    Toggle(
                        "Auto-Improve Models While Idle (DL-4)",
                        isOn: Binding(
                            get: { viewModel.isAutoContinualLearningEnabled },
                            set: { viewModel.setAutoContinualLearningEnabled($0) }
                        )
                    )
                    .help("Runs gated replay training automatically only while Mac is idle, non-typing, and outside live chats (6h cooldown).")

                    if let hist = viewModel.continualHistory {
                        Divider()
                        keyValue("Active Intent Router", hist.activeRouterVersion ?? "--")
                        keyValue(
                            "Pending Replay Queue",
                            "\(hist.pendingRouterReplaySamples) task(s) • \(hist.pendingFeedbackEvents) feedback signal(s)"
                        )
                        keyValue(
                            "Auto-Replay Eligibility",
                            hist.readyForAutoCycle
                                ? "Ready"
                                : (hist.cooldownRemainingSeconds > 0
                                    ? "Cooldown (\(Int(hist.cooldownRemainingSeconds / 60))m left)"
                                    : "Needs >= 5 new samples")
                        )
                        if !hist.history.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Recent Training Cycles (\(hist.totalCycles))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(hist.history.prefix(4)) { entry in
                                    let verText = entry.routerPromoted
                                        ? "\(entry.previousVersion ?? "--") -> \(entry.newVersion ?? "--")"
                                        : (entry.previousVersion ?? "unchanged")
                                    keyValue(
                                        String(entry.recordedAt.prefix(16)),
                                        "\(entry.banditUpdates) UCB • \(entry.replaySamples) replay • \(verText)"
                                    )
                                }
                            }
                        }
                    }

                    if let dlErr = viewModel.dlErrorBanner {
                        Text(dlErr).font(.caption2).foregroundStyle(.orange)
                    }

                    HStack(spacing: 8) {
                        Button(viewModel.isDLBenchRunning ? "Running Bench…" : "Run DL Bench") {
                            Task { await viewModel.runDLBenchNow() }
                        }
                        .disabled(viewModel.isDLBenchRunning || s.backendConnectionState != .healthy)

                        Button(viewModel.isContinualRunning ? "Learning…" : "Learn from Feedback") {
                            Task { await viewModel.runContinualLearningNow() }
                        }
                        .disabled(viewModel.isContinualRunning || s.backendConnectionState != .healthy)

                        Button(viewModel.isLoadingContinualHistory ? "Refreshing…" : "Refresh History") {
                            Task { await viewModel.refreshContinualHistory() }
                        }
                        .disabled(viewModel.isLoadingContinualHistory || s.backendConnectionState != .healthy)
                    }
                }
            }
            .padding(16)
        }
        .frame(minWidth: 560, minHeight: 620)
    }

    private func headerControls(_ s: BehaviourInspectorSnapshot) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("ECHO Behaviour Debug Inspector")
                    .font(.headline)
                Text("Live Stage 1–4 Pipeline • Updated \(s.capturedAt.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Evaluate Step") { viewModel.evaluateStepNow() }
            Button("Refresh") { viewModel.refresh() }
        }
    }

    private func groupBox<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 6) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private func keyValue(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.caption.monospaced())
                .foregroundStyle(highlight ? Color.orange : Color.primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func barRow(_ label: String, value: Double) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .frame(width: 90, alignment: .leading)
            ProgressView(value: min(max(value, 0.0), 1.0))
            Text(String(format: "%.2f", value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private func boolLabel(_ value: Bool) -> String {
        value ? "Yes" : "No"
    }
}
