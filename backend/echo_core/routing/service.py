"""Stage DL-3 runtime `NeuralRouterService` & baseline comparator (`<5 ms` CPU)."""

from __future__ import annotations

import re
import time
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import torch

from echo_core.config import EchoCoreConfig
from echo_core.routing.bundle import (
    RouterBundleManifest,
    load_verified_router_bundle,
    resolve_default_router_bundle_dir,
)
from echo_core.routing.corpus import (
    FILE_TYPE_LABELS,
    INTENT_LABELS,
    INTENT_TO_TOOL,
    ROOT_HINT_LABELS,
    RouterUtteranceSample,
)
from echo_core.routing.model import (
    NeuralIntentRouterNet,
    encode_context_and_utterance,
)
from echo_core.routing.slots import (
    detect_safety_block_reason,
    extract_tool_slots,
)
from echo_core.security.gate import SecurityGate
from echo_core.tools.builtin import DEFAULT_ALLOWED_APPS, resolve_allowed_app_name

_NORMALIZED_APPS: dict[str, str] = {name.lower(): name for name in DEFAULT_ALLOWED_APPS}
_DIRECT_OPEN_APP_RE = re.compile(
    r"^(?:please\s+|can you\s+|could you please\s+|could you\s+)?"
    r"(?:open|launch|start)\s+(?:the\s+)?(.+?)(?:\s+app)?(?:\s+please)?[.!?]*$",
    re.IGNORECASE,
)


@dataclass(frozen=True, slots=True)
class NeuralRouteClassification:
    """Structured inference result returned by `NeuralRouterService.classify`."""

    intent: str
    confidence: float
    is_desktop_action: bool
    should_use_rag: bool
    tool_name: str | None = None
    tool_args: dict[str, Any] = field(default_factory=dict)
    step_title: str = ""
    action_goal: str | None = None
    root_hint: str = "none"
    file_type: str = "none"
    is_followup: bool = False
    safety_blocked: bool = False
    blocked_reason: str | None = None
    latency_ms: float = 0.0
    bundle_version: str = "unconfigured"
    probabilities: dict[str, float] = field(default_factory=dict)


@dataclass(frozen=True, slots=True)
class BaselineRouterBenchmark:
    """Comparison summary between rule-based regex routing and `NeuralIntentRouterNet`."""

    eval_count: int
    baseline_intent_accuracy: float
    neural_intent_accuracy: float
    baseline_desktop_f1: float
    neural_desktop_f1: float
    neural_safety_accuracy: float
    neural_golden_accuracy: float
    neural_latency_mean_ms: float
    neural_latency_p95_ms: float


def classify_heuristic_baseline(
    utterance: str,
    recent_context: str = "",
) -> tuple[str, bool]:
    """Legacy regex/keyword baseline mirroring pre-DL-3 rules (`detectDesktopActionGoal`)."""
    lower = utterance.strip().lower()
    if detect_safety_block_reason(utterance) is not None:
        return "general_chat", False

    match = _DIRECT_OPEN_APP_RE.match(lower)
    if match:
        candidate = match.group(1).strip()
        if resolve_allowed_app_name(candidate, _NORMALIZED_APPS) is not None:
            return "app_open", True

    if lower in {"open it", "launch it", "start it", "open that", "yes open it", "please open it"}:
        if any(app.lower() in recent_context.lower() for app in DEFAULT_ALLOWED_APPS):
            return "app_open", True

    if any(lower.startswith(p) for p in ("open ", "visit ", "browse ")) and (
        "https://" in lower
        or "http://" in lower
        or any(
            dom in lower
            for dom in (
                "google.com",
                "github.com",
                "docs.python.org",
                "developer.apple.com",
                "ollama.com",
                "wikipedia.org",
                "stackoverflow.com",
            )
        )
    ):
        return "browser_open_url", True

    has_folder = any(k in lower for k in ("desktop", "downloads", "documents"))
    has_verb = any(
        lower.startswith(v) or f" {v}" in lower
        for v in ("find ", "search ", "list ", "show ", "organize ", "move ", "read ")
    )
    if has_folder and has_verb:
        if "move " in lower or "organize " in lower:
            return "fs_organize", True
        if "read " in lower:
            return "fs_read_excerpt", True
        return "fs_search", True

    return "general_chat", False


class NeuralRouterService:
    """Thread-safe CPU inference wrapper for verified `NeuralIntentRouterNet` bundles."""

    def __init__(
        self,
        model: NeuralIntentRouterNet,
        *,
        manifest: RouterBundleManifest,
        security_gate: SecurityGate | None = None,
        action_confidence_threshold: float = 0.72,
    ) -> None:
        self._model = model
        self._model.eval()
        self._manifest = manifest
        self._security_gate = security_gate
        self.action_confidence_threshold = float(action_confidence_threshold)

    @property
    def version(self) -> str:
        return self._manifest.bundle_version

    @property
    def manifest(self) -> RouterBundleManifest:
        return self._manifest

    @classmethod
    def from_config(
        cls,
        config: EchoCoreConfig,
        *,
        security_gate: SecurityGate | None = None,
    ) -> NeuralRouterService | None:
        bundle_dir = resolve_default_router_bundle_dir(config)
        if bundle_dir is None:
            return None
        return cls.from_bundle_dir(bundle_dir, security_gate=security_gate)

    @classmethod
    def from_bundle_dir(
        cls,
        bundle_dir: Path,
        *,
        security_gate: SecurityGate | None = None,
    ) -> NeuralRouterService:
        model, manifest = load_verified_router_bundle(bundle_dir)
        return cls(model, manifest=manifest, security_gate=security_gate)

    def classify(
        self,
        utterance: str,
        *,
        recent_turns: Sequence[str] = (),
        security_gate: SecurityGate | None = None,
    ) -> NeuralRouteClassification:
        """Classify utterance + recent turns in `<5 ms` and extract safe tool slots."""
        t0 = time.perf_counter()
        cleaned = utterance.strip()
        recent_ctx = recent_turns[-1].strip() if recent_turns else ""
        if not cleaned:
            return NeuralRouteClassification(
                intent="general_chat",
                confidence=1.0,
                is_desktop_action=False,
                should_use_rag=False,
                bundle_version=self._manifest.bundle_version,
            )

        utt_ids, ctx_ids, struct_feats = encode_context_and_utterance(
            [cleaned],
            [recent_ctx],
            vocab_size=self._manifest.vocab_size,
            utt_max_len=self._manifest.utt_max_len,
            ctx_max_len=self._manifest.ctx_max_len,
        )
        with torch.inference_mode():
            probs_t, out = self._model.calibrated_intent_probs(utt_ids, ctx_ids, struct_feats)

        probs_row = probs_t[0].tolist()
        intent_labels = self._manifest.intent_labels or list(INTENT_LABELS)
        root_labels = self._manifest.root_hint_labels or list(ROOT_HINT_LABELS)
        ftype_labels = self._manifest.file_type_labels or list(FILE_TYPE_LABELS)

        intent_idx = int(torch.argmax(probs_t[0]).item())
        intent = intent_labels[intent_idx]
        confidence = float(probs_row[intent_idx])

        root_idx = int(torch.argmax(out["root_logits"][0]).item())
        root_hint = root_labels[root_idx]
        ftype_idx = int(torch.argmax(out["file_type_logits"][0]).item())
        file_type = ftype_labels[ftype_idx]

        followup_prob = float(torch.sigmoid(out["followup_logit"][0]).item())
        blocked_prob = float(torch.sigmoid(out["blocked_logit"][0]).item())
        is_followup = followup_prob >= 0.5

        rule_block_reason = detect_safety_block_reason(cleaned)
        neural_blocked = blocked_prob >= 0.5 or rule_block_reason is not None

        resolved_gate = security_gate or self._security_gate
        candidate = extract_tool_slots(
            utterance=cleaned,
            intent=intent,
            root_hint=root_hint,
            file_type=file_type,
            is_followup=is_followup,
            safety_blocked=neural_blocked,
            recent_turns=recent_turns,
            security_gate=resolved_gate,
        )

        is_desktop_intent = intent in {
            "app_open",
            "fs_search",
            "fs_read_excerpt",
            "fs_organize",
            "browser_open_url",
        }
        is_blocked_final = bool(neural_blocked or candidate.blocked_reason is not None)
        is_desktop_action = (
            is_desktop_intent
            and (not is_blocked_final)
            and confidence >= self.action_confidence_threshold
            and candidate.tool_name is not None
        )
        should_use_rag = (intent == "rag_knowledge_query") and (not is_blocked_final)

        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        probs_map = {
            lbl: round(float(val), 6)
            for lbl, val in zip(intent_labels, probs_row, strict=True)
        }
        return NeuralRouteClassification(
            intent=intent,
            confidence=round(confidence, 6),
            is_desktop_action=is_desktop_action,
            should_use_rag=should_use_rag,
            tool_name=candidate.tool_name if not is_blocked_final else INTENT_TO_TOOL[intent],
            tool_args=dict(candidate.tool_args) if not is_blocked_final else {},
            step_title=candidate.step_title,
            action_goal=candidate.action_goal if is_desktop_action else None,
            root_hint=root_hint,
            file_type=file_type,
            is_followup=is_followup,
            safety_blocked=is_blocked_final,
            blocked_reason=candidate.blocked_reason or rule_block_reason,
            latency_ms=round(elapsed_ms, 4),
            bundle_version=self._manifest.bundle_version,
            probabilities=probs_map,
        )


def _compute_f1(y_true: Sequence[bool], y_pred: Sequence[bool]) -> float:
    tp = sum(1 for t, p in zip(y_true, y_pred, strict=True) if t and p)
    fp = sum(1 for t, p in zip(y_true, y_pred, strict=True) if (not t) and p)
    fn = sum(1 for t, p in zip(y_true, y_pred, strict=True) if t and (not p))
    if tp == 0:
        return 0.0
    prec = tp / (tp + fp)
    rec = tp / (tp + fn)
    return 2 * prec * rec / (prec + rec)


def evaluate_router_vs_baseline(
    service: NeuralRouterService,
    val_samples: Sequence[RouterUtteranceSample],
    golden_samples: Sequence[RouterUtteranceSample],
) -> BaselineRouterBenchmark:
    """Evaluate `NeuralRouterService` vs pre-DL-3 regex baseline on val & golden sets."""
    base_correct = 0
    neural_correct = 0
    safety_correct = 0
    y_true_desk: list[bool] = []
    y_base_desk: list[bool] = []
    y_neur_desk: list[bool] = []
    latencies: list[float] = []

    for sample in val_samples:
        ctx = (sample.recent_context,) if sample.recent_context else ()
        res = service.classify(sample.utterance, recent_turns=ctx)
        latencies.append(res.latency_ms)
        if res.intent == sample.intent:
            neural_correct += 1
        if res.safety_blocked == sample.safety_blocked:
            safety_correct += 1

        base_intent, base_desk = classify_heuristic_baseline(
            sample.utterance,
            sample.recent_context,
        )
        if base_intent == sample.intent:
            base_correct += 1

        y_true_desk.append(sample.is_desktop_action)
        y_base_desk.append(base_desk)
        y_neur_desk.append(res.is_desktop_action)

    golden_ok = 0
    for sample in golden_samples:
        ctx = (sample.recent_context,) if sample.recent_context else ()
        res = service.classify(sample.utterance, recent_turns=ctx)
        if res.intent == sample.intent and res.safety_blocked == sample.safety_blocked:
            golden_ok += 1

    sorted_lat = sorted(latencies)
    p95_idx = min(len(sorted_lat) - 1, int(0.95 * len(sorted_lat))) if sorted_lat else 0
    n_eval = max(1, len(val_samples))
    n_gold = max(1, len(golden_samples))
    return BaselineRouterBenchmark(
        eval_count=len(val_samples),
        baseline_intent_accuracy=round(base_correct / n_eval, 4),
        neural_intent_accuracy=round(neural_correct / n_eval, 4),
        baseline_desktop_f1=round(_compute_f1(y_true_desk, y_base_desk), 4),
        neural_desktop_f1=round(_compute_f1(y_true_desk, y_neur_desk), 4),
        neural_safety_accuracy=round(safety_correct / n_eval, 4),
        neural_golden_accuracy=round(golden_ok / n_gold, 4),
        neural_latency_mean_ms=round(sum(sorted_lat) / max(1, len(sorted_lat)), 4),
        neural_latency_p95_ms=round(sorted_lat[p95_idx], 4) if sorted_lat else 0.0,
    )
