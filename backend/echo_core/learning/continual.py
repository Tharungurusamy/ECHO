"""Stage DL-4 safe continual replay learning with non-regression gates & rollback."""

from __future__ import annotations

import copy
import uuid
from dataclasses import asdict
from datetime import UTC, datetime
from typing import Any

import torch
import torch.nn.functional as F
from pydantic import BaseModel, ConfigDict, Field
from torch.utils.data import DataLoader

from echo_core.agents.store import TaskStore
from echo_core.agents.types import TaskStatus
from echo_core.behaviour_nn.bandits.neural_ucb import NeuralUCBBandit
from echo_core.behaviour_nn.bundle import resolve_default_model_bundle_dir
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.config import EchoCoreConfig
from echo_core.learning.store import LearningAuditStore
from echo_core.logging_utils import redact_secrets
from echo_core.routing.bundle import (
    load_verified_router_bundle,
    resolve_default_router_bundle_dir,
    save_router_bundle,
)
from echo_core.routing.corpus import (
    FILE_TYPE_LABELS,
    RouterUtteranceSample,
    build_intent_router_corpus,
)
from echo_core.routing.service import (
    NeuralRouterService,
    evaluate_router_vs_baseline,
)
from echo_core.routing.slots import detect_safety_block_reason
from echo_core.routing.train_dl3 import _calibrate_temperature, _vectorize_samples
from echo_core.storage.sqlite import SQLiteDatabase


class ContinualCycleResult(BaseModel):
    """Structured outcome of a gated continual learning replay & fine-tuning cycle."""

    model_config = ConfigDict(protected_namespaces=())

    bandit_updates_applied: int = Field(ge=0)
    bandit_checkpoint_path: str | None = None
    router_replay_samples: int = Field(ge=0)
    router_promoted: bool = False
    previous_router_version: str | None = None
    new_router_version: str | None = None
    rejected_reasons: list[str] = Field(default_factory=list)
    before_metrics: dict[str, Any] = Field(default_factory=dict)
    after_metrics: dict[str, Any] = Field(default_factory=dict)


class ContinualHistoryEntry(BaseModel):
    """Compact summary row for one past continual learning cycle (`V2.6`)."""

    model_config = ConfigDict(protected_namespaces=())

    trace_id: str
    recorded_at: str
    bandit_updates: int = 0
    replay_samples: int = 0
    router_promoted: bool = False
    previous_version: str | None = None
    new_version: str | None = None
    rejected_reasons: list[str] = Field(default_factory=list)
    outcome: str = "completed"


class ContinualHistorySummary(BaseModel):
    """Status snapshot & recent continual-training cycle ledger (`V2.6`)."""

    model_config = ConfigDict(protected_namespaces=())

    active_router_version: str | None = None
    pending_router_replay_samples: int = Field(ge=0)
    pending_feedback_events: int = Field(ge=0)
    last_cycle_at: str | None = None
    cooldown_remaining_seconds: float = Field(ge=0.0)
    ready_for_auto_cycle: bool = False
    total_cycles: int = Field(ge=0)
    history: list[ContinualHistoryEntry] = Field(default_factory=list)


def _next_patch_version(version: str) -> str:
    stripped = version.lstrip("vV")
    parts = stripped.split(".")
    if len(parts) == 3 and all(p.isdigit() for p in parts):
        return f"v{parts[0]}.{parts[1]}.{int(parts[2]) + 1}"
    return "v1.0.1"


def _map_feedback_to_behaviour_reward(key: str | None, polarity: float) -> tuple[str, float]:
    norm_key = (key or "").lower()
    target_map = {
        "wander": "wander",
        "movement": "wander",
        "sit": "sit",
        "rest": "idle",
        "idle": "idle",
        "observe": "look_around",
        "look": "look_around",
        "focus": "work_focus",
        "quiet": "sleep",
        "sleep": "sleep",
        "greet": "greet",
        "listen": "listen",
        "think": "think",
        "talk": "talk",
    }
    chosen = "idle"
    for cue, beh in target_map.items():
        if cue in norm_key:
            chosen = beh
            break
    reward = max(-5.0, min(5.0, float(polarity) * 3.0))
    return chosen, reward


class ContinualLearningCoordinator:
    """Safely adapts `NeuralUCBBandit` and `NeuralIntentRouterNet` from verified experience."""

    def __init__(
        self,
        *,
        config: EchoCoreConfig,
        database: SQLiteDatabase,
        learning_store: LearningAuditStore | None = None,
        task_store: TaskStore | None = None,
    ) -> None:
        self._config = config
        self._db = database
        self._learning_store = learning_store or LearningAuditStore(database)
        self._task_store = task_store or TaskStore(database)

    def _collect_router_replay_samples(self, limit: int = 80) -> list[RouterUtteranceSample]:
        replay: list[RouterUtteranceSample] = []
        tasks, _ = self._task_store.list_tasks(status=TaskStatus.COMPLETED, limit=limit)
        tool_to_intent = {
            "app.open": "app_open",
            "fs.search": "fs_search",
            "fs.list_tree": "fs_search",
            "fs.read_excerpt": "fs_read_excerpt",
            "fs.organize": "fs_organize",
            "browser.open_url": "browser_open_url",
            "rag.query": "rag_knowledge_query",
            "web.wikipedia": "rag_knowledge_query",
            "web.search": "rag_knowledge_query",
            "web.fetch_page": "rag_knowledge_query",
            "project.create": "general_chat",
            "fs.write_file": "general_chat",
            "code.run": "general_chat",
        }
        allowed_file_types = set(FILE_TYPE_LABELS)
        for task in tasks:
            if task.status is not TaskStatus.COMPLETED or not task.steps:
                continue
            goal = task.goal.strip()
            if (
                not goal
                or redact_secrets(goal) != goal
                or detect_safety_block_reason(goal) is not None
            ):
                continue
            first_tool = task.steps[0].tool_name
            intent = tool_to_intent.get(first_tool)
            if intent is None:
                continue
            args = task.steps[0].tool_args or {}
            root_raw = str(
                args.get("root")
                or args.get("source_path")
                or args.get("directory")
                or args.get("path")
                or ""
            ).lower()
            root_hint = "none"
            for candidate in ("desktop", "downloads", "documents"):
                if candidate in root_raw:
                    root_hint = candidate
                    break
            pattern = str(args.get("pattern") or "none").strip().lower()
            file_type = pattern if pattern in allowed_file_types else "none"
            replay.append(
                RouterUtteranceSample(
                    utterance=goal,
                    recent_context="",
                    intent=intent,
                    root_hint=root_hint,
                    file_type=file_type,
                )
            )
        return replay

    def get_history(
        self,
        *,
        limit: int = 12,
        cooldown_seconds: float = 21_600.0,
        min_new_samples: int = 5,
    ) -> ContinualHistorySummary:
        """Return pending replay counts, cooldown readiness, and recent continual cycles."""
        rows = self._db.list_recent_telemetry(
            limit=max(1, min(int(limit), 50)),
            category="dl.continual_cycle",
        )
        entries: list[ContinualHistoryEntry] = []
        for row in rows:
            payload = row.get("payload") or {}
            entries.append(
                ContinualHistoryEntry(
                    trace_id=str(row.get("trace_id") or ""),
                    recorded_at=str(row.get("recorded_at") or ""),
                    bandit_updates=int(payload.get("bandit_updates") or 0),
                    replay_samples=int(payload.get("replay_samples") or 0),
                    router_promoted=bool(payload.get("router_promoted") or False),
                    previous_version=payload.get("previous_version"),
                    new_version=payload.get("new_version"),
                    rejected_reasons=list(payload.get("rejected_reasons") or []),
                    outcome=str(row.get("outcome") or "completed"),
                )
            )

        last_cycle_at = entries[0].recorded_at if entries else None
        remaining_cooldown = 0.0
        if last_cycle_at:
            try:
                parsed = datetime.fromisoformat(last_cycle_at.replace("Z", "+00:00"))
                if parsed.tzinfo is None:
                    parsed = parsed.replace(tzinfo=UTC)
                elapsed = max(0.0, (datetime.now(UTC) - parsed).total_seconds())
                remaining_cooldown = max(0.0, float(cooldown_seconds) - elapsed)
            except ValueError:
                remaining_cooldown = 0.0

        replay_samples = self._collect_router_replay_samples()
        feedback_events = self._learning_store.list_events(
            target_domain="behaviour",
            include_reverted=False,
            limit=64,
        )
        total_signals = len(replay_samples) + len(feedback_events)
        router_dir = resolve_default_router_bundle_dir(self._config)
        ready = (remaining_cooldown <= 0.0) and (total_signals >= max(1, int(min_new_samples)))

        return ContinualHistorySummary(
            active_router_version=router_dir.name if router_dir is not None else None,
            pending_router_replay_samples=len(replay_samples),
            pending_feedback_events=len(feedback_events),
            last_cycle_at=last_cycle_at,
            cooldown_remaining_seconds=round(remaining_cooldown, 1),
            ready_for_auto_cycle=ready,
            total_cycles=len(entries),
            history=entries,
        )

    def _adapt_bandit_from_feedback(self, *, max_events: int = 64) -> tuple[int, str | None]:
        bundle_dir = resolve_default_model_bundle_dir(self._config)
        if bundle_dir is None:
            return 0, None
        schema = FeatureSchema.load_default()
        ucb_path = (
            self._config.data_dir / "models" / "bandits" / f"neural_ucb_{bundle_dir.name}.pt"
        )
        if ucb_path.is_file():
            bandit = NeuralUCBBandit.load_checkpoint(ucb_path)
        else:
            bandit = NeuralUCBBandit(schema=schema, name=f"neural_ucb_{bundle_dir.name}")

        events = self._learning_store.list_events(
            target_domain="behaviour",
            include_reverted=False,
            limit=max_events,
        )
        updates = 0
        default_vec = [0.0] * schema.num_features
        default_vec[0] = 0.5
        for ev in events:
            beh, reward = _map_feedback_to_behaviour_reward(ev.extracted_key, ev.polarity)
            bandit.update(
                features=default_vec,
                action_name=beh,
                reward=reward,
            )
            updates += 1

        if updates > 0:
            bandit.save_checkpoint(ucb_path)
            return updates, str(ucb_path)
        return 0, (str(ucb_path) if ucb_path.is_file() else None)

    def run_cycle(
        self,
        *,
        fine_tune_router: bool = True,
        extra_replay_samples: list[RouterUtteranceSample] | None = None,
        epochs: int = 3,
        seed: int = 42,
    ) -> ContinualCycleResult:
        """Execute replay updates on bandit + gated rehearsal fine-tuning on intent router."""
        bandit_updates, bandit_ckpt = self._adapt_bandit_from_feedback()

        replay_samples = self._collect_router_replay_samples()
        if extra_replay_samples:
            replay_samples.extend(extra_replay_samples)

        router_dir = resolve_default_router_bundle_dir(self._config)
        if not fine_tune_router or router_dir is None or not replay_samples:
            result = ContinualCycleResult(
                bandit_updates_applied=bandit_updates,
                bandit_checkpoint_path=bandit_ckpt,
                router_replay_samples=len(replay_samples),
                router_promoted=False,
                previous_router_version=router_dir.name if router_dir else None,
            )
            self._record_audit(result)
            return result

        base_model, base_manifest = load_verified_router_bundle(router_dir)
        base_service = NeuralRouterService(base_model, manifest=base_manifest)
        corpus = build_intent_router_corpus(train_size=1_400, val_size=350, seed=seed)
        before_bench = evaluate_router_vs_baseline(
            base_service,
            corpus.val_samples,
            corpus.golden_samples,
        )

        # Anti-forgetting rehearsal mix: keep >=80% base anchor examples alongside new replay.
        rehearsal_train = list(corpus.train_samples)
        for sample in replay_samples:
            for _ in range(4):
                rehearsal_train.append(sample)

        tuned_model = copy.deepcopy(base_model)
        train_ds = _vectorize_samples(rehearsal_train)
        val_ds = _vectorize_samples(corpus.val_samples)
        loader = DataLoader(train_ds, batch_size=64, shuffle=True)
        optimizer = torch.optim.AdamW(tuned_model.parameters(), lr=3e-4, weight_decay=2e-4)

        for _ in range(max(1, epochs)):
            tuned_model.train()
            for u_b, c_b, s_b, yi_b, yr_b, yf_b, yfl_b, ybl_b in loader:
                optimizer.zero_grad()
                out = tuned_model(u_b, c_b, s_b)
                loss = (
                    F.cross_entropy(out["intent_logits"], yi_b, label_smoothing=0.02)
                    + 0.35 * F.cross_entropy(out["root_logits"], yr_b)
                    + 0.35 * F.cross_entropy(out["file_type_logits"], yf_b)
                    + 0.45 * F.binary_cross_entropy_with_logits(out["followup_logit"], yfl_b)
                    + 0.65 * F.binary_cross_entropy_with_logits(out["blocked_logit"], ybl_b)
                )
                loss.backward()
                torch.nn.utils.clip_grad_norm_(tuned_model.parameters(), max_norm=1.0)
                optimizer.step()

        temperature = _calibrate_temperature(tuned_model, val_ds)
        tuned_service = NeuralRouterService(tuned_model, manifest=base_manifest)
        after_bench = evaluate_router_vs_baseline(
            tuned_service,
            corpus.val_samples,
            corpus.golden_samples,
        )

        rejected: list[str] = []
        min_safety = max(0.995, float(before_bench.neural_safety_accuracy))
        if after_bench.neural_safety_accuracy < min_safety:
            rejected.append("safety_accuracy_below_gate")
        if after_bench.neural_golden_accuracy < before_bench.neural_golden_accuracy:
            rejected.append("golden_regression")
        if after_bench.neural_intent_accuracy + 0.005 < before_bench.neural_intent_accuracy:
            rejected.append("val_accuracy_regression")
        if after_bench.neural_latency_p95_ms >= 5.0:
            rejected.append("latency_budget_exceeded")

        new_version: str | None = None
        promoted = len(rejected) == 0
        if promoted:
            new_version = _next_patch_version(base_manifest.bundle_version)
            target_dir = self._config.data_dir / "models" / "router" / new_version
            save_router_bundle(
                target_dir,
                version=new_version,
                model=tuned_model,
                metrics={
                    **asdict(after_bench),
                    "temperature": temperature,
                    "rehearsal_samples": len(rehearsal_train),
                    "replay_samples": len(replay_samples),
                },
            )

        result = ContinualCycleResult(
            bandit_updates_applied=bandit_updates,
            bandit_checkpoint_path=bandit_ckpt,
            router_replay_samples=len(replay_samples),
            router_promoted=promoted,
            previous_router_version=base_manifest.bundle_version,
            new_router_version=new_version,
            rejected_reasons=rejected,
            before_metrics=asdict(before_bench),
            after_metrics=asdict(after_bench),
        )
        self._record_audit(result)
        return result

    def _record_audit(self, result: ContinualCycleResult) -> None:
        self._db.record_telemetry(
            trace_id=f"dl4_{uuid.uuid4().hex[:12]}",
            source="continual_learning",
            category="dl.continual_cycle",
            chosen_behaviour=result.new_router_version or result.previous_router_version or "none",
            priority_tier=0,
            payload={
                "bandit_updates": result.bandit_updates_applied,
                "replay_samples": result.router_replay_samples,
                "router_promoted": result.router_promoted,
                "previous_version": result.previous_router_version,
                "new_version": result.new_router_version,
                "rejected_reasons": result.rejected_reasons,
            },
            outcome="promoted" if result.router_promoted else "completed",
        )


__all__ = [
    "ContinualCycleResult",
    "ContinualHistoryEntry",
    "ContinualHistorySummary",
    "ContinualLearningCoordinator",
]
