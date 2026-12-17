"""Stage DL-2 pipeline & CLI: train Neural Bi-Encoder & Cross-Encoder Reranker + benchmark."""

from __future__ import annotations

import argparse
import json
import tempfile
from pathlib import Path

from pydantic import BaseModel

from echo_core.config import EchoCoreConfig
from echo_core.rag.corpus import RetrievalBenchmarkDoc, build_semantic_retrieval_corpus
from echo_core.rag.dual_index import DualIndexStore
from echo_core.rag.embedder import LocalEmbedder, LocalSubwordProjectionBackend
from echo_core.rag.evaluation import RagEvalCase, RagEvaluator
from echo_core.rag.neural_models import (
    BiEncoderTrainConfig,
    CrossEncoderTrainConfig,
    NeuralBiEncoderBackend,
    NeuralCrossEncoderRerankerService,
    save_rag_neural_bundle,
    train_bi_encoder,
    train_cross_encoder,
)
from echo_core.rag.registry import RagIngestionPipeline, SourceRegistry
from echo_core.rag.retriever import HybridRetriever
from echo_core.storage.sqlite import SQLiteDatabase


class RagPromotionReport(BaseModel):
    """Benchmark comparison between hashing baseline and Stage DL-2 neural RAG."""

    bundle_version: str
    promoted: bool
    bundle_dir: str | None
    train_triplets: int
    val_triplets: int
    bi_encoder_val_pair_acc: float
    cross_encoder_val_pair_acc: float
    bi_encoder_params: int
    cross_encoder_params: int
    baseline_recall_at_5: float
    baseline_mrr: float
    neural_recall_at_5: float
    neural_mrr: float
    benchmark_queries: int


def _evaluate_retriever_on_benchmark(
    docs: list[RetrievalBenchmarkDoc],
    queries: list[tuple[str, str]],
    embedder: LocalEmbedder,
    reranker: NeuralCrossEncoderRerankerService | None = None,
) -> tuple[float, float]:
    """Index held-out synonym docs cleanly in temporary SQLite and measure Recall@5 + MRR."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        docs_dir = tmp_dir / "bench_docs"
        docs_dir.mkdir(parents=True)
        doc_filenames: dict[str, str] = {}
        file_paths: list[Path] = []
        for doc in docs:
            path = docs_dir / doc.filename
            path.write_text(f"# {doc.section}\n\n{doc.content}\n", encoding="utf-8")
            doc_filenames[doc.doc_id] = doc.filename
            file_paths.append(path)

        cfg = EchoCoreConfig(data_dir=tmp_dir / "echo_rag_bench")
        db = SQLiteDatabase.from_config(cfg)
        db.run_migrations()
        dual_index = DualIndexStore(db, embedder)
        registry = SourceRegistry(db)
        pipeline = RagIngestionPipeline(
            registry,
            allowed_roots=(docs_dir,),
            dual_index=dual_index,
        )
        for path in file_paths:
            pipeline.ingest_file(path, collection="benchmark")

        retriever = HybridRetriever(dual_index, reranker=reranker)
        cases = [
            RagEvalCase(
                query=q_text,
                expected_filename=doc_filenames[expected_id],
                collections=("benchmark",),
            )
            for q_text, expected_id in queries
        ]
        report = RagEvaluator(retriever).evaluate(cases, k=5)
        return report.recall_at_k, report.mrr


def train_and_promote_rag_models(
    config: EchoCoreConfig,
    *,
    bundle_version: str = "v1.0.0",
    target_train_triplets: int = 10_000,
    target_val_triplets: int = 1_400,
    bi_epochs: int = 14,
    cross_epochs: int = 10,
    device: str = "cpu",
    overwrite: bool = True,
) -> RagPromotionReport:
    """Train 10K+ triplet Bi-Encoder + Cross-Encoder, benchmark vs hashing, and export."""
    corpus = build_semantic_retrieval_corpus(
        target_train_triplets=target_train_triplets,
        target_val_triplets=target_val_triplets,
    )

    bi_model, bi_metrics = train_bi_encoder(
        corpus.train_triplets,
        corpus.val_triplets,
        config=BiEncoderTrainConfig(epochs=bi_epochs, device=device),
    )
    cross_model, cross_metrics = train_cross_encoder(
        corpus.train_triplets,
        corpus.val_triplets,
        config=CrossEncoderTrainConfig(epochs=cross_epochs, device=device),
    )

    baseline_embedder = LocalEmbedder(backend=LocalSubwordProjectionBackend())
    base_recall, base_mrr = _evaluate_retriever_on_benchmark(
        corpus.benchmark_docs,
        corpus.benchmark_queries,
        baseline_embedder,
        reranker=None,
    )

    neural_backend = NeuralBiEncoderBackend(bi_model, device=device)
    neural_embedder = LocalEmbedder(backend=neural_backend)
    reranker_svc = NeuralCrossEncoderRerankerService(cross_model, device=device)
    neural_recall, neural_mrr = _evaluate_retriever_on_benchmark(
        corpus.benchmark_docs,
        corpus.benchmark_queries,
        neural_embedder,
        reranker=reranker_svc,
    )

    promoted = neural_mrr >= base_mrr and neural_recall >= base_recall
    bundle_dir_str: str | None = None
    models_root = config.models_dir or (config.data_dir / "models")
    metrics_payload = {
        "bi_encoder": bi_metrics,
        "cross_encoder": cross_metrics,
        "benchmark": {
            "baseline_recall_at_5": base_recall,
            "baseline_mrr": base_mrr,
            "neural_recall_at_5": neural_recall,
            "neural_mrr": neural_mrr,
            "queries": len(corpus.benchmark_queries),
        },
        "source_counts": corpus.source_counts,
    }
    if promoted:
        exported = save_rag_neural_bundle(
            bi_encoder=bi_model,
            cross_encoder=cross_model,
            metrics=metrics_payload,
            models_root=models_root,
            bundle_version=bundle_version,
            overwrite=overwrite,
        )
        bundle_dir_str = str(exported)

    return RagPromotionReport(
        bundle_version=bundle_version,
        promoted=promoted,
        bundle_dir=bundle_dir_str,
        train_triplets=len(corpus.train_triplets),
        val_triplets=len(corpus.val_triplets),
        bi_encoder_val_pair_acc=float(bi_metrics["val_pair_accuracy"]),
        cross_encoder_val_pair_acc=float(cross_metrics["val_pair_accuracy"]),
        bi_encoder_params=int(bi_metrics["param_count"]),
        cross_encoder_params=int(cross_metrics["param_count"]),
        baseline_recall_at_5=base_recall,
        baseline_mrr=base_mrr,
        neural_recall_at_5=neural_recall,
        neural_mrr=neural_mrr,
        benchmark_queries=len(corpus.benchmark_queries),
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Train Stage DL-2 neural RAG models for ECHO.")
    parser.add_argument("--data-dir", type=Path, default=None)
    parser.add_argument("--version", type=str, default="v1.0.0")
    parser.add_argument("--triplets", type=int, default=10_000)
    parser.add_argument("--bi-epochs", type=int, default=14)
    parser.add_argument("--cross-epochs", type=int, default=10)
    parser.add_argument("--device", type=str, default="cpu")
    args = parser.parse_args()

    cfg = EchoCoreConfig(data_dir=args.data_dir) if args.data_dir else EchoCoreConfig()
    report = train_and_promote_rag_models(
        cfg,
        bundle_version=args.version,
        target_train_triplets=args.triplets,
        bi_epochs=args.bi_epochs,
        cross_epochs=args.cross_epochs,
        device=args.device,
    )
    print(json.dumps(report.model_dump(mode="json"), indent=2))


if __name__ == "__main__":
    main()
