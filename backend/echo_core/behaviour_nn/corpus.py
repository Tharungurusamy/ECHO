"""Multi-dataset trajectory & expanded curriculum generator for Stage DL-1."""

from __future__ import annotations

import math
import random
from dataclasses import dataclass
from typing import Literal

from echo_core.behaviour_nn.dataset import (
    BehaviourSample,
    DatasetSplitBundle,
    _clamp01,
    _signature,
    build_bootstrap_dataset,
    validate_dataset,
)
from echo_core.behaviour_nn.schema import (
    ACTIVITY_STATES_V1,
    BEHAVIOUR_CLASSES_V1,
    CONTEXT_CATEGORIES_V1,
    FeatureSchema,
)
from echo_core.behaviour_nn.sim.environment import (
    DesktopSimState,
    HeuristicBaselinePolicy,
    ScenarioArchetype,
    feasible_actions_for_state,
)
from echo_core.behaviour_nn.sim.reward import RewardFunction

PersonaMode = Literal["balanced", "minimalist", "playful"]


@dataclass(frozen=True, slots=True)
class SequenceSample:
    """Sliding window of T temporal feature frames predicting behaviour & value at step t."""

    sample_id: str
    split: Literal["train", "val", "golden"]
    scenario_name: str
    sequence: list[list[float]]  # shape [T, 32]
    target_label: str
    target_index: int
    target_reward: float
    is_safety_override: bool = False


@dataclass(frozen=True, slots=True)
class RichCorpusBundle:
    """Combined single-frame split bundle plus temporal T-step sequence splits."""

    frame_bundle: DatasetSplitBundle
    train_sequences: list[SequenceSample]
    val_sequences: list[SequenceSample]
    golden_sequences: list[SequenceSample]
    source_counts: dict[str, int]


def _oracle_behaviour_and_value(
    state: DesktopSimState,
    persona: PersonaMode = "balanced",
    rng: random.Random | None = None,
) -> tuple[str, bool, float]:
    """Rich contextual target oracle spanning persona modes & safety boundaries."""
    feasible = feasible_actions_for_state(state)

    if state.activity_state in {"locked", "sleeping"}:
        return ("sleep", True, 0.95)

    if state.activity_state == "away" and state.away_duration_norm >= 0.35:
        action = "sleep" if state.away_duration_norm >= 0.45 else "sit"
        return (action, True, 0.90)

    if state.user_initiated_interaction:
        if state.interaction_recency_norm >= 0.88 and state.engagement >= 0.90:
            return ("talk", False, 0.95)
        if state.interaction_recency_norm < 0.70 and state.curiosity >= 0.72:
            return ("think", False, 0.88)
        return ("listen", False, 0.92)

    if state.is_typing_suppressed:
        return ("work_focus", True, 0.90)

    if state.is_fullscreen:
        if state.context_category == "development" and state.activity_state == "active":
            return ("work_focus", True, 0.88)
        return ("sit", False, 0.90)

    if state.is_quiet_mode:
        if state.activity_state == "active" and state.energy >= 0.40:
            return ("work_focus", True, 0.90)
        return ("idle" if state.energy > 0.30 else "sleep", True, 0.90)

    if state.user_returned_from_away and state.allows_ambient_cues_by_policy:
        return ("greet", False, 0.95)

    if state.energy <= 0.30 and "sleep" in feasible:
        return ("sleep", False, 0.85)

    if state.context_category == "development":
        if state.engagement >= 0.55 and state.energy >= 0.42:
            return ("work_focus", False, 0.90)
        return ("sit", False, 0.78)

    wander_thresh = 0.56 if persona == "playful" else (0.76 if persona == "minimalist" else 0.66)
    ambient_thresh = 0.48 if persona == "playful" else (0.68 if persona == "minimalist" else 0.58)

    if (
        state.allows_wandering_by_policy
        and state.is_autonomous_movement_enabled
        and state.wander_mult_norm >= 0.30
        and state.curiosity >= wander_thresh
        and state.energy >= 0.50
        and "wander" in feasible
    ):
        return ("wander", False, 0.82)

    if (
        state.allows_ambient_cues_by_policy
        and state.ambient_mult_norm >= 0.30
        and state.engagement >= ambient_thresh
        and state.energy >= 0.42
        and "look_around" in feasible
    ):
        return ("look_around", False, 0.76)

    if (
        persona != "minimalist"
        and state.idle_mult_norm >= 0.45
        and state.energy >= 0.45
        and rng is not None
        and rng.random() < 0.25
    ):
        return ("sit", False, 0.65)

    return ("idle", False, 0.72)


def _step_realistic_state(
    prev: DesktopSimState,
    *,
    step_idx: int,
    archetype: ScenarioArchetype,
    rng: random.Random,
    last_action: str,
) -> DesktopSimState:
    """Advance desktop state along realistic circadian/activity Markov transitions."""
    hour = (prev.hour_of_day + rng.uniform(0.03, 0.14)) % 24.0
    circadian_energy = 0.62 + 0.24 * math.sin(2.0 * math.pi * ((hour - 6.0) / 24.0))
    energy = _clamp01(0.75 * prev.energy + 0.25 * circadian_energy + rng.uniform(-0.04, 0.04))

    activity = prev.activity_state
    context = prev.context_category
    away_norm = prev.away_duration_norm
    returned = False
    user_interact = False
    is_typing = prev.is_typing_suppressed
    typing_norm = prev.typing_recency_norm
    interaction_norm = max(0.0, prev.interaction_recency_norm - rng.uniform(0.08, 0.22))
    is_fullscreen = prev.is_fullscreen
    is_quiet = prev.is_quiet_mode

    if archetype == ScenarioArchetype.FOCUSED_CODING_SPRINT:
        context = (
            "development"
            if rng.random() < 0.85
            else rng.choice(("productivity", "communication"))
        )
        activity = "active" if rng.random() < 0.90 else rng.choice(("idle", "away"))
        is_typing = activity == "active" and rng.random() < 0.48
        is_fullscreen = activity == "active" and rng.random() < 0.08
    elif archetype == ScenarioArchetype.QUIET_LATE_NIGHT_WORK:
        is_quiet = rng.random() < 0.78
        context = rng.choice(("development", "productivity", "creative"))
        activity = "active" if rng.random() < 0.75 else "idle"
        is_typing = activity == "active" and rng.random() < 0.32
    elif archetype == ScenarioArchetype.FULLSCREEN_MEETING_OR_MEDIA:
        is_fullscreen = rng.random() < 0.76
        context = rng.choice(("media", "communication", "productivity"))
        activity = rng.choice(("active", "idle"))
        is_typing = False
    elif archetype == ScenarioArchetype.CASUAL_BROWSING_AND_RETURN:
        if prev.activity_state == "away":
            if rng.random() < 0.35:
                activity = "active"
                returned = away_norm >= 0.30
                away_norm = 0.0
            else:
                activity = "away"
                away_norm = _clamp01(away_norm + rng.uniform(0.08, 0.20))
        else:
            if rng.random() < 0.18:
                activity = "away"
                away_norm = rng.uniform(0.25, 0.65)
            else:
                activity = rng.choice(("active", "idle"))
                away_norm = 0.0
        context = rng.choice(("browser", "productivity", "communication", "unknown"))
        is_typing = activity == "active" and rng.random() < 0.15
        is_fullscreen = False
    else:  # MIXED_WORKDAY
        if rng.random() < 0.18:
            context = rng.choice(CONTEXT_CATEGORIES_V1)
        if rng.random() < 0.16:
            activity = rng.choice(ACTIVITY_STATES_V1)
        if activity == "away":
            away_norm = _clamp01(away_norm + rng.uniform(0.10, 0.25))
        else:
            if prev.activity_state == "away" and prev.away_duration_norm >= 0.30:
                returned = True
            away_norm = 0.0
        is_typing = activity == "active" and rng.random() < 0.25
        is_fullscreen = activity == "active" and rng.random() < 0.12
        is_quiet = rng.random() < 0.14

    if activity in {"locked", "sleeping"}:
        away_norm = _clamp01(max(away_norm, rng.uniform(0.45, 0.95)))
        is_typing = False
        user_interact = False
        interaction_norm = 0.0
    else:
        typing_norm = rng.uniform(0.55, 1.0) if is_typing else max(0.0, typing_norm - 0.18)
        if activity == "active" and not is_typing and not is_fullscreen and rng.random() < 0.22:
            user_interact = True
            interaction_norm = rng.uniform(0.45, 0.98)

    engagement = _clamp01(
        0.55 * prev.engagement
        + 0.45 * (0.96 if user_interact else (0.78 if activity == "active" else 0.32))
        + rng.uniform(-0.06, 0.06)
    )
    curiosity = _clamp01(0.75 * prev.curiosity + rng.uniform(0.05, 0.25))

    return DesktopSimState(
        step_index=step_idx,
        hour_of_day=hour,
        energy=round(energy, 4),
        engagement=round(engagement, 4),
        curiosity=round(curiosity, 4),
        typing_recency_norm=round(_clamp01(typing_norm), 4),
        away_duration_norm=round(_clamp01(away_norm), 4),
        wander_mult_norm=prev.wander_mult_norm,
        idle_mult_norm=prev.idle_mult_norm,
        ambient_mult_norm=prev.ambient_mult_norm,
        is_fullscreen=is_fullscreen,
        is_quiet_mode=is_quiet,
        is_autonomous_movement_enabled=prev.is_autonomous_movement_enabled,
        allows_wandering_by_policy=prev.allows_wandering_by_policy,
        allows_ambient_cues_by_policy=prev.allows_ambient_cues_by_policy,
        context_category=context,
        activity_state=activity,
        is_typing_suppressed=is_typing,
        interaction_recency_norm=round(_clamp01(interaction_norm), 4),
        user_returned_from_away=returned,
        user_initiated_interaction=user_interact,
        current_action=last_action,
    )


def build_rich_behaviour_corpus(
    schema: FeatureSchema | None = None,
    *,
    seed: int = 2026,
    bootstrap_seeds: tuple[int, ...] = (42, 108, 256, 512, 999),
    num_episodes: int = 120,
    steps_per_episode: int = 120,
    seq_len: int = 16,
    extra_adversarial_count: int = 2400,
    replay_samples: list[BehaviourSample] | None = None,
) -> RichCorpusBundle:
    """Build 20,000+ single frames & temporal 16-step sequences with zero split leakage."""
    resolved = schema or FeatureSchema.load_default()
    class_to_index = {name: idx for idx, name in enumerate(resolved.behaviour_classes)}
    rng = random.Random(seed)
    reward_fn = RewardFunction()
    baseline_policy = HeuristicBaselinePolicy()

    train_samples: list[BehaviourSample] = []
    val_samples: list[BehaviourSample] = []
    golden_samples: list[BehaviourSample] = []
    seen_sigs: set[tuple[float, ...]] = set()
    source_counts: dict[str, int] = {
        "bootstrap": 0,
        "trajectories": 0,
        "adversarial_edges": 0,
        "replay": 0,
    }

    # 1. Start from primary bootstrap dataset so golden safety suite stays 100% intact.
    primary = build_bootstrap_dataset(schema=resolved, seed=bootstrap_seeds[0])
    for item in primary.golden:
        golden_samples.append(item)
        seen_sigs.add(_signature(item.features))
        source_counts["bootstrap"] += 1
    for item in primary.val:
        sig = _signature(item.features)
        if sig not in seen_sigs:
            seen_sigs.add(sig)
            val_samples.append(item)
            source_counts["bootstrap"] += 1
    for item in primary.train:
        sig = _signature(item.features)
        if sig not in seen_sigs:
            seen_sigs.add(sig)
            train_samples.append(item)
            source_counts["bootstrap"] += 1

    # Additional multi-seed bootstrap variations cleanly separated into train/val.
    for extra_seed in bootstrap_seeds[1:]:
        extra_bundle = build_bootstrap_dataset(schema=resolved, seed=extra_seed)
        for split_name, bucket in (("train", extra_bundle.train), ("val", extra_bundle.val)):
            for idx, item in enumerate(bucket):
                sig = _signature(item.features)
                if sig in seen_sigs:
                    continue
                seen_sigs.add(sig)
                tagged = item.model_copy(
                    update={"sample_id": f"{item.sample_id}_s{extra_seed}_{idx}"}
                )
                if split_name == "train":
                    train_samples.append(tagged)
                else:
                    val_samples.append(tagged)
                source_counts["bootstrap"] += 1

    # 2. Temporal episode simulations across all ScenarioArchetype & persona combinations.
    train_sequences: list[SequenceSample] = []
    val_sequences: list[SequenceSample] = []
    golden_sequences: list[SequenceSample] = []
    personas: tuple[PersonaMode, ...] = ("balanced", "minimalist", "playful")
    archetypes = tuple(ScenarioArchetype)

    for ep_idx in range(max(1, num_episodes)):
        archetype = archetypes[ep_idx % len(archetypes)]
        persona = personas[(ep_idx // len(archetypes)) % len(personas)]
        split_name: Literal["train", "val", "golden"] = (
            "val" if ep_idx % 7 == 6 else ("golden" if ep_idx % 15 == 14 else "train")
        )
        wander_mult = (
            0.75 if persona == "playful" else (0.20 if persona == "minimalist" else 0.55)
        )
        ambient_mult = (
            0.72 if persona == "playful" else (0.25 if persona == "minimalist" else 0.52)
        )
        state = DesktopSimState(
            step_index=0,
            hour_of_day=round(rng.uniform(0.0, 23.75), 2),
            energy=round(rng.uniform(0.35, 0.96), 3),
            engagement=round(rng.uniform(0.25, 0.85), 3),
            curiosity=round(rng.uniform(0.25, 0.85), 3),
            wander_mult_norm=wander_mult,
            idle_mult_norm=0.55 if persona != "minimalist" else 0.25,
            ambient_mult_norm=ambient_mult,
            is_quiet_mode=(persona == "minimalist" and rng.random() < 0.35),
        )
        history_frames: list[list[float]] = []
        last_action = "idle"

        for step_idx in range(max(seq_len, steps_per_episode)):
            state = _step_realistic_state(
                state,
                step_idx=step_idx,
                archetype=archetype,
                rng=rng,
                last_action=last_action,
            )
            features = state.encode_features()
            label, is_safety, target_val = _oracle_behaviour_and_value(
                state, persona=persona, rng=rng
            )
            if label not in class_to_index:
                label = baseline_policy(features, state)
            label_idx = class_to_index[label]

            # Record reward signal cleanly using simulator RewardFunction.
            from echo_core.behaviour_nn.sim.reward import RewardObservation

            obs = RewardObservation(
                action=label,
                is_typing_suppressed=state.is_typing_suppressed,
                typing_recency_norm=state.typing_recency_norm,
                away_duration_norm=state.away_duration_norm,
                is_fullscreen=state.is_fullscreen,
                is_quiet_mode=state.is_quiet_mode,
                allows_wandering_by_policy=state.allows_wandering_by_policy,
                allows_ambient_cues_by_policy=state.allows_ambient_cues_by_policy,
                context_category=state.context_category,
                activity_state=state.activity_state,
                hour_of_day=state.hour_of_day,
                energy=state.energy,
                did_switch=(label != last_action),
                user_returned_from_away=state.user_returned_from_away,
                user_initiated_interaction=state.user_initiated_interaction,
                user_dismissed=False,
                premask_unsafe=False,
            )
            reward_val = reward_fn.evaluate(obs).total_reward
            blended_val = round(0.5 * target_val + 0.5 * max(-1.0, min(1.0, reward_val)), 4)
            history_frames.append(features)
            last_action = label

            sig = _signature(features)
            if sig not in seen_sigs:
                seen_sigs.add(sig)
                # Keep frame_bundle.golden frozen to primary.golden for honest evaluation.
                frame_split: Literal["train", "val"] = "val" if split_name != "train" else "train"
                sample = BehaviourSample(
                    sample_id=f"traj_{ep_idx:03d}_{step_idx:03d}",
                    split=frame_split,
                    scenario_name=f"{archetype.value}_{persona}",
                    features=features,
                    label=label,
                    label_index=label_idx,
                    is_safety_override=is_safety,
                )
                if frame_split == "train":
                    train_samples.append(sample)
                else:
                    val_samples.append(sample)
                source_counts["trajectories"] += 1

            # Create sliding variable-length & full-length temporal sequences cleanly per split.
            if step_idx >= 3 and (step_idx % 2 == 0):
                win_len = min(seq_len, len(history_frames))
                window = [list(frame) for frame in history_frames[-win_len:]]
                if len(window) < seq_len:
                    pad_frame = window[0]
                    window = [list(pad_frame) for _ in range(seq_len - len(window))] + window
                seq_sample = SequenceSample(
                    sample_id=f"seq_{ep_idx:03d}_{step_idx:03d}",
                    split=split_name,
                    scenario_name=f"{archetype.value}_{persona}",
                    sequence=window,
                    target_label=label,
                    target_index=label_idx,
                    target_reward=blended_val,
                    is_safety_override=is_safety,
                )
                if split_name == "train":
                    train_sequences.append(seq_sample)
                elif split_name == "val":
                    val_sequences.append(seq_sample)
                else:
                    golden_sequences.append(seq_sample)

    # 3. Balanced adversarial safety edge cases covering rare labels cleanly.
    for edge_idx in range(max(0, extra_adversarial_count)):
        target_cls = BEHAVIOUR_CLASSES_V1[edge_idx % len(BEHAVIOUR_CLASSES_V1)]
        context = rng.choice(CONTEXT_CATEGORIES_V1)
        activity = rng.choice(ACTIVITY_STATES_V1)
        hour = round(rng.uniform(0.0, 23.75), 2)
        energy = round(rng.uniform(0.42, 0.96), 3)
        engagement = round(rng.uniform(0.35, 0.95), 3)
        curiosity = round(rng.uniform(0.35, 0.95), 3)
        away = 0.0
        typing_norm = 0.0
        is_typing = False
        is_fullscreen = False
        is_quiet = False
        interaction_norm = 0.0
        returned = False
        user_interact = False

        if target_cls == "sleep":
            if edge_idx % 2 == 0:
                activity = rng.choice(("locked", "sleeping"))
            else:
                activity = "away"
                away = round(rng.uniform(0.45, 0.98), 3)
        elif target_cls == "listen":
            activity = "active"
            user_interact = True
            context = rng.choice(("communication", "productivity", "other"))
            curiosity = round(rng.uniform(0.52, 0.80), 3)
            engagement = round(rng.uniform(0.78, 0.95), 3)
            interaction_norm = round(rng.uniform(0.70, 0.865), 3)
        elif target_cls == "think":
            activity = "active"
            user_interact = True
            curiosity = round(rng.uniform(0.74, 0.96), 3)
            engagement = round(rng.uniform(0.76, 0.90), 3)
            interaction_norm = round(rng.uniform(0.50, 0.68), 3)
        elif target_cls == "talk":
            activity = "active"
            user_interact = True
            context = rng.choice(("communication", "other", "browser"))
            curiosity = round(rng.uniform(0.48, 0.78), 3)
            engagement = round(rng.uniform(0.90, 0.99), 3)
            interaction_norm = round(rng.uniform(0.89, 0.99), 3)
        elif target_cls == "greet":
            activity = "active"
            returned = True
            away = round(rng.uniform(0.18, 0.34), 3)
        elif target_cls == "work_focus":
            activity = "active"
            if edge_idx % 2 == 0:
                is_quiet = True
                context = rng.choice(("development", "browser", "productivity"))
            else:
                context = "development"
            engagement = round(rng.uniform(0.50, 0.95), 3)
            energy = round(rng.uniform(0.45, 0.95), 3)
        elif target_cls == "wander":
            activity = "active"
            context = rng.choice(("browser", "unknown", "productivity"))
            curiosity = round(rng.uniform(0.68, 0.98), 3)
            energy = round(rng.uniform(0.55, 0.98), 3)
        elif target_cls == "look_around":
            activity = "active"
            context = rng.choice(("browser", "productivity", "unknown"))
            curiosity = round(rng.uniform(0.15, 0.55), 3)
            engagement = round(rng.uniform(0.60, 0.95), 3)
            energy = round(rng.uniform(0.48, 0.95), 3)
        elif target_cls == "sit":
            activity = "active"
            is_fullscreen = True
            context = rng.choice(("productivity", "browser", "creative"))
            energy = round(rng.uniform(0.45, 0.95), 3)
        else:  # idle
            activity = "idle"
            context = "unknown"
            energy = round(rng.uniform(0.35, 0.75), 3)
            curiosity = round(rng.uniform(0.10, 0.45), 3)
            engagement = round(rng.uniform(0.10, 0.45), 3)

        edge_state = DesktopSimState(
            step_index=edge_idx,
            hour_of_day=hour,
            energy=energy,
            engagement=engagement,
            curiosity=curiosity,
            typing_recency_norm=typing_norm,
            away_duration_norm=away,
            wander_mult_norm=0.72 if target_cls == "wander" else 0.50,
            idle_mult_norm=0.50,
            ambient_mult_norm=0.68 if target_cls == "look_around" else 0.50,
            is_fullscreen=is_fullscreen,
            is_quiet_mode=is_quiet,
            context_category=context,
            activity_state=activity,
            is_typing_suppressed=is_typing,
            interaction_recency_norm=interaction_norm,
            user_returned_from_away=returned,
            user_initiated_interaction=user_interact,
        )
        features = edge_state.encode_features()
        sig = _signature(features)
        if sig in seen_sigs:
            continue
        seen_sigs.add(sig)
        persona_choice: PersonaMode = "playful" if target_cls in ("talk", "wander") else "balanced"
        inferred_label, is_safety, reward_target = _oracle_behaviour_and_value(
            edge_state, persona=persona_choice, rng=rng
        )
        edge_split: Literal["train", "val"] = "val" if edge_idx % 9 == 8 else "train"
        sample = BehaviourSample(
            sample_id=f"edge_{edge_idx:05d}",
            split=edge_split,
            scenario_name=f"adversarial_edge_{inferred_label}",
            features=features,
            label=inferred_label,
            label_index=class_to_index[inferred_label],
            is_safety_override=is_safety,
        )
        if edge_split == "train":
            train_samples.append(sample)
        else:
            val_samples.append(sample)
        source_counts["adversarial_edges"] += 1

        # Add short contextual ramp ending on this edge frame to keep sequences diverse.
        if edge_idx % 3 == 0:
            seq_frames: list[list[float]] = []
            for k in range(seq_len):
                blend = (k + 1) / float(seq_len)
                frame = []
                for d in range(resolved.num_features):
                    spec = resolved.features[d]
                    val = features[d] * (0.85 + 0.15 * blend) if d < 8 else features[d]
                    clamped = min(spec.max_value, max(spec.min_value, float(val)))
                    frame.append(round(clamped, 6))
                seq_frames.append(frame)
            seq_obj = SequenceSample(
                sample_id=f"edge_seq_{edge_idx:05d}",
                split=edge_split,
                scenario_name=f"adversarial_edge_{inferred_label}",
                sequence=seq_frames,
                target_label=inferred_label,
                target_index=class_to_index[inferred_label],
                target_reward=reward_target,
                is_safety_override=is_safety,
            )
            if edge_split == "train":
                train_sequences.append(seq_obj)
            else:
                val_sequences.append(seq_obj)

    # 4. Merge any optional live Ollama teacher / telemetry replay samples into train_samples.
    if replay_samples:
        for idx, item in enumerate(replay_samples):
            sig = _signature(item.features)
            if sig in seen_sigs:
                continue
            seen_sigs.add(sig)
            train_samples.append(
                item.model_copy(
                    update={
                        "split": "train",
                        "sample_id": f"corpus_replay_{idx}_{item.sample_id}",
                    }
                )
            )
            source_counts["replay"] += 1

    frame_bundle = DatasetSplitBundle(
        schema_version=resolved.schema_version,
        schema_hash=resolved.schema_hash,
        train=train_samples,
        val=val_samples,
        golden=golden_samples,
    )
    report = validate_dataset(frame_bundle, resolved)
    if not report.passed:
        raise ValueError(f"Rich corpus validation failed: {report.errors}")

    return RichCorpusBundle(
        frame_bundle=frame_bundle,
        train_sequences=train_sequences,
        val_sequences=val_sequences,
        golden_sequences=golden_sequences,
        source_counts=source_counts,
    )
