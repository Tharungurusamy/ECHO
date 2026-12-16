---
name: echo-performance-audit
description: "Workflow 7: Measures ECHO CPU, memory RSS, SpriteKit FPS pacing, timer cadence, and UDS latency against documented baselines while prohibiting speculative optimizations."
---

# Workflow: `echo-performance-audit`

## Preconditions
- Runnable debug/signed `dist/Echo.app` or targeted latency tests exist.
- Read-only measurement unless optimization work is explicitly authorized afterward.

## Recommended Skills & Agents
- **Primary:** `echo-performance-engineer`, `echo-rendering-optimizer`, `echo-power-efficiency`, `echo-resource-lifecycle`.

## Ordered Execution Steps
1. Review documented baselines in `docs/TESTING.md` (Section 3.1 `A14` CPU benchmark, `~3.37%–4.11%` idle CPU, `~74–78 MB` RSS, `<5 ms` UDS health/NN mean, `15 FPS` idle / `60 FPS` active).
2. Inspect hot-path scheduling (`RenderPacingPolicy`, `BehaviourArbitrator` cadence, lazy windows, `DispatchQueue`/FD cleanup).
3. Run reproducible read-only measurements (UDS latency tests, `ps` interval `Δcputime/Δwallclock`, RSS sampling on `dist/Echo.app` followed by clean `osascript` quit).
4. Compare measured results strictly against baseline thresholds; identify only real, evidence-backed bottlenecks.

## Approval Gate
- **Hard Stop:** Do NOT apply speculative micro-optimizations during an audit; present measured findings and ask approval before tuning production code.

## Expected Output
- **Performance Audit Report** stating exact host/binary metadata, sampling method, observed CPU/RSS/FPS/UDS latency measurements, and evidence-backed recommendations (or `PASS — No Action Needed`).
