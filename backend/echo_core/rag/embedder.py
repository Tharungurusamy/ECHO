"""Offline Apple Silicon local text embedding module (`PHASE-I I2`).

Generates deterministic L2-normalized ``float32`` embeddings locally via PyTorch
without external network calls or third-party NumPy/PyPI runtime dependencies.
"""

from __future__ import annotations

import hashlib
import math
import re
import threading
from array import array
from collections import OrderedDict
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Protocol, runtime_checkable

import torch

DEFAULT_EMBEDDING_DIMS = 384
DEFAULT_VOCAB_BUCKETS = 4096
DEFAULT_MODEL_ID = "echo-local-subword-v1"
DEFAULT_CACHE_CAPACITY = 4096
DEFAULT_BATCH_SIZE = 128

_TOKEN_PATTERN = re.compile(r"[a-z0-9_]+")


def resolve_torch_device(preferred: str = "cpu") -> torch.device:
    """Resolve an execution device (``cpu``, ``mps``, or ``auto``).

    M5 benchmarks showed ``cpu`` runs batched subword projections and top-K
    cosine queries substantially faster than ``mps`` for local ``<=10K`` chunk
    batches while avoiding unified-memory copy overhead; ``auto`` therefore
    selects ``cpu`` unless ``mps`` is explicitly requested and available.
    """
    normalized = preferred.strip().lower()
    if normalized in ("cpu", "auto", ""):
        return torch.device("cpu")
    if normalized == "mps":
        mps_backend = getattr(torch.backends, "mps", None)
        if mps_backend is not None and mps_backend.is_built() and mps_backend.is_available():
            return torch.device("mps")
        return torch.device("cpu")
    raise ValueError(
        f"Unsupported embedding device '{preferred}'; expected 'cpu', 'mps', or 'auto'"
    )


def vector_to_blob(vector: Sequence[float] | torch.Tensor) -> bytes:
    """Serialize a 1-D float vector into little-endian IEEE 754 float32 bytes."""
    if isinstance(vector, torch.Tensor):
        flat = vector.detach().to(device="cpu", dtype=torch.float32).reshape(-1)
        return array("f", flat.tolist()).tobytes()
    return array("f", (float(item) for item in vector)).tobytes()


def blob_to_tensor(blob: bytes, dims: int, *, device: str | torch.device = "cpu") -> torch.Tensor:
    """Deserialize float32 vector bytes into a 1-D PyTorch tensor without NumPy."""
    if dims <= 0:
        raise ValueError(f"dims must be positive, got {dims}")
    expected_bytes = dims * 4
    if len(blob) != expected_bytes:
        raise ValueError(f"Expected {expected_bytes} bytes for {dims}-dim vector, got {len(blob)}")
    tensor = torch.frombuffer(bytearray(blob), dtype=torch.float32).clone()
    target = torch.device(device)
    return tensor if target.type == "cpu" else tensor.to(device=target)


def l2_normalize_tensor(tensor: torch.Tensor) -> torch.Tensor:
    """Return L2-normalized copy of ``tensor`` along its last dimension."""
    float_tensor = tensor.to(dtype=torch.float32)
    norms = float_tensor.norm(p=2, dim=-1, keepdim=True).clamp_min(1e-12)
    return float_tensor / norms


def _hashed_bucket_and_sign(feature: str, vocab_buckets: int) -> tuple[int, float]:
    """Deterministically hash a lexical/subword feature across processes."""
    digest = hashlib.blake2b(feature.encode("utf-8"), digest_size=8).digest()
    raw_value = int.from_bytes(digest[:4], byteorder="little", signed=False)
    bucket = raw_value % vocab_buckets
    sign = 1.0 if (digest[4] & 1) == 0 else -1.0
    return bucket, sign


def _extract_weighted_features(text: str) -> list[tuple[str, float]]:
    """Extract weighted unigram, bigram, and character subword n-gram features."""
    tokens = _TOKEN_PATTERN.findall(text.lower())
    if not tokens:
        fallback = text.strip().lower()
        return [(f"raw:{fallback}", 1.0)] if fallback else [("empty:0", 1.0)]

    features: list[tuple[str, float]] = []
    for index, token in enumerate(tokens):
        features.append((f"w:{token}", 1.0))
        if index + 1 < len(tokens):
            features.append((f"bg:{token}_{tokens[index + 1]}", 0.9))
        if len(token) >= 3:
            padded = f"<{token}>"
            ngram_weight = 0.35 / math.sqrt(max(1, len(token) - 1))
            for width in (3, 4, 5):
                if len(padded) < width:
                    continue
                for offset in range(0, len(padded) - width + 1):
                    features.append((f"c{width}:{padded[offset : offset + width]}", ngram_weight))
    return features


@dataclass(frozen=True, slots=True)
class EmbedderStats:
    """Telemetry snapshot for local embedding throughput and cache hits."""

    model_id: str
    dims: int
    device: str
    cache_size: int
    cache_capacity: int
    cache_hits: int
    cache_misses: int
    batches_encoded: int
    texts_encoded: int


@runtime_checkable
class EmbeddingBackend(Protocol):
    """Protocol for swappable offline local embedding backends."""

    @property
    def model_id(self) -> str: ...

    @property
    def dims(self) -> int: ...

    @property
    def device(self) -> str: ...

    def encode_batch(self, texts: Sequence[str]) -> torch.Tensor:
        """Encode ``texts`` into an L2-normalized CPU float32 tensor of shape ``(N, dims)``."""
        ...


class LocalSubwordProjectionBackend:
    """Deterministic PyTorch signed-subword projection embedder (`CPU` or `MPS`)."""

    def __init__(
        self,
        *,
        dims: int = DEFAULT_EMBEDDING_DIMS,
        vocab_buckets: int = DEFAULT_VOCAB_BUCKETS,
        model_id: str = DEFAULT_MODEL_ID,
        device: str = "cpu",
    ) -> None:
        if dims <= 0:
            raise ValueError(f"dims must be positive, got {dims}")
        if vocab_buckets <= 0:
            raise ValueError(f"vocab_buckets must be positive, got {vocab_buckets}")

        self._dims = int(dims)
        self._vocab_buckets = int(vocab_buckets)
        self._model_id = model_id
        self._torch_device = resolve_torch_device(device)

        seed_digest = hashlib.blake2b(
            f"{model_id}:{vocab_buckets}:{dims}".encode("utf-8"),
            digest_size=8,
        ).digest()
        seed = int.from_bytes(seed_digest, byteorder="little", signed=False) & ((1 << 63) - 1)
        generator = torch.Generator(device="cpu").manual_seed(seed)
        raw_projection = torch.randn(
            (self._vocab_buckets, self._dims),
            generator=generator,
            dtype=torch.float32,
        ) / math.sqrt(self._dims)
        self._projection = (
            raw_projection
            if self._torch_device.type == "cpu"
            else raw_projection.to(device=self._torch_device)
        )

    @property
    def model_id(self) -> str:
        return self._model_id

    @property
    def dims(self) -> int:
        return self._dims

    @property
    def device(self) -> str:
        return self._torch_device.type

    def encode_batch(self, texts: Sequence[str]) -> torch.Tensor:
        """Encode texts in ``torch.inference_mode()`` and return normalized CPU float32 vectors."""
        if not texts:
            return torch.empty((0, self._dims), dtype=torch.float32)

        batch_features = torch.zeros(
            (len(texts), self._vocab_buckets),
            dtype=torch.float32,
        )
        for row_idx, text in enumerate(texts):
            row = batch_features[row_idx]
            for feature, weight in _extract_weighted_features(text):
                bucket, sign = _hashed_bucket_and_sign(feature, self._vocab_buckets)
                row[bucket] += sign * weight

        with torch.inference_mode():
            device_features = (
                batch_features
                if self._torch_device.type == "cpu"
                else batch_features.to(device=self._torch_device)
            )
            projected = device_features @ self._projection
            normalized = l2_normalize_tensor(projected)
            return normalized if normalized.device.type == "cpu" else normalized.to(device="cpu")


class LocalEmbedder:
    """Thread-safe batched local embedder with bounded LRU float32 BLOB cache."""

    def __init__(
        self,
        backend: EmbeddingBackend | None = None,
        *,
        dims: int = DEFAULT_EMBEDDING_DIMS,
        device: str = "cpu",
        batch_size: int = DEFAULT_BATCH_SIZE,
        max_cache_entries: int = DEFAULT_CACHE_CAPACITY,
    ) -> None:
        if batch_size <= 0:
            raise ValueError(f"batch_size must be positive, got {batch_size}")
        if max_cache_entries < 0:
            raise ValueError(f"max_cache_entries must be non-negative, got {max_cache_entries}")

        self._backend: EmbeddingBackend = backend or LocalSubwordProjectionBackend(
            dims=dims,
            device=device,
        )
        self._batch_size = int(batch_size)
        self._max_cache_entries = int(max_cache_entries)
        self._lock = threading.RLock()
        self._cache: OrderedDict[str, bytes] = OrderedDict()
        self._cache_hits = 0
        self._cache_misses = 0
        self._batches_encoded = 0
        self._texts_encoded = 0

    @property
    def model_id(self) -> str:
        return self._backend.model_id

    @property
    def dims(self) -> int:
        return self._backend.dims

    @property
    def device(self) -> str:
        return self._backend.device

    def embed_text(self, text: str) -> bytes:
        """Embed a single text string into L2-normalized little-endian float32 bytes."""
        return self.embed_texts([text])[0]

    def embed_text_tensor(self, text: str) -> torch.Tensor:
        """Embed a single text string into a 1-D L2-normalized CPU float32 tensor."""
        blob = self.embed_text(text)
        return blob_to_tensor(blob, self.dims, device="cpu")

    def embed_texts(self, texts: Sequence[str], *, batch_size: int | None = None) -> list[bytes]:
        """Embed ``texts`` in order using LRU deduplication and batched inference."""
        if not texts:
            return []
        effective_batch_size = self._batch_size if batch_size is None else int(batch_size)
        if effective_batch_size <= 0:
            raise ValueError(f"batch_size must be positive, got {effective_batch_size}")

        keys = [self._cache_key(text) for text in texts]
        resolved: list[bytes | None] = [None] * len(texts)
        missing_order: list[str] = []
        missing_text_by_key: dict[str, str] = {}

        with self._lock:
            for idx, (key, text) in enumerate(zip(keys, texts, strict=True)):
                cached = self._cache.get(key)
                if cached is not None:
                    self._cache.move_to_end(key)
                    self._cache_hits += 1
                    resolved[idx] = cached
                else:
                    self._cache_misses += 1
                    if key not in missing_text_by_key:
                        missing_order.append(key)
                        missing_text_by_key[key] = text

        if missing_order:
            encoded_by_key: dict[str, bytes] = {}
            for offset in range(0, len(missing_order), effective_batch_size):
                sub_keys = missing_order[offset : offset + effective_batch_size]
                sub_texts = [missing_text_by_key[key] for key in sub_keys]
                matrix = self._backend.encode_batch(sub_texts)
                if matrix.shape != (len(sub_texts), self.dims):
                    raise ValueError(
                        f"Backend '{self.model_id}' returned shape {tuple(matrix.shape)}; "
                        f"expected {(len(sub_texts), self.dims)}"
                    )
                normalized = l2_normalize_tensor(matrix).to(device="cpu", dtype=torch.float32)
                for row_idx, key in enumerate(sub_keys):
                    encoded_by_key[key] = vector_to_blob(normalized[row_idx])

            with self._lock:
                self._batches_encoded += math.ceil(len(missing_order) / effective_batch_size)
                self._texts_encoded += len(missing_order)
                for key, blob in encoded_by_key.items():
                    self._insert_cache_locked(key, blob)

            for idx, key in enumerate(keys):
                if resolved[idx] is None:
                    resolved[idx] = encoded_by_key[key]

        return [item for item in resolved if item is not None]

    def clear_cache(self) -> None:
        """Evict all cached embeddings."""
        with self._lock:
            self._cache.clear()

    def stats(self) -> EmbedderStats:
        """Return a snapshot of cache and encoding counters."""
        with self._lock:
            return EmbedderStats(
                model_id=self._backend.model_id,
                dims=self._backend.dims,
                device=self._backend.device,
                cache_size=len(self._cache),
                cache_capacity=self._max_cache_entries,
                cache_hits=self._cache_hits,
                cache_misses=self._cache_misses,
                batches_encoded=self._batches_encoded,
                texts_encoded=self._texts_encoded,
            )

    def _cache_key(self, text: str) -> str:
        payload = f"{self._backend.model_id}:{self._backend.dims}:{text}".encode("utf-8")
        return hashlib.sha256(payload).hexdigest()

    def _insert_cache_locked(self, key: str, blob: bytes) -> None:
        if self._max_cache_entries <= 0:
            return
        self._cache[key] = blob
        self._cache.move_to_end(key)
        while len(self._cache) > self._max_cache_entries:
            self._cache.popitem(last=False)


__all__ = [
    "DEFAULT_BATCH_SIZE",
    "DEFAULT_CACHE_CAPACITY",
    "DEFAULT_EMBEDDING_DIMS",
    "DEFAULT_MODEL_ID",
    "DEFAULT_VOCAB_BUCKETS",
    "EmbedderStats",
    "EmbeddingBackend",
    "LocalEmbedder",
    "LocalSubwordProjectionBackend",
    "blob_to_tensor",
    "l2_normalize_tensor",
    "resolve_torch_device",
    "vector_to_blob",
]
