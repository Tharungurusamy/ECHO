"""Tests for PHASE-E Milestone E1 feature schema contract and bootstrap dataset."""

from __future__ import annotations

import math
from pathlib import Path

import pytest

from echo_core.behaviour_nn import (
    BEHAVIOUR_CLASSES_V1,
    FeatureSchema,
    build_bootstrap_dataset,
    canonical_v1_schema,
    load_dataset_jsonl,
    resolve_default_schema_path,
    save_dataset_jsonl,
    validate_dataset,
)

EXPECTED_FROZEN_HASH = "a5e7f0fee17fa787e9e158d08cafe7fd153a39ccc09ae02caa263c1a0ddfeebf"


def test_feature_schema_matches_swift_canonical_sha256_and_classes() -> None:
    schema_path = resolve_default_schema_path()
    assert schema_path.is_file()

    loaded = FeatureSchema.load_default()
    canonical = canonical_v1_schema()
    assert loaded == canonical
    assert loaded.schema_version == 1
    assert loaded.schema_hash == EXPECTED_FROZEN_HASH
    assert loaded.num_classes == 10
    assert loaded.num_features == 32
    assert tuple(loaded.behaviour_classes) == BEHAVIOUR_CLASSES_V1

    raw = schema_path.read_text(encoding="utf-8").replace(EXPECTED_FROZEN_HASH, "f" * 64)
    tampered_path = schema_path.parent / ".tmp_tamper_test.json"
    try:
        tampered_path.write_text(raw, encoding="utf-8")
        with pytest.raises(ValueError, match="hash mismatch"):
            FeatureSchema.load_from_file(tampered_path)
    finally:
        tampered_path.unlink(missing_ok=True)


def test_bootstrap_dataset_deterministic_balanced_and_leak_free(tmp_path: Path) -> None:
    schema = FeatureSchema.load_default()
    bundle_a = build_bootstrap_dataset(seed=42, samples_per_class=80, val_ratio=0.2, schema=schema)
    bundle_b = build_bootstrap_dataset(seed=42, samples_per_class=80, val_ratio=0.2, schema=schema)

    assert bundle_a == bundle_b
    report = validate_dataset(bundle_a, schema)
    assert report.passed is True
    assert report.errors == []
    assert report.leakage_count == 0
    assert report.split_counts == {"train": 640, "val": 160, "golden": 16}
    assert report.total_samples == 816

    for cls in schema.behaviour_classes:
        assert report.class_counts["train"][cls] == 64
        assert report.class_counts["val"][cls] == 16
        assert report.class_counts["golden"][cls] >= 1

    saved = save_dataset_jsonl(bundle_a, tmp_path / "e1_dataset")
    assert saved["manifest"].is_file()
    assert saved["train"].is_file()
    assert saved["val"].is_file()
    assert saved["golden"].is_file()

    reloaded = load_dataset_jsonl(tmp_path / "e1_dataset")
    assert reloaded == bundle_a


def test_dataset_validator_rejects_nan_out_of_range_and_split_leakage() -> None:
    schema = FeatureSchema.load_default()
    bundle = build_bootstrap_dataset(seed=7, samples_per_class=30, val_ratio=0.2, schema=schema)

    # 1. Inject NaN feature
    nan_sample = bundle.train[0].model_copy(deep=True)
    nan_sample.features[0] = math.nan
    nan_bundle = bundle.model_copy(update={"train": [nan_sample, *bundle.train[1:]]})
    nan_report = validate_dataset(nan_bundle, schema, min_train_per_class=5, min_val_per_class=1)
    assert nan_report.passed is False
    assert any("non-finite" in err for err in nan_report.errors)

    # 2. Inject out-of-range value
    oob_sample = bundle.val[0].model_copy(deep=True)
    oob_sample.features[1] = 1.42
    oob_bundle = bundle.model_copy(update={"val": [oob_sample, *bundle.val[1:]]})
    oob_report = validate_dataset(oob_bundle, schema, min_train_per_class=5, min_val_per_class=1)
    assert oob_report.passed is False
    assert any("outside" in err for err in oob_report.errors)

    # 3. Inject golden -> train leakage
    leaked_golden = bundle.golden[0].model_copy(update={"split": "train", "sample_id": "leaked_1"})
    leak_bundle = bundle.model_copy(update={"train": [*bundle.train, leaked_golden]})
    leak_report = validate_dataset(leak_bundle, schema, min_train_per_class=5, min_val_per_class=1)
    assert leak_report.passed is False
    assert leak_report.leakage_count >= 1
    assert any("leakage" in err.lower() for err in leak_report.errors)

    # 4. Inject schema hash mismatch
    hash_bundle = bundle.model_copy(update={"schema_hash": "0" * 64})
    hash_report = validate_dataset(hash_bundle, schema, min_train_per_class=5, min_val_per_class=1)
    assert hash_report.passed is False
    assert any("schema_hash mismatch" in err for err in hash_report.errors)
