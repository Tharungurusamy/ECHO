# ECHO Skill Activation Guide (Single-Agent Sequential Loading)

> Load **only 2–4 relevant skills** per task under the **Single-Agent Operating Policy** (`ECHO Principal Agent`). Never configure or spawn a second agent, background coding agent, or Swarm.

| User Task / Request Type | Load These Primary Skills (Single Agent) | Workflow / Verification Skill | Self-Review Checklist Skills (Sequential) |
| :--- | :--- | :--- | :--- |
| **Lifecycle & Milestone Management** | `echo-project-manager`, `echo-roadmap-guardian`, `echo-phase-planner` | `echo-milestone-planning` | `echo-knowledge-auditor` |
| **Knowledge History, Sessions & Handover** | `echo-knowledge-keeper`, `echo-session-recorder`, `echo-project-handover` | `echo-technical-documentation` | `echo-knowledge-auditor`, `echo-change-tracker` |
| **Change Tracking & Decision Logging** | `echo-change-tracker`, `echo-decision-logger`, `echo-adr-manager` | `echo-technical-documentation` | `echo-knowledge-auditor` |
| **Phase / Milestone Planning** | `echo-phase-planner`, `echo-chief-architect`, `echo-roadmap-guardian` | `echo-milestone-planning` | `echo-architecture-audit` |
| **Architecture & Module Boundary Review** | `echo-chief-architect`, `echo-architecture-audit` | `echo-architecture-review` | `echo-static-analysis` |
| **SwiftUI UI (Settings, Popovers, Inspector)** | `echo-swiftui-specialist`, `echo-appkit-specialist`, `echo-behavior-engineer` | `echo-authorized-implementation` | `echo-code-review`, `echo-qa-engineer` |
| **AppKit Window / Panel / Multi-Display / Tray** | `echo-appkit-specialist`, `echo-macos-platform-engineer`, `echo-resource-lifecycle` | `echo-authorized-implementation` | `echo-regression-guardian` |
| **SpriteKit Rendering & Character Rig / Motion** | `echo-spritekit-specialist`, `echo-animation-engineer`, `echo-rendering-optimizer` | `echo-authorized-implementation` | `echo-performance-engineer` |
| **Behaviour Arbitrator / Safety Gate / NN** | `echo-behavior-engineer`, `echo-deterministic-systems`, `echo-sidecar-engineer` | `echo-authorized-implementation` | `echo-architecture-audit`, `echo-privacy-guardian` |
| **Personality, Emotion & Passive Context** | `echo-personality-engineer`, `echo-context-engineer`, `echo-privacy-guardian` | `echo-authorized-implementation` | `echo-privacy-audit` |
| **SQLite Memory & Candidate Pipeline** | `echo-memory-engineer`, `echo-memory-integrity-audit`, `echo-deterministic-systems` | `echo-authorized-implementation` | `echo-memory-integrity-audit` |
| **Python Sidecar (`echo_core`), LLM & UDS IPC** | `echo-sidecar-engineer`, `echo-integration-engineer`, `echo-security-auditor` | `echo-authorized-implementation` | `echo-privacy-audit` |
| **Swift Concurrency, Packaging & Platform APIs** | `echo-swift-engineer`, `echo-swift-concurrency`, `echo-swiftpm-engineer` | `echo-authorized-implementation` | `echo-static-analysis` |
| **CPU, Power, Timers & Memory Profiling** | `echo-performance-engineer`, `echo-power-efficiency`, `echo-resource-lifecycle` | `echo-performance-audit` | `echo-static-analysis` |
| **Privacy, TCC, Keychain & Network Audit** | `echo-privacy-guardian`, `echo-security-auditor` | `echo-privacy-audit` | `echo-architecture-audit` |
| **Build, Tests, Signing & Release Check** | `echo-build-verification`, `echo-regression-guardian`, `echo-qa-engineer` | `echo-release-verification` / `echo-regression-verification` | `echo-privacy-guardian`, `echo-knowledge-auditor` |
| **Bug Triage, CI Failure & Root Cause** | `echo-failure-analysis`, `echo-static-analysis` | `echo-regression-verification` | `echo-qa-engineer` |
| **ADRs & Project Documentation Sync** | `echo-adr-manager`, `echo-decision-logger`, `echo-technical-documentation` | `echo-authorized-implementation` | `echo-knowledge-auditor` |
| **Future Android / Cross-Platform Design** | `echo-android-architect`, `echo-cross-platform-architect`, `echo-api-boundary-auditor`, `echo-migration-planner` | `echo-android-architecture-review` | `echo-architecture-audit` |

## Isolated Optional Skills Policy

- **Dart / Flutter plugins:** Activate ONLY when working inside a separate future Android/Flutter directory; never apply to native macOS ECHO Swift targets.
- **Gemini API plugin:** Use strictly for external API reference inside `backend/echo_core/cognitive` when authorized; zero idle or desktop-loop calls.
- **Chrome DevTools (`troubleshooting`, `memory-leak-debugging`, `a11y-debugging`), Canva, Azure, Notion, Gmail, GSheets:** Never load automatically for standard macOS ECHO work; invoke only on explicit user request.
- **Swarm skills (`swarm_monitor`, `swarm_pane`, `native_swarm`, `swarm_narrator`) & Second Agents:** **Never configure, install, or activate on ECHO.**
