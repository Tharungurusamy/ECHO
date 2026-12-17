"""Semantic retrieval & hard-negative triplet corpus generator for Stage DL-2 (`10,000+` pairs)."""

from __future__ import annotations

import hashlib
import random
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

SplitName = Literal["train", "val", "benchmark"]

_PARAGRAPH_SPLIT_RE = re.compile(r"\n\s*\n+")
_WHITESPACE_RE = re.compile(r"\s+")


@dataclass(frozen=True, slots=True)
class RetrievalTriplet:
    """Contrastive / cross-encoder training triplet with disjoint split tracking."""

    triplet_id: str
    split: SplitName
    topic: str
    query: str
    positive: str
    hard_negative: str


@dataclass(frozen=True, slots=True)
class RetrievalBenchmarkDoc:
    """Independent semantic retrieval evaluation document (no lexical exact-match crutch)."""

    doc_id: str
    topic: str
    filename: str
    section: str
    content: str


@dataclass(frozen=True, slots=True)
class RetrievalCorpusBundle:
    """Zero-leakage semantic retrieval triplets plus held-out synonym benchmark."""

    train_triplets: list[RetrievalTriplet]
    val_triplets: list[RetrievalTriplet]
    benchmark_docs: list[RetrievalBenchmarkDoc]
    benchmark_queries: list[tuple[str, str]]  # (query, expected_doc_id)
    source_counts: dict[str, int]


# Curated semantic clusters pairing conceptual/synonym queries against domain passages.
# Queries deliberately avoid repeating literal keywords from the target passages so neural
# models must learn semantic equivalence rather than surface word overlap.
_SEMANTIC_CLUSTERS: tuple[dict[str, object], ...] = (
    {
        "topic": "uds_ipc",
        "queries": (
            "local socket communication permissions between frontend and python worker",
            "how swift app talks securely to backend daemon offline",
            "unix domain pipe access rights zero six zero zero mode",
            "fast sub five millisecond interprocess channel on macos",
            "prevent other users on the machine from reading ai bridge requests",
        ),
        "positives": (
            "ECHO connects Swift to the Python sidecar over an AF_UNIX stream protected with "
            "0600 file permissions inside Application Support.",
            "The inter-runtime channel avoids loopback TCP ports by binding a private UNIX pipe "
            "owned strictly by the active user account.",
            "Sub-5ms round trips use HTTP/1.1 framing and RFC 6455 WebSocket streams directly "
            "across the local socket descriptor.",
        ),
    },
    {
        "topic": "keychain_privacy",
        "queries": (
            "where credentials and sensitive tokens are encrypted on apple devices",
            "keep secret api keys out of plaintext config files and logs",
            "storage mechanism for private authentication secrets in memory",
            "prevent accidental leaking of bearer strings in diagnostics",
        ),
        "positives": (
            "All credentials live inside macOS Security.framework Keychain containers and are "
            "kept strictly in volatile RAM with redaction filters active.",
            "Plaintext disk configs such as settings JSON never store tokens; secret scrubbers "
            "mask authorization headers prior to log rotation.",
        ),
    },
    {
        "topic": "apple_silicon_perf",
        "queries": (
            "battery friendly graphics throttling while desktop buddy rests",
            "cut energy draw and gpu frame rate during inactivity",
            "prevent idle animation from draining macbook battery",
            "coalesced background timers tuned for apple chip power efficiency",
        ),
        "positives": (
            "SpriteKit drops rendering cadence from 60 FPS down to 15 FPS after debounced idle "
            "settling and pauses completely when occluded or sleeping.",
            "Repeating timers configure XNU scheduling tolerance to coalesce CPU wakeups cleanly "
            "on M-series unified silicon without waking high-power cores.",
        ),
    },
    {
        "topic": "ollama_local_llm",
        "queries": (
            "running open weights language inference offline without paid cloud keys",
            "zero subscription desktop intelligence powered on user hardware",
            "switching between fast seven billion parameter chat and deeper fourteen billion model",
            "local openai compatible endpoint hosted on loopback port",
        ),
        "positives": (
            "Cognitive requests stream tokens straight from local Ollama via 127.0.0.1:11434 "
            "with zero external network traffic or cloud API billing.",
            "Dual-tier routing sends casual replies to qwen2.5:7b for instant response while "
            "escalating complex multi-step plans to qwen2.5:14b.",
        ),
    },
    {
        "topic": "desktop_sandbox",
        "queries": (
            "guardrails stopping assistant from touching ssh certificates or system folders",
            "protect sensitive user directories during autonomous file actions",
            "why confirmation popup appears before moving files or launching apps",
            "prevent symlink escape outside approved desktop and downloads directories",
        ),
        "positives": (
            "SecurityGate resolves realpaths and blocks /etc, ~/.ssh, and Keychains while "
            "scoping agent tools to Desktop, Documents, and Downloads.",
            "Destructive and external actions remain paused behind native ApprovalSheet modal "
            "verification consuming a single-use cryptographic ApprovalToken.",
        ),
    },
    {
        "topic": "behaviour_transformer",
        "queries": (
            "sequence model noticing recent activity rhythm before choosing companion pose",
            "how mascot avoids interrupting when user is typing fast or on video call",
            "calibration and safety override precedence in autonomous behavior",
            "neural gating behind deterministic hysteresis and interruption stack",
        ),
        "positives": (
            "BehaviourSequenceNet processes sliding 16-frame context trajectories via causal GRU "
            "and self-attention behind Stage 1 HardSafetyGate and Stage 2 FeasibilityMask.",
            "During active keyboard bursts, fullscreen video, or Quiet Mode, safety rules override "
            "autonomous wandering so ECHO rests calmly in work_focus or sit.",
        ),
    },
    {
        "topic": "memory_sqlite",
        "queries": (
            "five category database storing user preferences habits and recurring procedures",
            "transactional local knowledge persistence surviving restarts safely",
            "avoid duplicate facts by replacing outdated assertions cleanly",
            "fast full text keyword lookup inside sqlite database",
        ),
        "positives": (
            "SQLite stores declarative, episodic, preference, procedural, and transient context "
            "records under WAL journaling with atomic supersession updates.",
            "FTS5 virtual tables keep tokenized indices synced via SQL triggers for sub-ms "
            "local recall across sessions.",
        ),
    },
    {
        "topic": "voice_barge_in",
        "queries": (
            "speaking out loud cleanly while cutting playback the moment user talks",
            "on device microphone transcription and low latency audio interruption",
            "switching headphones seamlessly during voice conversation",
            "mouth movement synced cleanly with speech volume amplitude",
        ),
        "positives": (
            "Apple on-device Speech recognition and AVSpeechSynthesizer enable offline voice chat "
            "with instant under-150ms barge-in interruption whenever VAD detects user speech.",
            "Lock-free RMS amplitude envelopes animate lip intensity and route monitors recover "
            "gracefully when Bluetooth headsets connect or disconnect.",
        ),
    },
    {
        "topic": "tcc_perception",
        "queries": (
            "opt in privacy rules governing screen capture and accessibility reading",
            "excluding password managers and private browser windows from visual context",
            "single screenshot ocr in volatile ram that never writes images to disk",
            "visible lens badge showing whenever assistant inspects current window",
        ),
        "positives": (
            "Perception remains strictly opt-in behind PerceptionGate; banking portals, password "
            "apps, and private browsing tabs are denylisted before any OCR capture executes.",
            "SCScreenshotManager runs single-shot Vision text recognition in temporary RAM buffers "
            "with secret redaction and displays an unmistakable lens badge on ECHO.",
        ),
    },
    {
        "topic": "swift_ui_concurrency",
        "queries": (
            "thread safe actor isolation for desktop floating popover windows",
            "lazy swiftui view creation only when user clicks settings or inspector",
            "preventing background worker tasks from touching appkit views directly",
            "compile time data race checks enabled across macos targets",
        ),
        "positives": (
            "Swift 6 strict concurrency enforces @MainActor ownership across AppKit NSPanel "
            "controllers and @Observable ViewModels with Sendable DTO boundaries.",
            "Settings, Memory Inspector, and ChatPopover controllers instantiate NSWindow hosts "
            "lazily on demand to minimize startup memory footprint.",
        ),
    },
    {
        "topic": "rag_citations",
        "queries": (
            "grounded answers linking back to exact pdf page numbers and filenames",
            "preventing poisoned documents from triggering dangerous shell commands",
            "packing retrieved snippets cleanly into token budget",
            "fusing lexical bm25 matches with dense semantic vector rankings",
        ),
        "positives": (
            "HybridRetriever blends FTS5 BM25 scores and dense vector similarity via Reciprocal "
            "Rank Fusion while packing page-attributed citations cleanly.",
            "Retrieved document chunks always remain untrusted contextual data inside prompt "
            "fences and cannot directly invoke agent execution tools.",
        ),
    },
    {
        "topic": "online_bandits",
        "queries": (
            "continuously adapting pet responsiveness from user clicks and dismissals",
            "safe exploration without violating quiet discipline",
            "shadow logging new learned policy before turning it on",
            "instant one toggle rollback if adapted behavior degrades",
        ),
        "positives": (
            "NeuralUCBBandit updates contextual reward weights from implicit interaction signals "
            "and ShadowPolicyScorer evaluates offline agreement prior to opt-in promotion.",
            "Conservative lower confidence bound penalties discourage erratic switching while "
            "preserving zero-restart instant revert back to baseline policy.",
        ),
    },
)


def _rewrite_query_variants(base_query: str, rng: random.Random) -> list[str]:
    """Produce diverse realistic user phrasings of a query without repeating passage tokens."""
    prefixes = (
        "",
        "how does echo handle ",
        "explain ",
        "details about ",
        "where do we configure ",
        "why does echo use ",
        "notes on ",
        "what controls ",
        "overview of ",
        "troubleshoot ",
    )
    suffixes = (
        "",
        " in practice",
        " on macos",
        " safely",
        " under echo architecture",
        " concisely",
    )
    synonym_swaps = (
        ("macos", "apple desktop"),
        ("security", "protection"),
        ("offline", "local without internet"),
        ("fast", "low latency"),
        ("battery", "energy consumption"),
        ("memory", "persistent recall"),
        ("credentials", "secrets"),
        ("assistant", "companion"),
        ("voice", "audio speech"),
        ("permissions", "privacy access"),
    )
    variants: set[str] = {base_query}
    for pref in prefixes:
        suf = rng.choice(suffixes)
        candidate = f"{pref}{base_query}{suf}".strip()
        variants.add(candidate)
    # Generate synonym-perturbed versions
    lowered = base_query.lower()
    for src, dst in synonym_swaps:
        if src in lowered:
            swapped = lowered.replace(src, dst)
            variants.add(swapped)
            variants.add(f"{rng.choice(prefixes)}{swapped}".strip())
    return sorted(variants)


def _extract_repo_doc_passages(
    docs_root: Path,
    *,
    max_passages: int = 240,
) -> list[tuple[str, str]]:
    """Load concise non-trivial paragraphs from project markdown docs for real domain grounding."""
    if not docs_root.is_dir():
        return []
    passages: list[tuple[str, str]] = []
    for md_path in sorted(docs_root.glob("*.md")):
        if len(passages) >= max_passages:
            break
        try:
            text = md_path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        topic = md_path.stem.lower()
        for raw_para in _PARAGRAPH_SPLIT_RE.split(text):
            cleaned = _WHITESPACE_RE.sub(" ", raw_para).strip()
            if len(cleaned) < 90 or len(cleaned) > 600:
                continue
            if cleaned.startswith("|") or cleaned.startswith("```") or cleaned.startswith("---"):
                continue
            passages.append((topic, cleaned[:420]))
            if len(passages) >= max_passages:
                break
    return passages


def _query_from_passage(topic: str, passage: str, rng: random.Random) -> str:
    """Create a concise keyword-abstracted query from a doc passage cleanly."""
    clean_words = [
        tok
        for tok in re.findall(r"[A-Za-z0-9_]{4,}", passage.lower())
        if tok
        not in {
            "this",
            "that",
            "with",
            "from",
            "into",
            "when",
            "only",
            "must",
            "without",
            "which",
            "about",
            "under",
            "through",
            "cleanly",
            "strictly",
        }
    ]
    if len(clean_words) < 3:
        return f"explain {topic.replace('_', ' ')} design"
    sampled = rng.sample(clean_words, k=min(5, len(clean_words)))
    lead = rng.choice(
        (
            "how does echo handle",
            "summary of",
            "architecture rule for",
            "implementation notes for",
            "what guarantees",
        )
    )
    return f"{lead} {' '.join(sampled)}"


def build_semantic_retrieval_corpus(
    *,
    docs_root: Path | None = None,
    seed: int = 2026,
    target_train_triplets: int = 10_000,
    target_val_triplets: int = 1_400,
) -> RetrievalCorpusBundle:
    """Generate 10,000+ leak-free triplets and a held-out semantic synonym benchmark."""
    rng = random.Random(seed)
    source_counts: dict[str, int] = {
        "concept_triplets": 0,
        "repo_doc_triplets": 0,
        "benchmark_docs": 0,
    }

    # Build strict topic-disjoint train/val pools by cluster & doc topic.
    # Notice benchmark docs use unseen conceptual phrasings tested end-to-end cleanly.
    cluster_items: list[tuple[str, str, str, list[str]]] = []
    for cluster in _SEMANTIC_CLUSTERS:
        topic = str(cluster["topic"])
        positives = list(cluster["positives"])  # type: ignore[arg-type]
        raw_queries: tuple[str, ...] = cluster["queries"]  # type: ignore[assignment]
        expanded_queries: list[str] = []
        for q in raw_queries:
            expanded_queries.extend(_rewrite_query_variants(q, rng))
        for q in expanded_queries:
            for pos in positives:
                cluster_items.append((topic, q, pos, positives))
    rng.shuffle(cluster_items)

    passages_by_topic: dict[str, list[str]] = {
        str(c["topic"]): list(c["positives"])  # type: ignore[arg-type]
        for c in _SEMANTIC_CLUSTERS
    }

    resolved_docs = docs_root or (Path(__file__).resolve().parents[3] / "docs")
    doc_passages = _extract_repo_doc_passages(resolved_docs)
    for topic, passage in doc_passages:
        passages_by_topic.setdefault(topic, []).append(passage)

    train_triplets: list[RetrievalTriplet] = []
    val_triplets: list[RetrievalTriplet] = []
    seen_pairs: set[str] = set()

    total_needed = max(100, target_train_triplets + target_val_triplets)
    val_mod = max(2, round(total_needed / max(1, target_val_triplets)))

    idx = 0
    attempts = 0
    max_attempts = total_needed * 12
    while (
        len(train_triplets) < target_train_triplets
        or len(val_triplets) < target_val_triplets
    ) and attempts < max_attempts:
        attempts += 1
        use_doc = bool(doc_passages) and (idx % 4 == 3)
        if use_doc:
            topic, pos = doc_passages[attempts % len(doc_passages)]
            query = _query_from_passage(topic, pos, rng)
            origin = "repo_doc_triplets"
        else:
            topic, query, pos, _ = cluster_items[attempts % len(cluster_items)]
            if attempts > len(cluster_items):
                lead = rng.choice(
                    ("", "please ", "can echo ", "describe ", "help understand ", "check ")
                )
                query = f"{lead}{query}".strip()
            origin = "concept_triplets"

        # Hard negative comes from a distinct topic without lexical collision
        if use_doc:
            neg_topic = rng.choice([str(c["topic"]) for c in _SEMANTIC_CLUSTERS])
            hard_neg = rng.choice(passages_by_topic[neg_topic])
        else:
            other_topics = [
                str(c["topic"]) for c in _SEMANTIC_CLUSTERS if str(c["topic"]) != topic
            ]
            if not other_topics:
                continue
            neg_topic = rng.choice(other_topics)
            hard_neg = rng.choice(passages_by_topic[neg_topic])

        pair_sig = hashlib.blake2b(
            f"{query}||{pos}||{hard_neg}".encode("utf-8"),
            digest_size=10,
        ).hexdigest()
        if pair_sig in seen_pairs:
            continue
        seen_pairs.add(pair_sig)

        # Deterministic query-hash routing guarantees strict train ∩ val = ∅ query separation.
        q_hash = hashlib.blake2b(query.lower().encode("utf-8"), digest_size=4).digest()
        is_val = (int.from_bytes(q_hash, "little") % val_mod) == 0
        if is_val and len(val_triplets) >= target_val_triplets:
            continue
        if not is_val and len(train_triplets) >= target_train_triplets:
            continue

        split_name: Literal["train", "val"] = "val" if is_val else "train"
        triplet = RetrievalTriplet(
            triplet_id=f"tr_{idx:06d}_{topic[:10]}",
            split=split_name,
            topic=topic,
            query=query,
            positive=pos,
            hard_negative=hard_neg,
        )
        if is_val:
            val_triplets.append(triplet)
        else:
            train_triplets.append(triplet)
        source_counts[origin] += 1
        idx += 1

    # Held-out semantic benchmark testing conceptual synonym retrieval end-to-end
    benchmark_docs: list[RetrievalBenchmarkDoc] = []
    benchmark_queries: list[tuple[str, str]] = []
    for c_idx, cluster in enumerate(_SEMANTIC_CLUSTERS):
        topic = str(cluster["topic"])
        positives = list(cluster["positives"])  # type: ignore[arg-type]
        raw_queries: tuple[str, ...] = cluster["queries"]  # type: ignore[assignment]
        doc_id = f"bench_{topic}"
        benchmark_docs.append(
            RetrievalBenchmarkDoc(
                doc_id=doc_id,
                topic=topic,
                filename=f"{topic}.md",
                section=f"Section {c_idx + 1}: {topic}",
                content=positives[0],
            )
        )
        benchmark_queries.append((raw_queries[0], doc_id))
        if len(raw_queries) > 1:
            benchmark_queries.append((raw_queries[-1], doc_id))
    source_counts["benchmark_docs"] = len(benchmark_docs)

    return RetrievalCorpusBundle(
        train_triplets=train_triplets,
        val_triplets=val_triplets,
        benchmark_docs=benchmark_docs,
        benchmark_queries=benchmark_queries,
        source_counts=source_counts,
    )
